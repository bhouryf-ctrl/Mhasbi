<?php

namespace App\Service\Coffee;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Enum\BusinessType;
use App\Exception\BusinessRuleException;
use App\Service\Text;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Compteur de la machine à café, relevé en comptant les ventes d'un service.
 *
 * cafés sortis = compteur du soir − compteur du départ ; on en retire les offerts, les ratés et ceux de l'équipe,
 * puis les cappuccinos, directs… : le reste donne les express. Trouvés par cette différence, ils ne prouvent rien :
 * c'est l'écart avec les express cochés au comptoir (ticked) qui montre un café sorti sans être vendu.
 *
 * Seul le relevé est gardé avec la vente (CashClosure::$coffeeMachine) ; les résultats sont recalculés d'après ses
 * lignes, et suivent donc toute correction.
 */
final class CoffeeMachine
{
    /** Le compteur ne revient jamais à zéro, ou il repart à zéro chaque jour */
    public const TOTAL = 'total';
    public const DAY = 'day';

    private const HISTORY_DAYS = 45;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    public static function existsFor(BusinessType $type): bool
    {
        return \in_array($type, [BusinessType::Cafe, BusinessType::TeaRoom], true);
    }

    /**
     * Cafés que la machine compte pour un article vendu, et l'article qui reçoit le reste (l'express).
     * Tant que rien n'est réglé, une proposition d'après les noms de la carte.
     *
     * @return array{cups: array<int, int>, express: ?int, configured: bool}
     */
    public function settings(Cafe $cafe): array
    {
        $articles = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe], ['position' => 'ASC', 'name' => 'ASC']) as $a) {
            $articles[(int) $a->getId()] = Text::key($a->getName());
        }
        $kept = $cafe->getCoffeeMachine();
        if ([] !== $kept) {
            $cups = array_filter(array_map('intval', $kept['cups']), static fn (int $id) => isset($articles[$id]), \ARRAY_FILTER_USE_KEY);

            return ['cups' => $cups, 'express' => isset($cups[$kept['express']]) ? $kept['express'] : null, 'configured' => true];
        }
        $cups = [];
        $express = null;
        foreach ($articles as $id => $name) {
            if (1 === preg_match('/express|cap+uc|direct|allonge|americain|macchiato|latte|noisette|^cafe$/', $name)) {
                $double = 1 === preg_match('/double/', $name);
                $cups[$id] = $double ? 2 : 1;
                if (!$double && null === $express && (str_contains($name, 'express') || 'cafe' === $name)) {
                    $express = $id;
                }
            }
        }

        return ['cups' => $cups, 'express' => $express, 'configured' => false];
    }

    public function configure(Cafe $cafe, Payload $in): void
    {
        $known = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $known[(int) $a->getId()] = true;
        }
        $cups = [];
        foreach ($in->list('articles') as $l) {
            $id = (int) $l->int('id');
            $n = (int) $l->int('cups', 0);
            if (!isset($known[$id])) {
                throw new BusinessRuleException(['Article introuvable.']);
            }
            if ($n < 0 || $n > 4) {
                throw new BusinessRuleException(['Un article compte pour 0 à 4 cafés de la machine.']);
            }
            if ($n > 0) {
                $cups[$id] = $n;
            }
        }
        $express = (int) $in->int('express', 0);
        if (!isset($cups[$express])) {
            throw new BusinessRuleException(['Choisissez l\'article qui reçoit le reste, par exemple Express.']);
        }
        $cafe->setCoffeeMachine(['cups' => $cups, 'express' => $express]);
    }

    /**
     * Derniers relevés, du plus récent au plus ancien : le compteur de départ en est repris.
     *
     * @return list<array{closureId: int, day: string, mode: string, end: int}>
     */
    public function readings(Cafe $cafe): array
    {
        $rows = $this->em->createQuery('SELECT c FROM '.CashClosure::class.' c WHERE c.cafe = :cafe AND c.businessDate >= :from AND c.coffeeMachine IS NOT NULL ORDER BY c.businessDate DESC, c.id DESC')
            ->setParameter('cafe', $cafe)->setParameter('from', $cafe->businessDay()->modify('-'.self::HISTORY_DAYS.' days'), 'date_immutable')->getResult();

        return array_map(static fn (CashClosure $c) => [
            'closureId' => (int) $c->getId(), 'day' => $c->getBusinessDate()->format('Y-m-d'), 'mode' => $c->getCoffeeMachine()['mode'], 'end' => $c->getCoffeeMachine()['end'],
        ], $rows);
    }

    /** Garde le relevé avec la vente : { mode, start, end, offered, wasted, staff, filled, ticked? }. */
    public function record(CashClosure $closure, Payload $in): void
    {
        $cafe = $closure->getCafe();
        if (!self::existsFor($cafe->getBusinessType())) {
            return;
        }
        $n = static function (string $key) use ($in): int {
            $v = (int) $in->int($key, 0);
            if ($v < 0) {
                throw new BusinessRuleException(['Machine à café : pas de nombre négatif.']);
            }

            return $v;
        };
        $mode = self::DAY === $in->string('mode', self::TOTAL, 5) ? self::DAY : self::TOTAL;
        [$start, $end, $offered, $wasted, $staff] = array_map($n, ['start', 'end', 'offered', 'wasted', 'staff']);
        if ($end < $start) {
            throw new BusinessRuleException(['Machine à café : le compteur du soir est plus petit que celui du départ.']);
        }
        if ($end - $start > 100_000) {
            throw new BusinessRuleException(['Machine à café : trop de cafés pour un service, vérifiez le compteur.']);
        }
        if ($offered + $wasted + $staff > $end - $start) {
            throw new BusinessRuleException(['Machine à café : plus de cafés offerts, ratés ou bus par l\'équipe que de cafés sortis.']);
        }
        $old = $closure->getCoffeeMachine();
        $settings = null === $old ? $this->settings($cafe) : $old;
        if (null === $settings['express']) {
            throw new BusinessRuleException(['Choisissez l\'article qui reçoit le reste, par exemple Express.']);
        }
        $ticked = $n('ticked');
        $closure->setCoffeeMachine([
            'mode' => $mode, 'start' => $start, 'end' => $end, 'offered' => $offered, 'wasted' => $wasted, 'staff' => $staff,
            // Express mis d'après la machine : on garde ce qui était coché avant, sinon plus rien ne contrôle le comptage
            'filled' => (bool) $in->bool('filled', false), 'ticked' => $ticked > 0 ? $ticked : null,
            'previous' => null === $old ? $this->previousEnd($closure, $mode) : $old['previous'],
            // Le réglage du jour : le changer plus tard ne refait pas les anciens calculs
            'cups' => $settings['cups'], 'express' => $settings['express'],
        ]);
    }

    /** Compteur laissé par le relevé d'avant, pour voir les cafés sortis entre deux comptages. */
    private function previousEnd(CashClosure $closure, string $mode): ?int
    {
        $day = $closure->getBusinessDate()->format('Y-m-d');
        foreach ($this->readings($closure->getCafe()) as $r) {
            if ($r['closureId'] !== $closure->getId() && $r['mode'] === $mode && (self::DAY === $mode ? $r['day'] === $day : $r['day'] <= $day)) {
                return $r['end'];
            }
        }

        return null;
    }

    /**
     * Ce que dit la machine pour cette vente.
     *
     * state : ok, gap (cafés sortis et pas cochés), over (plus vendus que sortis),
     * unchecked (express trouvés par différence, sans coches : rien ne les contrôle).
     *
     * @return ?array<string, mixed>
     */
    public static function view(CashClosure $closure): ?array
    {
        $m = $closure->getCoffeeMachine();
        if (null === $m) {
            return null;
        }
        $express = 0;
        $others = 0;
        foreach ($closure->getLines() as $l) {
            $id = (int) $l->getArticle()?->getId();
            if ($id === $m['express']) {
                $express += $l->getQuantity();
            } else {
                $others += $l->getQuantity() * ($m['cups'][$id] ?? 0);
            }
        }
        $each = $m['cups'][$m['express']];
        $made = $m['end'] - $m['start'];
        $given = $m['offered'] + $m['wasted'] + $m['staff'];
        $toSell = $made - $given;
        $left = $toSell - $others;
        $ticked = $m['filled'] ? $m['ticked'] : $express;
        $gap = null === $ticked ? null : $left - $ticked * $each;

        return [
            'mode' => $m['mode'], 'start' => $m['start'], 'end' => $m['end'], 'made' => $made,
            'offered' => $m['offered'], 'wasted' => $m['wasted'], 'staff' => $m['staff'],
            'others' => $others, 'left' => $left, 'express' => $express, 'ticked' => $ticked, 'filled' => $m['filled'], 'gap' => $gap,
            'skipped' => null === $m['previous'] ? 0 : $m['start'] - $m['previous'],
            'state' => match (true) {
                $others + $express * $each > $toSell, null !== $gap && $gap < 0 => 'over',
                null === $gap => 'unchecked',
                $gap > 0 => 'gap',
                default => 'ok',
            },
        ];
    }

    /**
     * Grains et sucre des cafés sortis sans être vendus : une perte connue, pas une fuite.
     *
     * @return list<array{product: \App\Entity\Product, quantity: int}>
     */
    public function givenAway(CashClosure $closure): array
    {
        $m = $closure->getCoffeeMachine();
        $cups = null === $m ? 0 : $m['offered'] + $m['wasted'] + $m['staff'];
        if (0 === $cups) {
            return [];
        }
        $article = $this->em->getRepository(Article::class)->findOneBy(['id' => $m['express'], 'cafe' => $closure->getCafe()]);
        $out = [];
        foreach ($article?->getRecipe() ?? [] as $r) {
            $quantity = (int) round($r->getQuantity() * $cups / $m['cups'][$m['express']]);
            if ($quantity > 0) {
                $out[] = ['product' => $r->getProduct(), 'quantity' => $quantity];
            }
        }

        return $out;
    }
}
