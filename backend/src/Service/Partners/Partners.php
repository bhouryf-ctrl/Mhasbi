<?php

namespace App\Service\Partners;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Partner;
use App\Entity\PartnerMember;
use App\Entity\PartnerUse;
use App\Entity\TableOrder;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use App\Service\Money;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Remises partenaires : reconnaître le client (code, carte membre, téléphone), vérifier les
 * conditions (dates, jours, heures, membres, passages par jour), calculer la remise (portée,
 * plafond) et l'enregistrer sur la caisse du jour, pour que la caisse attendue en tienne compte.
 */
final class Partners
{
    private const DAYS = ['', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** 98 123 456, +216…, 00216… → 21698123456 ; null si ce n'est pas un numéro */
    public static function phone(?string $raw): ?string
    {
        $digits = preg_replace('/\D/', '', (string) $raw) ?? '';
        if (str_starts_with($digits, '00')) {
            $digits = substr($digits, 2);
        }
        if (8 === \strlen($digits)) {
            $digits = '216'.$digits;
        }

        return \strlen($digits) >= 10 && \strlen($digits) <= 15 ? $digits : null;
    }

    /**
     * Reconnaît un client : code du partenaire, code de carte membre ou téléphone d'un membre.
     *
     * @return array{partner: Partner, member: ?PartnerMember, identifier: string}|null
     */
    public function identify(Cafe $cafe, string $input): ?array
    {
        $input = trim($input);
        if ('' === $input) {
            return null;
        }
        $code = mb_strtoupper(preg_replace('/\s+/', '', $input) ?? $input);
        $partner = $this->em->getRepository(Partner::class)->findOneBy(['cafe' => $cafe, 'code' => $code]);
        if (null !== $partner) {
            return ['partner' => $partner, 'member' => null, 'identifier' => $code];
        }
        $member = $this->em->createQueryBuilder()->select('m', 'p')->from(PartnerMember::class, 'm')->join('m.partner', 'p')
            ->where('p.cafe = :cafe AND m.cardCode = :code')->setParameter('cafe', $cafe)->setParameter('code', $code)
            ->getQuery()->getOneOrNullResult();
        $phone = self::phone($input);
        if (null === $member && null !== $phone) {
            $member = $this->em->createQueryBuilder()->select('m', 'p')->from(PartnerMember::class, 'm')->join('m.partner', 'p')
                ->where('p.cafe = :cafe AND m.phone = :phone AND p.active = true')->setParameter('cafe', $cafe)->setParameter('phone', $phone)
                ->setMaxResults(1)->getQuery()->getOneOrNullResult();
        }

        return null === $member ? null : ['partner' => $member->getPartner(), 'member' => $member, 'identifier' => $member->getCardCode()];
    }

    /**
     * Les conditions du partenaire à ce moment : liste vide si la remise s'applique.
     *
     * @return list<string>
     */
    public function refusals(Partner $partner, ?PartnerMember $member, string $identifier, \DateTimeImmutable $at): array
    {
        $out = [];
        $day = $at->setTime(0, 0);
        if (!$partner->isActive()) {
            $out[] = sprintf('La convention avec %s est arrêtée.', $partner->getName());
        }
        if (null !== $partner->getStartsOn() && $day < $partner->getStartsOn()) {
            $out[] = sprintf('La remise %s commence le %s.', $partner->getName(), $partner->getStartsOn()->format('d/m/Y'));
        }
        if (null !== $partner->getEndsOn() && $day > $partner->getEndsOn()) {
            $out[] = sprintf('La remise %s a pris fin le %s.', $partner->getName(), $partner->getEndsOn()->format('d/m/Y'));
        }
        if ([] !== $partner->getDays() && !\in_array((int) $at->format('N'), $partner->getDays(), true)) {
            $out[] = sprintf('Pas de remise %s le %s.', $partner->getName(), self::DAYS[(int) $at->format('N')]);
        }
        if (null !== $partner->getStartMinute() && null !== $partner->getEndMinute()) {
            $minute = (int) $at->format('G') * 60 + (int) $at->format('i');
            if ($minute < $partner->getStartMinute() || $minute >= $partner->getEndMinute()) {
                $out[] = sprintf('Remise %s seulement de %s à %s.', $partner->getName(), self::hm($partner->getStartMinute()), self::hm($partner->getEndMinute()));
            }
        }
        if ($partner->isMembersOnly() && null === $member) {
            $out[] = sprintf('Remise %s réservée aux membres : carte membre ou téléphone enregistré.', $partner->getName());
        }
        if (null !== $partner->getUsesPerDay()) {
            $used = (int) $this->em->createQueryBuilder()->select('COUNT(u.id)')->from(PartnerUse::class, 'u')
                ->where('u.partner = :p AND u.usedOn = :d AND u.identifier = :id')
                ->setParameter('p', $partner)->setParameter('d', $day, 'date_immutable')->setParameter('id', $identifier)
                ->getQuery()->getSingleScalarResult();
            if ($used >= $partner->getUsesPerDay()) {
                $out[] = sprintf('Remise %s déjà utilisée %d fois aujourd\'hui (limite atteinte).', $partner->getName(), $used);
            }
        }

        return $out;
    }

    /**
     * Calcule la remise sur des lignes : seules les lignes dans la portée comptent, plafond appliqué.
     *
     * @param list<array{article: ?Article, label: string, quantity: int, unitPrice: int}> $lines
     *
     * @return array{normal: int, discount: int, paid: int, lines: list<array{label: string, quantity: int, amount: int, discount: int}>}
     */
    public function quote(Partner $partner, array $lines): array
    {
        $rows = [];
        $eligible = 0;
        foreach ($lines as $l) {
            $amount = $l['unitPrice'] * $l['quantity'];
            $in = self::inScope($partner, $l['article']);
            $eligible += $in ? $amount : 0;
            $rows[] = ['label' => $l['label'], 'quantity' => $l['quantity'], 'amount' => $amount, 'in' => $in, 'discount' => 0];
        }
        $normal = array_sum(array_column($rows, 'amount'));
        $discount = Partner::PERCENT === $partner->getDiscountType()
            ? intdiv($eligible * $partner->getDiscountValue() + 50, 100)
            : min($partner->getDiscountValue(), $eligible);
        if (null !== $partner->getCap()) {
            $discount = min($discount, $partner->getCap());
        }
        // Répartition sur les lignes concernées, pour le rapport par article
        $left = $discount;
        $last = null;
        foreach ($rows as $i => $r) {
            if ($r['in'] && $eligible > 0) {
                $rows[$i]['discount'] = intdiv($discount * $r['amount'], $eligible);
                $left -= $rows[$i]['discount'];
                $last = $i;
            }
        }
        if (null !== $last) {
            $rows[$last]['discount'] += $left;
        }

        return [
            'normal' => $normal,
            'discount' => $discount,
            'paid' => $normal - $discount,
            'lines' => array_map(static fn ($r) => ['label' => $r['label'], 'quantity' => $r['quantity'], 'amount' => $r['amount'], 'discount' => $r['discount']], $rows),
        ];
    }

    /**
     * Ce que donnerait la remise, sans rien enregistrer : pour le menu en ligne et l'écran de vente.
     *
     * @param list<array{article: ?Article, label: string, quantity: int, unitPrice: int}> $lines
     *
     * @return array{ok: bool, errors: list<string>, partner: ?string, label: ?string, member: ?string, payment: ?string, normal: int, discount: int, paid: int}
     */
    public function preview(Cafe $cafe, string $input, array $lines, \DateTimeImmutable $at): array
    {
        $normal = array_sum(array_map(static fn ($l) => $l['unitPrice'] * $l['quantity'], $lines));
        $out = ['ok' => false, 'errors' => [], 'partner' => null, 'label' => null, 'member' => null, 'payment' => null, 'normal' => $normal, 'discount' => 0, 'paid' => $normal];
        $who = $this->identify($cafe, $input);
        if (null === $who) {
            return ['errors' => ['Code, carte ou téléphone inconnu : aucun partenaire trouvé.']] + $out;
        }
        $out = ['partner' => $who['partner']->getName(), 'label' => self::label($who['partner']), 'member' => $who['member']?->getName(), 'payment' => $who['partner']->getPayment()] + $out;
        $refusals = $this->refusals($who['partner'], $who['member'], $who['identifier'], $at);
        if ([] !== $refusals) {
            return ['errors' => $refusals] + $out;
        }
        $q = $this->quote($who['partner'], $lines);
        if (0 === $q['discount'] && [] !== $lines) {
            return ['errors' => [sprintf('Aucun de ces articles n\'a de remise %s.', $who['partner']->getName())]] + $out;
        }

        return ['ok' => true, 'discount' => $q['discount'], 'paid' => $q['paid']] + $out;
    }

    /**
     * Enregistre un passage : vérifie les conditions, calcule et note la remise sur la caisse du jour.
     *
     * @param list<array{article: ?Article, label: string, quantity: int, unitPrice: int}> $lines
     */
    public function record(Cafe $cafe, string $identifierInput, array $lines, string $register, string $source, \DateTimeImmutable $at, ?User $by = null, ?TableOrder $order = null): PartnerUse
    {
        $who = $this->identify($cafe, $identifierInput) ?? throw new BusinessRuleException(['Code, carte ou téléphone inconnu : aucun partenaire trouvé.']);
        $refusals = $this->refusals($who['partner'], $who['member'], $who['identifier'], $at);
        if ([] !== $refusals) {
            throw new BusinessRuleException($refusals);
        }
        if ([] === $lines) {
            throw new BusinessRuleException(['Ajoutez au moins un article.']);
        }
        $q = $this->quote($who['partner'], $lines);
        if (0 === $q['discount']) {
            throw new BusinessRuleException([sprintf('Aucun de ces articles n\'a de remise %s.', $who['partner']->getName())]);
        }
        $use = new PartnerUse($cafe, $who['partner'], $who['member'], $at->setTime(0, 0), $register, $source, $q['normal'], $q['discount'], $q['paid'], $who['partner']->getPayment(), $q['lines'], $who['identifier'], $order, $by);
        $this->em->persist($use);
        $this->em->flush();
        $this->sync($cafe, $use->getUsedOn(), $register);

        return $use;
    }

    /** Annule un passage (erreur de saisie) et remet la caisse du jour à jour. */
    public function cancel(PartnerUse $use): void
    {
        $cafe = $use->getCafe();
        $day = $use->getUsedOn();
        $register = $use->getRegister();
        $this->em->remove($use);
        $this->em->flush();
        $this->sync($cafe, $day, $register);
    }

    /** Reporte sur la caisse (jour + caisse) le total des remises et de ce qui n'est pas entré dans le tiroir. */
    public function sync(Cafe $cafe, \DateTimeImmutable $day, string $register): void
    {
        $closure = $this->em->getRepository(CashClosure::class)->findOneBy(['cafe' => $cafe, 'businessDate' => $day->setTime(0, 0), 'register' => $register]);
        if (null !== $closure) {
            $this->syncClosure($closure);
            $this->em->flush();
        }
    }

    public function syncClosure(CashClosure $closure): void
    {
        if (null === $closure->getBusinessDate()) {
            return;
        }
        /** @var list<PartnerUse> $uses */
        $uses = $this->em->getRepository(PartnerUse::class)->findBy(['cafe' => $closure->getCafe(), 'usedOn' => $closure->getBusinessDate(), 'register' => $closure->getRegister()]);
        $closure->setPartnerAmounts(
            array_sum(array_map(static fn (PartnerUse $u) => $u->getDiscount(), $uses)),
            array_sum(array_map(static fn (PartnerUse $u) => $u->getCashDeduction(), $uses)),
        );
    }

    /**
     * Remises d'une période, toutes caisses : pour Ma journée, le Bilan, le résumé et le briefing.
     *
     * @return array{discount: int, count: int, billed: int}
     */
    public function totals(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to, ?Partner $partner = null): array
    {
        $qb = $this->em->createQueryBuilder()
            ->select('COALESCE(SUM(u.discount), 0) AS discount', 'COUNT(u.id) AS n', "COALESCE(SUM(CASE WHEN u.payment = 'monthly' THEN u.paid ELSE 0 END), 0) AS billed")
            ->from(PartnerUse::class, 'u')->where('u.cafe = :cafe AND u.usedOn >= :a AND u.usedOn <= :b')
            ->setParameter('cafe', $cafe)->setParameter('a', $from->setTime(0, 0), 'date_immutable')->setParameter('b', $to->setTime(0, 0), 'date_immutable');
        if (null !== $partner) {
            $qb->andWhere('u.partner = :p')->setParameter('p', $partner);
        }
        $r = $qb->getQuery()->getSingleResult();

        return ['discount' => (int) $r['discount'], 'count' => (int) $r['n'], 'billed' => (int) $r['billed']];
    }

    /** Montants facturés au mois et pas encore encaissés, par partenaire. */
    public function toCollect(Cafe $cafe): array
    {
        $rows = $this->em->createQueryBuilder()
            ->select('IDENTITY(u.partner) AS partner', 'p.name', 'SUM(u.paid) AS amount', 'MIN(u.usedOn) AS since', 'COUNT(u.id) AS n')
            ->from(PartnerUse::class, 'u')->join('u.partner', 'p')
            ->where("u.cafe = :cafe AND u.payment = 'monthly' AND u.settledOn IS NULL")->setParameter('cafe', $cafe)
            ->groupBy('u.partner, p.name')->orderBy('amount', 'DESC')->getQuery()->getArrayResult();

        return array_map(static fn ($r) => ['partnerId' => (int) $r['partner'], 'name' => $r['name'], 'amount' => (int) $r['amount'], 'uses' => (int) $r['n'], 'since' => $r['since'] instanceof \DateTimeInterface ? $r['since']->format('Y-m-d') : (string) $r['since']], $rows);
    }

    /**
     * Rapport d'un partenaire sur un mois : passages, membres, montants, articles, jours, phrase de synthèse.
     *
     * @return array<string, mixed>
     */
    public function report(Partner $partner, \DateTimeImmutable $month): array
    {
        $from = $month->modify('first day of this month')->setTime(0, 0);
        $to = $month->modify('last day of this month')->setTime(0, 0);
        /** @var list<PartnerUse> $uses */
        $uses = $this->em->createQueryBuilder()->select('u', 'm')->from(PartnerUse::class, 'u')->leftJoin('u.member', 'm')
            ->where('u.partner = :p AND u.usedOn >= :a AND u.usedOn <= :b')->setParameter('p', $partner)
            ->setParameter('a', $from, 'date_immutable')->setParameter('b', $to, 'date_immutable')
            ->orderBy('u.usedOn')->addOrderBy('u.id')->getQuery()->getResult();

        $articles = [];
        $byDay = [];
        $people = [];
        foreach ($uses as $u) {
            foreach ($u->getLines() as $l) {
                $articles[$l['label']] ??= ['label' => $l['label'], 'quantity' => 0, 'amount' => 0, 'discount' => 0];
                $articles[$l['label']]['quantity'] += $l['quantity'];
                $articles[$l['label']]['amount'] += $l['amount'];
                $articles[$l['label']]['discount'] += $l['discount'];
            }
            $d = $u->getUsedOn()->format('Y-m-d');
            $byDay[$d] ??= ['date' => $d, 'uses' => 0, 'discount' => 0];
            ++$byDay[$d]['uses'];
            $byDay[$d]['discount'] += $u->getDiscount();
            $people[$u->getMember()?->getId() ?? 'c:'.$u->getIdentifier()] = true;
        }
        usort($articles, static fn ($a, $b) => $b['quantity'] <=> $a['quantity']);
        $normal = array_sum(array_map(static fn (PartnerUse $u) => $u->getNormalTotal(), $uses));
        $discount = array_sum(array_map(static fn (PartnerUse $u) => $u->getDiscount(), $uses));
        $paid = $normal - $discount;
        $monthly = Partner::PAY_MONTHLY === $partner->getPayment();
        $count = \count($uses);
        $sentence = 0 === $count
            ? sprintf('Aucun passage %s ce mois-ci.', $partner->getName())
            : sprintf('%d passage%s de %d personne%s ce mois : %s de ventes, %s de remise%s%s.',
                $count, $count > 1 ? 's' : '', \count($people), \count($people) > 1 ? 's' : '',
                Money::format($normal), Money::format($discount),
                [] !== $articles ? sprintf(' ; article le plus pris : %s', $articles[0]['label']) : '',
                $monthly ? sprintf(' ; %s à facturer à %s', Money::format($paid), $partner->getName()) : '');

        return [
            'partner' => self::present($partner),
            'month' => $from->format('Y-m'),
            'uses' => $count,
            'people' => \count($people),
            'normal' => $normal,
            'discount' => $discount,
            'paid' => $paid,
            'toBill' => $monthly ? $paid : 0,
            'average' => 0 === $count ? 0 : intdiv($normal, $count),
            'articles' => \array_slice($articles, 0, 10),
            'days' => array_values($byDay),
            'sentence' => $sentence,
            'rows' => array_map(static fn (PartnerUse $u) => [
                'id' => $u->getId(),
                'date' => $u->getUsedOn()->format('Y-m-d'),
                'at' => $u->getCreatedAt()->format(\DATE_ATOM),
                'member' => $u->getMember()?->getName(),
                'register' => $u->getRegister(),
                'source' => $u->getSource(),
                'normal' => $u->getNormalTotal(),
                'discount' => $u->getDiscount(),
                'paid' => $u->getPaid(),
                'lines' => $u->getLines(),
            ], $uses),
        ];
    }

    /** @return array<string, mixed> */
    public static function present(Partner $p): array
    {
        return [
            'id' => $p->getId(),
            'name' => $p->getName(),
            'contactName' => $p->getContactName(),
            'phone' => $p->getPhone(),
            'logo' => $p->getLogo(),
            'discountType' => $p->getDiscountType(),
            'discountValue' => $p->getDiscountValue(),
            'label' => self::label($p),
            'scope' => $p->getScope(),
            'scopeItems' => $p->getScopeItems(),
            'days' => $p->getDays(),
            'startTime' => null === $p->getStartMinute() ? null : self::hm($p->getStartMinute()),
            'endTime' => null === $p->getEndMinute() ? null : self::hm($p->getEndMinute()),
            'cap' => $p->getCap(),
            'usesPerDay' => $p->getUsesPerDay(),
            'startsOn' => $p->getStartsOn()?->format('Y-m-d'),
            'endsOn' => $p->getEndsOn()?->format('Y-m-d'),
            'payment' => $p->getPayment(),
            'code' => $p->getCode(),
            'membersOnly' => $p->isMembersOnly(),
            'active' => $p->isActive(),
        ];
    }

    /** « −20 % » ou « −2,000 DT » */
    public static function label(Partner $p): string
    {
        return Partner::PERCENT === $p->getDiscountType() ? sprintf('−%d %%', $p->getDiscountValue()) : '−'.Money::format($p->getDiscountValue());
    }

    private static function inScope(Partner $p, ?Article $article): bool
    {
        return match ($p->getScope()) {
            'categories' => null !== $article && \in_array($article->getCategory(), $p->getScopeItems(), true),
            'articles' => null !== $article && \in_array($article->getId(), array_map('intval', $p->getScopeItems()), true),
            default => true,
        };
    }

    private static function hm(int $m): string
    {
        return sprintf('%02d:%02d', intdiv($m, 60), $m % 60);
    }
}
