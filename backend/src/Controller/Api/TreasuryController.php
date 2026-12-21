<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\TreasuryTransfer;
use App\Enum\TreasuryAccount;
use App\Exception\BusinessRuleException;
use App\Service\Accounting\RecurringExpenseGenerator;
use App\Service\Treasury\TreasuryService;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Trésorerie : soldes, mouvements, échéancier, contrôle de caisse.
 */
#[Route('/api/treasury')]
final class TreasuryController extends ApiController
{
    #[Route('', methods: ['GET'])]
    public function overview(TreasuryService $treasury, RecurringExpenseGenerator $generator, \App\Service\Partners\Partners $partners): JsonResponse
    {
        $cafe = $this->cafe();
        $today = new \DateTimeImmutable('today');
        $generator->generate($cafe, $today);
        $schedule = $treasury->schedule($cafe, $today, 30);

        return $this->json([
            'opening' => [
                'cash' => $cafe->getOpeningCash(),
                'bank' => $cafe->getOpeningBank(),
                'startsOn' => $cafe->getTreasuryStartsOn()->format('Y-m-d'),
            ],
            'balances' => $treasury->balances($cafe, $today),
            'schedule' => $schedule,
            'dueWithin30Days' => array_sum(array_column($schedule, 'amount')),
            'overdue' => array_sum(array_map(static fn ($i) => $i['overdue'] ? $i['amount'] : 0, $schedule)),
            'cashGaps' => $treasury->cashGaps($cafe, $today->modify('-30 days'), $today),
            'movements' => \array_slice($treasury->movements($cafe, $today), 0, 50),
            // Remises partenaires du mois (argent jamais entré, pas une fuite) et factures mensuelles à encaisser
            'partners' => $this->partnersLine($cafe, $today, $partners),
        ]);
    }

    /** @return array{discount: int, count: int, toCollect: int}|null */
    private function partnersLine(\App\Entity\Cafe $cafe, \DateTimeImmutable $today, \App\Service\Partners\Partners $partners): ?array
    {
        if (!$cafe->hasFeature(\App\Enum\Feature::Partners)) {
            return null;
        }
        $month = $partners->totals($cafe, $today->modify('first day of this month'), $today);
        $collect = array_sum(array_column($partners->toCollect($cafe), 'amount'));

        return 0 === $month['count'] && 0 === $collect ? null : ['discount' => $month['discount'], 'count' => $month['count'], 'toCollect' => $collect];
    }

    /** Soldes de départ : { cash, bank, startsOn } — les mouvements comptent à partir du lendemain. */
    #[Route('/opening', methods: ['PUT'])]
    public function opening(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $this->cafe()->setTreasuryOpening(
            (int) $in->positiveInt('cash', 0),
            (int) $in->int('bank', 0),
            $in->date('startsOn') ?? new \DateTimeImmutable('yesterday'),
        );
        $this->em->flush();

        return $this->json(['ok' => true]);
    }

    /**
     * Dépôt d'espèces, retrait, apport, frais bancaires :
     * { from: cash|bank|null, to: cash|bank|null, amount, label, date? }
     */
    #[Route('/transfers', methods: ['POST'])]
    public function transfer(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $account = static fn (?string $v) => null === $v || '' === $v ? null
            : (TreasuryAccount::tryFrom($v) ?? throw new BusinessRuleException(['Compte attendu : cash ou bank.']));
        try {
            $transfer = new TreasuryTransfer(
                $this->cafe(),
                $in->date('date') ?? new \DateTimeImmutable('today'),
                $account($in->string('from')),
                $account($in->string('to')),
                (int) $in->positiveInt('amount'),
                $in->requiredString('label', 160),
            );
        } catch (\InvalidArgumentException $e) {
            throw new BusinessRuleException([$e->getMessage()]);
        }
        $this->em->persist($transfer);
        $this->em->flush();

        return $this->json(['id' => $transfer->getId()], 201);
    }
}
