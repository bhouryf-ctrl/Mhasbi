<?php

namespace App\Controller\Api;

use App\Entity\CashClosure;
use App\Entity\Product;
use App\Entity\StockCount;
use App\Entity\User;
use App\Enum\Feature;
use App\Service\Analytics\SalesHistoryImport;
use App\Service\Orders\ExpressOrders;
use App\Service\Register\RegisterSales;
use App\Service\Summary\DayReport;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\Routing\Attribute\Route;

/**
 * « Finir ma journée » : les étapes du soir dans l'ordre (ventes, ce qui reste et la casse,
 * argent de la caisse, résumé), avec ce qui est déjà fait pour la journée de vente en cours.
 */
final class FinishDayController extends ApiController
{
    #[Route('/api/day/finish', methods: ['GET'])]
    public function finish(DayReport $report, ExpressOrders $orderService): JsonResponse
    {
        $cafe = $this->cafe();
        $user = $this->getUser();
        $account = $user instanceof User ? $user : null;
        $day = $cafe->businessDay();
        $mode = $cafe->getSalesMode();

        /** @var list<CashClosure> $closures */
        $closures = array_values(array_filter(
            $this->em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day], ['id' => 'ASC']),
            static fn (CashClosure $c) => SalesHistoryImport::REGISTER !== $c->getRegister(),
        ));
        $steps = [];

        // 1. Les ventes du jour, selon le mode de vente choisi
        $sales = match (true) {
            \in_array($mode, ['register', 'room'], true) && $cafe->hasFeature(Feature::Register) => ['key' => 'till', 'title' => 'Ventes à la caisse', 'register' => RegisterSales::REGISTER],
            'tables' === $mode && $cafe->hasFeature(Feature::ExpressOrder) => ['key' => 'orders', 'title' => 'Commandes des tables', 'register' => ExpressOrders::REGISTER],
            'count' === $mode && $cafe->hasFeature(Feature::SalesCount) && null !== $account && $cafe->allowsSalesCount($account) => ['key' => 'count', 'title' => 'Compter les ventes', 'register' => null],
            default => ['key' => 'photo', 'title' => 'Photo du ticket de caisse', 'register' => null],
        };
        $mine = null === $sales['register'] ? $closures : array_values(array_filter($closures, static fn (CashClosure $c) => $sales['register'] === $c->getRegister()));
        $steps[] = [
            'key' => $sales['key'], 'title' => $sales['title'], 'done' => [] !== $mine,
            'detail' => [] === $mine ? 'Aucune vente enregistrée pour l\'instant.' : sprintf('%d vente(s) du jour enregistrée(s).', \count($mine)),
        ];

        // 2. Ce qui reste et la casse (produits suivis à chaque service)
        if ($cafe->hasFeature(Feature::Handover) && null !== $account && $cafe->allowsHandover($account)
            && [] !== $this->em->getRepository(Product::class)->findBy(['cafe' => $cafe, 'shiftCheck' => true], null, 1)) {
            $counts = $this->em->getRepository(StockCount::class)->count(['cafe' => $cafe, 'countedOn' => $day]);
            $steps[] = ['key' => 'handover', 'title' => 'Ce qui reste et la casse', 'done' => $counts > 0,
                'detail' => $counts > 0 ? 'Comptage du service fait.' : 'Comptez les verres, chichas… et notez la casse.'];
        }

        // 3. L'argent de la caisse : la vente du jour à compter (la caisse d'abord, puis le ticket photographié)
        $pick = static fn (callable $test) => array_values(array_filter($closures, $test))[0] ?? null;
        $toCount = $pick(static fn (CashClosure $c) => RegisterSales::REGISTER === $c->getRegister())
            ?? $pick(static fn (CashClosure $c) => ExpressOrders::REGISTER !== $c->getRegister())
            ?? $pick(static fn (CashClosure $c) => true);
        if (null !== $toCount) {
            $orderService->syncSharedDrawer($cafe, $day);
        }
        $counted = null !== $toCount && null !== $toCount->getCountedCash();
        // Tables servies pas encore réglées : leur argent n'est pas dans le tiroir
        $open = $cafe->hasFeature(Feature::ExpressOrder) ? $orderService->openTables($cafe, $day) : [];
        $openTotal = array_sum(array_map(static fn ($o) => $o->getTotal(), $open));
        $steps[] = [
            'key' => 'cash', 'title' => 'Argent de la caisse', 'done' => $counted, 'closureId' => $toCount?->getId(),
            'openTables' => \count($open),
            'openWarning' => [] === $open ? null : sprintf('%d table(s) pas encore réglée(s) (%s) : réglez-les ou notez « Impayé » dans Commandes avant de compter.', \count($open), \App\Service\Money::format($openTotal)),
            'detail' => match (true) {
                null === $toCount => 'Enregistrez d\'abord les ventes du jour.',
                !$counted => 'Comptez le tiroir : fond de caisse, sorties, espèces.',
                0 === $toCount->getCashGap() => 'Caisse juste.',
                null === $toCount->getCashGap() => 'Comptage fait.',
                default => sprintf('Écart de %s.', \App\Service\Money::format((int) $toCount->getCashGap())),
            },
        ];

        // 4. Le résumé de la journée (les chiffres pour ceux qui voient l'argent)
        $money = null !== $account && $cafe->showsMoneyTo($account);
        $summary = null;
        if ($money) {
            $r = $report->build($cafe, $day);
            $summary = ['revenue' => $r['revenue'], 'cashOut' => $r['cashOut'], 'balance' => $r['balance'], 'itemsSold' => $r['itemsSold'], 'toVerify' => $r['closuresToVerify']];
        }
        $steps[] = ['key' => 'summary', 'title' => 'Résumé de la journée', 'done' => array_reduce($steps, static fn (bool $all, array $s) => $all && $s['done'], true), 'detail' => $money ? 'Ventes, sorties d\'argent et ce qu\'il reste.' : 'Ce que vous avez fait aujourd\'hui.'];

        return $this->json(['date' => $day->format('Y-m-d'), 'dayEndsAt' => $cafe->getDayEndsAt(), 'steps' => $steps, 'summary' => $summary]);
    }
}
