<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Api\PaymentInput;
use App\Entity\ExpenseCategory;
use App\Enum\InvoiceKind;
use App\Entity\Invoice;
use App\Entity\InvoiceLine;
use App\Entity\InvoicePayment;
use App\Entity\Product;
use App\Entity\PurchaseOrder;
use App\Entity\Supplier;
use App\Enum\DocumentStatus;
use App\Enum\PaymentMethod;
use App\Exception\BusinessRuleException;
use App\Message\ReadDocument;
use App\Repository\InvoiceRepository;
use App\Service\Document\DocumentChecker;
use App\Service\Document\InvoiceValidator;
use App\Service\Document\MappingSuggester;
use App\Service\Money;
use App\Service\Storage\DocumentStorage;
use App\Service\Treasury\DrawerPayments;
use Doctrine\DBAL\LockMode;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Messenger\MessageBusInterface;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Factures fournisseurs : envoi des photos, vérification, validation.
 */
#[Route('/api/invoices')]
final class InvoiceController extends ApiController
{
    use DocumentUploads;

    #[Route('', methods: ['GET'])]
    public function list(Request $request, InvoiceRepository $invoices): JsonResponse
    {
        $status = DocumentStatus::tryFrom((string) $request->query->get('status'));

        // Fiche d'un fournisseur : toutes ses factures (?supplier=…)
        if ($request->query->has('supplier')) {
            $supplier = $this->own(Supplier::class, $request->query->getInt('supplier'));

            return $this->json(array_map($this->presenter->invoice(...), $invoices->findBy(['cafe' => $this->cafe(), 'supplier' => $supplier], ['issuedOn' => 'DESC', 'id' => 'DESC'], 1000)));
        }

        // Toutes les factures qui restent à payer (?unpaid=1), la plus urgente d'abord
        if ($request->query->getBoolean('unpaid')) {
            $due = array_filter($invoices->findBy(['cafe' => $this->cafe(), 'status' => DocumentStatus::Validated, 'paidOn' => null]), static fn (Invoice $i) => $i->getRemaining() > 0);
            usort($due, static fn (Invoice $a, Invoice $b) => [$a->getDueOn(), $a->getId()] <=> [$b->getDueOn(), $b->getId()]);

            return $this->json(array_map($this->presenter->invoice(...), $due));
        }

        // Par pages de 50 (?page=2…) ; l'en-tête X-Has-More dit s'il en reste
        $page = max(1, min(1000, $request->query->getInt('page', 1)));
        $items = $invoices->forCafe($this->cafe(), $status, 51, ($page - 1) * 50);
        $response = $this->json(array_map($this->presenter->invoice(...), \array_slice($items, 0, 50)));
        $response->headers->set('X-Has-More', \count($items) > 50 ? '1' : '0');

        return $response;
    }

    /** Reçoit les photos et lance la lecture en tâche de fond. */
    #[Route('', methods: ['POST'])]
    public function upload(Request $request, DocumentStorage $storage, MessageBusInterface $bus): JsonResponse
    {
        $cafe = $this->cafe();
        // Réception d'une commande : la facture lui est rattachée, et la validation la note reçue
        $order = $this->orderToReceive($request);
        $invoice = new Invoice($cafe, $this->storePages($request, $storage, $cafe->getId()));
        $this->em->persist($invoice);
        $order?->setInvoice($invoice);
        // « Saisir à la main » avec des photos : elles sont gardées, rien n'est lu
        if ($request->request->getBoolean('manual')) {
            $invoice->setStatus(DocumentStatus::ToVerify);
            $invoice->setIssuedOn($cafe->businessDay());
            $invoice->setSupplier($order?->getSupplier());
            $this->em->flush();

            return $this->json($this->presenter->invoice($invoice), Response::HTTP_CREATED);
        }
        $this->em->flush();

        $bus->dispatch(new ReadDocument(ReadDocument::INVOICE, $invoice->getId()));
        $this->em->refresh($invoice);

        return $this->json($this->presenter->invoice($invoice), Response::HTTP_ACCEPTED);
    }

    /** Facture saisie à la main, sans photo : { orderId? }. Rien à lire, elle est tout de suite « à vérifier ». */
    #[Route('/manual', methods: ['POST'])]
    public function manual(Request $request): JsonResponse
    {
        $order = $this->orderToReceive($request);
        $invoice = new Invoice($this->cafe());
        $invoice->setStatus(DocumentStatus::ToVerify);
        $invoice->setIssuedOn($this->cafe()->businessDay());
        $invoice->setSupplier($order?->getSupplier());
        $this->em->persist($invoice);
        $order?->setInvoice($invoice);
        $this->em->flush();

        return $this->json($this->presenter->invoice($invoice), Response::HTTP_CREATED);
    }

