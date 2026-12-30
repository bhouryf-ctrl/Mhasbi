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
use App\Entity\FiscalEntry;
use App\Service\Fiscal\FiscalJournal;
use App\Service\Menu\ArticleOptions;
use App\Service\Menu\WeightPortions;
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
    /** Clients d'une table, au plus */
    public const MAX_GUESTS = 99;
    /** Commandes envoyées et pas encore traitées, au plus, par table */
    public const MAX_PENDING_PER_TABLE = 5;
    /** Minutes pour valider une commande : passé ce délai, elle expire */
    public const VALIDATION_MINUTES = 15;
    /** Distance au plus, en mètres, entre le client et l'établissement (quand son emplacement est enregistré) */
    public const ORDER_RADIUS = 50;
    /** Caisse de la vente du jour où s'ajoutent toutes les commandes à table validées */
    public const REGISTER = 'Commandes à table';
    private const PAID_PREPARATION_HOURS = 2;
    /** Commande demandée pour plus tard : elle monte dans la préparation ce temps avant l'heure */
    private const AHEAD_MINUTES = 30;
    /** Article des frais de livraison */
    public const FEE = 'Frais de livraison';
    private const MAX_FEE = 100_000;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ArticleRepository $articles,
        private readonly TableOrderRepository $orders,
        private readonly ClosureValidator $validator,
        private readonly \App\Service\Partners\Partners $partners,
        private readonly FiscalJournal $journal,
        private readonly \App\Service\Register\DayState $day,
        private readonly \App\Service\Stock\Availability $availability,
        private readonly \App\Service\Menu\MenuParts $menus,
        private readonly \App\Service\Room\TableServers $servers,
    ) {
    }

    /**
     * Commande du client : les prix viennent toujours de la carte, jamais de la requête.
     *
     * Si l'emplacement de l'établissement est enregistré, le client doit être sur place : sa position
     * (donnée par son téléphone, jamais enregistrée) est à ORDER_RADIUS mètres au plus.
     *
     * @param list<array{articleId: int, quantity: int, grams?: ?int, options?: list<array{group: string, choice: string}>, note?: ?string}> $lines
     * @param array{latitude: float, longitude: float}|null $position
     * @param \DateTimeImmutable|null $priceAt heure des prix vus par le client (ouverture de la carte)
     */
    public function place(DiningTable $table, array $lines, ?string $note, ?array $position = null, ?string $partner = null, ?string $clientRef = null, ?\DateTimeImmutable $priceAt = null): TableOrder
    {
        $cafe = $table->getCafe();
        // Réponse perdue en route : le téléphone renvoie la même commande, qui ne part qu'une fois
        $clientRef = null === $clientRef || '' === trim($clientRef) ? null : mb_substr(trim($clientRef), 0, 40);
        if (null !== $clientRef && null !== $done = $this->orders->findOneBy(['cafe' => $cafe, 'clientRef' => $clientRef])) {
            return $done;
        }
        if (!$table->isActive() || !$cafe->hasFeature(Feature::ExpressOrder)) {
            throw new BusinessRuleException(['La commande depuis la table n\'est pas ouverte pour le moment : appelez le serveur.']);
        }
        // Journée clôturée : la commande arriverait dans une vente déjà comptée
        if (null !== $this->day->closing($cafe, $cafe->businessDay())) {
            throw new BusinessRuleException(['Le service est terminé pour aujourd\'hui : appelez le serveur.']);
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
            $this->addDish($order, $article, $l, $seen, $priceAt);
        }
        if ([] === $seen) {
            throw new BusinessRuleException(['Ajoutez au moins un article à votre commande.']);
        }
        $this->availability->assertCanOrder($order);
        // Remise partenaire demandée : vérifiée tout de suite pour prévenir le client, appliquée à la validation
        $partner = null === $partner ? '' : trim($partner);
        if ('' !== $partner && $cafe->hasFeature(Feature::Partners)) {
            $check = $this->partners->preview($cafe, $partner, self::partnerLines($order), new \DateTimeImmutable());
            if (!$check['ok']) {
                throw new BusinessRuleException(array_merge(['Remise partenaire :'], $check['errors'], ['Corrigez le code ou décochez la remise.']));
            }
            $order->setPartnerIdentifier(mb_substr($partner, 0, 30));
            // Déjà montrée au client et à l'équipe ; recalculée à la validation
            $who = $this->partners->identify($cafe, $partner);
            if (null !== $who) {
                $quote = $this->partners->quote($who['partner'], self::partnerLines($order));
                $order->setPartnerDiscount(array_column($quote['lines'], 'discount'), \App\Entity\Partner::PAY_MONTHLY === $who['partner']->getPayment());
            }
        }
        if (\count($seen) > self::MAX_LINES) {
            throw new BusinessRuleException([sprintf('%d articles différents au plus par commande.', self::MAX_LINES)]);
        }

        $order->setClientRef($clientRef);

        return $this->em->wrapInTransaction(function () use ($table, $order, $cafe, $clientRef): TableOrder {
            // Verrou sur la table : deux envois simultanés ne dépassent pas la limite
            $this->em->lock($table, LockMode::PESSIMISTIC_WRITE);
            if (null !== $clientRef && null !== $done = $this->orders->findOneBy(['cafe' => $cafe, 'clientRef' => $clientRef])) {
                return $done;
            }
            if ($this->orders->countPendingAt($table) >= self::MAX_PENDING_PER_TABLE) {
                throw new BusinessRuleException(['Plusieurs commandes de cette table attendent déjà : patientez qu\'elles soient prises en compte.']);
            }
            $this->em->persist($order);
            $this->em->flush();

            return $order;
        });
    }

    /**
     * Validation par l'équipe : quantités corrigées s'il le faut (article épuisé : 0 retire la ligne),
     * numéro de ticket suivant, vente du jour enregistrée et stock déduit.
     *
     * @param array<int, int> $quantities ligne => nouvelle quantité
     */
    public function validate(TableOrder $order, ?User $by, array $quantities = [], ?\DateTimeImmutable $takenAt = null): void
    {
        if ($this->expireIfOverdue($order)) {
            throw new BusinessRuleException([sprintf('Commande expirée : pas validée dans les %d minutes. Le client voit qu\'il doit appeler le serveur.', self::VALIDATION_MINUTES)]);
        }
        $closing = $this->day->closing($order->getCafe(), $order->getCafe()->businessDay());
        // Prise sans internet avant la clôture : elle appartient à cette journée, comme une vente de la caisse
        if (null !== $closing && (null === $takenAt || $takenAt >= $closing->getClosedAt())) {
            $this->day->assertOpen($order->getCafe(), $order->getCafe()->businessDay());
        }
        $this->em->wrapInTransaction(function () use ($order, $by, $quantities, $takenAt): void {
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
            // Même tablée que l'addition ouverte de la table, sinon de nouveaux clients
            if (null !== $table = $order->getDiningTable()) {
                $order->setSitting(($this->openBill($table)[0] ?? null)?->getSitting() ?? self::newSitting());
            }
            // Prise sans internet : au serveur du service où elle a été prise
            $order->markValidated($ticket, $by, $closure, null === $table ? null : $this->servers->at($table, $takenAt));
            $this->em->flush();
            $this->applyPartner($order, $by);
            $this->refreshSale($closure);
            $this->journal->order($order);
        });
    }

    /**
     * Commande prise par le serveur pour une table : pas d'attente ni de localisation, validée aussitôt
     * (ticket, vente du jour, stock). Les prix viennent toujours de la carte.
     *
     * @param list<array{articleId: int, quantity: int, grams?: ?int, options?: list<array{group: string, choice: string}>, note?: ?string}> $lines
     * @param ?\DateTimeImmutable $takenAt prise sans internet, envoyée plus tard : elle garde le prix de l'heure où elle a été
     *                                     prise, et passe même si un article a manqué depuis (il est déjà servi)
     */
    public function take(DiningTable $table, array $lines, ?string $note, ?User $by, ?string $clientRef = null, ?int $guests = null, ?\DateTimeImmutable $takenAt = null): TableOrder
    {
        $takenAt = self::offlineTime($takenAt);
        $cafe = $table->getCafe();
        $clientRef = null === $clientRef || '' === trim($clientRef) ? null : mb_substr(trim($clientRef), 0, 40);
        if (null !== $clientRef) {
            $done = $this->orders->findOneBy(['cafe' => $cafe, 'clientRef' => $clientRef]);
            if (null !== $done) {
                return $done;
            }
        }
        if (!$cafe->hasFeature(Feature::ExpressOrder)) {
            throw new BusinessRuleException(['Les commandes des tables ne sont pas ouvertes : choisissez le mode de vente « Salle et caisse » ou « Tables » dans les réglages.']);
        }
        if (null !== $note && mb_strlen($note) > 200) {
            throw new BusinessRuleException(['Remarque trop longue : 200 caractères au plus.']);
        }
        $order = new TableOrder($table, $note);
        $this->fill($order, $lines, $by, $clientRef, $takenAt);

        // Enregistrée et validée d'un seul coup : jamais une commande « en attente » oubliée si la validation échoue
        return $this->em->wrapInTransaction(function () use ($table, $order, $by, $guests, $takenAt): TableOrder {
            // Verrou sur la table : le même envoi reçu deux fois en même temps ne fait qu'une commande
            $this->em->lock($table, LockMode::PESSIMISTIC_WRITE);
            if (null !== $done = $this->accept($order, $by, $takenAt)) {
                return $done;
            }
            if (null !== $guests) {
                $this->setGuests($table, $guests);
            }

            return $order;
        });
    }

    /**
     * Articles d'une commande prise par l'équipe, au prix de la carte.
     *
     * @param list<array{articleId: int, quantity: int, grams?: ?int, options?: list<array{group: string, choice: string}>, note?: ?string}> $lines
     */
    private function fill(TableOrder $order, array $lines, ?User $by, ?string $clientRef, ?\DateTimeImmutable $takenAt): void
    {
        $cafe = $order->getCafe();
        $order->setTakenBy($by);
        $seen = [];
        foreach ($lines as $l) {
            if (0 === $l['quantity']) {
                continue;
            }
            if ($l['quantity'] < 0 || $l['quantity'] > self::MAX_QUANTITY) {
                throw new BusinessRuleException([sprintf('Quantité attendue : de 1 à %d par article.', self::MAX_QUANTITY)]);
            }
            $article = $this->articles->findOneBy(['id' => $l['articleId'], 'cafe' => $cafe]);
            if (null === $article || $article->getSalePrice() <= 0) {
                throw new BusinessRuleException(['Un article n\'a pas de prix de vente : ajoutez son prix sur sa fiche.']);
            }
            $this->addDish($order, $article, $l, $seen, $takenAt);
        }
        if ([] === $seen) {
            throw new BusinessRuleException(['Ajoutez au moins un article à la commande.']);
        }
        if (null === $takenAt) {
            $this->availability->assertCanOrder($order);
        } else {
            $order->addAdjustment(sprintf('Prise sans internet à %s, reçue à %s', $takenAt->format('H:i'), (new \DateTimeImmutable())->format('H:i')));
        }
        if (\count($seen) > self::MAX_LINES) {
            throw new BusinessRuleException([sprintf('%d articles différents au plus par commande.', self::MAX_LINES)]);
        }
        $order->setClientRef($clientRef);
    }

    /** Enregistre et valide une commande prise par l'équipe ; rend celle déjà reçue avec la même référence, sinon null. */
    private function accept(TableOrder $order, ?User $by, ?\DateTimeImmutable $takenAt): ?TableOrder
    {
        $cafe = $order->getCafe();
        if (null !== $order->getClientRef() && null !== $done = $this->orders->findOneBy(['cafe' => $cafe, 'clientRef' => $order->getClientRef()])) {
            return $done;
        }
        $this->em->persist($order);
        $this->em->flush();
        $this->validate($order, $by, [], $takenAt);
        // L'attente compte depuis la prise de commande
        if (null !== $takenAt && $takenAt >= $cafe->businessDayStart()) {
            $order->setCreatedAt($takenAt);
            $this->em->flush();
        }

        return null;
    }

    /**
     * Commande à emporter ou à livrer, prise au comptoir ou au téléphone : sans table, elle a sa propre addition.
     *
     * @param array{kind: string, name?: ?string, phone?: ?string, address?: ?string, wantedAt?: ?\DateTimeImmutable, fee?: ?int}               $away
     * @param list<array{articleId: int, quantity: int, grams?: ?int, options?: list<array{group: string, choice: string}>, note?: ?string}> $lines
     */
    public function takeAway(\App\Entity\Cafe $cafe, array $away, array $lines, ?string $note, ?User $by, ?string $clientRef = null, ?\DateTimeImmutable $takenAt = null): TableOrder
    {
        $takenAt = self::offlineTime($takenAt);
        $clientRef = null === $clientRef || '' === trim($clientRef) ? null : mb_substr(trim($clientRef), 0, 40);
        if (null !== $clientRef && null !== $done = $this->orders->findOneBy(['cafe' => $cafe, 'clientRef' => $clientRef])) {
            return $done;
        }
        if (!\in_array($away['kind'], [TableOrder::TAKEAWAY, TableOrder::DELIVERY], true)) {
            throw new BusinessRuleException(['Choisissez « À emporter » ou « À livrer ».']);
        }
        $delivery = TableOrder::DELIVERY === $away['kind'];
        $text = static fn (?string $s): ?string => null === $s || '' === trim($s) ? null : trim($s);
        $name = $text($away['name'] ?? null);
        $address = $delivery ? $text($away['address'] ?? null) : null;
        $phone = self::phone($away['phone'] ?? null);
        $fee = $delivery ? (int) ($away['fee'] ?? 0) : 0;
        $errors = [];
        if (null !== $text($away['phone'] ?? null) && (null === $phone || \strlen(ltrim($phone, '+')) < 8 || \strlen($phone) > 16)) {
            $errors[] = 'Numéro de téléphone : au moins 8 chiffres.';
        }
        if ($delivery && (null === $name || null === $phone || null === $address)) {
            $errors[] = 'Pour une livraison, il faut le nom, le téléphone et l\'adresse du client.';
        }
        if ($fee < 0 || $fee > self::MAX_FEE) {
            $errors[] = sprintf('Frais de livraison : %s au plus.', \App\Service\Money::format(self::MAX_FEE));
        }
        $now = new \DateTimeImmutable();
        $wantedAt = ($away['wantedAt'] ?? null)?->setTimezone($now->getTimezone());
        if (null !== $wantedAt && null === $takenAt) {
            if ($wantedAt < $now->modify('-5 minutes')) {
                $errors[] = 'L\'heure demandée est déjà passée.';
            } elseif ($cafe->businessDay($wantedAt)->format('Y-m-d') !== $cafe->businessDay($now)->format('Y-m-d')) {
                $errors[] = 'L\'heure demandée doit être aujourd\'hui : la vente compte pour ce jour.';
            }
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
        if (null !== $note && mb_strlen($note) > 200) {
            throw new BusinessRuleException(['Remarque trop longue : 200 caractères au plus.']);
        }
        $order = new TableOrder($cafe, $note);
        $order->sendAway($away['kind'], null === $name ? null : mb_substr($name, 0, 80), $phone, null === $address ? null : mb_substr($address, 0, 200), $wantedAt);
        $this->fill($order, $lines, $by, $clientRef, $takenAt);

        return $this->em->wrapInTransaction(function () use ($cafe, $order, $by, $takenAt, $fee): TableOrder {
            // Pas de table à verrouiller : l'établissement, comme pour le numéro de ticket
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            if ($fee > 0) {
                $order->addLine(OrderLine::fee($this->feeArticle($cafe, $fee), $fee));
            }

            return $this->accept($order, $by, $takenAt) ?? $order;
        });
    }

    /** Les frais de livraison se vendent comme un article, masqué de la carte : sa TVA se règle sur sa fiche. */
    private function feeArticle(\App\Entity\Cafe $cafe, int $fee): \App\Entity\Article
    {
        $article = $this->articles->findOneBy(['cafe' => $cafe, 'name' => self::FEE]);
        if (null === $article) {
            $article = (new \App\Entity\Article($cafe, self::FEE, $fee))->setCategory('Livraison')->setVisibleOnMenu(false);
            $this->em->persist($article);
        }
        // Le dernier montant est proposé à la livraison suivante
        $article->setSalePrice($fee);

        return $article;
    }

    /** Montant proposé pour la prochaine livraison : le dernier demandé. */
    public function usualFee(\App\Entity\Cafe $cafe): int
    {
        return $this->articles->findOneBy(['cafe' => $cafe, 'name' => self::FEE])?->getSalePrice() ?? 0;
    }

    /** « 20 123 456 » et « 20123456 » sont le même client. */
    public static function phone(?string $phone): ?string
    {
        $digits = preg_replace('/[^0-9]/', '', (string) $phone);

        return '' === $digits ? null : (str_starts_with(trim((string) $phone), '+') ? '+' : '').$digits;
    }

    /** Confiée à un livreur, qui rapporte l'argent si elle n'est pas réglée. null : pas encore partie. */
    public function depart(TableOrder $order, ?string $courier): void
    {
        $courier = null === $courier || '' === trim($courier) ? null : mb_substr(trim($courier), 0, 60);
        if (!$order->isDelivery()) {
            throw new BusinessRuleException(['Cette commande n\'est pas une livraison.']);
        }
        if (null !== $order->getServedAt() || !self::inPreparation($order)) {
            throw new BusinessRuleException(['Cette livraison est déjà terminée.']);
        }
        $order->depart($courier);
        if (null !== $courier) {
            foreach ($order->getLines() as $line) {
                $line->setReady(true);
            }
        }
        $this->em->flush();
    }

    /**
     * Encaisse des commandes à emporter ou livrées : une seule, ou tout ce que rapporte un livreur.
     *
     * @param list<int>                                $ids
     * @param list<string>                             $refs     prises sans internet, par leur référence
     * @param list<array{method: string, amount: int}> $payments
     * @param bool                                     $handed   remises au client en même temps
     *
     * @return list<TableOrder>
     */
    public function payAway(\App\Entity\Cafe $cafe, array $ids, array $refs, array $payments, ?string $payRef, bool $handed): array
    {
        return $this->em->wrapInTransaction(function () use ($cafe, $ids, $refs, $payments, $payRef, $handed): array {
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            $orders = $this->payThese($cafe, $ids, $refs, $payments, $payRef, static fn (TableOrder $o) => null !== $o->getAway());
            foreach ($handed ? $orders : [] as $o) {
                $o->setDelivered(true);
                foreach ($o->getLines() as $line) {
                    $line->setReady(true);
                }
            }
            $this->em->flush();

            return $orders;
        });
    }

    /** Prise sans internet il y a peu : son heure compte ; sinon null */
    private static function offlineTime(?\DateTimeImmutable $takenAt): ?\DateTimeImmutable
    {
        $now = new \DateTimeImmutable();

        return null === $takenAt || $takenAt > $now || $takenAt < $now->modify(sprintf('-%d hours', self::OFFLINE_HOURS)) ? null : $takenAt->setTimezone($now->getTimezone());
    }

    /**
     * Ajoute un plat avec ses options. Le même article peut revenir avec d'autres options (deux steaks, deux cuissons).
     *
     * @param array{quantity: int, grams?: ?int, options?: list<array{group: string, choice: string}>, note?: ?string} $l
     * @param array<string, true>                                                                       $seen
     */
    private function addDish(TableOrder $order, \App\Entity\Article $article, array $l, array &$seen, ?\DateTimeImmutable $priceAt = null): void
    {
        $grams = WeightPortions::take($article, $l);
        $line = new OrderLine($article, $l['quantity'], ArticleOptions::resolve($article, $l['options'] ?? []), $l['note'] ?? null, $grams, $priceAt);
        $line->setParts($this->menus->split($order->getCafe(), $line->getOptions(), $line->getUnitPrice()));
        $key = $article->getId().'|'.$grams.'|'.$line->getDetail();
        if (isset($seen[$key])) {
            throw new BusinessRuleException([sprintf('« %s » apparaît deux fois.', $article->getName())]);
        }
        $seen[$key] = true;
        $order->addLine($line);
    }

    /** Une commande prise sans internet garde son heure et ses prix si elle arrive dans ce délai */
    public const OFFLINE_HOURS = 48;

    /** Minutes pendant lesquelles un employé peut encore retirer un plat qui n'est pas prêt ; ensuite, le gérant */
    public const REMOVE_MINUTES = 5;

    /**
     * Retire un seul plat (ou une partie de sa quantité) d'une commande pas encore réglée. Le motif, la personne et
     * l'heure restent sur la commande ; la vente du jour et le stock sont refaits.
     */
    public function removeDish(TableOrder $order, int $lineId, int $quantity, ?string $reason, ?User $by, bool $manager): void
    {
        $reason = trim((string) $reason);
        if ('' === $reason) {
            throw new BusinessRuleException(['Écrivez pourquoi cet article est retiré : le motif reste sur la commande.']);
        }
        $this->em->wrapInTransaction(function () use ($order, $lineId, $quantity, $reason, $by, $manager): void {
            $this->em->lock($order->getCafe(), LockMode::PESSIMISTIC_WRITE);
            $this->em->refresh($order);
            if (OrderStatus::Validated !== $order->getStatus() || null !== $order->getPaidAt()) {
                throw new BusinessRuleException(['Un article se retire seulement d\'une commande acceptée et pas encore réglée.']);
            }
            $line = $order->getLines()->filter(static fn (OrderLine $l) => $l->getId() === $lineId)->first();
            if (false === $line) {
                throw new BusinessRuleException(['Cet article n\'est plus dans la commande.']);
            }
            if ($quantity < 1 || $quantity > $line->getQuantity()) {
                throw new BusinessRuleException([sprintf('Quantité à retirer : de 1 à %d.', $line->getQuantity())]);
            }
            if (!$manager && (null !== $line->getReadyAt() || $order->getValidatedAt() < new \DateTimeImmutable(sprintf('-%d minutes', self::REMOVE_MINUTES)))) {
                throw new BusinessRuleException([sprintf('Article déjà prêt, ou commande envoyée depuis plus de %d minutes : demandez au gérant de le retirer.', self::REMOVE_MINUTES)]);
            }
            $others = $order->getLines()->filter(static fn (OrderLine $l) => $l !== $line && self::FEE !== $l->getArticle()?->getName());
            if ($quantity === $line->getQuantity() && $others->isEmpty()) {
                throw new BusinessRuleException(['C\'est le dernier article : annulez plutôt la commande.']);
            }
            $order->addAdjustment(sprintf('%d × %s retiré à %s par %s : %s', $quantity, $line->getLabel(), (new \DateTimeImmutable())->format('H:i'), $by?->getDisplayName() ?? 'l\'équipe', mb_substr($reason, 0, 120)));
            $quantity === $line->getQuantity() ? $order->removeLine($line) : $line->setQuantity($line->getQuantity() - $quantity);
            $this->em->flush();
            // Remise partenaire : recalculée sur les plats qui restent
            $use = $this->em->getRepository(\App\Entity\PartnerUse::class)->findOneBy(['order' => $order]);
            if (null !== $use) {
                $this->partners->cancel($use);
                $this->applyPartner($order, $by);
            }
            if (null !== $order->getClosure()) {
                $this->refreshSale($order->getClosure());
            }
            $changes = $order->getAdjustments();
            $this->journal->order($order, FiscalEntry::ORDER_CHANGE, $changes[\count($changes) - 1] ?? null);
        });
    }

    /**
     * Les clients changent de table : leurs commandes en cours et leur addition les suivent. Si l'autre table a déjà
     * une addition ouverte, les deux n'en font plus qu'une.
     *
     * @return list<TableOrder>
     */
    public function move(DiningTable $from, DiningTable $to, ?User $by): array
    {
        if ($from === $to) {
            throw new BusinessRuleException(['Choisissez une autre table.']);
        }
        if (!$to->isActive()) {
            throw new BusinessRuleException(['Cette table n\'est plus en service.']);
        }
        $this->expireOverdue($from->getCafe());

        return $this->em->wrapInTransaction(function () use ($from, $to, $by): array {
            // Toujours dans le même ordre : deux changements croisés ne se bloquent pas
            $locks = [$from, $to];
            usort($locks, static fn (DiningTable $a, DiningTable $b) => $a->getId() <=> $b->getId());
            foreach ($locks as $t) {
                $this->em->lock($t, LockMode::PESSIMISTIC_WRITE);
            }
            $orders = [...$this->orders->findBy(['diningTable' => $from, 'status' => OrderStatus::Pending]), ...$this->openBill($from)];
            if ([] === $orders) {
                throw new BusinessRuleException(['Aucune commande en cours sur cette table.']);
            }
            // Tablées réunies : une seule addition, leurs clients s'additionnent
            $sitting = ($this->openBill($to)[0] ?? null)?->getSitting();
            $left = array_unique(array_filter(array_map(static fn (TableOrder $o) => $o->getSitting(), $orders)));
            if (null !== $sitting && [] !== $left) {
                foreach ($this->orders->findBy(['cafe' => $from->getCafe(), 'sitting' => $left]) as $o) {
                    $o->setSitting($sitting);
                }
            }
            foreach ($orders as $o) {
                $o->addAdjustment(sprintf('%s → %s à %s par %s', $o->getTableName(), $to->getDisplayName(), (new \DateTimeImmutable())->format('H:i'), $by?->getDisplayName() ?? 'l\'équipe'));
                $o->moveTo($to);
            }
            $this->em->flush();

            return $orders;
        });
    }

    /**
     * Commandes à préparer par un poste (cuisine ou bar), la plus ancienne d'abord.
     * Une table qui paie avant d'être servie garde ses plats en préparation.
     *
     * @return list<TableOrder>
     */
    public function toPrepare(\App\Entity\Cafe $cafe, ?string $station): array
    {
        $orders = array_reverse(array_filter($this->orders->forCafe($cafe, [OrderStatus::Validated, OrderStatus::Served], $cafe->businessDayStart()), self::inPreparation(...)));
        // Demandée pour plus tard : elle prend sa place à l'approche de l'heure
        $start = static fn (TableOrder $o) => max($o->getCreatedAt(), $o->getWantedAt()?->modify(sprintf('-%d minutes', self::AHEAD_MINUTES)) ?? $o->getCreatedAt());
        usort($orders, static fn (TableOrder $a, TableOrder $b) => $start($a) <=> $start($b));

        return array_values(array_filter($orders, static fn (TableOrder $o) => $o->getLines()->exists(
            static fn ($i, OrderLine $l) => $l->concerns($station) && !$l->isReadyFor($station))));
    }

    /**
     * Acceptée et pas encore servie, ou payée d'avance depuis peu : passé ce délai, elle a été servie
     * sans que la cuisine touche « C'est prêt ».
     */
    private static function inPreparation(TableOrder $order): bool
    {
        return OrderStatus::Validated === $order->getStatus()
            || (OrderStatus::Served === $order->getStatus() && null !== $order->getPaidAt() && 'unpaid' !== $order->getPaymentMethod()
                && $order->getDueFrom() >= new \DateTimeImmutable('-'.self::PAID_PREPARATION_HOURS.' hours'));
    }

    /**
     * Tables avec une commande en cours : à valider, en préparation, à encaisser, ou payée d'avance et pas encore servie.
     *
     * @return array<int, true> par identifiant de table
     */
    public function busyTables(\App\Entity\Cafe $cafe): array
    {
        // Une commande jamais validée expire : elle ne garde pas la table occupée
        $this->expireOverdue($cafe);
        $busy = [];
        foreach ($this->em->getRepository(TableOrder::class)->findBy(['cafe' => $cafe, 'status' => [OrderStatus::Pending, OrderStatus::Validated, OrderStatus::Served]], ['id' => 'DESC'], 300) as $o) {
            if (null !== $o->getDiningTable() && $o->getCreatedAt() >= $cafe->businessDayStart()
                && (OrderStatus::Pending === $o->getStatus() || (self::inPreparation($o) && (OrderStatus::Validated === $o->getStatus() || null === $o->getServedAt())))) {
                $busy[(int) $o->getDiningTable()->getId()] = true;
            }
        }

        return $busy;
    }

    private static function allReady(TableOrder $order): bool
    {
        return !$order->getLines()->exists(static fn ($i, OrderLine $l) => null === $l->getReadyAt() && $l->concerns(null));
    }

    /** « C'est prêt » (ou retour en arrière) : un plat, ceux d'un poste, ou toute la commande ($station null). */
    public function markReady(TableOrder $order, ?string $station, bool $ready, ?int $lineId = null): void
    {
        if (!self::inPreparation($order)) {
            throw new BusinessRuleException(['Cette commande n\'est plus en préparation.']);
        }
        foreach ($order->getLines() as $line) {
            if ((null === $lineId || $line->getId() === $lineId) && (null === $station || $line->concerns($station))) {
                $line->setReady($ready, $station);
            }
        }
        if (!$ready) {
            $order->setDelivered(false);
        }
        $this->em->flush();
    }

    /** Portée à table, sans toucher à l'addition : elle se règle avant ou après. false : appui par erreur. */
    public function deliver(TableOrder $order, bool $delivered): void
    {
        if (OrderStatus::Pending === $order->getStatus()) {
            throw new BusinessRuleException(['Validez d\'abord la commande.']);
        }
        if (!self::inPreparation($order)) {
            throw new BusinessRuleException(['Cette commande ne peut plus être servie.']);
        }
        $order->setDelivered($delivered);
        if ($delivered) {
            foreach ($order->getLines() as $line) {
                $line->setReady(true);
            }
        }
        $this->em->flush();
    }

    /**
     * Addition de la table : les commandes acceptées, pas encore réglées (deux derniers jours).
     * Une commande servie est déjà réglée (serve) : elle ne revient jamais sur l'addition.
     *
     * @return list<TableOrder>
     */
    public function openBill(DiningTable $table): array
    {
        return $this->em->createQueryBuilder()->select('o')->from(TableOrder::class, 'o')
            ->where('o.diningTable = :table AND o.status = :open AND o.paidAt IS NULL AND o.createdAt >= :since')
            ->setParameter('table', $table)
            ->setParameter('open', OrderStatus::Validated)
            ->setParameter('since', $table->getCafe()->businessDay()->modify('-1 day'))
            ->orderBy('o.createdAt', 'ASC')
            ->getQuery()->getResult();
    }

    /**
     * Règlement de l'addition, d'un seul moyen ou partagée : { method, amount } par personne ou par moyen.
     * La somme doit faire le total ; chaque commande reçoit sa part, la vente du jour est refaite.
     *
     * @param list<array{method: string, amount: int}> $payments
     *
     * @return list<TableOrder>
     */
    public function payBill(DiningTable $table, array $payments): array
    {
        return $this->em->wrapInTransaction(function () use ($table, $payments): array {
            $this->em->lock($table, LockMode::PESSIMISTIC_WRITE);
            $orders = $this->openBill($table);
            if ([] === $orders) {
                throw new BusinessRuleException(['Rien à régler pour cette table.']);
            }
            $this->settle($orders, $payments);

            return $orders;
        });
    }

    /**
     * Règle ces commandes précises, vues sur l'appareil du serveur : une addition encaissée sans internet arrive plus
     * tard, peut-être après d'autres commandes de la table. Le même envoi reçu deux fois n'encaisse qu'une fois.
     *
     * @param list<int>                                $ids      commandes connues du serveur
     * @param list<string>                             $refs     commandes prises sans internet, par leur référence
     * @param list<array{method: string, amount: int}> $payments
     *
     * @return list<TableOrder>
     */
    public function payOrders(DiningTable $table, array $ids, array $refs, array $payments, ?string $payRef = null): array
    {
        return $this->em->wrapInTransaction(function () use ($table, $ids, $refs, $payments, $payRef): array {
            $this->em->lock($table, LockMode::PESSIMISTIC_WRITE);
            $orders = $this->payThese($table->getCafe(), $ids, $refs, $payments, $payRef, static fn (TableOrder $o) => null === $o->getAway());
            // Prise et réglée avant d'arriver ici : les clients sont servis
            foreach ($orders as $o) {
                if (\in_array($o->getClientRef(), $refs, true)) {
                    $o->setDelivered(true);
                }
            }
            $this->em->flush();

            return $orders;
        });
    }

    /**
     * @param list<int>                                $ids
     * @param list<string>                             $refs
     * @param list<array{method: string, amount: int}> $payments
     * @param callable(TableOrder): bool               $own      commandes que cet encaissement peut régler
     *
     * @return list<TableOrder>
     */
    private function payThese(\App\Entity\Cafe $cafe, array $ids, array $refs, array $payments, ?string $payRef, callable $own): array
    {
        $payRef = null === $payRef || '' === trim($payRef) ? null : mb_substr(trim($payRef), 0, 40);
        $orders = [];
        foreach ([...array_map(static fn (int $id) => ['id' => $id], $ids), ...array_map(static fn (string $ref) => ['clientRef' => $ref], $refs)] as $by) {
            $order = $this->orders->findOneBy(['cafe' => $cafe] + $by);
            if (null === $order || !$own($order)) {
                throw new BusinessRuleException(['Une commande de cette addition n\'a pas été reçue : vérifiez la table.']);
            }
            $this->em->refresh($order);
            $orders[$order->getId()] = $order;
        }
        if ([] === $orders) {
            throw new BusinessRuleException(['Rien à régler pour cette table.']);
        }
        if (null !== $payRef && [] === array_filter($orders, static fn (TableOrder $o) => null === $o->getPaidAt() || $payRef !== $o->getPayRef())) {
            return array_values($orders);
        }
        foreach ($orders as $o) {
            if (null !== $o->getPaidAt()) {
                throw new BusinessRuleException([sprintf('Le ticket %d est déjà réglé : cette addition a été encaissée deux fois, vérifiez la table.', $o->getTicketNumber())]);
            }
            if (OrderStatus::Validated !== $o->getStatus()) {
                throw new BusinessRuleException([sprintf('Une commande de cette addition n\'est plus à régler (%s) : vérifiez la table.', mb_strtolower($o->getStatus()->label()))]);
            }
            $o->setPayRef($payRef);
        }
        $this->settle(array_values($orders), $payments);

        return array_values($orders);
    }

    /**
     * Quelques plats réglés à part : chacun paie ce qu'il a pris, ou un client part avant les autres. Le reste demeure
     * sur l'addition. Une commande réglée en partie est coupée en deux, chaque part avec son ticket.
     *
     * @param array<int, int>                          $quantities ligne => quantité réglée
     * @param list<array{method: string, amount: int}> $payments
     * @param int                                      $expected   total de l'addition vu par le serveur : un second envoi, ou une
     *                                                             addition changée entre-temps, est refusé au lieu d'encaisser deux fois
     *
     * @return list<TableOrder> commandes réglées
     */
    public function payDishes(DiningTable $table, array $quantities, array $payments, int $expected): array
    {
        return $this->em->wrapInTransaction(function () use ($table, $quantities, $payments, $expected): array {
            $this->em->lock($table, LockMode::PESSIMISTIC_WRITE);
            // Numéros de ticket : sans doublon ni trou
            $this->em->lock($table->getCafe(), LockMode::PESSIMISTIC_WRITE);
            $orders = $this->openBill($table);
            foreach ($orders as $o) {
                $this->em->refresh($o);
            }
            if (array_sum(array_map(static fn (TableOrder $o) => $o->getDue(), $orders)) !== $expected) {
                throw new BusinessRuleException(['L\'addition a changé entre-temps : vérifiez-la, puis recommencez.']);
            }
            $quantities = array_filter($quantities, static fn (int $q) => 0 !== $q);
            if ([] === $quantities) {
                throw new BusinessRuleException(['Choisissez au moins un article à régler.']);
            }
            $paid = [];
            foreach ($orders as $o) {
                $chosen = [];
                $whole = true;
                foreach ($o->getLines() as $line) {
                    $quantity = $quantities[$line->getId()] ?? 0;
                    unset($quantities[$line->getId()]);
                    if ($quantity < 0 || $quantity > $line->getQuantity()) {
                        throw new BusinessRuleException([sprintf('« %s » : de 1 à %d à régler.', $line->getLabel(), $line->getQuantity())]);
                    }
                    if ($quantity > 0) {
                        $chosen[$line->getId()] = $quantity;
                    }
                    $whole = $whole && $quantity === $line->getQuantity();
                }
                if ([] === $chosen) {
                    continue;
                }
                if ($whole) {
                    $paid[] = $o;
                    continue;
                }
                // La remise est calculée sur toute la commande : elle ne se coupe pas
                if ($o->getDiscount() > 0 || $o->isPartnerBilled()) {
                    throw new BusinessRuleException(['Cette commande a une remise partenaire : partagez l\'addition en parts égales.']);
                }
                $part = $o->splitOff($chosen, $this->orders->lastTicketNumber($o->getCafe()) + 1);
                $what = implode(', ', array_map(static fn (OrderLine $l) => $l->getQuantity().' × '.$l->getLabel(), $part->getLines()->toArray()));
                $o->addAdjustment(sprintf('Réglé à part à %s : %s (ticket %d)', (new \DateTimeImmutable())->format('H:i'), $what, $part->getTicketNumber()));
                $this->em->persist($part);
                $this->em->flush();
                $this->journal->order($o, FiscalEntry::ORDER_CHANGE, sprintf('%s : réglé à part, ticket %d', $what, $part->getTicketNumber()));
                $this->journal->order($part);
                $paid[] = $part;
            }
            if ([] !== $quantities) {
                throw new BusinessRuleException(['Un article n\'est plus sur l\'addition : vérifiez-la, puis recommencez.']);
            }
            $this->settle($paid, $payments);

            return $paid;
        });
    }

    /** Clients installés à la table : comptés une fois pour toute leur addition. null : pas compté. */
    public function setGuests(DiningTable $table, ?int $guests): void
    {
        if (null !== $guests && ($guests < 1 || $guests > self::MAX_GUESTS)) {
            throw new BusinessRuleException([sprintf('Nombre de clients : de 1 à %d.', self::MAX_GUESTS)]);
        }
        $orders = $this->openBill($table);
        if ([] === $orders) {
            throw new BusinessRuleException(['Aucune commande en cours sur cette table.']);
        }
        $sitting = $orders[0]->getSitting() ?? self::newSitting();
        // Un client déjà parti avec sa part reste compté : le nombre se corrige sur toute la tablée
        foreach ($this->orders->findBy(['cafe' => $table->getCafe(), 'sitting' => $sitting]) as $o) {
            $o->setGuests(null);
        }
        foreach ($orders as $i => $o) {
            $o->setSitting($sitting);
            $o->setGuests(0 === $i ? $guests : null);
        }
        $this->em->flush();
    }

    /** Clients de la tablée en cours ; null : pas compté. */
    public function guests(DiningTable $table): ?int
    {
        $sitting = ($this->openBill($table)[0] ?? null)?->getSitting();
        $sum = null === $sitting ? 0 : array_sum(array_map(static fn (TableOrder $o) => $o->getGuests() ?? 0, $this->orders->findBy(['cafe' => $table->getCafe(), 'sitting' => $sitting])));

        return $sum > 0 ? $sum : null;
    }

    private static function newSitting(): string
    {
        return bin2hex(random_bytes(8));
    }

    /**
     * Encaisse ces commandes, d'un seul moyen ou de plusieurs ; la somme doit faire leur total.
     *
     * @param list<TableOrder>                         $orders
     * @param list<array{method: string, amount: int}> $payments
     */
    private function settle(array $orders, array $payments): void
    {
        $total = array_sum(array_map(static fn (TableOrder $o) => $o->getDue(), $orders));
        $queue = [];
        foreach ($payments as $p) {
            if (!\in_array($p['method'], ['cash', 'card', 'd17'], true)) {
                throw new BusinessRuleException(['Paiement attendu : espèces, carte ou D17.']);
            }
            if ($p['amount'] <= 0) {
                continue;
            }
            $queue[] = $p;
        }
        $paid = array_sum(array_column($queue, 'amount'));
        if ($paid !== $total) {
            throw new BusinessRuleException([sprintf('Les parts font %s pour une addition de %s.', \App\Service\Money::format($paid), \App\Service\Money::format($total))]);
        }
        $closures = [];
        foreach ($orders as $o) {
            $left = $o->getDue();
            $share = [];
            while ($left > 0 && [] !== $queue) {
                $take = min($left, $queue[0]['amount']);
                $share[] = ['method' => $queue[0]['method'], 'amount' => $take];
                $left -= $take;
                $queue[0]['amount'] -= $take;
                if (0 === $queue[0]['amount']) {
                    array_shift($queue);
                }
            }
            // Payée avant d'être prête : la préparation continue, elle reste à servir ; une livraison reste à porter
            $o->markSettled();
            if (self::allReady($o) && !$o->isDelivery()) {
                $o->setDelivered(true);
            }
            $o->markPaid([] === $share ? [['method' => 'cash', 'amount' => 0]] : $share);
            if (null !== $o->getClosure()) {
                $closures[$o->getClosure()->getId()] = $o->getClosure();
            }
        }
        $this->em->flush();
        foreach ($closures as $c) {
            $this->refreshSale($c);
        }
        foreach ($orders as $o) {
            $this->journal->tableSale($o);
        }
    }

    /** Remise partenaire demandée par le client sur le menu : vérifiée à la validation, sinon notée sur la commande. */
    private function applyPartner(TableOrder $order, ?User $by): void
    {
        $order->setPartnerDiscount([], false);
        $identifier = $order->getPartnerIdentifier();
        if (null === $identifier || '' === $identifier || !$order->getCafe()->hasFeature(Feature::Partners)) {
            return;
        }
        try {
            $use = $this->partners->record($order->getCafe(), $identifier, self::partnerLines($order), self::REGISTER, \App\Entity\PartnerUse::SOURCE_MENU, new \DateTimeImmutable(), $by, $order);
            $order->setPartnerDiscount(array_column($use->getLines(), 'discount'), \App\Entity\Partner::PAY_MONTHLY === $use->getPayment());
            $this->em->flush();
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
     * Articles vendus dans une commande : un menu compte pour les articles choisis, chacun avec sa part du prix.
     *
     * @param array<int|string, array{label: string, article?: ?\App\Entity\Article, articleId?: int, quantity: int, amount: int}> $sales
     */
    private static function addSales(array &$sales, TableOrder $order): void
    {
        foreach ($order->getLines() as $line) {
            $sold = array_map(static fn (array $p) => ['label' => $p['label'], 'articleId' => $p['articleId'], 'quantity' => $line->getQuantity(), 'amount' => $p['amount'] * $line->getQuantity()], $line->getParts())
                ?: [['label' => $line->getLabel(), 'article' => $line->getArticle(), 'quantity' => $line->getSoldQuantity(), 'amount' => $line->getAmount()]];
            foreach ($sold as $s) {
                $key = $s['articleId'] ?? $s['article']?->getId() ?? 'l:'.$s['label'];
                $sales[$key]['quantity'] = ($sales[$key]['quantity'] ?? 0) + $s['quantity'];
                $sales[$key]['amount'] = ($sales[$key]['amount'] ?? 0) + $s['amount'];
                $sales[$key] += $s;
            }
        }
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
        $cash = $card = $open = 0;
        foreach ($orders as $o) {
            // Table servie mais pas encore réglée, ou partie sans payer : vendue, mais pas d'argent dans le tiroir
            if ((OrderStatus::Validated === $o->getStatus() && null === $o->getPaidAt()) || 'unpaid' === $o->getPaymentMethod()) {
                // Remise partenaire : pas à encaisser ; côté espèces, où la caisse attendue la retire
                $deduction = $o->getTotal() - $o->getDue();
                $open += $o->getTotal() - $deduction;
                $cash += $deduction;
                self::addSales($sales, $o);
                continue;
            }
            // Remise partenaire : la carte n'a pris que le prix remisé ; l'écart reste côté espèces,
            // où la caisse attendue le retire (CashClosure::getExpectedCash), sans le compter en fuite
            $deduction = isset($uses[$o->getId()]) ? $uses[$o->getId()]->getCashDeduction() : 0;
            // Addition partagée : chaque moyen compte pour sa part (carte et D17 arrivent en banque)
            $by = $o->amountsByMethod();
            $bank = ($by['card'] ?? 0) + ($by['d17'] ?? 0);
            // Anciennes commandes : le paiement était noté au prix normal, la remise en est retirée ici
            $bank -= min($bank, max(0, array_sum($by) - ($o->getTotal() - $deduction)));
            $card += $bank;
            $cash += $o->getTotal() - $bank;
            self::addSales($sales, $o);
        }
        $closure->clearLines();
        $this->em->flush();
        foreach ($sales as $s) {
            if (isset($s['articleId'])) {
                $s['article'] = $this->articles->find($s['articleId']);
            }
            $sale = new SaleLine($s['article']?->getName() ?? $s['label'], $s['quantity'], $s['amount']);
            $sale->setArticle($s['article']);
            $closure->addLine($sale);
        }
        $closure->setAmounts($cash + $card + $open, $cash, $card);
        $closure->setOpenAmount($open);
        $closure->setStatus(DocumentStatus::ToVerify);
        $this->validator->validate($closure);
        $this->em->flush();
        if (null !== $closure->getBusinessDate()) {
            $this->syncSharedDrawer($closure->getCafe(), $closure->getBusinessDate());
        }
    }

    /**
     * « Salle et caisse » : un seul tiroir pour la caisse et les tables. La vente de la caisse attend aussi
     * les espèces des tables du jour, pour que le comptage du tiroir donne un écart juste.
     */
    public function syncSharedDrawer(\App\Entity\Cafe $cafe, \DateTimeImmutable $day): void
    {
        $repo = $this->em->getRepository(CashClosure::class);
        $till = $repo->findOneBy(['cafe' => $cafe, 'businessDate' => $day, 'register' => \App\Service\Register\RegisterSales::REGISTER]);
        if (null === $till) {
            return;
        }
        $tables = 'room' === $cafe->getSalesMode() ? $repo->findOneBy(['cafe' => $cafe, 'businessDate' => $day, 'register' => self::REGISTER]) : null;
        $shared = null === $tables ? 0 : (int) ($tables->getExpectedCash() ?? 0);
        if ($shared !== $till->getSharedCash()) {
            $till->setSharedCash($shared);
            $this->em->flush();
        }
    }

    /** Additions des tables pas encore réglées pour la journée : à régler, ou à noter « Impayé ». */
    public function openTables(\App\Entity\Cafe $cafe, \DateTimeImmutable $day): array
    {
        $closure = $this->em->getRepository(CashClosure::class)->findOneBy(['cafe' => $cafe, 'businessDate' => $day, 'register' => self::REGISTER]);

        return null === $closure ? [] : array_values(array_filter(
            $this->orders->findBy(['closure' => $closure], ['createdAt' => 'ASC']),
            static fn (TableOrder $o) => OrderStatus::Validated === $o->getStatus() && null === $o->getPaidAt(),
        ));
    }

    /** Client parti sans payer : la vente reste (les produits sont sortis), mais aucun argent n'est attendu. */
    public function markUnpaid(TableOrder $order, ?User $by, ?string $reason): void
    {
        if (!\in_array($order->getStatus(), [OrderStatus::Validated, OrderStatus::Served], true)) {
            throw new BusinessRuleException(['Seule une commande acceptée ou servie peut être notée impayée.']);
        }
        if ('unpaid' === $order->getPaymentMethod()) {
            return;
        }
        $before = FiscalJournal::isSold($order) ? $order->amountsByMethod() : null;
        if (null !== $before) {
            $this->journal->assertPaymentOpen($order->getCafe(), FiscalJournal::table($order));
        }
        $this->em->wrapInTransaction(function () use ($order, $by, $reason, $before): void {
            if (OrderStatus::Validated === $order->getStatus()) {
                $order->markServed();
            }
            $order->markPaid([['method' => 'unpaid', 'amount' => $order->getDue()]]);
            $order->addAdjustment(sprintf('Impayé noté par %s%s', $by?->getDisplayName() ?? 'l\'équipe', null !== $reason && '' !== trim($reason) ? ' : '.trim($reason) : ''));
            $this->em->flush();
            if (null !== $order->getClosure()) {
                $this->refreshSale($order->getClosure());
            }
            null === $before
                ? $this->journal->tableSale($order)
                : $this->journal->paymentChange($order->getCafe(), FiscalJournal::table($order), $before, $order->amountsByMethod());
        });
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
        // Addition pas encore réglée : le paiement indiqué la règle (et l'argent est attendu dans le tiroir)
        if (null === $order->getPaidAt() && OrderStatus::Validated === $order->getStatus()) {
            $this->em->wrapInTransaction(function () use ($order, $method): void {
                $order->markPaid([['method' => $method, 'amount' => $order->getDue()]]);
                $this->em->flush();
                if (null !== $order->getClosure()) {
                    $this->refreshSale($order->getClosure());
                }
                $this->journal->tableSale($order);
            });

            return;
        }
        if ($method === $order->getPaymentMethod()) {
            return;
        }
        if (!$manager && $order->getCreatedAt()->format('Y-m-d') !== (new \DateTimeImmutable('today'))->format('Y-m-d') && $order->getCafe()->businessDay()->format('Y-m-d') !== $order->getCreatedAt()->format('Y-m-d')) {
            throw new BusinessRuleException(['Seul le gérant peut corriger le paiement de cette commande.']);
        }
        // Un employé ne corrige que les commandes qu'il a prises lui-même
        if (!$manager && null !== $order->getTakenBy() && null !== $by && $order->getTakenBy()->getId() !== $by->getId()) {
            throw new BusinessRuleException(['Cette commande a été prise par '.$order->getTakenBy()->getDisplayName().' : lui seul ou le gérant peut changer son paiement.']);
        }
        $document = FiscalJournal::table($order);
        $this->journal->assertPaymentOpen($order->getCafe(), $document);
        $this->em->wrapInTransaction(function () use ($order, $method, $by, $document): void {
            $this->journal->paymentChange($order->getCafe(), $document, $order->amountsByMethod(), [$method => $order->getDue()]);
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
        $this->em->wrapInTransaction(function () use ($order, $paymentMethod): void {
            $new = !FiscalJournal::isSold($order);
            $order->markServed();
            // Portée à table : plus rien à préparer
            foreach ($order->getLines() as $line) {
                $line->setReady(true);
            }
            $this->em->flush();
            if ($new) {
                // La vente entre au journal avec le paiement indiqué, d'un seul coup
                if (null !== $paymentMethod) {
                    if (!\in_array($paymentMethod, ['cash', 'card', 'd17'], true)) {
                        throw new BusinessRuleException(['Paiement attendu : espèces, carte ou D17.']);
                    }
                }
                $order->markPaid([['method' => $paymentMethod ?? $order->getPaymentMethod(), 'amount' => $order->getDue()]]);
                $this->em->flush();
                $this->journal->tableSale($order);
            } elseif (null !== $paymentMethod) {
                $this->setPayment($order, $paymentMethod);
            }
            // Servie : l'addition est considérée réglée, son argent est attendu dans le tiroir
            if (null !== $order->getClosure()) {
                $this->refreshSale($order->getClosure());
            }
        });
    }

    /** Commande validée par erreur : la vente et sa sortie de stock sont défaites ; le ticket reste, annulé. */
    public function cancel(TableOrder $order, ?User $by, ?string $reason): void
    {
        if (null === $reason || '' === trim($reason)) {
            throw new BusinessRuleException(['Écrivez le motif de l\'annulation : il reste sur le ticket.']);
        }
        if (!\in_array($order->getStatus(), [OrderStatus::Validated, OrderStatus::Served], true)) {
            throw new BusinessRuleException(['Seule une commande validée peut être annulée.']);
        }
        $this->day->assertOpen($order->getCafe(), $order->getClosure()?->getBusinessDate());
        $this->em->wrapInTransaction(function () use ($order, $by, $reason): void {
            $closure = $order->getClosure();
            $sold = FiscalJournal::isSold($order);
            $order->markCancelled($reason, $by);
            // Les clients restent comptés sur une autre commande de la tablée
            if (null !== $order->getGuests() && null !== $order->getSitting()) {
                foreach ($this->orders->findBy(['cafe' => $order->getCafe(), 'sitting' => $order->getSitting()], ['id' => 'ASC']) as $other) {
                    if ($other !== $order && null !== $other->getClosure()) {
                        $other->setGuests(($other->getGuests() ?? 0) + $order->getGuests());
                        break;
                    }
                }
                $order->setGuests(null);
            }
            $this->em->flush();
            if (null !== $closure) {
                $this->refreshSale($closure);
            }
            $this->journal->tableCancel($order, $sold);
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
