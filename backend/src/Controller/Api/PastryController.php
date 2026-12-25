<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\CakeOrder;
use App\Entity\DailyProduction;
use App\Entity\User;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use App\Service\Register\RegisterSales;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Salons de thé et pâtisseries : production du jour et invendus (avec la quantité conseillée
 * pour le lendemain), et commandes de gâteaux (date de retrait, acompte, rappel).
 */
final class PastryController extends ApiController
{
    /** Semaines regardées pour conseiller la production d'un jour */
    private const WEEKS = 4;

    /**
     * Production d'un jour (?date=AAAA-MM-JJ, par défaut le jour de travail) : préparé, invendu, vendu,
     * et la quantité conseillée pour ce jour, calculée sur les mêmes jours des semaines passées.
     */
    #[Route('/api/production', methods: ['GET'])]
    public function production(Request $request): JsonResponse
    {
        $date = Payload::fromArray($request->query->all())->date('date') ?? $this->cafe()->businessDay();

        return $this->json($this->day($date));
    }

    /** Articles de la carte, pour en ajouter à la production (tous les modes de vente) */
    #[Route('/api/production/articles', methods: ['GET'])]
    public function productionArticles(\App\Repository\ArticleRepository $articles): JsonResponse
    {
        return $this->json(array_map(static fn (Article $a) => ['id' => $a->getId(), 'name' => $a->getName(), 'category' => $a->getCategory()],
            $articles->findBy(['cafe' => $this->cafe()], ['name' => 'ASC'])));
    }

    /** Saisie : { date, lines: [{ articleId, made, unsold? }] } ; unsold null = pas encore compté. */
    #[Route('/api/production', methods: ['PUT'])]
    public function saveProduction(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $date = $in->date('date') ?? $this->cafe()->businessDay();
        if ($date > $this->cafe()->businessDay()->modify('+1 day')) {
            throw new BusinessRuleException(['La production se note pour aujourd\'hui ou demain au plus tard.']);
        }
        $repo = $this->em->getRepository(DailyProduction::class);
        foreach ($in->list('lines') as $l) {
            $article = $this->own(Article::class, (int) $l->int('articleId'));
            $row = $repo->findOneBy(['cafe' => $this->cafe(), 'madeOn' => $date, 'article' => $article]);
            $made = (int) $l->positiveInt('made', 0);
            if (0 === $made && !$l->has('unsold')) {
                if (null !== $row) {
                    $this->em->remove($row);
                }
                continue;
            }
            if (null === $row) {
                $row = new DailyProduction($this->cafe(), $article, $date);
                $this->em->persist($row);
            }
            $row->setMade($made);
            if ($l->has('unsold')) {
                $unsold = $l->isNull('unsold') ? null : (int) $l->positiveInt('unsold', 0);
                if (null !== $unsold && $unsold > $made) {
                    throw new BusinessRuleException([sprintf('« %s » : plus d\'invendus (%d) que de pièces préparées (%d).', $article->getName(), $unsold, $made)]);
                }
                $row->setUnsold($unsold);
            }
        }
        $this->em->flush();

        return $this->json($this->day($date));
    }

    private function day(\DateTimeImmutable $date): array
    {
        $cafe = $this->cafe();
        $since = $date->modify(sprintf('-%d days', 7 * self::WEEKS));
        /** @var list<DailyProduction> $rows */
        $rows = $this->em->createQueryBuilder()->select('p')->from(DailyProduction::class, 'p')
            ->where('p.cafe = :cafe AND p.madeOn >= :since AND p.madeOn <= :until')
            ->setParameter('cafe', $cafe)->setParameter('since', $since)->setParameter('until', $date)
            ->getQuery()->getResult();
        $today = [];
        $past = [];
        foreach ($rows as $r) {
            $id = (int) $r->getArticle()->getId();
            if ($r->getMadeOn()->format('Y-m-d') === $date->format('Y-m-d')) {
                $today[$id] = $r;
            } elseif (null !== $r->getSold()) {
                $past[$id][] = $r;
            }
        }
        $items = [];
        $lost = 0;
        $ids = array_unique([...array_keys($today), ...array_keys($past)]);
        foreach ($ids as $id) {
            $r = $today[$id] ?? null;
            $article = $r?->getArticle() ?? $past[$id][0]->getArticle();
            $advice = self::advice($past[$id] ?? [], $date);
            $unsoldValue = null === $r?->getUnsold() ? 0 : $r->getUnsold() * $article->getSalePrice();
            $lost += $unsoldValue;
            $items[] = [
                'articleId' => $id, 'name' => $article->getName(), 'category' => $article->getCategory(),
                'made' => $r?->getMade() ?? 0, 'unsold' => $r?->getUnsold(), 'sold' => $r?->getSold(),
                'unsoldValue' => $unsoldValue, 'suggested' => $advice['quantity'], 'why' => $advice['why'],
            ];
        }
        usort($items, static fn ($a, $b) => [$a['category'] ?? '', $a['name']] <=> [$b['category'] ?? '', $b['name']]);

        return ['date' => $date->format('Y-m-d'), 'items' => $items, 'unsoldValue' => $lost];
    }

