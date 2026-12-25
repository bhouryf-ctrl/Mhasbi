<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\BankLine;
use App\Entity\ExpenseCategory;
use App\Entity\TreasuryTransfer;
use App\Enum\TreasuryAccount;
use App\Exception\BusinessRuleException;
use App\Service\Accounting\RecurringExpenseGenerator;
use App\Service\Treasury\BankStatement;
use App\Service\Treasury\CashForecast;
use App\Service\Treasury\TreasuryService;
use Symfony\Component\HttpFoundation\File\UploadedFile;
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

    /** Prévision de l'argent disponible à 30 et 60 jours (propriétaire : elle montre les salaires). */
    #[Route('/forecast', methods: ['GET'])]
    public function forecast(CashForecast $forecast, RecurringExpenseGenerator $generator): JsonResponse
    {
        $today = new \DateTimeImmutable('today');
        $generator->generate($this->cafe(), $today);

        return $this->json($forecast->forecast($this->cafe(), $today));
    }

    /** Relevé de la banque : lignes à pointer, propositions, mouvements absents du relevé, écart de solde. */
    #[Route('/statement', methods: ['GET'])]
    public function statement(BankStatement $statement): JsonResponse
    {
        return $this->json($statement->overview($this->cafe(), new \DateTimeImmutable('today')));
    }

    /** Fichier du relevé (« file » : .xlsx ou .csv), ou une ligne saisie : { date, label, amount (négatif : sortie) } */
    #[Route('/statement', methods: ['POST'])]
    public function addToStatement(Request $request, BankStatement $statement): JsonResponse
    {
        $file = $request->files->get('file');
        if ($file instanceof UploadedFile) {
            $name = strtolower((string) $file->getClientOriginalName());
            if (!$file->isValid() || (!str_ends_with($name, '.xlsx') && !str_ends_with($name, '.csv'))) {
                throw new BusinessRuleException(['Formats acceptés : Excel (.xlsx) ou .csv, téléchargé depuis le site de votre banque.']);
            }

            return $this->json($statement->import($this->cafe(), $file->getPathname(), $name), 201);
        }
        $in = Payload::fromRequest($request);
        $line = $statement->write($this->cafe(), $in->date('date') ?? new \DateTimeImmutable('today'), $in->requiredString('label', 200), (int) $in->int('amount', 0));

        return $this->json(['id' => $line->getId()], 201);
    }

    /** Pointe d'un coup toutes les lignes dont la proposition est sûre. */
    #[Route('/statement/match-sure', methods: ['POST'])]
    public function matchSure(BankStatement $statement): JsonResponse
    {
        return $this->json(['matched' => $statement->matchSure($this->cafe(), new \DateTimeImmutable('today'))]);
    }

    /**
     * Une ligne : { keys: [...] } la pointe ; { expense: { categoryId, label } } la note en dépense ;
     * { ignored: true } la range ; { keys: [] } la dépointe.
     */
    #[Route('/statement/{id}', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function matchLine(int $id, Request $request, BankStatement $statement): JsonResponse
    {
        $line = $this->own(BankLine::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('expense')) {
            $e = $in->map('expense');
            $statement->recordExpense($line, $this->own(ExpenseCategory::class, (int) ($e['categoryId'] ?? 0)), trim((string) ($e['label'] ?? '')) ?: $line->getLabel());
        } elseif (true === $in->bool('ignored')) {
            $statement->unmatch($line);
            $line->ignore();
            $this->em->flush();
        } else {
            $keys = $in->strings('keys');
            [] === $keys ? $statement->unmatch($line) : $statement->match($line, $keys, new \DateTimeImmutable('today'));
        }

        return $this->statement($statement);
    }

    /** Ligne saisie ou importée par erreur */
    #[Route('/statement/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function deleteLine(int $id, BankStatement $statement): JsonResponse
    {
        $line = $this->own(BankLine::class, $id);
        $statement->unmatch($line);
        $this->em->remove($line);
        $this->em->flush();

        return $this->json(['ok' => true]);
    }

    /** Commission de la banque sur les cartes : { rate } en centièmes de pour cent (150 : 1,5 %), null pour l'effacer */
    #[Route('/card-fee', methods: ['PUT'])]
    public function cardFee(Request $request): JsonResponse
    {
        $rate = Payload::fromRequest($request)->int('rate');
        if (null !== $rate && ($rate < 0 || $rate > 500)) {
            throw new BusinessRuleException(['Commission attendue : de 0 à 5 %.']);
        }
        $this->cafe()->setCardFeeRate($rate);
        $this->em->flush();

        return $this->json(['cardFeeRate' => $rate]);
    }
}
