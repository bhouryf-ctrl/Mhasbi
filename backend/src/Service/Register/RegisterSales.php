<?php

namespace App\Service\Register;

use App\Entity\Article;
use App\Entity\CakeOrder;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\CustomerAccount;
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

    /** Pesée au plus, en grammes */
    public const MAX_GRAMS = 20_000;

    public static function weight(int $grams): string
    {
        return $grams >= 1000 ? str_replace('.', ',', rtrim(rtrim(sprintf('%.3f', $grams / 1000), '0'), '.')).' kg' : $grams.' g';
    }

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ClosureValidator $validator,
        private readonly CustomerCredits $credits,
        private readonly \App\Service\Fiscal\FiscalJournal $journal,
        private readonly DayState $day,
        private readonly \App\Service\Menu\MenuParts $menus,
    ) {
    }

    /**
     * Vente : les prix viennent toujours de la carte, jamais de la requête.
     * Une vente renvoyée avec la même référence d'appareil (réseau coupé puis revenu) rend le ticket déjà fait.
     *
     * Journée clôturée : plus de vente, sauf celle faite avant la clôture ($soldAt) et retenue sur l'appareil faute de réseau.
     *
     * @param list<array{articleId: int, quantity: int}> $lines
     * @param ?int                                       $offered    article offert par la carte de fidélité : une pièce passe à 0 DT
     * @param ?callable(string, int): void               $checkOffer refuse le cadeau (nom et prix de l'article) s'il n'est pas permis
     */
    public function sell(Cafe $cafe, ?User $seller, array $lines, string $payment, ?int $received = null, ?string $customerName = null, ?string $clientRef = null, ?\DateTimeImmutable $soldAt = null, ?int $offered = null, ?callable $checkOffer = null): RegisterTicket
    {
        if (!$cafe->hasFeature(Feature::Register)) {
            throw new BusinessRuleException(['La caisse n\'est pas ouverte : choisissez le mode de vente « Caisse » dans les réglages.']);
        }
        if (null !== $seller && !$cafe->allowsTill($seller)) {
            throw new BusinessRuleException(['Le propriétaire n\'a pas ouvert la caisse à votre compte.']);
        }
        if (!\in_array($payment, RegisterTicket::METHODS, true)) {
            throw new BusinessRuleException(['Paiement attendu : espèces, carte, D17 ou crédit.']);
        }
        $clientRef = null === $clientRef || '' === trim($clientRef) ? null : mb_substr(trim($clientRef), 0, 40);
        if (null !== $clientRef) {
            $done = $this->em->getRepository(RegisterTicket::class)->findOneBy(['cafe' => $cafe, 'clientRef' => $clientRef]);
            if (null !== $done) {
                return $done;
            }
        }
        $closing = $this->day->closing($cafe, $cafe->businessDay());
        if (null !== $closing && (null === $soldAt || $soldAt >= $closing->getClosedAt())) {
            $this->day->assertOpen($cafe, $cafe->businessDay());
        }
        $customer = null;
        if ('credit' === $payment) {
            $name = trim((string) $customerName);
            if ('' === $name) {
                throw new BusinessRuleException(['Vente à crédit : indiquez le nom du client.']);
            }
            $customer = $this->em->getRepository(CustomerAccount::class)->findOneBy(['cafe' => $cafe, 'nameKey' => CustomerAccount::key($name)]);
            if (null === $customer) {
                $customer = new CustomerAccount($cafe, $name);
                $this->em->persist($customer);
            }
        }
        // Vente retenue faute de réseau : le prix de l'heure où elle a été faite, dans la journée seulement
        $priceAt = null !== $soldAt && $soldAt <= new \DateTimeImmutable() && $soldAt >= $cafe->businessDayStart() ? $soldAt->setTimezone(new \DateTimeZone(date_default_timezone_get())) : null;
        $items = [];
        foreach ($lines as $n => $l) {
            // Vente au poids : grammes pesés, prix au kilo ; une ligne par pesée, montant arrondi au millime
            if (isset($l['grams'])) {
                $article = $this->em->getRepository(Article::class)->findOneBy(['id' => $l['articleId'], 'cafe' => $cafe]);
                if (null === $article || !$article->isSoldByWeight() || $article->getSalePrice() <= 0) {
                    throw new BusinessRuleException(['Cet article ne se vend pas au poids, ou n\'a pas de prix au kilo.']);
                }
                if ($l['grams'] <= 0 || $l['grams'] > self::MAX_GRAMS) {
                    throw new BusinessRuleException([sprintf('Poids attendu : de 1 g à %d kg.', self::MAX_GRAMS / 1000)]);
                }
                $items['w'.$n] = ['articleId' => (int) $article->getId(), 'label' => sprintf('%s · %s', $article->getName(), self::weight($l['grams'])), 'quantity' => 1,
                    'unitPrice' => \App\Service\Menu\WeightPortions::price($article, $l['grams'], $priceAt), 'vatRate' => $article->getVatRate(), 'grams' => $l['grams']];
                continue;
            }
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
            // Même article avec d'autres options : une autre ligne du ticket
            $options = \App\Service\Menu\ArticleOptions::resolve($article, $l['options'] ?? []);
            $detail = \App\Service\Menu\ArticleOptions::text($options);
            $id = $article->getId().'|'.$detail;
            if (isset($items[$id])) {
                $items[$id]['quantity'] += $quantity;
                continue;
            }
            if ($article->isSoldByWeight()) {
                throw new BusinessRuleException([sprintf('« %s » se vend au poids : indiquez les grammes.', $article->getName())]);
            }
            $unitPrice = \App\Service\Menu\TimedPrices::price($article, $priceAt) + array_sum(array_column($options, 'price'));
            $parts = $this->menus->split($cafe, $options, $unitPrice);
            $items[$id] = ['articleId' => (int) $article->getId(), 'label' => '' === $detail ? $article->getName() : $article->getName().' · '.$detail, 'quantity' => $quantity,
                'unitPrice' => $unitPrice, 'vatRate' => $article->getVatRate()] + ([] === $parts ? [] : ['parts' => $parts]);
        }
        if ([] === $items) {
            throw new BusinessRuleException(['Ajoutez au moins un article au ticket.']);
        }
        if (null !== $offered) {
            $items = self::offerOne($items, $offered, $checkOffer);
        }
        if (\count($items) > self::MAX_LINES) {
            throw new BusinessRuleException([sprintf('%d articles différents au plus par ticket.', self::MAX_LINES)]);
        }
        $total = array_sum(array_map(static fn (array $i) => $i['quantity'] * $i['unitPrice'], $items));
        if ('cash' === $payment && null !== $received && $received < $total) {
            throw new BusinessRuleException(['La somme reçue est plus petite que le total du ticket.']);
        }
        if (null !== $customer && null !== $customer->getCreditLimit() && null !== $customer->getId()
            && $this->credits->owed($customer) + $total > $customer->getCreditLimit()) {
            throw new BusinessRuleException([sprintf('Plafond de crédit dépassé pour %s : il doit déjà %s.', $customer->getName(), \App\Service\Money::format($this->credits->owed($customer)))]);
        }

        return $this->ticket($cafe, $seller, array_values($items), $payment, $received, $customer, $clientRef);
    }

    /**
     * @param array<array-key, array<string, mixed>> $items
     *
     * @return array<array-key, array<string, mixed>>
     */
    private static function offerOne(array $items, int $articleId, ?callable $check): array
    {
        $prices = array_map(static fn (array $i) => $i['unitPrice'], array_filter($items, static fn (array $i) => $articleId === $i['articleId'] && !isset($i['grams']) && !isset($i['parts'])));
        if ([] === $prices) {
            throw new BusinessRuleException(['Cet article ne peut pas être offert : choisissez-en un autre sur le ticket.']);
        }
        $key = array_search(max($prices), $prices, true);
        $item = $items[$key];
        null === $check ?: $check($item['label'], $item['unitPrice']);
        if (0 === --$items[$key]['quantity']) {
            unset($items[$key]);
        }
        $items['offered'] = ['label' => $item['label'].' · offert', 'quantity' => 1, 'unitPrice' => 0] + $item;

        return $items;
    }

    /**
     * Argent reçu pour une commande de gâteau (acompte, puis solde) : un ticket de caisse, donc compté
     * dans le tiroir, la trésorerie et la TVA du jour où il est versé.
     */
    public function payCake(CakeOrder $order, int $amount, string $payment, ?User $seller, ?string $clientRef = null): RegisterTicket
    {
        $cafe = $order->getCafe();
        if (!$cafe->hasFeature(Feature::Register)) {
            throw new BusinessRuleException(['La caisse n\'est pas ouverte : choisissez le mode de vente « Caisse » dans les réglages.']);
        }
        if (null !== $seller && !$cafe->allowsTill($seller)) {
            throw new BusinessRuleException(['Le propriétaire n\'a pas ouvert la caisse à votre compte.']);
        }
        if (!\in_array($payment, ['cash', 'card', 'd17'], true)) {
            throw new BusinessRuleException(['Paiement attendu : espèces, carte ou D17.']);
        }
        $clientRef = null === $clientRef || '' === trim($clientRef) ? null : mb_substr(trim($clientRef), 0, 40);

        return $this->em->wrapInTransaction(function () use ($cafe, $order, $amount, $payment, $seller, $clientRef): RegisterTicket {
            // Verrou sur l'établissement : deux appuis à la suite n'encaissent pas deux fois
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            $this->em->refresh($order);
            $done = null === $clientRef ? null : $this->em->getRepository(RegisterTicket::class)->findOneBy(['cafe' => $cafe, 'clientRef' => $clientRef]);
            if (null !== $done) {
                return $done;
            }
            $this->day->assertOpen($cafe, $cafe->businessDay());
            if ('cancelled' === $order->getStatus()) {
                throw new BusinessRuleException(['Cette commande est annulée : rien à encaisser.']);
            }
            if ($amount <= 0 || $amount > $order->getBalance()) {
                throw new BusinessRuleException([sprintf('Montant attendu : de 0,001 DT à %s, le reste à payer.', \App\Service\Money::format($order->getBalance()))]);
            }
            $label = mb_substr(sprintf('%s gâteau · %s', $amount === $order->getBalance() ? (0 === $order->getDeposit() ? 'Commande' : 'Solde') : 'Acompte', $order->getCustomerName()), 0, 120);
            $order->setDeposit($order->getDeposit() + $amount);

            return $this->ticket($cafe, $seller, [['articleId' => $this->cakeArticle($cafe, $order->getVatRate())->getId(), 'label' => $label, 'quantity' => 1, 'unitPrice' => $amount, 'vatRate' => $order->getVatRate()]], $payment, null, null, $clientRef, $order);
        });
    }

    /** Article caché de la carte et de la caisse, un par taux : les ventes de gâteaux sur commande s'y regroupent */
    private function cakeArticle(Cafe $cafe, int $vatRate): Article
    {
        $name = sprintf('Gâteaux sur commande (TVA %d %%)', $vatRate);
        $article = $this->em->getRepository(Article::class)->findOneBy(['cafe' => $cafe, 'name' => $name]);
        if (null === $article) {
            $article = (new Article($cafe, $name, 0))->setCategory('Gâteaux sur commande')->setVisibleOnMenu(false);
            $article->setVatRate($vatRate);
            $this->em->persist($article);
            $this->em->flush();
        }

        return $article;
    }

    /** @return list<RegisterTicket> tickets encaissés pour cette commande de gâteau */
    public function cakeTickets(CakeOrder $order): array
    {
        return $this->em->getRepository(RegisterTicket::class)->findBy(['cakeOrder' => $order, 'status' => RegisterTicket::PAID], ['id' => 'ASC']);
    }

    /** @param list<array{articleId: ?int, label: string, quantity: int, unitPrice: int, vatRate: int}> $items */
    private function ticket(Cafe $cafe, ?User $seller, array $items, string $payment, ?int $received, ?CustomerAccount $customer, ?string $clientRef, ?CakeOrder $cake = null): RegisterTicket
    {
        return $this->em->wrapInTransaction(function () use ($cafe, $seller, $items, $payment, $received, $customer, $clientRef, $cake): RegisterTicket {
            // Verrou sur l'établissement : les numéros de ticket se suivent sans doublon ni trou
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            $last = (int) $this->em->createQuery('SELECT MAX(t.ticketNumber) FROM App\Entity\RegisterTicket t WHERE t.cafe = :cafe')
                ->setParameter('cafe', $cafe)->getSingleScalarResult();
            $ticket = new RegisterTicket($cafe, $last + 1, $seller, $items, $payment, $received);
            $ticket->setBusinessDate($cafe->businessDay());
            $ticket->setCustomer($customer);
            $ticket->setClientRef($clientRef);
            $ticket->setCakeOrder($cake);
            $closure = $this->todaysSale($cafe);
            $ticket->setClosure($closure);
            $this->em->persist($ticket);
            $this->em->flush();
            $this->refreshSale($closure);
            $this->journal->tillSale($ticket);

            return $ticket;
        });
    }

    /** Ticket saisi par erreur : la vente et sa sortie de stock sont défaites ; le ticket reste, annulé. */
    public function cancel(RegisterTicket $ticket, ?User $by, ?string $reason): void
    {
        if (!$ticket->isPaid()) {
            throw new BusinessRuleException(['Ce ticket est déjà annulé.']);
        }
        if (null === $reason || '' === trim($reason)) {
            throw new BusinessRuleException(['Écrivez le motif de l\'annulation : il reste sur le ticket.']);
        }
        // L'argent rendu sort du tiroir d'aujourd'hui, même pour un ticket d'hier
        $this->day->assertOpen($ticket->getCafe(), $ticket->getCafe()->businessDay());
        $this->em->wrapInTransaction(function () use ($ticket, $by, $reason): void {
            $ticket->cancel($by, $reason);
            // Acompte ou solde d'un gâteau annulé : il est de nouveau à payer
            $cake = $ticket->getCakeOrder();
            $cake?->setDeposit($cake->getDeposit() - $ticket->getTotal());
            $this->em->flush();
            if (null !== $ticket->getClosure()) {
                $this->refreshSale($ticket->getClosure());
            }
            $this->journal->tillCancel($ticket);
        });
    }

    /** Moyen de paiement corrigé après coup */
    public function setPayment(RegisterTicket $ticket, string $method, ?User $by = null, bool $manager = true): void
    {
        if (!\in_array($method, ['cash', 'card', 'd17'], true)) {
            throw new BusinessRuleException(['Paiement attendu : espèces, carte ou D17.']);
        }
        if ('credit' === $ticket->getPaymentMethod()) {
            throw new BusinessRuleException(['Un ticket à crédit se règle avec « Paiement reçu » dans Crédits clients, ou s\'annule.']);
        }
        if (!$ticket->isPaid()) {
            throw new BusinessRuleException(['Ce ticket est annulé.']);
        }
        if ($method === $ticket->getPaymentMethod()) {
            return;
        }
        $this->guardPaymentChange($ticket->getBusinessDate(), $by, $manager, $ticket->getSeller() ?? $by);
        $document = \App\Service\Fiscal\FiscalJournal::till($ticket);
        $this->journal->assertPaymentOpen($ticket->getCafe(), $document);
        $this->em->wrapInTransaction(function () use ($ticket, $method, $by, $document): void {
            $this->journal->paymentChange($ticket->getCafe(), $document, [$ticket->getPaymentMethod() => $ticket->getTotal()], [$method => $ticket->getTotal()]);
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
        $today = $by?->getCafe()?->businessDay() ?? new \DateTimeImmutable('today');
        if (!$manager && ($day->format('Y-m-d') !== $today->format('Y-m-d') || (null !== $owner && $owner !== $by))) {
            throw new BusinessRuleException(['Seul le gérant peut corriger le paiement de ce ticket.']);
        }
    }

    /** @return list<RegisterTicket> tickets du jour, le plus récent d'abord */
    public function today(Cafe $cafe): array
    {
        return $this->em->getRepository(RegisterTicket::class)->findBy(
            ['cafe' => $cafe, 'businessDate' => $cafe->businessDay()],
            ['ticketNumber' => 'DESC'],
        );
    }

    private function todaysSale(Cafe $cafe): CashClosure
    {
        $today = $cafe->businessDay();
        $closure = $this->em->getRepository(CashClosure::class)->findOneBy(['cafe' => $cafe, 'businessDate' => $today, 'register' => self::REGISTER]);
        if (null === $closure) {
            $closure = new CashClosure($cafe, self::REGISTER, []);
            $closure->setBusinessDate($today);
            $closure->setCreditRepaid($this->credits->cashRepaidOn($cafe, $today));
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
        $cash = $card = $credit = 0;
        foreach ($tickets as $t) {
            // Carte et D17 arrivent en banque ; le crédit est dû par le client
            match ($t->getPaymentMethod()) {
                'card', 'd17' => $card += $t->getTotal(),
                'credit' => $credit += $t->getTotal(),
                default => $cash += $t->getTotal(),
            };
            foreach ($t->getLines() as $line) {
                // Un menu compte pour les articles choisis, chacun avec sa part du prix
                $sold = array_map(static fn (array $p) => ['articleId' => $p['articleId'], 'label' => $p['label'], 'quantity' => $line['quantity'], 'unitPrice' => $p['amount']], $line['parts'] ?? []) ?: [$line];
                foreach ($sold as $l) {
                    $key = $l['articleId'] ?? 'l:'.$l['label'];
                    $sales[$key] ??= ['label' => $l['label'], 'articleId' => $l['articleId'], 'quantity' => 0, 'amount' => 0];
                    // Vente au poids : la quantité vendue se compte en grammes (la recette est pour 1 g)
                    $sales[$key]['quantity'] += $l['grams'] ?? $l['quantity'];
                    $sales[$key]['amount'] += $l['quantity'] * $l['unitPrice'];
                }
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
        $closure->setAmounts($cash + $card + $credit, $cash, $card);
        $closure->setCreditAmount($credit);
        $closure->setStatus(DocumentStatus::ToVerify);
        $this->validator->validate($closure);
        $this->em->flush();
    }
}
