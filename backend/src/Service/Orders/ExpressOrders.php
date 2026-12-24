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
    /** Minutes pour valider une commande : passé ce délai, elle expire */
    public const VALIDATION_MINUTES = 15;
    /** Distance au plus, en mètres, entre le client et l'établissement (quand son emplacement est enregistré) */
    public const ORDER_RADIUS = 50;
    /** Caisse de la vente du jour où s'ajoutent toutes les commandes à table validées */
    public const REGISTER = 'Commandes à table';

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ArticleRepository $articles,
        private readonly TableOrderRepository $orders,
        private readonly ClosureValidator $validator,
        private readonly \App\Service\Partners\Partners $partners,
    ) {
    }

    /**
     * Commande du client : les prix viennent toujours de la carte, jamais de la requête.
     *
     * Si l'emplacement de l'établissement est enregistré, le client doit être sur place : sa position
     * (donnée par son téléphone, jamais enregistrée) est à ORDER_RADIUS mètres au plus.
     *
     * @param list<array{articleId: int, quantity: int}>  $lines
     * @param array{latitude: float, longitude: float}|null $position
     */
    public function place(DiningTable $table, array $lines, ?string $note, ?array $position = null, ?string $partner = null): TableOrder
    {
        $cafe = $table->getCafe();
        if (!$table->isActive() || !$cafe->hasFeature(Feature::ExpressOrder)) {
            throw new BusinessRuleException(['La commande depuis la table n\'est pas ouverte pour le moment : appelez le serveur.']);
        }
        if ($cafe->hasLocation()) {
            if (null === $position) {
                throw new BusinessRuleException(['Activez la localisation de votre téléphone pour commander : la commande se fait seulement sur place. Sinon, appelez le serveur.']);
            }
            if (self::distance($cafe->getLatitude(), $cafe->getLongitude(), $position['latitude'], $position['longitude']) > self::ORDER_RADIUS) {
                throw new BusinessRuleException(['Vous semblez hors de l\'établissement : la commande se fait seulement sur place. Si vous êtes bien à table, appelez le serveur.']);
            }
        }
        $this->expireOverdue($cafe);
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
        // Remise partenaire demandée : vérifiée tout de suite pour prévenir le client, appliquée à la validation
        $partner = null === $partner ? '' : trim($partner);
        if ('' !== $partner && $cafe->hasFeature(Feature::Partners)) {
            $check = $this->partners->preview($cafe, $partner, self::partnerLines($order), new \DateTimeImmutable());
            if (!$check['ok']) {
                throw new BusinessRuleException(array_merge(['Remise partenaire :'], $check['errors'], ['Corrigez le code ou décochez la remise.']));
            }
            $order->setPartnerIdentifier(mb_substr($partner, 0, 30));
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
        if ($this->expireIfOverdue($order)) {
            throw new BusinessRuleException([sprintf('Commande expirée : pas validée dans les %d minutes. Le client voit qu\'il doit appeler le serveur.', self::VALIDATION_MINUTES)]);
        }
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
                if ($quantity === $line->getQuantity()) {
                    continue;
                }
                $order->addAdjustment(0 === $quantity
                    ? sprintf('%s : épuisé, retiré de la commande', $line->getLabel())
                    : sprintf('%s : %d au lieu de %d', $line->getLabel(), $quantity, $line->getQuantity()));
                0 === $quantity ? $order->removeLine($line) : $line->setQuantity($quantity);
            }
            if ($order->getLines()->isEmpty()) {
                throw new BusinessRuleException(['Il ne reste aucun article : refusez plutôt la commande.']);
            }

            $ticket = $this->orders->lastTicketNumber($order->getCafe()) + 1;
            $closure = $this->todaysSale($order->getCafe());
            $order->markValidated($ticket, $by, $closure);
            $this->em->flush();
            $this->applyPartner($order, $by);
            $this->refreshSale($closure);
        });
    }

    /** Remise partenaire demandée par le client sur le menu : vérifiée à la validation, sinon notée sur la commande. */
    private function applyPartner(TableOrder $order, ?User $by): void
    {
        $identifier = $order->getPartnerIdentifier();
        if (null === $identifier || '' === $identifier || !$order->getCafe()->hasFeature(Feature::Partners)) {
            return;
        }
        try {
            $this->partners->record($order->getCafe(), $identifier, self::partnerLines($order), self::REGISTER, \App\Entity\PartnerUse::SOURCE_MENU, new \DateTimeImmutable(), $by, $order);
        } catch (BusinessRuleException $e) {
            $order->addAdjustment('Remise partenaire non appliquée : '.implode(' ', $e->getErrors()));
            $this->em->flush();
        }
    }

    /** @return list<array{article: ?\App\Entity\Article, label: string, quantity: int, unitPrice: int}> */
    public static function partnerLines(TableOrder $order): array
    {
        $lines = [];
        foreach ($order->getLines() as $line) {
            $lines[] = ['article' => $line->getArticle(), 'label' => $line->getLabel(), 'quantity' => $line->getQuantity(), 'unitPrice' => $line->getUnitPrice()];
        }

        return $lines;
    }

    /** Vente du jour « Commandes à table » de l'établissement, créée à la première commande validée. */
    private function todaysSale(\App\Entity\Cafe $cafe): CashClosure
    {
        $today = $cafe->businessDay();
        $closure = $this->em->getRepository(CashClosure::class)->findOneBy(['cafe' => $cafe, 'businessDate' => $today, 'register' => self::REGISTER]);
        if (null === $closure) {
            $closure = new CashClosure($cafe, self::REGISTER, []);
            $closure->setBusinessDate($today);
            $this->em->persist($closure);
        }

        return $closure;
    }

    /**
     * Recalcule la vente du jour à partir des commandes validées ou servies qui y sont rattachées :
     * ventes par article, espèces et carte, puis sortie de stock refaite. Sans commande, elle est supprimée.
     */
    private function refreshSale(CashClosure $closure): void
    {
        if ($closure->isValidated()) {
            $this->validator->reopen($closure);
        }
        $orders = array_filter(
            $this->orders->findBy(['closure' => $closure]),
            static fn (TableOrder $o) => \in_array($o->getStatus(), [OrderStatus::Validated, OrderStatus::Served], true),
        );
        // Passages partenaires des commandes annulées ou refusées : retirés
        $uses = [];
        $kept = array_flip(array_map(static fn (TableOrder $o) => $o->getId(), $orders));
        foreach ($this->em->getRepository(\App\Entity\PartnerUse::class)->findBy(['cafe' => $closure->getCafe(), 'usedOn' => $closure->getBusinessDate(), 'register' => self::REGISTER]) as $use) {
            $id = $use->getOrder()?->getId();
            if (null === $id || !isset($kept[$id])) {
                $this->em->remove($use);
            } else {
                $uses[$id] = $use;
            }
        }
        $this->em->flush();
        if ([] === $orders) {
            $this->em->remove($closure);
            $this->em->flush();

            return;
        }
        $sales = [];
        $cash = $card = 0;
        foreach ($orders as $o) {
            // Remise partenaire : la carte n'a pris que le prix remisé ; l'écart reste côté espèces,
            // où la caisse attendue le retire (CashClosure::getExpectedCash), sans le compter en fuite
            $deduction = isset($uses[$o->getId()]) ? $uses[$o->getId()]->getCashDeduction() : 0;
            \in_array($o->getPaymentMethod(), ['card', 'd17'], true) ? [$card += $o->getTotal() - $deduction, $cash += $deduction] : $cash += $o->getTotal();
            foreach ($o->getLines() as $line) {
                $key = $line->getArticle()?->getId() ?? 'l:'.$line->getLabel();
                $sales[$key] ??= ['label' => $line->getLabel(), 'article' => $line->getArticle(), 'quantity' => 0, 'amount' => 0];
                $sales[$key]['quantity'] += $line->getQuantity();
                $sales[$key]['amount'] += $line->getAmount();
            }
        }
        $closure->clearLines();
        $this->em->flush();
        foreach ($sales as $s) {
            $sale = new SaleLine($s['article']?->getName() ?? $s['label'], $s['quantity'], $s['amount']);
            $sale->setArticle($s['article']);
            $closure->addLine($sale);
        }
        $closure->setAmounts($cash + $card, $cash, $card);
        $closure->setStatus(DocumentStatus::ToVerify);
        $this->validator->validate($closure);
        $this->em->flush();
    }

    /** Paiement indiqué par l'équipe (« cash » ou « card ») : la vente du jour est mise à jour. */
    public function setPayment(TableOrder $order, string $method, ?User $by = null, bool $manager = true): void
    {
        if (!\in_array($method, ['cash', 'card', 'd17'], true)) {
            throw new BusinessRuleException(['Paiement attendu : espèces, carte ou D17.']);
        }
        if (!\in_array($order->getStatus(), [OrderStatus::Validated, OrderStatus::Served], true)) {
            throw new BusinessRuleException(['Validez d\'abord la commande.']);
        }
        if ($method === $order->getPaymentMethod()) {
            return;
        }
        if (!$manager && $order->getCreatedAt()->format('Y-m-d') !== (new \DateTimeImmutable('today'))->format('Y-m-d') && $order->getCafe()->businessDay()->format('Y-m-d') !== $order->getCreatedAt()->format('Y-m-d')) {
            throw new BusinessRuleException(['Seul le gérant peut corriger le paiement de cette commande.']);
        }
        $this->em->wrapInTransaction(function () use ($order, $method, $by): void {
            $order->notePaymentChange($order->getPaymentMethod() ?? 'cash', $method, $by);
            $order->setPaymentMethod($method);
            $this->em->flush();
            if (null !== $order->getClosure()) {
                $this->refreshSale($order->getClosure());
            }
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

    /** Servie, et payée en espèces (« cash ») ou par carte (« card ») si l'équipe l'indique */
    public function serve(TableOrder $order, ?string $paymentMethod = null): void
    {
        if (OrderStatus::Validated !== $order->getStatus()) {
            throw new BusinessRuleException([OrderStatus::Pending === $order->getStatus()
                ? 'Validez d\'abord la commande.'
                : 'Cette commande ne peut plus être servie.']);
        }
        $order->markServed();
        $this->em->flush();
        if (null !== $paymentMethod) {
            $this->setPayment($order, $paymentMethod);
        }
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
            $this->em->flush();
            if (null !== $closure) {
                $this->refreshSale($closure);
            }
        });
    }

    /** Fait expirer les commandes de l'établissement en attente depuis plus de VALIDATION_MINUTES. */
    public function expireOverdue(\App\Entity\Cafe $cafe): void
    {
        $overdue = $this->orders->pendingSince($cafe, self::deadline());
        foreach ($overdue as $order) {
            $order->markExpired();
        }
        if ([] !== $overdue) {
            $this->em->flush();
        }
    }

    /** Fait expirer cette commande si elle attend depuis trop longtemps ; vrai si c'est le cas. */
    public function expireIfOverdue(TableOrder $order): bool
    {
        if (OrderStatus::Pending !== $order->getStatus() || $order->getCreatedAt() >= self::deadline()) {
            return false;
        }
        $order->markExpired();
        $this->em->flush();

        return true;
    }

    private static function deadline(): \DateTimeImmutable
    {
        return new \DateTimeImmutable(sprintf('-%d minutes', self::VALIDATION_MINUTES));
    }

    /** Distance en mètres entre deux points GPS (formule de haversine). */
    public static function distance(float $lat1, float $lon1, float $lat2, float $lon2): float
    {
        $rad = \M_PI / 180;
        $a = sin(($lat2 - $lat1) * $rad / 2) ** 2 + cos($lat1 * $rad) * cos($lat2 * $rad) * sin(($lon2 - $lon1) * $rad / 2) ** 2;

        return 2 * 6_371_000 * asin(min(1, sqrt($a)));
    }
}