    /**
     * Quantité conseillée : la moyenne vendue les mêmes jours de la semaine (sinon tous les jours récents),
     * plus 10 % si tout est parti à chaque fois (la demande était peut-être plus forte), arrondie au-dessus.
     *
     * @param list<DailyProduction> $history
     *
     * @return array{quantity: ?int, why: ?string}
     */
    public static function advice(array $history, \DateTimeImmutable $date): array
    {
        $same = array_values(array_filter($history, static fn (DailyProduction $p) => $p->getMadeOn()->format('N') === $date->format('N')));
        $basis = [] !== $same ? $same : $history;
        if ([] === $basis) {
            return ['quantity' => null, 'why' => null];
        }
        $sold = array_map(static fn (DailyProduction $p) => (int) $p->getSold(), $basis);
        $average = array_sum($sold) / \count($sold);
        $soldOut = [] === array_filter($basis, static fn (DailyProduction $p) => $p->getUnsold() > 0);
        $quantity = (int) ceil($soldOut ? $average * 1.1 : $average);
        $days = [] !== $same ? sprintf('les %d derniers %s', \count($same), self::weekday($date)) : sprintf('les %d derniers jours notés', \count($history));
        $why = sprintf('%s vendus en moyenne %s', str_replace('.', ',', (string) round($average, 1)), $days).($soldOut ? ' ; tout est parti à chaque fois, donc un peu plus.' : '.');

        return ['quantity' => $quantity, 'why' => $why];
    }

    private static function weekday(\DateTimeImmutable $d): string
    {
        return ['lundis', 'mardis', 'mercredis', 'jeudis', 'vendredis', 'samedis', 'dimanches'][(int) $d->format('N') - 1];
    }

    /** Commandes de gâteaux : à venir, et celles des 7 derniers jours. */
    #[Route('/api/cake-orders', methods: ['GET'])]
    public function cakeOrders(): JsonResponse
    {
        $orders = $this->em->createQueryBuilder()->select('o')->from(CakeOrder::class, 'o')
            ->where('o.cafe = :cafe AND o.pickupAt >= :since')
            ->setParameter('cafe', $this->cafe())->setParameter('since', new \DateTimeImmutable('-7 days midnight'))
            ->orderBy('o.pickupAt', 'ASC')->getQuery()->getResult();

        return $this->json(array_map($this->cake(...), $orders));
    }

    /**
     * Nouvelle commande : { customerName, phone?, description, pickupAt: "AAAA-MM-JJTHH:MM", price, vatRate?, deposit?, payment?, clientRef? }.
     * Avec la caisse ouverte, l'acompte fait un ticket de caisse, payé en espèces si rien n'est indiqué.
     */
    #[Route('/api/cake-orders', methods: ['POST'])]
    public function createCake(Request $request, RegisterSales $sales): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $order = new CakeOrder($this->cafe(), $in->requiredString('customerName', 80), $in->requiredString('description', 500), self::pickup($in), $this->account());
        $order->setVatRate($this->usualVatRate());
        $this->fill($order, $in);
        $deposit = $order->getDeposit();
        $this->em->wrapInTransaction(function () use ($order, $deposit, $in, $sales): void {
            if ($this->cafe()->hasFeature(Feature::Register)) {
                $order->setDeposit(0);
            }
            $this->em->persist($order);
            $this->em->flush();
            if ($deposit > 0 && $this->cafe()->hasFeature(Feature::Register)) {
                $sales->payCake($order, $deposit, (string) $in->string('payment', 'cash', 6), $this->account());
            }
        });

