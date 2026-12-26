<?php

namespace App\Service\Pastrami;

use App\Entity\Cafe;
use App\Entity\PastramiMessage;
use App\Entity\Shift;
use App\Entity\User;
use App\Enum\Feature;
use App\Repository\ProductRepository;
use App\Service\Money;
use App\Service\Summary\EveningDigest;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Briefing du matin de Pastrami : 3 à 5 lignes en derja, une fois par jour et par compte,
 * à la première ouverture (ou à partir de l'heure choisie). Les chiffres sont calculés ici ;
 * le texte est fixe, sans appel au modèle (il marche donc aussi sans clé). Chaque compte
 * ne voit que ce que son rôle et sa formule lui ouvrent.
 */
final class Briefing
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly EveningDigest $digest,
        private readonly ProductRepository $products,
        private readonly PlatformMap $map,
    ) {
    }

    /** Le briefing du jour s'il est à montrer maintenant, enregistré dans la conversation ; sinon null. */
    public function due(User $user, Cafe $cafe, \DateTimeImmutable $now): ?array
    {
        $today = $now->setTime(0, 0);
        if (!$user->isBriefingEnabled() || (int) $now->format('G') < $user->getBriefingFrom()
            || ($user->getBriefingShownOn() && $user->getBriefingShownOn()->format('Y-m-d') === $today->format('Y-m-d'))) {
            return null;
        }
        $b = $this->build($user, $cafe, $today);
        $text = $b['title']."\n".implode("\n", array_map(static fn ($l) => '• '.$l['text'], $b['lines']));
        $this->em->persist(new PastramiMessage($cafe, $user, PastramiMessage::ASSISTANT, $text, [['type' => 'briefing', 'date' => $today->format('Y-m-d')], ...$b['actions']], true));
        $user->setBriefingShownOn($today);
        $this->em->flush();

        return $b + ['text' => $text];
    }

    /**
     * @return array{title: string, lines: list<array{key: string, text: string}>, actions: list<array<string, mixed>>}
     */
    public function build(User $user, Cafe $cafe, \DateTimeImmutable $today): array
    {
        $role = PlatformMap::role($user);
        $yesterday = $today->modify('-1 day');
        $open = [];
        foreach ($this->map->forUser($user, $cafe) as $s) {
            if (!$s['locked']) {
                $open[$s['id']] = $s['name'];
            }
        }
        $lines = [];
        $actions = [];
        $action = static function (string $screen, string $label) use (&$actions, $open): void {
            if (isset($open[$screen]) && !\in_array($screen, array_column($actions, 'screen'), true)) {
                $actions[] = ['type' => 'open', 'screen' => $screen, 'label' => $label];
            }
        };

        if ('employee' !== $role) {
            $d = $this->digest->build($cafe, $yesterday, ['language' => 'derja', 'items' => array_fill_keys(\App\Entity\Cafe::SUMMARY_ITEMS, true)]);
            // Ventes d'hier, si ce compte voit l'argent
            if ($cafe->showsMoneyTo($user)) {
                if ($d['closed']) {
                    $cmp = null === $d['change'] ? '' : sprintf(' (%s%d %% 3la nafs nhar el semaine elli fetet)', $d['change'] > 0 ? '+' : ($d['change'] < 0 ? '−' : ''), abs($d['change']));
                    $lines[] = ['key' => 'sales', 'text' => 'El bera7 bi3t '.Money::format($d['revenue']).$cmp.'.'];
                }
                foreach ($d['registers'] as $r) {
                    if ($r['abnormal']) {
                        $lines[] = ['key' => 'cash', 'text' => sprintf('Caisse %s el bera7 fiha écart %s%s.', $r['register'], $r['gap'] > 0 ? '+' : '', Money::format($r['gap']))];
                        $action('documents', 'Chouf el caisse');
                        break;
                    }
                }
            }
            // Oublis d'hier
            if (!$d['closed']) {
                $lines[] = ['key' => 'forgot', 'text' => 'El bera7 ma tsakkret 7atta caisse : ma tensech tsakkarha.'];
                $action('closure', 'Sakker el caisse');
            }
            // Stock sous le seuil
            $low = $this->products->belowThreshold($cafe);
            if ([] !== $low) {
                $names = implode(', ', \array_slice(array_map(static fn ($p) => $p->getName(), $low), 0, 2));
                $lines[] = ['key' => 'stock', 'text' => sprintf('%d produit(s) ta7t el seuil : %s%s.', \count($low), $names, \count($low) > 2 ? '…' : '')];
                $action($cafe->hasFeature(Feature::PurchaseOrder) ? 'purchase_order' : 'stock', 'Chnowa nechri ?');
            }
            // Anti-fuite d'hier
            if (null !== $d['leak'] && !$d['leak']['incomplete'] && $d['leak']['total'] > 0) {
                $lines[] = ['key' => 'leak', 'text' => sprintf('Fuite estimée el bera7 : %s%s.', Money::format($d['leak']['total']), null !== $d['leak']['product'] ? ' – akther wa7ed : '.$d['leak']['product'] : '')];
                $action('leak', 'Chouf el fuite');
            }
            // Remises partenaires d'hier (propriétaire)
            if ('owner' === $role && null !== $d['partners'] && $d['partners']['count'] > 0) {
                $lines[] = ['key' => 'partners', 'text' => sprintf('Remises partenaires el bera7 : %s (%d).', Money::format($d['partners']['discount']), $d['partners']['count'])];
            }
            // Dernier inventaire
            $last = $this->em->getConnection()->fetchOne('SELECT MAX(counted_on) FROM stock_count WHERE cafe_id = ?', [$cafe->getId()]);
            if (false === $last || null === $last) {
                $lines[] = ['key' => 'inventory', 'text' => 'Mazelt ma 3maltch comptage mta3 el stock.'];
                $action('stock', 'A3mel comptage');
            } else {
                $days = (int) (new \DateTimeImmutable($last))->diff($today)->days;
                if ($days >= 7) {
                    $lines[] = ['key' => 'inventory', 'text' => sprintf('Akher comptage mta3 el stock 3andou %d jour.', $days)];
                    $action('stock', 'A3mel comptage');
                }
            }
        }

        // Équipe du jour (planning) ; l'employé voit ses propres services
        if ($cafe->hasFeature(Feature::Planning)) {
            $qb = $this->em->createQueryBuilder()->select('s', 'e')->from(Shift::class, 's')->join('s.employee', 'e')
                ->where('s.cafe = :cafe AND s.date = :d')->setParameter('cafe', $cafe)->setParameter('d', $today, 'date_immutable')
                ->orderBy('s.startMinute');
            if ('employee' === $role) {
                $qb->andWhere('s.employee = :me')->setParameter('me', $user->getEmployee());
            }
            /** @var list<Shift> $shifts */
            $shifts = null === $user->getEmployee() && 'employee' === $role ? [] : $qb->getQuery()->getResult();
            $hm = static fn (int $m) => sprintf('%02d:%02d', intdiv($m, 60), $m % 60);
            if ('employee' === $role) {
                $lines[] = ['key' => 'team', 'text' => [] === $shifts
                    ? 'Lyoum ma 3andek 7atta service fel planning.'
                    : 'Lyoum tekhdem : '.implode(', ', array_map(static fn (Shift $s) => $hm($s->getStartMinute()).'–'.$hm($s->getEndMinute()), $shifts)).'.'];
            } elseif ([] !== $shifts) {
                $names = array_values(array_unique(array_map(static fn (Shift $s) => $s->getEmployee()->getName(), $shifts)));
                $lines[] = ['key' => 'team', 'text' => sprintf('Lyoum fel khedma %d : %s%s.', \count($names), implode(', ', \array_slice($names, 0, 4)), \count($names) > 4 ? '…' : '')];
            } else {
                $lines[] = ['key' => 'team', 'text' => 'Ma famma 7atta 7ad fel planning lyoum.'];
                $action('planning', 'A3mel el planning');
            }
            $action('planning', 'Chouf el planning');
        }
        // Commandes de gâteaux à retirer aujourd'hui ou demain : le rappel passe en premier
        $cakes = $this->em->createQueryBuilder()->select('o')->from(\App\Entity\CakeOrder::class, 'o')
            ->where('o.cafe = :cafe AND o.pickupAt >= :from AND o.pickupAt < :to AND o.status IN (:open)')
            ->setParameter('cafe', $cafe)->setParameter('from', $today)->setParameter('to', $today->modify('+2 days'))
            ->setParameter('open', ['pending', 'ready'])->orderBy('o.pickupAt', 'ASC')->getQuery()->getResult();
        if ([] !== $cakes) {
            $now = array_filter($cakes, static fn ($o) => $o->getPickupAt() < $today->modify('+1 day'));
            array_unshift($lines, ['key' => 'cakes', 'text' => sprintf('Commandes gâteaux : %d lyoum, %d ghodwa (akher wa7da : %s %s).',
                \count($now), \count($cakes) - \count($now), $cakes[0]->getCustomerName(), $cakes[0]->getPickupAt()->format('H:i'))]);
            $action('cakes', 'Commandes gâteaux');
        }
        if ('employee' === $role && $cafe->hasFeature(Feature::Handover) && $cafe->allowsHandover($user)) {
            $lines[] = ['key' => 'handover', 'text' => 'Ki youfa service, a3mel fin de service (comptage w casse).'];
            $action('handover', 'Fin de service');
        }

        if (\count($lines) < 3) {
            if ('employee' !== $role) {
                $action('day', 'Suivi de la journée');
            }
            $lines[] = ['key' => 'ok', 'text' => [] === $lines ? 'Kol chay mrigel, nhar zin !' : 'El ba9i mrigel, nhar zin !'];
        }
        if (\count($lines) < 3) {
            $lines[] = ['key' => 'tip', 'text' => 'Ken t7eb, es2alni 3la ay 7aja fel app.'];
        }
        if ('employee' !== $role) {
            $action('day', 'Suivi de la journée');
        }

        $name = $user->getName() ? ' '.explode(' ', $user->getName())[0] : '';

        return [
            'title' => sprintf('%s%s ! Hedha el briefing mta3 lyoum :', self::greeting((int) (new \DateTimeImmutable())->format('G')), $name),
            'lines' => \array_slice($lines, 0, 5),
            'actions' => \array_slice($actions, 0, 3),
        ];
    }

    /** Salutation selon l'heure : le matin, l'après-midi, le soir (et la nuit des soirées) */
    public static function greeting(int $hour): string
    {
        return match (true) {
            $hour >= 5 && $hour < 12 => 'Sba7 el khir',
            $hour >= 12 && $hour < 18 => 'Ahla w sahla',
            default => 'Mse el khir',
        };
    }
}
