<?php

namespace App\Service\Register;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\RegisterTicket;
use App\Entity\SaleLine;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use App\Service\Document\ClosureValidator;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Caisse : le serveur saisit chaque vente (ticket payé en espèces ou par carte).
 * Les tickets du jour forment une seule vente du jour « Caisse », validée aussitôt : le stock baisse
 * par les recettes, et l'anti-fuite compare ces ventes aux comptages.
 */
final class RegisterSales
{
    /** Caisse de la vente du jour où s'ajoutent tous les tickets */
    public const REGISTER = 'Caisse';
    public const MAX_LINES = 40;
    public const MAX_QUANTITY = 99;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ClosureValidator $validator,
    ) {
    }

    /**
     * Vente : les prix viennent toujours de la carte, jamais de la requête.
     *
     * @param list<array{articleId: int, quantity: int}> $lines
     */
    public function sell(Cafe $cafe, ?User $seller, array $lines, string $payment, ?int $received = null): RegisterTicket
    {
        if (!$cafe->hasFeature(Feature::Register)) {
            throw new BusinessRuleException(['La caisse n\'est pas ouverte : choisissez le mode de vente « Caisse » dans les réglages.']);
        }
        if (!\in_array($payment, ['cash', 'card'], true)) {
            throw new BusinessRuleException(['Paiement attendu : espèces ou carte.']);
        }
        $items = [];
        foreach ($lines as $l) {
            $quantity = $l['quantity'];
            if (0 === $quantity) {
                continue;
            }
            if ($quantity < 0 || $quantity > self::MAX_QUANTITY) {
                throw new BusinessRuleException([sprintf('Quantité attendue : de 1 à %d par article.', self::MAX_QUANTITY)]);
            }
            $article = $this->em->getRepository(Article::class)->findOneBy(['id' => $l['articleId'], 'cafe' => $cafe]);
            if (null === $article || $article->getSalePrice() <= 0) {
                throw new BusinessRuleException(['Un article n\'a pas de prix de vente : complétez-le dans « Articles et prix ».']);
            }
            $id = (int) $article->getId();
            if (isset($items[$id])) {
                $items[$id]['quantity'] += $quantity;
                continue;
            }
            $items[$id] = ['articleId' => $id, 'label' => $article->getName(), 'quantity' => $quantity, 'unitPrice' => $article->getSalePrice(), 'vatRate' => $article->getVatRate()];
        }
        if ([] === $items) {
            throw new BusinessRuleException(['Ajoutez au moins un article au ticket.']);
        }
        if (\count($items) > self::MAX_LINES) {
            throw new BusinessRuleException([sprintf('%d articles différents au plus par ticket.', self::MAX_LINES)]);
        }
        $total = array_sum(array_map(static fn (array $i) => $i['quantity'] * $i['unitPrice'], $items));
        if ('cash' === $payment && null !== $received && $received < $total) {
            throw new BusinessRuleException(['La somme reçue est plus petite que le total du ticket.']);
        }

        return $this->em->wrapInTransaction(function () use ($cafe, $seller, $items, $payment, $received): RegisterTicket {
            // Verrou sur l'établissement : les numéros de ticket se suivent sans doublon ni trou
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            $last = (int) $this->em->createQuery('SELECT MAX(t.ticketNumber) FROM App\Entity\RegisterTicket t WHERE t.cafe = :cafe')
                ->setParameter('cafe', $cafe)->getSingleScalarResult();
            $ticket = new RegisterTicket($cafe, $last + 1, $seller, array_values($items), $payment, $received);
            $closure = $this->todaysSale($cafe);
            $ticket->setClosure($closure);
            $this->em->persist($ticket);
            $this->em->flush();
            $this->refreshSale($closure);

            return $ticket;
        });
    }

    /** Ticket saisi par erreur : la vente et sa sortie de stock sont défaites ; le ticket reste, annulé. */
    public function cancel(RegisterTicket $ticket, ?User $by, ?string $reason): void
    {
        if (!$ticket->isPaid()) {
            throw new BusinessRuleException(['Ce ticket est déjà annulé.']);
        }
        $this->em->wrapInTransaction(function () use ($ticket, $by, $reason): void {
            $ticket->cancel($by, $reason);
            $this->em->flush();
            if (null !== $ticket->getClosure()) {
                $this->refreshSale($ticket->getClosure());
            }
        });
    }

    /** Moyen de paiement corrigé après coup */
    public function setPayment(RegisterTicket $ticket, string $method, ?User $by = null, bool $manager = true): void
    {
        if (!\in_array($method, ['cash', 'card'], true)) {
            throw new BusinessRuleException(['Paiement attendu : espèces ou carte.']);
        }
        if (!$ticket->isPaid()) {
            throw new BusinessRuleException(['Ce ticket est annulé.']);
        }
        if ($method === $ticket->getPaymentMethod()) {
            return;
        }
        $this->guardPaymentChange($ticket->getBusinessDate(), $by, $manager, $ticket->getSeller() ?? $by);
        $this->em->wrapInTransaction(function () use ($ticket, $method, $by): void {
            $ticket->notePaymentChange($ticket->getPaymentMethod(), $method, $by);
            $ticket->setPaymentMethod($method);
            $this->em->flush();
            if (null !== $ticket->getClosure()) {
                $this->refreshSale($ticket->getClosure());
            }
        });
    }

    /**
     * Un employé ne corrige que ses propres tickets du jour ; le reste passe par le gérant.
     * Chaque changement est noté sur le ticket.
     */
    private function guardPaymentChange(\DateTimeImmutable $day, ?User $by, bool $manager, ?User $owner = null): void
    {
        if (!$manager && ($day->format('Y-m-d') !== (new \DateTimeImmutable('today'))->format('Y-m-d') || (null !== $owner && $owner !== $by))) {
            throw new BusinessRuleException(['Seul le gérant peut corriger le paiement de ce ticket.']);
        }
    }

    /** @return list<RegisterTicket> tickets du jour, le plus récent d'abord */
    public function today(Cafe $cafe): array
    {
        return $this->em->getRepository(RegisterTicket::class)->findBy(
            ['cafe' => $cafe, 'businessDate' => new \DateTimeImmutable('today')],
            ['ticketNumber' => 'DESC'],
        );
    }

    private function todaysSale(Cafe $cafe): CashClosure
    {
        $today = new \DateTimeImmutable('today');
        $closure = $this->em->getRepository(CashClosure::class)->findOneBy(['cafe' => $cafe, 'businessDate' => $today, 'register' => self::REGISTER]);
        if (null === $closure) {
            $closure = new CashClosure($cafe, self::REGISTER, []);
            $closure->setBusinessDate($today);
            $this->em->persist($closure);
        }

        return $closure;
    }

    /** Recalcule la vente du jour d'après les tickets payés : ventes par article, espèces et carte, sortie de stock. */
    private function refreshSale(CashClosure $closure): void
    {
        if ($closure->isValidated()) {
            $this->validator->reopen($closure);
        }
        $tickets = array_filter(
            $this->em->getRepository(RegisterTicket::class)->findBy(['closure' => $closure]),
            static fn (RegisterTicket $t) => $t->isPaid(),
        );
        if ([] === $tickets) {
            foreach ($this->em->getRepository(RegisterTicket::class)->findBy(['closure' => $closure]) as $t) {
                $t->setClosure(null);
            }
            $this->em->remove($closure);
            $this->em->flush();

            return;
        }
        $sales = [];
        $cash = $card = 0;
        foreach ($tickets as $t) {
            'card' === $t->getPaymentMethod() ? $card += $t->getTotal() : $cash += $t->getTotal();
            foreach ($t->getLines() as $l) {
                $key = $l['articleId'] ?? 'l:'.$l['label'];
                $sales[$key] ??= ['label' => $l['label'], 'articleId' => $l['articleId'], 'quantity' => 0, 'amount' => 0];
                $sales[$key]['quantity'] += $l['quantity'];
                $sales[$key]['amount'] += $l['quantity'] * $l['unitPrice'];
            }
        }
        $closure->clearLines();
        $this->em->flush();
        foreach ($sales as $s) {
            $article = null === $s['articleId'] ? null : $this->em->getRepository(Article::class)->find($s['articleId']);
            $sale = new SaleLine($article?->getName() ?? $s['label'], $s['quantity'], $s['amount']);
            $sale->setArticle($article);
            $closure->addLine($sale);
        }
        $closure->setAmounts($cash + $card, $cash, $card);
        $closure->setStatus(DocumentStatus::ToVerify);
        $this->validator->validate($closure);
        $this->em->flush();
    }
}