    private function orderToReceive(Request $request): ?PurchaseOrder
    {
        $id = $request->request->getInt('orderId') ?: (int) (Payload::fromRequest($request)->int('orderId') ?? 0);
        if (0 === $id || !$this->isGranted('ROLE_MANAGER')) {
            return null;
        }
        $order = $this->own(PurchaseOrder::class, $id);
        if (!$order->isWaiting()) {
            throw new BusinessRuleException(['Cette commande est déjà reçue ou annulée.']);
        }

        return $order;
    }

    #[Route('/{id}', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function show(int $id): JsonResponse
    {
        return $this->json($this->presenter->invoice($this->own(Invoice::class, $id)));
    }

    /**
     * Enregistre les corrections du gérant. Les lignes envoyées remplacent les lignes existantes.
     */
    #[Route('/{id}', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function update(int $id, Request $request, MappingSuggester $suggester): JsonResponse
    {
        $invoice = $this->own(Invoice::class, $id);
        if (DocumentStatus::ToVerify !== $invoice->getStatus()) {
            throw new BusinessRuleException(['Cette facture ne peut plus être modifiée.']);
        }
        $in = Payload::fromRequest($request);
        // Corrigé à la main : plus rien à relire
        $invoice->setReadingError(null);

        if ($in->has('supplierId')) {
            $supplierId = $in->int('supplierId');
            $invoice->setSupplier(null === $supplierId ? null : $this->own(Supplier::class, $supplierId));
        }
        if ($in->has('kind')) {
            $invoice->setKind(InvoiceKind::tryFrom((string) $in->string('kind'))
                ?? throw new BusinessRuleException(['Nature attendue : goods (marchandises) ou overhead (frais généraux).']));
        }
        if ($in->has('categoryId')) {
            $categoryId = $in->int('categoryId');
            $invoice->setCategory(null === $categoryId ? null : $this->own(ExpenseCategory::class, $categoryId));
        }
        if ($in->has('dueDate')) {
            $invoice->setDueDate($in->date('dueDate'));
        }
        PaymentInput::apply($invoice, $in);
        if ($in->has('number')) {
            $invoice->setNumber($in->string('number', null, 60));
        }
        if ($in->has('issuedOn')) {
            $invoice->setIssuedOn($in->date('issuedOn'));
        }
        if ($in->has('totalExclTax') || $in->has('totalTax') || $in->has('totalInclTax') || $in->has('stampDuty')) {
            $invoice->setTotals(
                $in->has('totalExclTax') ? $in->positiveInt('totalExclTax') : $invoice->getTotalExclTax(),
                $in->has('totalTax') ? $in->positiveInt('totalTax') : $invoice->getTotalTax(),
                $in->has('stampDuty') ? (int) $in->positiveInt('stampDuty') : $invoice->getStampDuty(),
                $in->has('totalInclTax') ? $in->positiveInt('totalInclTax') : $invoice->getTotalInclTax(),
            );
        }
        if ($in->has('lines')) {
            // Les nouvelles lignes sont toutes lues avant d'effacer les anciennes : une ligne refusée ne vide pas la facture
            $lines = [];
            foreach ($in->list('lines') as $l) {
                $line = new InvoiceLine(
                    $l->requiredString('designation'),
                    (float) $l->quantity('quantity', 0),
                    $l->string('unit', null, 20),
                    (int) $l->positiveInt('unitPrice', 0),
                    (int) $l->positiveInt('total', 0),
                );
                if ($l->has('vatRate') && !$l->isNull('vatRate')) {
                    $rate = $l->int('vatRate');
                    if (!\in_array($rate, [0, 7, 13, 19], true)) {
                        throw new BusinessRuleException(['Le taux de TVA doit être 0, 7, 13 ou 19 %.']);
                    }
                    $line->setVatRate($rate);
                }
                $line->setTracked($l->bool('tracked', true) ?? true);
                $productId = $line->isTracked() ? $l->int('productId') : null;
                if (null !== $productId) {
                    $line->mapTo($this->own(Product::class, $productId), $l->quantity('conversion'));
                }
                $lines[] = $line;
            }
            $invoice->clearLines();
            $this->em->flush();
            foreach ($lines as $line) {
                $invoice->addLine($line);
            }
        }
        $suggester->suggestForInvoice($invoice);
        $this->em->flush();

        return $this->json($this->presenter->invoice($invoice));
    }

