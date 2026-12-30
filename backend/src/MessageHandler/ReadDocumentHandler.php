<?php

namespace App\MessageHandler;

use App\Entity\Article;
use App\Entity\ArticleAlias;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Invoice;
use App\Entity\InvoiceLine;
use App\Entity\SaleLine;
use App\Enum\DocumentStatus;
use App\Enum\Feature;
use App\Message\ReadDocument;
use App\Repository\SupplierRepository;
use App\Service\Billing\PhotoAllowance;
use App\Service\Document\DocumentChecker;
use App\Service\Document\MappingSuggester;
use App\Service\Document\TicketCheck;
use App\Service\Reading\ClosureReading;
use App\Service\Reading\DocumentReader;
use App\Service\Reading\InvoiceReading;
use App\Service\Reading\ManualEntryReader;
use App\Service\Reading\ReadField;
use App\Service\Reading\ReadingFailed;
use App\Service\Reading\ReadsWithMenu;
use App\Service\Storage\DocumentStorage;
use App\Service\Text;
use Doctrine\ORM\EntityManagerInterface;
use Psr\Log\LoggerInterface;
use Symfony\Component\Messenger\Attribute\AsMessageHandler;

/**
 * Envoie les images au service de lecture, range le résultat dans le document,
 * applique les correspondances apprises et passe le document « à vérifier ».
 */
