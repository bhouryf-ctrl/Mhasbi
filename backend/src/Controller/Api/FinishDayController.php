<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\CashClosure;
use App\Entity\Expense;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\StockCount;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use App\Service\Analytics\SalesHistoryImport;
use App\Service\Orders\ExpressOrders;
use App\Service\Register\DayState;
use App\Service\Register\DrawerExpenses;
use App\Service\Register\RegisterSales;
use App\Service\Register\ServiceDrawer;
use App\Service\Summary\DayReport;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * « Finir ma journée » : les étapes du soir dans l'ordre (ventes, ce qui reste et la casse,
 * argent de la caisse, résumé), avec ce qui est déjà fait pour la journée de vente en cours.
 */
final class FinishDayController extends ApiController
{
    /** Un service jamais compté sur ce recul, alors que d'autres le sont, n'est pas attendu ce soir */
    private const HABIT_DAYS = 14;

    #[Route('/api/day/finish', methods: ['GET'])]
    public function finish(DayReport $report, ExpressOrders $orderService, DayState $state, ServiceDrawer $drawer): JsonResponse
    {
        $cafe = $this->cafe();
        $user = $this->getUser();
        $account = $user instanceof User ? $user : null;
        $day = $cafe->businessDay();
        $mode = $cafe->getSalesMode();

        /** @var list<CashClosure> $closures */
        $closures = $state->closures($cafe, $day);
        $steps = [];

        // 1. Les ventes du jour, selon le mode de vente choisi
        $sales = match (true) {
            \in_array($mode, ['register', 'room'], true) && $cafe->hasFeature(Feature::Register) => ['key' => 'till', 'title' => 'Ventes à la caisse', 'register' => RegisterSales::REGISTER],
            'tables' === $mode && $cafe->hasFeature(Feature::ExpressOrder) => ['key' => 'orders', 'title' => 'Commandes des tables', 'register' => ExpressOrders::REGISTER],
            \in_array($mode, ['count', 'ticket'], true) && $cafe->hasFeature(Feature::SalesCount) && null !== $account && $cafe->allowsSalesCount($account) => ['key' => 'count', 'title' => 'Comptage des ventes', 'register' => null],
            default => ['key' => 'photo', 'title' => 'Ticket de caisse (Z)', 'register' => null],
        };
        $mine = null === $sales['register'] ? $closures : array_values(array_filter($closures, static fn (CashClosure $c) => $sales['register'] === $c->getRegister()));
        // En comptage, chaque service se compte : le matin seul ne termine pas la journée
        $left = 'count' === $sales['key'] && [] !== $mine ? $this->missingServices($day, CashClosure::class, 'register', 'businessDate') : [];
        $steps[] = [
            'key' => $sales['key'], 'title' => $sales['title'], 'done' => [] !== $mine && [] === $left, 'missing' => $left,
            'detail' => match (true) {
                [] === $mine => 'Aucune vente enregistrée pour l\'instant.',
                [] !== $left => sprintf('Reste à compter : %s.', implode(', ', $left)),
                default => sprintf('%d vente(s) du jour enregistrée(s).', \count($mine)),
            },
        ];

        // Établissement qui a sa propre caisse : le ticket final vérifie le comptage
        if ('ticket' === $mode && 'count' === $sales['key']) {
            $check = $state->ticketCheck($cafe, $day);
            $sold = null === $check ? array_values(array_filter($closures, static fn (CashClosure $c) => $c->isTicket())) : [];
            $ticket = $check ?? $sold[0] ?? null;
            $steps[] = [
                'key' => 'check', 'title' => 'Ticket de la caisse', 'done' => true === $ticket?->isValidated(), 'closureId' => $ticket?->getId(),
                'status' => $ticket?->getStatus()->value, 'compared' => null !== $check,
                'detail' => match (true) {
                    null === $ticket => 'Photographiez le ticket final de votre caisse.',
                    DocumentStatus::Reading === $ticket->getStatus() => 'Lecture du ticket en cours.',
                    !$ticket->isValidated() => null === $check ? 'Ticket à vérifier.' : 'Ticket à comparer au comptage.',
                    null === $check => 'Ticket enregistré dans les ventes.',
                    'ticket' === $check->getTicketCheck()['state'] => 'Comptage corrigé d\'après le ticket.',
                    default => 'Comptage vérifié avec le ticket.',
                },
            ];
        }

        // 2. Ce qui reste et la casse (produits suivis à chaque service)
        if ($cafe->hasFeature(Feature::Handover) && null !== $account && $cafe->allowsHandover($account)
            && [] !== $this->em->getRepository(Product::class)->findBy(['cafe' => $cafe, 'shiftCheck' => true], null, 1)) {
            // Un inventaire du stock n'est pas une fin de service : seuls les comptages par service comptent
            $counts = (int) $this->em->createQuery('SELECT COUNT(s.id) FROM '.StockCount::class.' s WHERE s.cafe = :cafe AND s.countedOn = :day AND s.service IS NOT NULL')
                ->setParameter('cafe', $cafe)->setParameter('day', $day, 'date_immutable')->getSingleScalarResult();
            $left = $counts > 0 ? $this->missingServices($day, StockCount::class, 'service', 'countedOn') : [];
            $steps[] = ['key' => 'handover', 'title' => 'Restants et casse', 'done' => $counts > 0 && [] === $left, 'missing' => $left,
                'detail' => match (true) {
                    0 === $counts => 'Comptez les articles suivis et notez la casse.',
                    [] !== $left => sprintf('Reste à compter : %s.', implode(', ', $left)),
                    default => 'Comptage du service fait.',
                }];
        }

        // 3. L'argent de la caisse : chaque tiroir de la journée
        if ([] !== $closures) {
            $orderService->syncSharedDrawer($cafe, $day);
        }
        $drawers = ServiceDrawer::drawers($closures);
        $toCount = array_values(array_filter($drawers, static fn (CashClosure $c) => null === $c->getCountedCash()))[0] ?? null;
        $counted = [] !== $drawers && null === $toCount;
        $gaps = $counted ? array_values(array_filter(array_map(static fn (CashClosure $c) => $c->getCashGap(), $drawers), static fn (?int $g) => null !== $g)) : [];
        $missing = -array_sum(array_filter($gaps, static fn (int $g) => $g < 0));
        $surplus = array_sum(array_filter($gaps, static fn (int $g) => $g > 0));
        $toCount ??= [] === $drawers ? null : $drawers[\count($drawers) - 1];
        // Tables servies pas encore réglées : leur argent n'est pas dans le tiroir
        $open = $cafe->hasFeature(Feature::ExpressOrder) ? $orderService->openTables($cafe, $day) : [];
        $openTotal = array_sum(array_map(static fn ($o) => $o->getDue(), $open));
        $steps[] = [
            'key' => 'cash', 'title' => 'Argent de la caisse', 'done' => $counted, 'closureId' => $toCount?->getId(),
            'drawerBefore' => null === $toCount ? null : $drawer->countedBefore($toCount)?->getRegister(),
            'openTables' => \count($open),
            'openWarning' => [] === $open ? null : sprintf('%d addition(s) pas encore réglée(s) (%s) : réglez-les ou notez « Impayé » dans Commandes avant de compter.', \count($open), \App\Service\Money::format($openTotal)),
            'detail' => match (true) {
                null === $toCount => 'Enregistrez d\'abord les ventes du jour.',
                !$counted => 'Comptez le tiroir : fond de caisse, sorties, espèces.',
                [] === $gaps => 'Comptage fait.',
                0 === $missing && 0 === $surplus => 'Caisse juste.',
                // Un surplus dans un tiroir n'efface pas un manque dans un autre
                $missing > 0 && $surplus > 0 => sprintf('Manque %s, en trop %s.', \App\Service\Money::format($missing), \App\Service\Money::format($surplus)),
                default => sprintf('Écart de %s.', \App\Service\Money::format($surplus - $missing)),
            },
        ];

        // 4. Le résumé de la journée (les chiffres pour ceux qui voient l'argent)
        $money = null !== $account && $cafe->showsMoneyTo($account);
        $summary = null;
        if ($money) {
            $r = $report->build($cafe, $day);
            $summary = ['revenue' => $r['revenue'], 'cashOut' => $r['cashOut'], 'balance' => $r['balance'], 'itemsSold' => $r['itemsSold'], 'toVerify' => $r['closuresToVerify']];
        }
        $steps[] = ['key' => 'summary', 'title' => 'Résumé de la journée', 'done' => array_reduce($steps, static fn (bool $all, array $s) => $all && $s['done'], true), 'detail' => $money ? 'Ventes, sorties d\'argent et solde.' : 'Votre journée de travail.'];

        $manager = $this->isGranted('ROLE_MANAGER');
        $handover = null !== $account && $cafe->hasFeature(Feature::Handover) && $cafe->allowsHandover($account);

        return $this->json(['date' => $day->format('Y-m-d'), 'dayEndsAt' => $cafe->getDayEndsAt(), 'steps' => $steps, 'summary' => $summary,
            'services' => $state->services($cafe, $day, $closures, $manager),
            'handovers' => $handover ? $state->handovers($cafe, $day, $this->isGranted('ROLE_MANAGER')) : [],
            // L'attendu n'est montré qu'à l'équipe de gestion : un employé compte sans être influencé
            'drawers' => $manager ? $state->drawers($cafe, $day, $closures) : [],
            'closing' => DayState::view($state->closing($cafe, $day)),
        ]);
    }

