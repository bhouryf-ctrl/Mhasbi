<?php

namespace App\Controller\Api;

use App\Entity\FiscalEntry;
use App\Service\Export\AccountingExport;
use App\Service\Fiscal\FiscalJournal;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/** Journal de caisse et clôture Z (gérant et propriétaire, si l'argent du mois lui est ouvert). */
#[Route('/api/fiscal')]
final class FiscalController extends ApiController
{
    private const PAGE = 50;

    /** Totaux depuis la dernière clôture, clôtures passées et dernières lignes du journal. ?before=seq : lignes plus anciennes */
    #[Route('', methods: ['GET'])]
    public function index(Request $request, FiscalJournal $journal): JsonResponse
    {
        $before = $request->query->getInt('before', \PHP_INT_MAX);
        /** @var list<FiscalEntry> $entries */
        $entries = $this->em->createQuery('SELECT e FROM App\Entity\FiscalEntry e WHERE e.cafe = :cafe AND e.seq < :before ORDER BY e.seq DESC')
            ->setParameters(['cafe' => $this->cafe(), 'before' => min($before, 2_147_483_647)])->setMaxResults(self::PAGE + 1)->getResult();
        /** @var list<FiscalEntry> $closings */
        $closings = $this->em->getRepository(FiscalEntry::class)->findBy(['cafe' => $this->cafe(), 'type' => FiscalEntry::CLOSING], ['seq' => 'DESC'], 60);

        return $this->json([
            'current' => $journal->current($this->cafe()),
            'closings' => array_map(self::closing(...), $closings),
            'entries' => array_map(self::entry(...), \array_slice($entries, 0, self::PAGE)),
            'more' => \count($entries) > self::PAGE,
        ]);
    }

    /** Clôture Z */
    #[Route('/close', methods: ['POST'])]
    public function close(FiscalJournal $journal): JsonResponse
    {
        return $this->json(self::closing($journal->close($this->cafe())), 201);
    }

    /** Vérifie que rien n'a été modifié depuis l'écriture */
    #[Route('/verify', methods: ['GET'])]
    public function verify(FiscalJournal $journal): JsonResponse
    {
        return $this->json($journal->verify($this->cafe()));
    }

    /** Rapport Z à imprimer (80 mm) */
    #[Route('/closings/{seq}/ticket', methods: ['GET'], requirements: ['seq' => '\d+'])]
    public function ticket(int $seq): Response
    {
        $entry = $this->em->getRepository(FiscalEntry::class)->findOneBy(['cafe' => $this->cafe(), 'seq' => $seq, 'type' => FiscalEntry::CLOSING]) ?? throw $this->createNotFoundException();

        return $this->render('fiscal/closing.html.twig', ['cafe' => $this->cafe(), 'z' => self::closing($entry), 'methods' => self::METHODS]);
    }

    /** Tout le journal en CSV, avec les empreintes (contrôle, comptable) */
    #[Route('/export', methods: ['GET'])]
    public function export(): Response
    {
        $rows = [];
        foreach ($this->em->createQuery('SELECT e FROM App\Entity\FiscalEntry e WHERE e.cafe = :cafe ORDER BY e.seq ASC')->setParameter('cafe', $this->cafe())->toIterable() as $e) {
            $rows[] = [(string) $e->getSeq(), $e->getCreatedAt()->format('d/m/Y H:i:s'), $e->getBusinessDate()->format('d/m/Y'), FiscalEntry::LABELS[$e->getType()] ?? $e->getType(), (string) $e->getDocument(),
                number_format($e->getAmount() / 1000, 3, ',', ''), (string) ($e->getPayload()['by'] ?? ''), (string) ($e->getPayload()['reason'] ?? ''), $e->getHash()];
        }

        return new Response(AccountingExport::csv(['N°', 'Enregistré le', 'Journée', 'Opération', 'Ticket', 'Montant TTC', 'Par', 'Motif', 'Empreinte'], $rows), 200, [
            'Content-Type' => 'text/csv; charset=UTF-8', 'Content-Disposition' => 'attachment; filename="journal-de-caisse.csv"',
        ]);
    }

    private const METHODS = ['cash' => 'Espèces', 'card' => 'Carte', 'd17' => 'D17', 'credit' => 'Crédit client', 'unpaid' => 'Impayé'];

    private static function closing(FiscalEntry $e): array
    {
        return ['seq' => $e->getSeq(), 'closedAt' => $e->getCreatedAt()->format(\DATE_ATOM), 'businessDate' => $e->getBusinessDate()->format('Y-m-d'), 'hash' => $e->getHash()] + $e->getPayload();
    }

    private static function entry(FiscalEntry $e): array
    {
        $p = $e->getPayload();

        return ['seq' => $e->getSeq(), 'at' => $e->getCreatedAt()->format(\DATE_ATOM), 'type' => $e->getType(), 'label' => FiscalEntry::LABELS[$e->getType()] ?? $e->getType(), 'document' => $e->getDocument(),
            'amount' => $e->getAmount(), 'by' => $p['by'] ?? null, 'reason' => $p['reason'] ?? $p['note'] ?? null];
    }
}