    /** Supprime un document envoyé par erreur (photo floue, doublon…) ; validé, son effet sur le stock est annulé. */
    #[Route('/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function delete(int $id, DocumentStorage $storage, InvoiceValidator $validator, DrawerPayments $drawer): JsonResponse
    {
        $document = $this->own(Invoice::class, $id);
        if (DocumentStatus::Validated === $document->getStatus()) {
            // Document validé annulé : son effet sur le stock est d'abord défait
            $validator->reopen($document);
        }
        foreach ($document->getPayments() as $payment) {
            $drawer->release($payment);
        }
        $pages = $document->getPages();
        $this->em->remove($document);
        $this->em->flush();
        foreach ($pages as $key) {
            try {
                $storage->delete($key);
            } catch (\Throwable) {
                // Le document est supprimé ; une image restée sur le disque ne gêne pas
            }
        }

        return new JsonResponse(null, Response::HTTP_NO_CONTENT);
    }

    /** Rouvre un document validé pour le corriger : son effet sur le stock est annulé. */
    #[Route('/{id}/reopen', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function reopen(int $id, InvoiceValidator $validator): JsonResponse
    {
        $invoice = $this->own(Invoice::class, $id);
        $validator->reopen($invoice);
        $this->em->flush();

        return $this->json($this->presenter->invoice($invoice));
    }

    /** Relance la lecture automatique quand elle a échoué ; ce que le gérant a déjà saisi n'est jamais écrasé. */
    #[Route('/{id}/read', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function readAgain(int $id, MessageBusInterface $bus, \App\Service\Billing\PhotoAllowance $photos): JsonResponse
    {
        $invoice = $this->own(Invoice::class, $id);
        if (DocumentStatus::ToVerify !== $invoice->getStatus() || null === $invoice->getReadingError() || [] === $invoice->getPages()) {
            throw new BusinessRuleException(['Ce document n\'a pas besoin d\'être relu.']);
        }
        $photos->assertAvailable($this->cafe(), \count($invoice->getPages()));
        $this->uploadQuota?->reserve($this->cafe()->getId(), \count($invoice->getPages()), 0);
        $invoice->clearLines();
        $invoice->setReadingError(null);
        $invoice->setStatus(DocumentStatus::Reading);
        $this->em->flush();
        $bus->dispatch(new ReadDocument(ReadDocument::INVOICE, $id));
        $this->em->refresh($invoice);

        return $this->json($this->presenter->invoice($invoice), Response::HTTP_ACCEPTED);
    }

    #[Route('/{id}/validate', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function validate(int $id, Request $request, InvoiceValidator $validator, DocumentChecker $checker): JsonResponse
    {
        $invoice = $this->own(Invoice::class, $id);
        $warnings = DocumentStatus::ToVerify === $invoice->getStatus() ? $checker->invoiceWarnings($invoice) : [];
        if ([] !== $warnings && true !== Payload::fromRequest($request)->bool('confirm')) {
            throw new BusinessRuleException([...$warnings, 'Corrigez la facture, ou confirmez pour valider quand même.']);
        }
        $validator->validate($invoice);
        $this->em->flush();

        return $this->json($this->presenter->invoice($invoice));
    }

    /**
     * Paiement d'une facture : { paymentMethod, paidOn?, amount? (tout le reste sans montant), fromDrawer? },
     * ou { paid: false } pour la remettre entièrement à payer.
     */
    #[Route('/{id}/payment', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function payment(int $id, Request $request, DrawerPayments $drawer): JsonResponse
    {
        $invoice = $this->own(Invoice::class, $id);
        $in = Payload::fromRequest($request);
        $this->em->wrapInTransaction(function () use ($invoice, $in, $drawer): void {
            // Verrou : deux paiements envoyés en même temps ne dépassent pas ce qui est dû
            $this->em->lock($invoice->getCafe(), LockMode::PESSIMISTIC_WRITE);
            $this->em->refresh($invoice);
            if (false === $in->bool('paid')) {
                foreach ($invoice->getPayments()->toArray() as $payment) {
                    $drawer->release($payment);
                    $invoice->removePayment($payment);
                }
                $invoice->markUnpaid();

                return;
            }
            // Le mode ou la date d'une facture déjà réglée d'un coup, ou pas encore validée
            if (!$in->has('amount') && !$in->bool('fromDrawer', false)) {
                if ($invoice->getPayments()->isEmpty() || !$invoice->isPaid()) {
                    PaymentInput::apply($invoice, $in);

                    return;
                }
                throw new BusinessRuleException(['Cette facture est déjà payée. Annulez d\'abord son paiement.']);
            }
            $this->pay($invoice, $in, $drawer);
        });

        return $this->json($this->presenter->invoice($invoice));
    }

