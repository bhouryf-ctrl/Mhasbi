<?php

namespace App\Service\Orders;

use App\Entity\CashClosure;
use App\Entity\DiningTable;
use App\Entity\OrderLine;
use App\Entity\SaleLine;
use App\Entity\TableOrder;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Enum\Feature;
use App\Enum\OrderStatus;
use App\Exception\BusinessRuleException;
use App\Repository\ArticleRepository;
use App\Repository\TableOrderRepository;
use App\Service\Document\ClosureValidator;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Commande express à table : envoi par le client, puis validation, refus, service ou annulation par l'équipe.
 * La validation enregistre la vente (clôture validée aussitôt) : le stock baisse par les recettes.
 */
final class ExpressOrders
{
    /** Articles différents et quantité par article au plus, dans une commande */
    public const MAX_LINES = 30;
    public const MAX_QUANTITY = 50;
    /** Commandes envoyées et pas encore traitées, au plus, par table */
    public const MAX_PENDING_PER_TABLE = 5;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ArticleRepository $articles,
        private readonly TableOrderRepository $orders,
        private readonly ClosureValidator $validator,
    ) {
    }

    /**
     * Commande du client : les prix viennent toujours de la carte, jamais de la requête.
     *
     * @param list<array{articleId: int, quantity: int}> $lines
     */
    public function place(DiningTable $table, array $lines, ?string $note): TableOrder
    {
        $cafe = $table->getCafe();
        if (!$table->isActive() || !$cafe->hasFeature(Feature::ExpressOrder)) {
            throw new BusinessRuleException(['La commande depuis la table n\'est pas ouverte pour le moment : appelez le serveur.']);
        }
        if (null !== $note && mb_strlen($note) > 200) {
            throw new BusinessRuleException(['Remarque trop longue : 200 caractères au plus.']);
        }
        $order = new TableOrder($table, $note);
        $seen = [];
        foreach ($lines as $l) {
            $quantity = $l['quantity'];
            if (0 === $quantity) {
                continue;
            }
            if ($quantity < 0 || $quantity > self::MAX_QUANTITY) {
                throw new BusinessRuleException([sprintf('Quantité attendue : de 1 à %d par article.', self::MAX_QUANTITY)]);
            }
            $article = $this->articles->findOneBy(['id' => $l['articleId'], 'cafe' => $cafe]);
            // Article masqué de la carte : le client ne peut pas le commander
            if (null === $article || !$article->isVisibleOnMenu() || $article->getSalePrice() <= 0) {
                throw new BusinessRuleException(['Un article n\'est plus disponible : rechargez la carte.']);
            }
            if (isset($seen[$article->getId()])) {
                throw new BusinessRuleException([sprintf('« %s » apparaît deux fois.', $article->getName())]);
            }
            $seen[$article->getId()] = true;
            $order->addLine(new OrderLine($article, $quantity));
        }
        if ([] === $seen) {
            throw new BusinessRuleException(['Ajoutez au moins un article à votre commande.']);
        }
        if (\count($seen) > self::MAX_LINES) {
            throw new BusinessRuleException([sprintf('%d articles différents au plus par commande.', self::MAX_LINES)]);
        }

        $this->em->wrapInTransaction(function () use ($table, $order): void {
            // Verrou sur la table : deux envois simultanés ne dépassent pas la limite
            $this->em->lock($table, LockMode::PESSIMISTIC_WRITE);
            if ($this->orders->countPendingAt($table) >= self::MAX_PENDING_PER_TABLE) {
                throw new BusinessRuleException(['Plusieurs commandes de cette table attendent déjà : patientez qu\'elles soient prises en compte.']);
            }
            $this->em->persist($order);
            $this->em->flush();
        });

        return $order;
    }

    /**
     * Validation par l'équipe : quantités corrigées s'il le faut (article épuisé : 0 retire la ligne),
     * numéro de ticket suivant, vente du jour enregistrée et stock déduit.
     *
     * @param array<int, int> $quantities ligne => nouvelle quantité
     */
    public function validate(TableOrder $order, ?User $by, array $quantities = []): void
    {
        $this->em->wrapInTransaction(function () use ($order, $by, $quantities): void {
            // Verrou sur l'établissement : les numéros de ticket se suivent sans doublon ni trou
            $this->em->lock($order->getCafe(), LockMode::PESSIMISTIC_WRITE);
            $this->em->refresh($order);
            if (OrderStatus::Pending !== $order->getStatus()) {
                throw new BusinessRuleException([sprintf('Cette commande est déjà traitée (%s).', mb_strtolower($order->getStatus()->label()))]);
            }
            foreach ($order->getLines()->toArray() as $line) {
                if (!\array_key_exists($line->getId(), $quantities)) {
                    continue;
                }
                $quantity = $quantities[$line->getId()];
                if ($quantity < 0 || $quantity > $line->getQuantity()) {
                    throw new BusinessRuleException([sprintf('« %s » : la quantité peut baisser (article épuisé), pas augmenter.', $line->getLabel())]);
                }
                0 === $quantity ? $order->removeLine($line) : $line->setQuantity($quantity);
            }
            if ($order->getLines()->isEmpty()) {
                throw new BusinessRuleException(['Il ne reste aucun article : refusez plutôt la commande.']);
            }

            $ticket = $this->orders->lastTicketNumber($order->getCafe()) + 1;
            $closure = new CashClosure($order->getCafe(), sprintf('Commande express n°%d', $ticket), []);
            $closure->setBusinessDate(new \DateTimeImmutable('today'));
            foreach ($order->getLines() as $line) {
                $sale = new SaleLine($line->getLabel(), $line->getQuantity(), $line->getAmount());
                $sale->setArticle($line->getArticle());
                $closure->addLine($sale);
            }
            $closure->setAmounts($order->getTotal(), $order->getTotal(), 0);
            $closure->setStatus(DocumentStatus::ToVerify);
            $this->em->persist($closure);
            $this->validator->validate($closure);
            $order->markValidated($ticket, $by, $closure);
            $this->em->flush();
        });
    }

    public function reject(TableOrder $order, ?User $by, ?string $reason): void
    {
        if (OrderStatus::Pending !== $order->getStatus()) {
            throw new BusinessRuleException(['Seule une commande en attente peut être refusée. Une commande validée s\'annule.']);
        }
        $order->markRejected($reason, $by);
        $this->em->flush();
    }

    public function serve(TableOrder $order): void
    {
        if (OrderStatus::Validated !== $order->getStatus()) {
            throw new BusinessRuleException([OrderStatus::Pending === $order->getStatus()
                ? 'Validez d\'abord la commande.'
                : 'Cette commande ne peut plus être servie.']);
        }
        $order->markServed();
        $this->em->flush();
    }

    /** Commande validée par erreur : la vente et sa sortie de stock sont défaites ; le ticket reste, annulé. */
    public function cancel(TableOrder $order, ?User $by, ?string $reason): void
    {
        if (!\in_array($order->getStatus(), [OrderStatus::Validated, OrderStatus::Served], true)) {
            throw new BusinessRuleException(['Seule une commande validée peut être annulée.']);
        }
        $this->em->wrapInTransaction(function () use ($order, $by, $reason): void {
            $closure = $order->getClosure();
            $order->markCancelled($reason, $by);
            if (null !== $closure) {
                if ($closure->isValidated()) {
                    $this->validator->reopen($closure);
                }
                $this->em->remove($closure);
            }
            $this->em->flush();
        });
    }
}
