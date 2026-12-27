<?php

namespace App\Service\Reset;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Expense;
use App\Entity\Invoice;
use App\Entity\StockMovement;
use App\Entity\TreasuryTransfer;
use App\Enum\MovementType;
use App\Service\Document\ClosureValidator;
use App\Service\Document\InvoiceValidator;
use App\Service\Stock\StockLedger;
use App\Service\Storage\DocumentStorage;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Remise à zéro demandée par le propriétaire : la journée (ce qui a été saisi ce jour-là)
 * ou toute l'activité de l'établissement, avec ou sans la carte, les produits, les fournisseurs et l'équipe.
 * Les comptes de connexion et les réglages sont toujours gardés.
 */
final class DataReset
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly InvoiceValidator $invoices,
        private readonly ClosureValidator $closures,
        private readonly StockLedger $ledger,
        private readonly DocumentStorage $storage,
        private readonly \App\Service\Fiscal\FiscalJournal $journal,
    ) {
    }

    /**
     * Défait la journée : clôtures de ce jour, factures envoyées ce jour-là, pertes et inventaires,
     * dépenses et mouvements de trésorerie datés de ce jour. Le stock revient à son état de la veille.
     *
     * @return array<string, int> nombre d'éléments supprimés par type
     */
    public function day(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $day = $day->setTime(0, 0);
        $next = $day->modify('+1 day');
        $count = ['closures' => 0, 'invoices' => 0, 'movements' => 0, 'expenses' => 0, 'transfers' => 0];
        $pages = [];

        $this->em->wrapInTransaction(function () use ($cafe, $day, $next, &$count, &$pages): void {
            $closures = $this->em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day]);
            foreach ($closures as $closure) {
                if ($closure->isValidated() && !$closure->isCheck()) {
                    $this->closures->reopen($closure);
                }
                $pages = [...$pages, ...$closure->getPages()];
                $this->em->remove($closure);
                ++$count['closures'];
            }
            $invoices = $this->em->createQueryBuilder()->select('i')->from(Invoice::class, 'i')
                ->where('i.cafe = :cafe')->andWhere('i.createdAt >= :day')->andWhere('i.createdAt < :next')
                ->setParameter('cafe', $cafe)->setParameter('day', $day)->setParameter('next', $next)->getQuery()->getResult();
            foreach ($invoices as $invoice) {
                if ($invoice->isValidated()) {
                    $this->invoices->reopen($invoice);
                }
                $pages = [...$pages, ...$invoice->getPages()];
                $this->em->remove($invoice);
                ++$count['invoices'];
            }
            $movements = $this->em->getRepository(StockMovement::class)->findBy([
                'cafe' => $cafe,
                'type' => [MovementType::Loss, MovementType::Inventory, MovementType::Opening],
                'occurredOn' => $day,
            ]);
            foreach ($movements as $movement) {
                $this->ledger->cancel($movement);
                ++$count['movements'];
            }
            foreach ($this->em->getRepository(Expense::class)->findBy(['cafe' => $cafe, 'incurredOn' => $day]) as $expense) {
                $this->em->remove($expense);
                ++$count['expenses'];
            }
            foreach ($this->em->getRepository(TreasuryTransfer::class)->findBy(['cafe' => $cafe, 'date' => $day]) as $transfer) {
                $this->em->remove($transfer);
                ++$count['transfers'];
            }
            $this->em->flush();
            // Le journal de caisse ne s'efface pas : il garde la trace de la remise à zéro
            $this->journal->record($cafe, \App\Entity\FiscalEntry::RESET, null, 0, ['day' => $day->format('Y-m-d')] + $count);
        });
        $this->forget($pages);

        return $count;
    }

    /**
     * Efface toute l'activité : documents, stock, dépenses, trésorerie, planning et paie.
     * Avec $keepCatalog, la carte, les produits (remis à zéro), les fournisseurs et l'équipe restent.
     */
    public function all(Cafe $cafe, bool $keepCatalog): void
    {
        $db = $this->em->getConnection();
        $id = ['cafe' => $cafe->getId()];
        $pages = [];
        foreach (['invoice', 'cash_closure'] as $table) {
            foreach ($db->fetchFirstColumn("SELECT pages FROM $table WHERE cafe_id = :cafe", $id) as $json) {
                $pages = [...$pages, ...(json_decode((string) $json, true) ?: [])];
            }
        }

        $this->journal->record($cafe, \App\Entity\FiscalEntry::RESET, null, 0, ['all' => true, 'keepCatalog' => $keepCatalog]);
        $db->transactional(static function () use ($db, $id, $keepCatalog): void {
            $products = 'SELECT id FROM product WHERE cafe_id = :cafe';
            foreach ([
                'DELETE FROM stock_movement WHERE cafe_id = :cafe',
                "DELETE FROM lot WHERE product_id IN ($products)",
                'DELETE FROM purchase_order WHERE cafe_id = :cafe',
                'DELETE FROM invoice WHERE cafe_id = :cafe',
                'DELETE FROM cash_closure WHERE cafe_id = :cafe',
                'DELETE FROM salary_payment WHERE cafe_id = :cafe',
                'DELETE FROM expense WHERE cafe_id = :cafe',
                'DELETE FROM treasury_transfer WHERE cafe_id = :cafe',
                'DELETE FROM bank_line WHERE cafe_id = :cafe',
                'DELETE FROM payroll WHERE cafe_id = :cafe',
                'DELETE FROM shift WHERE cafe_id = :cafe',
                'UPDATE product SET quantity = 0, average_cost = 0, last_cost = 0 WHERE cafe_id = :cafe',
            ] as $sql) {
                $db->executeStatement($sql, $id);
            }
            if (!$keepCatalog) {
                foreach ([
                    'DELETE FROM article WHERE cafe_id = :cafe',
                    'DELETE FROM product WHERE cafe_id = :cafe',
                    'DELETE FROM supplier WHERE cafe_id = :cafe',
                    'DELETE FROM recurring_expense WHERE cafe_id = :cafe',
                    'UPDATE "user" SET employee_id = NULL WHERE cafe_id = :cafe',
                    'DELETE FROM employee WHERE cafe_id = :cafe',
                ] as $sql) {
                    $db->executeStatement($sql, $id);
                }
            }
        });
        $this->em->clear();
        $this->forget($pages);
    }

    /** @param list<string> $pages */
    private function forget(array $pages): void
    {
        foreach ($pages as $key) {
            try {
                $this->storage->delete($key);
            } catch (\Throwable) {
                // Une image restée sur le disque ne gêne pas
            }
        }
    }
}
