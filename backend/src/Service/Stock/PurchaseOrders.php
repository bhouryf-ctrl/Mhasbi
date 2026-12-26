<?php

namespace App\Service\Stock;

use App\Entity\Cafe;
use App\Entity\Invoice;
use App\Entity\Product;
use App\Entity\PurchaseOrder;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Commandes envoyées aux fournisseurs. C'est aussi ici qu'est décidé ce qui est « à commander » :
 * sous le minimum, et pas déjà commandé. Stock et Produits à commander lisent la même liste.
 */
final class PurchaseOrders
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return list<PurchaseOrder> commandes envoyées et pas encore reçues, la plus récente d'abord */
    public function waiting(Cafe $cafe): array
    {
        return $this->em->getRepository(PurchaseOrder::class)->findBy(['cafe' => $cafe, 'receivedAt' => null, 'cancelledAt' => null], ['id' => 'DESC']);
    }

    /** @return array<int, int> produit => quantité commandée et pas encore reçue, en unité de base */
    public function ordered(Cafe $cafe): array
    {
        $out = [];
        foreach ($this->waiting($cafe) as $order) {
            foreach ($order->getLines() as $l) {
                $out[$l['productId']] = ($out[$l['productId']] ?? 0) + $l['quantity'];
            }
        }

        return $out;
    }

    /** @param array<int, int> $ordered */
    public static function isToOrder(Product $product, array $ordered): bool
    {
        return $product->isBelowThreshold() && !isset($ordered[$product->getId()]);
    }

    /** Facture de la livraison validée : la commande est reçue ; rouverte, elle est de nouveau attendue. */
    public function follow(Invoice $invoice, bool $received): void
    {
        foreach ($this->em->getRepository(PurchaseOrder::class)->findBy(['invoice' => $invoice]) as $order) {
            $order->setReceivedAt($received ? new \DateTimeImmutable() : null);
        }
    }

    /** @return array<string, mixed> */
    public static function present(PurchaseOrder $o): array
    {
        $s = $o->getSupplier();

        return [
            'id' => $o->getId(),
            'supplier' => null === $s ? null : ['id' => $s->getId(), 'name' => $s->getName(), 'phone' => $s->getPhone()],
            'lines' => $o->getLines(),
            'sentAt' => $o->getSentAt()->format(\DATE_ATOM),
            'receivedAt' => $o->getReceivedAt()?->format(\DATE_ATOM),
            'cancelledAt' => $o->getCancelledAt()?->format(\DATE_ATOM),
            'invoiceId' => $o->getInvoice()?->getId(),
        ];
    }
}