    /** La journée est-elle clôturée ? Demandé avant de vendre ou de corriger. */
    #[Route('/api/day/closing', methods: ['GET'])]
    public function closing(DayState $state): JsonResponse
    {
        $closing = DayState::view($state->closing($this->cafe(), $this->cafe()->businessDay()));

        return $this->json($this->isGranted('ROLE_MANAGER') ? $closing : ['taken' => null, 'kept' => null] + $closing);
    }

    /** Clôture de la journée : { date?, taken?, kept? } en millimes. L'un donne l'autre. */
    #[Route('/api/day/close', methods: ['POST'])]
    public function close(Request $request, DayState $state): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $user = $this->getUser();

        return $this->json(DayState::view($state->close($this->cafe(), $this->day($in), $user instanceof User ? $user : null, $in->positiveInt('taken'), $in->positiveInt('kept'))));
    }

    /** Rouvre la journée (gérant ou propriétaire) : { date?, keepCount? }. keepCount : annulation tout de suite après la clôture. */
    #[Route('/api/day/reopen', methods: ['POST'])]
    public function reopen(Request $request, DayState $state, ServiceDrawer $drawer): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $state->reopen($this->cafe(), $this->day($in), $drawer, true === $in->bool('keepCount'));

        return $this->json(DayState::view(null));
    }

    /** Dépense oubliée, payée avec l'argent du tiroir : { label, amount } en millimes. */
    #[Route('/api/day/expense', methods: ['POST'])]
    public function addExpense(Request $request, DayState $state, DrawerExpenses $expenses): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $day = $this->cafe()->businessDay();
        $state->assertOpen($this->cafe(), $day);
        $label = $in->requiredString('label', 120);
        $amount = (int) $in->positiveInt('amount', 0);
        if ($amount <= 0) {
            throw new BusinessRuleException(['Indiquez le montant de la dépense.']);
        }
        $expense = $expenses->create($this->cafe(), $label, $day, $amount, Expense::FROM_CLOSING);
        $this->em->flush();

        return $this->json(['id' => $expense->getId()], 201);
    }

    /** Enlève une dépense ajoutée pendant la clôture. */
    #[Route('/api/day/expense/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function removeExpense(int $id, DayState $state): JsonResponse
    {
        $expense = $this->own(Expense::class, $id);
        if (Expense::FROM_CLOSING !== $expense->getOrigin()) {
            throw new BusinessRuleException(['Cette dépense se corrige dans « Dépenses ».']);
        }
        $state->assertOpen($this->cafe(), $expense->getPaidOn());
        $this->em->remove($expense);
        $this->em->flush();

        return new JsonResponse(null, 204);
    }

    private function day(Payload $in): \DateTimeImmutable
    {
        $today = $this->cafe()->businessDay();
        $day = $in->date('date') ?? $today;
        if ($day > $today) {
            throw new BusinessRuleException(['Cette journée n\'a pas encore commencé.']);
        }

        return $day;
    }

    /**
     * Services du planning pas encore comptés aujourd'hui. Un comptage de la journée entière les couvre tous ;
     * un service que l'établissement ne compte jamais n'est pas réclamé.
     *
     * @param class-string $class
     *
     * @return list<string>
     */
    private function missingServices(\DateTimeImmutable $day, string $class, string $label, string $date): array
    {
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $this->cafe()]) ?? new PlanningRules($this->cafe());
        $services = [];
        foreach ($rules->shiftsOn($day) as $s) {
            $services[mb_strtolower(trim((string) $s['label']))] = (string) $s['label'];
        }
        $done = $habit = [];
        $rows = $this->em->createQuery("SELECT DISTINCT x.$label AS label, x.$date AS day FROM $class x WHERE x.cafe = :cafe AND x.$date BETWEEN :from AND :day AND x.$label IS NOT NULL".(CashClosure::class === $class ? ' AND x.ticketCheck IS NULL' : ''))
            ->setParameter('cafe', $this->cafe())->setParameter('from', $day->modify('-'.self::HABIT_DAYS.' days'), 'date_immutable')->setParameter('day', $day, 'date_immutable')->getArrayResult();
        foreach ($rows as $r) {
            $key = mb_strtolower(trim((string) $r['label']));
            if ($r['day']->format('Y-m-d') === $day->format('Y-m-d')) {
                if (!isset($services[$key]) && !\in_array($r['label'], [RegisterSales::REGISTER, ExpressOrders::REGISTER, SalesHistoryImport::REGISTER], true)) {
                    return [];
                }
                $done[$key] = true;
            } elseif (isset($services[$key])) {
                $habit[$key] = true;
            }
        }

        return array_values(array_filter($services, static fn (string $k) => !isset($done[$k]) && ([] === $habit || isset($habit[$k])), \ARRAY_FILTER_USE_KEY));
    }
}