    private function pay(Invoice $invoice, Payload $in, DrawerPayments $drawer): void
    {
        if (!$invoice->isValidated()) {
            throw new BusinessRuleException(['Validez d\'abord cette facture.']);
        }
        $rest = $invoice->getRemaining();
        if ($rest <= 0) {
            throw new BusinessRuleException(['Cette facture est déjà payée.']);
        }
        $amount = (int) $in->positiveInt('amount', $rest);
        if ($amount <= 0) {
            throw new BusinessRuleException(['Indiquez le montant payé.']);
        }
        if ($amount > $rest) {
            throw new BusinessRuleException([sprintf('Il reste seulement %s à payer.', Money::format($rest))]);
        }
        $method = PaymentMethod::tryFrom((string) $in->string('paymentMethod'))
            ?? throw new BusinessRuleException(['Mode de paiement attendu : cash, transfer, card ou cheque.']);
        $today = $this->cafe()->businessDay();
        $date = $in->date('paidOn') ?? $today;
        $fromDrawer = PaymentMethod::Cash === $method && true === $in->bool('fromDrawer');
        if ($fromDrawer) {
            $date = $today;
            $state = $drawer->drawer($this->cafe(), $today);
            if (!$state['open']) {
                throw new BusinessRuleException(['Le tiroir du jour est déjà compté. Choisissez un autre mode de paiement.']);
            }
            if (null !== $state['available'] && $amount > $state['available']) {
                throw new BusinessRuleException([sprintf('Il y a seulement %s dans le tiroir.', Money::format($state['available']))]);
            }
        }
        $invoice->addPayment(new InvoicePayment($invoice, $amount, $date, $method, $fromDrawer));
    }

    /** Espèces disponibles dans le tiroir du jour, pour payer une facture. */
    #[Route('/drawer', methods: ['GET'])]
    public function drawer(DrawerPayments $drawer): JsonResponse
    {
        return $this->json($drawer->drawer($this->cafe(), $this->cafe()->businessDay()));
    }

    /** Annule un seul paiement (« 0 » : celui d'une facture réglée d'un coup) ; les autres restent. */
    #[Route('/{id}/payments/{payment}', methods: ['DELETE'], requirements: ['id' => '\d+', 'payment' => '\d+'])]
    public function cancelPayment(int $id, int $payment, DrawerPayments $drawer): JsonResponse
    {
        $invoice = $this->own(Invoice::class, $id);
        if (0 === $payment) {
            $invoice->markUnpaid();
        } else {
            $found = $invoice->getPayments()->findFirst(static fn (int $k, InvoicePayment $p) => $p->getId() === $payment) ?? throw $this->createNotFoundException();
            $drawer->release($found);
            $invoice->removePayment($found);
        }
        $this->em->flush();

        return $this->json($this->presenter->invoice($invoice));
    }

    /** Image d'une page : jamais publique, servie uniquement au gérant connecté. */
    #[Route('/{id}/pages/{page}', methods: ['GET'], requirements: ['id' => '\d+', 'page' => '\d+'])]
    public function page(int $id, int $page, DocumentStorage $storage): Response
    {
        $pages = $this->own(Invoice::class, $id)->getPages();
        $key = $pages[$page - 1] ?? throw $this->createNotFoundException();

        return self::image($storage->read($key), $key);
    }

    private static function image(string $content, string $key): Response
    {
        $type = match (pathinfo($key, \PATHINFO_EXTENSION)) {
            'png' => 'image/png',
            'webp' => 'image/webp',
            'pdf' => 'application/pdf',
            default => 'image/jpeg',
        };

        return new Response($content, 200, self::pageHeaders($type));
    }

    /**
     * Pièce envoyée par un utilisateur : jamais interprétée par le navigateur (pas de script d'un PDF
     * piégé dans la page) ; un PDF est proposé au téléchargement.
     *
     * @return array<string, string>
     */
    public static function pageHeaders(string $type): array
    {
        return ['Content-Type' => $type, 'Cache-Control' => 'private, no-store', 'X-Content-Type-Options' => 'nosniff',
            'Content-Security-Policy' => "default-src 'none'; sandbox"]
            + ('application/pdf' === $type ? ['Content-Disposition' => 'attachment; filename="document.pdf"'] : []);
    }
}