        return $this->json($this->cake($order), 201);
    }

    /** Encaisse l'acompte ou le solde : { amount? (tout le reste par défaut), payment: "cash"|"card"|"d17", clientRef? } → un ticket de caisse. */
    #[Route('/api/cake-orders/{id}/pay', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function payCake(int $id, Request $request, RegisterSales $sales): JsonResponse
    {
        $order = $this->own(CakeOrder::class, $id);
        $in = Payload::fromRequest($request);
        $sales->payCake($order, (int) ($in->positiveInt('amount') ?? $order->getBalance()), (string) $in->string('payment', 'cash', 6), $this->account(), $in->string('clientRef', null, 40));

        return $this->json($this->cake($order), 201);
    }

    /**
     * Modification : les mêmes champs, et status (pending, ready, collected, cancelled).
     * Annulation avec un acompte encaissé : refund à true le rend (tickets annulés, par un gérant), à false le garde.
     */
    #[Route('/api/cake-orders/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateCake(int $id, Request $request, RegisterSales $sales): JsonResponse
    {
        $order = $this->own(CakeOrder::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('customerName')) {
            $order->setCustomerName($in->requiredString('customerName', 80));
        }
        if ($in->has('description')) {
            $order->setDescription($in->requiredString('description', 500));
        }
        if ($in->has('pickupAt')) {
            $order->setPickupAt(self::pickup($in));
        }
        if ($in->has('status')) {
            $status = (string) $in->string('status', '', 10);
            if (!isset(CakeOrder::STATUSES[$status])) {
                throw new BusinessRuleException(['État attendu : à préparer, prête, retirée ou annulée.']);
            }
            $order->setStatus($status);
        }
        $paid = $sales->cakeTickets($order);
        // L'argent passé en caisse ne se corrige pas à la main : on encaisse, ou on annule le ticket
        if ($in->has('deposit') && (int) $in->positiveInt('deposit', 0) !== $order->getDeposit() && ([] !== $paid || $this->cafe()->hasFeature(Feature::Register))) {
            throw new BusinessRuleException(['L\'acompte passe par la caisse : touchez « Encaisser » pour en ajouter, ou annulez son ticket dans « Caisse ».']);
        }
        if ([] !== $paid && $in->has('vatRate') && (int) $in->positiveInt('vatRate') !== $order->getVatRate()) {
            throw new BusinessRuleException(['Un ticket est déjà fait pour ce gâteau : son taux de TVA ne change plus.']);
        }
        $this->fill($order, $in);
        $this->em->wrapInTransaction(function () use ($order, $in, $paid, $sales): void {
            $this->em->flush();
            if ('cancelled' === $order->getStatus() && true === $in->bool('refund')) {
                if ([] !== $paid && !$this->isGranted('ROLE_MANAGER')) {
                    throw new BusinessRuleException(['Demandez au gérant de rendre l\'acompte : il annule le ticket de caisse.']);
                }
                foreach ($paid as $ticket) {
                    $sales->cancel($ticket, $this->account(), 'Commande de gâteau annulée, acompte rendu');
                }
            }
        });

        return $this->json($this->cake($order));
    }

    private function fill(CakeOrder $order, Payload $in): void
    {
        if ($in->has('phone')) {
            $order->setPhone($in->string('phone', null, 30));
        }
        if ($in->has('price')) {
            $order->setPrice((int) $in->positiveInt('price', 0));
        }
        if ($in->has('vatRate')) {
            $rate = (int) $in->positiveInt('vatRate');
            if (!\in_array($rate, [0, 7, 13, 19], true)) {
                throw new BusinessRuleException(['Le taux de TVA doit être 0, 7, 13 ou 19 %.']);
            }
            $order->setVatRate($rate);
        }
        if ($in->has('deposit')) {
            $order->setDeposit((int) $in->positiveInt('deposit', 0));
        }
        if ($order->getDeposit() > $order->getPrice() && ($order->getPrice() > 0 || $this->cafe()->hasFeature(Feature::Register))) {
            throw new BusinessRuleException(['L\'acompte dépasse le prix du gâteau.']);
        }
    }

    /** Taux proposé : celui de la dernière commande, sinon le plus courant sur la carte */
    private function usualVatRate(): int
    {
        $last = $this->em->getRepository(CakeOrder::class)->findOneBy(['cafe' => $this->cafe()], ['id' => 'DESC']);
        if (null !== $last && $last->getVatRate() > 0) {
            return $last->getVatRate();
        }
        $rates = array_count_values(array_map(static fn (Article $a) => $a->getVatRate(), $this->em->getRepository(Article::class)->findBy(['cafe' => $this->cafe()])));
        arsort($rates);

        return array_key_first($rates) ?? 19;
    }

    private function account(): ?User
    {
        $user = $this->getUser();

        return $user instanceof User ? $user : null;
    }

    private static function pickup(Payload $in): \DateTimeImmutable
    {
        $value = (string) $in->requiredString('pickupAt', 16);
        $at = \DateTimeImmutable::createFromFormat('!Y-m-d\TH:i', $value);
        if (false === $at || $at->format('Y-m-d\TH:i') !== $value || !Payload::plausible($at)) {
            throw new BusinessRuleException(['Date et heure de retrait attendues (jour et heure).']);
        }

        return $at;
    }

    private function cake(CakeOrder $o): array
    {
        return [
            'id' => $o->getId(), 'customerName' => $o->getCustomerName(), 'phone' => $o->getPhone(),
            'description' => $o->getDescription(), 'pickupAt' => $o->getPickupAt()->format('Y-m-d\TH:i'),
            'price' => $o->getPrice(), 'deposit' => $o->getDeposit(), 'balance' => $o->getBalance(),
            'status' => $o->getStatus(), 'statusLabel' => CakeOrder::STATUSES[$o->getStatus()] ?? $o->getStatus(),
            'vatRate' => $o->getVatRate(),
            // Acompte et solde encaissés ici, avec un ticket ; sinon la vente se note au retrait
            'till' => $this->cafe()->hasFeature(Feature::Register),
            'createdBy' => $o->getCreatedBy()?->getDisplayName(),
        ];
    }
}
