<?php

namespace App\Service\Loyalty;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\FiscalEntry;
use App\Entity\LoyaltyMember;
use App\Entity\LoyaltyMove;
use App\Entity\RegisterTicket;
use App\Entity\TableOrder;
use App\Entity\User;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use App\Service\Fiscal\FiscalJournal;
use App\Service\Money;
use App\Service\Orders\ExpressOrders;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;
use Doctrine\ORM\QueryBuilder;

/**
 * Carte de fidélité : le client donne son numéro au moment de payer. Au bout d'un nombre de visites, ou d'une somme
 * dépensée, un article lui est offert. L'article offert reste sur le ticket à 0 DT : le stock sort, et la caisse, la TVA
 * et les ventes comptent ce qui a vraiment été payé.
 */
final class Loyalty
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly FiscalJournal $journal,
    ) {
    }

    /** Numéro tel qu'il est retenu : « +216 20 123 456 », « 0021620123456 » et « 20123456 » sont le même client. */
    public static function phone(?string $phone): ?string
    {
        $digits = preg_replace('/^00/', '', preg_replace('/[^0-9]/', '', (string) $phone));
        $digits = 11 === \strlen($digits) && str_starts_with($digits, '216') ? substr($digits, 3) : $digits;

        return \strlen($digits) >= 8 && \strlen($digits) <= 20 ? $digits : null;
    }

    public function isOn(Cafe $cafe): bool
    {
        return $cafe->hasFeature(Feature::Loyalty) && $cafe->getLoyaltyProgram()['active'];
    }

    public function find(Cafe $cafe, string $phone): ?LoyaltyMember
    {
        return $this->em->getRepository(LoyaltyMember::class)->findOneBy(['cafe' => $cafe, 'phone' => $phone]);
    }

    /**
     * Encaissement avec la carte du client : { loyalty: { phone, name?, gift?: { orderId, lineId } } } dans la demande.
     * Le cadeau, le paiement et le passage vont ensemble : si l'un échoue, rien n'est enregistré.
     *
     * @param callable(): list<TableOrder> $pay
     *
     * @return list<TableOrder>
     */
    public function payOrders(Cafe $cafe, Payload $in, ?User $by, callable $pay): array
    {
        $card = $this->card($cafe, $in);
        if (null === $card) {
            return $pay();
        }

        return $this->em->wrapInTransaction(function () use ($cafe, $card, $by, $pay): array {
            $member = $this->member($cafe, $card);
            $gift = $card->map('gift');
            if ([] !== $gift) {
                $this->giveDish($member, Payload::fromArray($gift), $by);
            }
            $orders = $pay();
            $this->earn($member, $orders, $by);

            return $orders;
        });
    }

    /**
     * Vente à la caisse avec la carte du client : { loyalty: { phone, name?, gift?: { articleId } } }.
     *
     * @param callable(?int, ?callable): RegisterTicket $sell article offert, et vérification à faire avant de le mettre à 0
     */
    public function sell(Cafe $cafe, Payload $in, ?User $by, callable $sell): RegisterTicket
    {
        $card = $this->card($cafe, $in);
        if (null === $card) {
            return $sell(null, null);
        }

        return $this->em->wrapInTransaction(function () use ($cafe, $card, $by, $sell): RegisterTicket {
            $member = $this->member($cafe, $card);
            $gift = $card->map('gift');
            $given = null;
            $ticket = $sell([] === $gift ? null : (int) Payload::fromArray($gift)->int('articleId'), function (string $label, int $price) use ($member, &$given): void {
                $this->assertGift($member, $label, $price);
                $given = [$label, $price];
            });
            if (null !== $given) {
                $this->em->persist($this->gift($member, $ticket, $given[0], $given[1], $by));
            }
            $this->earn($member, [$ticket], $by);

            return $ticket;
        });
    }

    /** @return array{phone: string, name: ?string, known: bool, progress: int, goal: int, mode: string, gifts: int} */
    public function status(Cafe $cafe, string $phone): array
    {
        $member = $this->find($cafe, $phone);

        return ['phone' => $phone, 'name' => $member?->getName(), 'known' => null !== $member]
            + $this->progress($cafe, null === $member ? ['visits' => 0, 'amount' => 0] : $this->balances([$member])[$member->getId()]);
    }

    /**
     * @param array{visits: int, amount: int} $balance
     *
     * @return array{progress: int, goal: int, mode: string, gifts: int}
     */
    public function progress(Cafe $cafe, array $balance): array
    {
        $program = $cafe->getLoyaltyProgram();
        $have = max(0, $balance[$program['mode']]);

        return ['progress' => $have % $program['goal'], 'goal' => $program['goal'], 'mode' => $program['mode'], 'gifts' => intdiv($have, $program['goal'])];
    }

    /**
     * @param list<LoyaltyMember> $members
     *
     * @return array<int, array{visits: int, amount: int}>
     */
    public function balances(array $members): array
    {
        $all = array_fill_keys(array_map(static fn (LoyaltyMember $m) => $m->getId(), $members), ['visits' => 0, 'amount' => 0]);
        $rows = $this->counted()->select('IDENTITY(m.member) AS id', 'SUM(m.visits) AS visits', 'SUM(m.amount) AS amount')
            ->andWhere('m.member IN (:members)')->setParameter('members', $members)->groupBy('m.member')->getQuery()->getArrayResult();
        foreach ($rows as $r) {
            $all[(int) $r['id']] = ['visits' => (int) $r['visits'], 'amount' => (int) $r['amount']];
        }

        return $all;
    }

    /** Lignes qui comptent : pas celles d'un ticket annulé ni d'une table partie sans payer */
    public function counted(): QueryBuilder
    {
        return $this->em->createQueryBuilder()->from(LoyaltyMove::class, 'm')
            ->leftJoin('m.order', 'o')->leftJoin('m.ticket', 't')
            ->where("o.id IS NULL OR (o.status IN ('validated', 'served') AND (o.paymentMethod IS NULL OR o.paymentMethod <> 'unpaid'))")
            ->andWhere("t.id IS NULL OR t.status = 'paid'");
    }

    /** Carte donnée avec le paiement ; null : pas de carte. Une carte illisible n'empêche jamais d'encaisser, sauf si un cadeau est demandé. */
    private function card(Cafe $cafe, Payload $in): ?Payload
    {
        $card = $in->map('loyalty');
        if ([] === $card) {
            return null;
        }
        $card = Payload::fromArray($card);
        if ($this->isOn($cafe) && null !== self::phone($card->string('phone', null, 30))) {
            return $card;
        }
        if ([] !== $card->map('gift')) {
            throw new BusinessRuleException(['La fidélité n\'est plus ouverte : encaissez sans le cadeau.']);
        }

        return null;
    }

    private function member(Cafe $cafe, Payload $card): LoyaltyMember
    {
        $phone = (string) self::phone($card->string('phone', null, 30));
        $member = $this->find($cafe, $phone);
        if (null === $member) {
            $member = new LoyaltyMember($cafe, $phone);
            $this->em->persist($member);
            $this->em->flush();
        }
        // Deux caisses en même temps : un cadeau ne se prend qu'une fois
        $this->em->lock($member, LockMode::PESSIMISTIC_WRITE);
        $name = $card->string('name', null, 80);
        if (null !== $name && '' !== trim($name)) {
            $member->setName($name);
        }

        return $member;
    }

    /** Un article de l'addition devient offert, juste avant l'encaissement. */
    private function giveDish(LoyaltyMember $member, Payload $gift, ?User $by): void
    {
        $order = $this->em->getRepository(TableOrder::class)->findOneBy(['id' => (int) $gift->int('orderId'), 'cafe' => $member->getCafe()]);
        if (null === $order) {
            throw new BusinessRuleException(['L\'article à offrir n\'est plus sur l\'addition : vérifiez-la, puis recommencez.']);
        }
        $this->em->refresh($order);
        // Le même encaissement reçu deux fois : le cadeau est déjà pris
        if (null !== $order->getPaidAt() && null !== $this->em->getRepository(LoyaltyMove::class)->findOneBy(['member' => $member, 'order' => $order, 'kind' => LoyaltyMove::GIFT])) {
            return;
        }
        $line = $order->getLines()->filter(static fn ($l) => $l->getId() === (int) $gift->int('lineId'))->first();
        if (false === $line || null !== $order->getPaidAt()) {
            throw new BusinessRuleException(['L\'article à offrir n\'est plus sur l\'addition : vérifiez-la, puis recommencez.']);
        }
        if ($order->getDiscount() > 0 || $order->isPartnerBilled()) {
            throw new BusinessRuleException(['Cette commande a déjà une remise partenaire : le cadeau reste pour la prochaine fois.']);
        }
        if (!self::canOffer($line->getArticle(), $line->getParts())) {
            throw new BusinessRuleException([sprintf('« %s » ne peut pas être offert : choisissez un autre article.', $line->getLabel())]);
        }
        $label = $line->getLabel();
        $price = $line->getUnitPrice();
        $this->assertGift($member, $label, $price);
        $order->offerOne($line);
        $order->addAdjustment(sprintf('Fidélité : %s offert', $label));
        $this->em->persist($this->gift($member, $order, $label, $price, $by));
        $this->em->flush();
        $this->journal->order($order, FiscalEntry::ORDER_CHANGE, sprintf('Fidélité : %s offert', $label));
    }

    /**
     * Un menu à prix fixe se répartit entre ses articles, et les frais de livraison ne sont pas un article : ni l'un ni l'autre ne s'offre.
     *
     * @param list<mixed> $parts
     */
    public static function canOffer(?Article $article, array $parts): bool
    {
        return null !== $article && [] === $parts && ExpressOrders::FEE !== $article->getName();
    }

    private function assertGift(LoyaltyMember $member, string $label, int $price): void
    {
        $cafe = $member->getCafe();
        if ($this->progress($cafe, $this->balances([$member])[$member->getId()])['gifts'] < 1) {
            throw new BusinessRuleException(['Ce client n\'a pas encore de cadeau : encaissez sans le cadeau.']);
        }
        $max = $cafe->getLoyaltyProgram()['maxPrice'];
        if ($price <= 0 || (null !== $max && $price > $max)) {
            throw new BusinessRuleException([$price <= 0 ? sprintf('« %s » est déjà à 0 DT.', $label) : sprintf('« %s » dépasse le prix du cadeau : %s au plus.', $label, Money::format($max))]);
        }
    }

    private function gift(LoyaltyMember $member, TableOrder|RegisterTicket $sale, string $label, int $price, ?User $by): LoyaltyMove
    {
        $program = $member->getCafe()->getLoyaltyProgram();

        return new LoyaltyMove($member, LoyaltyMove::GIFT, $sale, 'visits' === $program['mode'] ? -$program['goal'] : 0, 'amount' === $program['mode'] ? -$program['goal'] : 0, $price, mb_substr($label, 0, 120), $by);
    }

    /**
     * Un passage : une visite pour toute l'addition, et ce qui a été payé. Tout offert : pas de visite.
     *
     * @param list<TableOrder|RegisterTicket> $sales
     */
    private function earn(LoyaltyMember $member, array $sales, ?User $by): void
    {
        $visit = 1;
        foreach ($sales as $sale) {
            $paid = $sale instanceof TableOrder ? $sale->getDue() : $sale->getTotal();
            $done = $this->em->getRepository(LoyaltyMove::class)->findOneBy(['kind' => LoyaltyMove::EARN, $sale instanceof TableOrder ? 'order' : 'ticket' => $sale]);
            if (null !== $done) {
                break;
            }
            if ($paid > 0) {
                $this->em->persist(new LoyaltyMove($member, LoyaltyMove::EARN, $sale, $visit, $paid, createdBy: $by));
                $visit = 0;
            }
        }
        $this->em->flush();
    }
}