#[AsMessageHandler]
final class ReadDocumentHandler
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly DocumentStorage $storage,
        private readonly DocumentReader $reader,
        private readonly SupplierRepository $suppliers,
        private readonly MappingSuggester $suggester,
        private readonly LoggerInterface $logger,
        private readonly PhotoAllowance $photos,
        private readonly TicketCheck $checks,
    ) {
    }

    public function __invoke(ReadDocument $message): void
    {
        match ($message->type) {
            ReadDocument::INVOICE => $this->readInvoice($message->id),
            ReadDocument::CLOSURE => $this->readClosure($message->id),
            default => throw new \InvalidArgumentException('Type de document inconnu.'),
        };
    }

    private function readInvoice(int $id): void
    {
        $invoice = $this->em->find(Invoice::class, $id);
        if (null === $invoice || DocumentStatus::Reading !== $invoice->getStatus()) {
            return;
        }
        [$reading, $error] = $this->attempt(
            $invoice->getCafe(),
            $invoice->getPages(),
            $this->reader->readInvoice(...),
            new InvoiceReading(),
            'Lecture de la facture {id} impossible : {reason}',
            $id,
        );
        $invoice->setReadingError($error);
        $this->applyInvoiceReading($invoice, $reading);
        $this->suggester->suggestForInvoice($invoice);
        $invoice->setStatus(DocumentStatus::ToVerify);
        $this->em->flush();
    }

    private function readClosure(int $id): void
    {
        $closure = $this->em->find(CashClosure::class, $id);
        if (null === $closure || DocumentStatus::Reading !== $closure->getStatus()) {
            return;
        }
        [$reading, $error] = $this->attempt(
            $closure->getCafe(),
            $closure->getPages(),
            fn (array $images) => $this->reader instanceof ReadsWithMenu ? $this->reader->readClosureWithMenu($images, $this->menu($closure->getCafe())) : $this->reader->readClosure($images),
            new ClosureReading(),
            'Lecture de la clôture {id} impossible : {reason}',
            $id,
            ticket: true,
        );
        $closure->setReadingError($error);
        if ($reading->outputTokens > 0) {
            $closure->addTokens($reading->inputTokens, $reading->outputTokens);
        }
        $this->applyClosureReading($closure, $reading);
        $this->suggester->suggestForClosure($closure);
        $closure->setStatus(DocumentStatus::ToVerify);
        // Ventes déjà comptées ce jour-là : le ticket les vérifie au lieu de s'y ajouter
        $this->checks->settle($closure);
        $this->em->flush();
    }

    /**
     * Le document n'est jamais bloqué : quoi qu'il arrive, il passe en vérification, à remplir à la main.
     *
     * @template T of InvoiceReading|ClosureReading
     *
     * @param list<string>            $pages
     * @param callable(list<string>): T $read
     * @param T                       $empty
     *
     * @return array{T, ?string} lecture, et motif de l'échec s'il y en a un
     */
    private function attempt(Cafe $cafe, array $pages, callable $read, InvoiceReading|ClosureReading $empty, string $log, int $id, bool $ticket = false): array
    {
        // Lecture fermée par l'éditeur ou pas branchée sur ce serveur : saisie à la main, sans rien signaler
        if (!$cafe->hasFeature($ticket ? Feature::TicketReading : Feature::PhotoReading) || $this->reader instanceof ManualEntryReader) {
            return [$empty, null];
        }
        try {
            $images = $this->images($pages);
        } catch (\Throwable $e) {
            $this->logger->error($log, ['id' => $id, 'reason' => $e->getMessage()]);

            return [$empty, 'file'];
        }
        // Photos du mois épuisées : saisie à la main, sans appeler le service de lecture (payant)
        if (!$this->photos->take($cafe, \count($pages), $ticket)) {
            return [$empty, 'limit'];
        }
        try {
            $reading = $read($images);
        } catch (\Throwable $e) {
            $this->photos->giveBack($cafe, \count($pages), $ticket);
            $this->logger->log($e instanceof ReadingFailed ? 'warning' : 'error', $log, ['id' => $id, 'reason' => $e->getMessage()]);

            return [$empty, $e instanceof ReadingFailed && $e->tooLong ? 'too_long' : 'service'];
        }

        $nothing = $reading instanceof ClosureReading ? $reading->isEmpty() : $reading == $empty;

        return [$reading, $nothing ? 'unreadable' : null];
    }

    private function applyInvoiceReading(Invoice $invoice, InvoiceReading $r): void
    {
        $confidence = [];
        foreach (['supplierName' => 'supplier', 'number' => 'number', 'issuedOn' => 'issuedOn', 'totalExclTax' => 'totalExclTax', 'totalTax' => 'totalTax', 'totalInclTax' => 'totalInclTax'] as $prop => $field) {
            if (null !== $r->$prop) {
                $confidence[$field] = $r->$prop->confidence;
            }
        }
        $invoice->setConfidence($confidence);

        $invoice->setReadSupplierName($r->supplierName?->value);
        $invoice->setSupplier($this->recognizeSupplier($invoice, $r));
        $invoice->setNumber($r->number?->value);
        $invoice->setIssuedOn(self::date($r->issuedOn));
        $invoice->setTotals($r->totalExclTax?->value, $r->totalTax?->value, (int) ($r->stampDuty?->value ?? 0), $r->totalInclTax?->value);

        foreach ($r->lines as $line) {
            $invoice->addLine(new InvoiceLine(
                (string) $line['designation']->value,
                (float) $line['quantity']->value,
                $line['unit']->value,
                (int) $line['unitPrice']->value,
                (int) $line['total']->value,
                array_map(static fn (ReadField $f) => $f->confidence, $line),
            ));
        }
    }

    private function applyClosureReading(CashClosure $closure, ClosureReading $r): void
    {
        $printed = self::date($r->businessDate);
        if (null === $closure->getBusinessDate()) {
            $closure->setBusinessDate($printed);
        }
        $closure->setTicket($r->ticketNumber?->value, self::ticketDay($closure, $printed, $r->printedAt?->value));
        $confidence = [];
        foreach (['businessDate', 'totalCollected', 'cashAmount', 'cardAmount'] as $field) {
            if (null !== $r->$field) {
                $confidence[$field] = $r->$field->confidence;
            }
        }
        foreach ($r->gaps as [$after, $before]) {
            $confidence[DocumentChecker::GAP.$after.'.'.$before] = 0.0;
        }
        $closure->setConfidence($confidence);
        $closure->setAmounts($r->totalCollected?->value, $r->cashAmount?->value, $r->cardAmount?->value);
        foreach ($r->lines as $line) {
            $closure->addLine(new SaleLine(
                $line['label'],
                $line['quantity'],
                $line['amount'],
                ['line' => $line['confidence']],
            ));
        }
    }

    /**
     * Ticket sorti après minuit, avant la fin de la journée de vente : il porte la date du lendemain
     * mais appartient à la journée choisie.
     */
    private static function ticketDay(CashClosure $closure, ?\DateTimeImmutable $printed, ?string $time): ?\DateTimeImmutable
    {
        $day = $closure->getBusinessDate();
        if (null === $printed || null === $day || $printed->format('Y-m-d') !== $day->modify('+1 day')->format('Y-m-d')) {
            return $printed;
        }
        $hour = null !== $time && preg_match('/^(\d{1,2})\s*[:hH]/', $time, $m) ? (int) $m[1] : null;

        return null === $hour || $hour < $closure->getCafe()->getDayEndsAt() ? $day : $printed;
    }

    /** Reconnaissance du fournisseur : matricule fiscal d'abord, puis nom. */
    private function recognizeSupplier(Invoice $invoice, InvoiceReading $r): ?\App\Entity\Supplier
    {
        if (null !== $invoice->getSupplier()) {
            return $invoice->getSupplier();
        }
        $candidates = $this->suppliers->findBy(['cafe' => $invoice->getCafe()]);
        $taxId = $r->supplierTaxId?->value;
        if (null !== $taxId) {
            foreach ($candidates as $supplier) {
                if (null !== $supplier->getTaxId() && Text::key($supplier->getTaxId()) === Text::key($taxId)) {
                    return $supplier;
                }
            }
        }
        $name = $r->supplierName?->value;
        if (null !== $name) {
            foreach ($candidates as $supplier) {
                if (Text::key($supplier->getName()) === Text::key($name)) {
                    return $supplier;
                }
            }
        }

        return null;
    }

    /** @return array<string, int> prix de vente par nom d'article, et par nom déjà relié à un article */
    private function menu(Cafe $cafe): array
    {
        $menu = [];
        foreach ($this->em->getRepository(ArticleAlias::class)->findBy(['cafe' => $cafe]) as $alias) {
            $menu[$alias->getLabelKey()] = $alias->getArticle()->getSalePrice();
        }
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe]) as $article) {
            $menu[$article->getName()] = $article->getSalePrice();
        }

        return $menu;
    }

    /** @param list<string> $keys */
    private function images(array $keys): array
    {
        return array_map($this->storage->read(...), $keys);
    }

    private static function date(?ReadField $field): ?\DateTimeImmutable
    {
        if (null === $field || null === $field->value) {
            return null;
        }

        return \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $field->value) ?: null;
    }
}
