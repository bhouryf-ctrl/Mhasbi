<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\Partner;
use App\Entity\PartnerMember;
use App\Entity\PartnerUse;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use App\Service\Partners\Partners;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Partenaires et remises : conventions avec des entreprises, clubs ou écoles.
 * Propriétaire et gérant créent et suivent les partenaires ; l'équipe applique la remise (lookup, apply).
 */
#[Route('/api/partners')]
final class PartnersController extends ApiController
{
    private const MAX_MEMBERS_IMPORT = 2000;

    #[Route('', methods: ['GET'])]
    public function list(Partners $partners): JsonResponse
    {
        $cafe = $this->cafe();
        $today = new \DateTimeImmutable('today');
        $first = $today->modify('first day of this month');
        /** @var list<Partner> $all */
        $all = $this->em->getRepository(Partner::class)->findBy(['cafe' => $cafe], ['active' => 'DESC', 'name' => 'ASC']);
        $members = $this->counts('SELECT IDENTITY(m.partner) AS p, COUNT(m.id) AS n FROM '.PartnerMember::class.' m JOIN m.partner x WHERE x.cafe = :cafe GROUP BY m.partner');
        $month = $this->em->createQueryBuilder()
            ->select('IDENTITY(u.partner) AS p', 'COUNT(u.id) AS n', 'SUM(u.discount) AS discount', 'SUM(u.normalTotal) AS normal')
            ->from(PartnerUse::class, 'u')->where('u.cafe = :cafe AND u.usedOn >= :a')
            ->setParameter('cafe', $cafe)->setParameter('a', $first, 'date_immutable')
            ->groupBy('u.partner')->getQuery()->getArrayResult();
        $byPartner = [];
        foreach ($month as $r) {
            $byPartner[(int) $r['p']] = ['uses' => (int) $r['n'], 'discount' => (int) $r['discount'], 'normal' => (int) $r['normal']];
        }
        $toCollect = $partners->toCollect($cafe);
        $collect = array_column($toCollect, 'amount', 'partnerId');
        $totals = $partners->totals($cafe, $first, $today);
        $week = $partners->totals($cafe, $today->modify('-6 days'), $today);

        return $this->json([
            'kpis' => [
                'active' => \count(array_filter($all, static fn (Partner $p) => $p->isActive())),
                'monthDiscount' => $totals['discount'],
                'monthUses' => $totals['count'],
                'weekUses' => $week['count'],
                'toCollect' => array_sum($collect),
            ],
            'partners' => array_map(static fn (Partner $p) => Partners::present($p) + [
                'members' => $members[$p->getId()] ?? 0,
                'month' => $byPartner[$p->getId()] ?? ['uses' => 0, 'discount' => 0, 'normal' => 0],
                'toCollect' => $collect[$p->getId()] ?? 0,
            ], $all),
            'toCollect' => $toCollect,
            'categories' => $this->categories(),
            'articles' => array_map(static fn (Article $a) => ['id' => $a->getId(), 'name' => $a->getName(), 'category' => $a->getCategory(), 'price' => $a->getSalePrice()], $this->articles()),
        ]);
    }

    #[Route('', methods: ['POST'])]
    public function create(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $partner = new Partner($this->cafe(), $in->requiredString('name', 80), $this->code($in, null));
        $this->fill($partner, $in);
        $this->em->persist($partner);
        $this->em->flush();

        return $this->json(Partners::present($partner), Response::HTTP_CREATED);
    }

    #[Route('/{id}', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function show(int $id): JsonResponse
    {
        return $this->json(Partners::present($this->own(Partner::class, $id)));
    }

    #[Route('/{id}', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function update(int $id, Request $request): JsonResponse
    {
        $partner = $this->own(Partner::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('name')) {
            $partner->setName($in->requiredString('name', 80));
        }
        if ($in->has('code')) {
            $partner->setCode($this->code($in, $partner));
        }
        if ($in->has('active')) {
            $partner->setActive((bool) $in->bool('active'));
        }
        $this->fill($partner, $in);
        $this->em->flush();

        return $this->json(Partners::present($partner));
    }

    /** Sans aucun passage : supprimé. Avec des passages : arrêté, pour garder l'historique et les rapports. */
    #[Route('/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function delete(int $id): JsonResponse
    {
        $partner = $this->own(Partner::class, $id);
        $used = $this->em->getRepository(PartnerUse::class)->count(['partner' => $partner]) > 0;
        if ($used) {
            $partner->setActive(false);
        } else {
            $this->em->remove($partner);
        }
        $this->em->flush();

        return $this->json(['deleted' => !$used, 'stopped' => $used]);
    }

    // --- Membres

    #[Route('/{id}/members', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function members(int $id): JsonResponse
    {
        $partner = $this->own(Partner::class, $id);

        return $this->json(array_map(self::member(...), $this->em->getRepository(PartnerMember::class)->findBy(['partner' => $partner], ['name' => 'ASC'])));
    }

    /**
     * Ajout ou import : { members: [{ name, phone? }] } ou { text: "Nom ; téléphone" ligne par ligne }
     * (copié d'Excel : tabulation, point-virgule ou virgule). Un téléphone déjà connu n'est pas ajouté deux fois.
     */
    #[Route('/{id}/members', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function addMembers(int $id, Request $request): JsonResponse
    {
        $partner = $this->own(Partner::class, $id);
        $in = Payload::fromRequest($request);
        $rows = [];
        foreach ($in->list('members') as $m) {
            $rows[] = [(string) $m->string('name', '', 80), $m->string('phone', null, 30)];
        }
        foreach (preg_split('/\R/', (string) $in->string('text', '', 200000)) ?: [] as $line) {
            $cells = array_map('trim', preg_split('/[\t;,]/', $line) ?: []);
            if ('' === ($cells[0] ?? '')) {
                continue;
            }
            // « Nom ; téléphone » ou « téléphone ; nom »
            if (null !== Partners::phone($cells[0]) && isset($cells[1]) && null === Partners::phone($cells[1])) {
                $cells = [$cells[1], $cells[0]];
            }
            if (\in_array(mb_strtolower($cells[0]), ['nom', 'name', 'prénom', 'prenom'], true)) {
                continue; // ligne d'en-tête
            }
            $rows[] = [mb_substr($cells[0], 0, 80), $cells[1] ?? null];
        }
        if ([] === $rows) {
            throw new BusinessRuleException(['Aucun membre à ajouter : une ligne par personne, « Nom ; téléphone ».']);
        }
        if (\count($rows) > self::MAX_MEMBERS_IMPORT) {
            throw new BusinessRuleException([sprintf('%d membres au plus par import.', self::MAX_MEMBERS_IMPORT)]);
        }
        $known = [];
        foreach ($this->em->getRepository(PartnerMember::class)->findBy(['partner' => $partner]) as $m) {
            if (null !== $m->getPhone()) {
                $known[$m->getPhone()] = true;
            }
        }
        $added = 0;
        $skipped = 0;
        foreach ($rows as [$name, $phone]) {
            $name = trim($name);
            $digits = null === $phone || '' === trim($phone) ? null : Partners::phone($phone);
            if ('' === $name || (null !== $phone && '' !== trim($phone) && null === $digits) || (null !== $digits && isset($known[$digits]))) {
                ++$skipped;
                continue;
            }
            $this->em->persist(new PartnerMember($partner, $name, $digits));
            if (null !== $digits) {
                $known[$digits] = true;
            }
            ++$added;
        }
        $this->em->flush();

        return $this->json(['added' => $added, 'skipped' => $skipped], Response::HTTP_CREATED);
    }

    /** Cartes membres à imprimer : nom, partenaire, remise et QR code (le code de la carte, lu par « Vente partenaire »). */
    #[Route('/{id}/cards', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function cards(int $id): Response
    {
        $partner = $this->own(Partner::class, $id);
        $cards = [];
        foreach ($this->em->getRepository(PartnerMember::class)->findBy(['partner' => $partner], ['name' => 'ASC']) as $m) {
            $png = (new \Endroid\QrCode\Builder\Builder(writer: new \Endroid\QrCode\Writer\PngWriter(), data: $m->getCardCode(), size: 240, margin: 8))->build()->getString();
            $cards[] = ['name' => $m->getName(), 'code' => $m->getCardCode(), 'qr' => 'data:image/png;base64,'.base64_encode($png)];
        }

        return $this->render('partners/cards.html.twig', ['cafe' => $this->cafe(), 'p' => Partners::present($partner), 'cards' => $cards]);
    }

    #[Route('/{id}/members/{memberId}', methods: ['DELETE'], requirements: ['id' => '\d+', 'memberId' => '\d+'])]
    public function deleteMember(int $id, int $memberId): JsonResponse
    {
        $partner = $this->own(Partner::class, $id);
        $member = $this->em->getRepository(PartnerMember::class)->findOneBy(['id' => $memberId, 'partner' => $partner]) ?? throw $this->createNotFoundException();
        $this->em->remove($member);
        $this->em->flush();

        return $this->json(['ok' => true]);
    }

    // --- Rapport, relevé, encaissement

    #[Route('/{id}/report', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function report(int $id, Request $request, Partners $partners): Response
    {
        $partner = $this->own(Partner::class, $id);
        $query = Payload::fromArray($request->query->all());
        $month = self::month($query->string('month'));
        $report = $partners->report($partner, $month);
        $report['toCollect'] = array_values(array_filter($partners->toCollect($this->cafe()), static fn ($r) => $r['partnerId'] === $partner->getId()))[0]['amount'] ?? 0;

        if ('html' === $query->string('format')) {
            return $this->render('partners/statement.html.twig', [
                'r' => $report,
                'cafe' => $this->cafe(),
                'monthLabel' => self::monthLabel($month),
            ]);
        }

        return $this->json($report);
    }

    /** Facture du mois payée par le partenaire : les passages facturés jusqu'à la fin de ce mois sont marqués encaissés. */
    #[Route('/{id}/settle', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function settle(int $id, Request $request): JsonResponse
    {
        $partner = $this->own(Partner::class, $id);
        $in = Payload::fromRequest($request);
        $until = self::month($in->string('month'))->modify('last day of this month');
        $on = $in->date('paidOn') ?? new \DateTimeImmutable('today');
        $uses = $this->em->createQueryBuilder()->select('u')->from(PartnerUse::class, 'u')
            ->where("u.partner = :p AND u.payment = 'monthly' AND u.settledOn IS NULL AND u.usedOn <= :until")
            ->setParameter('p', $partner)->setParameter('until', $until, 'date_immutable')->getQuery()->getResult();
        $amount = 0;
        foreach ($uses as $u) {
            $u->setSettledOn($on);
            $amount += $u->getPaid();
        }
        $this->em->flush();

        return $this->json(['settled' => \count($uses), 'amount' => $amount]);
    }

    // --- Équipe : reconnaître le client et appliquer la remise

    /** { code, lines?: [{ articleId, quantity }] } → partenaire, membre, conditions et remise calculée, sans rien enregistrer. */
    #[Route('/lookup', methods: ['POST'])]
    public function lookup(Request $request, Partners $partners): JsonResponse
    {
        $in = Payload::fromRequest($request);

        return $this->json($partners->preview($this->cafe(), $in->requiredString('code', 40), $this->lines($in), new \DateTimeImmutable()));
    }

    /** « Vente partenaire » : { code, lines, register? } → passage enregistré sur la caisse du jour. */
    #[Route('/apply', methods: ['POST'])]
    public function apply(Request $request, Partners $partners): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $user = $this->getUser();
        $use = $partners->record(
            $this->cafe(),
            $in->requiredString('code', 40),
            $this->lines($in),
            $in->string('register', null, 30) ?: 'Service',
            PartnerUse::SOURCE_SALE,
            new \DateTimeImmutable(),
            $user instanceof User ? $user : null,
        );

        return $this->json(self::use($use), Response::HTTP_CREATED);
    }

    /** Passages du jour (ou d'une date), pour l'écran de vente et Ma journée. */
    #[Route('/uses', methods: ['GET'])]
    public function uses(Request $request): JsonResponse
    {
        $day = Payload::fromArray($request->query->all())->date('date') ?? new \DateTimeImmutable('today');
        $uses = $this->em->getRepository(PartnerUse::class)->findBy(['cafe' => $this->cafe(), 'usedOn' => $day->setTime(0, 0)], ['id' => 'DESC']);

        return $this->json(['date' => $day->format('Y-m-d'), 'uses' => array_map(self::use(...), $uses)]);
    }

    /** Erreur de saisie : l'équipe annule son passage du jour ; le gérant annule n'importe lequel. */
    #[Route('/uses/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function cancelUse(int $id, Partners $partners): JsonResponse
    {
        $use = $this->own(PartnerUse::class, $id);
        if (null !== $use->getOrder()) {
            throw new BusinessRuleException(['Remise d\'une commande à table : annulez la commande dans Commandes.']);
        }
        if (null !== $use->getSettledOn()) {
            throw new BusinessRuleException(['Ce passage est déjà encaissé auprès du partenaire.']);
        }
        if (!$this->isGranted('ROLE_MANAGER') && ($use->getCreatedBy() !== $this->getUser() || $use->getUsedOn() != new \DateTimeImmutable('today'))) {
            throw new BusinessRuleException(['Seul le gérant peut annuler ce passage.']);
        }
        $partners->cancel($use);

        return $this->json(['ok' => true]);
    }

    // ---

    private function fill(Partner $p, Payload $in): void
    {
        foreach (['contactName' => 80, 'phone' => 30] as $key => $max) {
            if ($in->has($key)) {
                $v = trim((string) $in->string($key, '', $max));
                'contactName' === $key ? $p->setContactName('' === $v ? null : $v) : $p->setPhone('' === $v ? null : $v);
            }
        }
        if ($in->has('logo')) {
            $logo = $in->string('logo', null, 400000);
            if (null !== $logo && '' !== $logo && !preg_match('#^data:image/(png|jpe?g|webp);base64,[A-Za-z0-9+/=]+$#', $logo)) {
                throw new BusinessRuleException(['Logo : image PNG, JPEG ou WebP attendue.']);
            }
            $p->setLogo('' === $logo ? null : $logo);
        }
        if ($in->has('discountType') || $in->has('discountValue')) {
            $type = $in->has('discountType') ? (string) $in->string('discountType') : $p->getDiscountType();
            if (!\in_array($type, [Partner::PERCENT, Partner::FIXED], true)) {
                throw new BusinessRuleException(['Remise : en pourcentage ou en montant fixe.']);
            }
            $value = $in->has('discountValue') ? (int) $in->positiveInt('discountValue', 0) : $p->getDiscountValue();
            if ($value <= 0 || (Partner::PERCENT === $type && $value > 100)) {
                throw new BusinessRuleException([Partner::PERCENT === $type ? 'Pourcentage de remise : de 1 à 100.' : 'Montant de remise : plus de 0 DT.']);
            }
            $p->setDiscount($type, $value);
        }
        if ($in->has('scope')) {
            $scope = (string) $in->string('scope');
            $items = match ($scope) {
                'all' => [],
                'categories' => array_values(array_intersect($in->strings('scopeItems'), $this->categories())),
                'articles' => array_values(array_map(static fn (Article $a) => $a->getId(), array_filter($this->articles(), static fn (Article $a) => \in_array($a->getId(), $in->ints('scopeItems'), true)))),
                default => throw new BusinessRuleException(['Remise sur : tous les articles, des catégories ou des articles choisis.']),
            };
            if ('all' !== $scope && [] === $items) {
                throw new BusinessRuleException(['Choisissez au moins une catégorie ou un article pour la remise.']);
            }
            $p->setScope($scope, $items);
        }
        if ($in->has('days')) {
            $days = array_values(array_unique(array_filter($in->ints('days'), static fn (int $d) => $d >= 1 && $d <= 7)));
            sort($days);
            $p->setDays(7 === \count($days) ? [] : $days);
        }
        if ($in->has('startTime') || $in->has('endTime')) {
            $start = null === ($in->string('startTime') ?: null) ? null : $in->time('startTime');
            $end = null === ($in->string('endTime') ?: null) ? null : $in->time('endTime');
            if ((null === $start) !== (null === $end)) {
                throw new BusinessRuleException(['Horaires : indiquez le début et la fin, ou aucun des deux.']);
            }
            $p->setHours($start, $end);
        }
        if ($in->has('cap')) {
            $cap = $in->positiveInt('cap');
            $p->setCap(null === $cap || $cap <= 0 ? null : $cap);
        }
        if ($in->has('usesPerDay')) {
            $n = $in->positiveInt('usesPerDay');
            $p->setUsesPerDay(null === $n || $n <= 0 ? null : min($n, 50));
        }
        if ($in->has('startsOn') || $in->has('endsOn')) {
            $from = $in->has('startsOn') ? $in->date('startsOn') : $p->getStartsOn();
            $to = $in->has('endsOn') ? $in->date('endsOn') : $p->getEndsOn();
            if (null !== $from && null !== $to && $to < $from) {
                throw new BusinessRuleException(['La date de fin est avant la date de début.']);
            }
            $p->setDates($from, $to);
        }
        if ($in->has('payment')) {
            $pay = (string) $in->string('payment');
            if (!\in_array($pay, [Partner::PAY_DISCOUNTED, Partner::PAY_MONTHLY], true)) {
                throw new BusinessRuleException(['Paiement : prix remisé payé par le client, ou facturé au partenaire chaque mois.']);
            }
            $p->setPayment($pay);
        }
        if ($in->has('membersOnly')) {
            $p->setMembersOnly((bool) $in->bool('membersOnly'));
        }
    }

    /** Code du partenaire (ex. ORANGE20) : lettres et chiffres, unique dans l'établissement. Sans code donné : tiré du nom. */
    private function code(Payload $in, ?Partner $current): string
    {
        $raw = (string) $in->string('code', '', 20);
        if ('' === trim($raw)) {
            $base = strtoupper(substr(preg_replace('/[^A-Za-z0-9]/', '', iconv('UTF-8', 'ASCII//TRANSLIT', (string) $in->string('name', 'PARTENAIRE', 80)) ?: '') ?: 'PART', 0, 8));
            $raw = $base.random_int(10, 99);
        }
        $code = strtoupper(preg_replace('/\s+/', '', $raw) ?? '');
        if (!preg_match('/^[A-Z0-9-]{3,20}$/', $code)) {
            throw new BusinessRuleException(['Code partenaire : 3 à 20 lettres ou chiffres, sans espace (ex. ORANGE20).']);
        }
        $other = $this->em->getRepository(Partner::class)->findOneBy(['cafe' => $this->cafe(), 'code' => $code]);
        if (null !== $other && $other !== $current) {
            throw new BusinessRuleException([sprintf('Le code %s est déjà pris par %s.', $code, $other->getName())]);
        }

        return $code;
    }

    /** @return list<array{article: ?Article, label: string, quantity: int, unitPrice: int}> */
    private function lines(Payload $in): array
    {
        $lines = [];
        $seen = [];
        foreach ($in->list('lines') as $l) {
            $quantity = (int) $l->positiveInt('quantity', 0);
            if ($quantity <= 0) {
                continue;
            }
            if ($quantity > 1000) {
                throw new BusinessRuleException(['Quantité trop grande.']);
            }
            $article = $this->own(Article::class, $l->int('articleId'));
            if (isset($seen[$article->getId()])) {
                throw new BusinessRuleException([sprintf('« %s » apparaît deux fois.', $article->getName())]);
            }
            $seen[$article->getId()] = true;
            $lines[] = ['article' => $article, 'label' => $article->getName(), 'quantity' => $quantity, 'unitPrice' => \App\Service\Menu\TimedPrices::price($article)];
        }

        return $lines;
    }

    /** @return list<Article> articles vendus (prix de vente connu) */
    private function articles(): array
    {
        return array_values(array_filter(
            $this->em->getRepository(Article::class)->findBy(['cafe' => $this->cafe()], ['category' => 'ASC', 'name' => 'ASC']),
            static fn (Article $a) => $a->getSalePrice() > 0,
        ));
    }

    /** @return list<string> */
    private function categories(): array
    {
        $c = array_values(array_unique(array_filter(array_map(static fn (Article $a) => $a->getCategory(), $this->articles()))));
        sort($c);

        return $c;
    }

    /** @return array<int, int> */
    private function counts(string $dql): array
    {
        $out = [];
        foreach ($this->em->createQuery($dql)->setParameter('cafe', $this->cafe())->getArrayResult() as $r) {
            $out[(int) $r['p']] = (int) $r['n'];
        }

        return $out;
    }

    /** @return array<string, mixed> */
    private static function member(PartnerMember $m): array
    {
        return ['id' => $m->getId(), 'name' => $m->getName(), 'phone' => $m->getPhone(), 'cardCode' => $m->getCardCode()];
    }

    /** @return array<string, mixed> */
    private static function use(PartnerUse $u): array
    {
        return [
            'id' => $u->getId(),
            'partner' => $u->getPartner()->getName(),
            'partnerId' => $u->getPartner()->getId(),
            'label' => Partners::label($u->getPartner()),
            'member' => $u->getMember()?->getName(),
            'date' => $u->getUsedOn()->format('Y-m-d'),
            'at' => $u->getCreatedAt()->format(\DATE_ATOM),
            'register' => $u->getRegister(),
            'source' => $u->getSource(),
            'normal' => $u->getNormalTotal(),
            'discount' => $u->getDiscount(),
            'paid' => $u->getPaid(),
            'payment' => $u->getPayment(),
            'lines' => $u->getLines(),
            'by' => $u->getCreatedBy()?->getDisplayName(),
        ];
    }

    private static function month(?string $raw): \DateTimeImmutable
    {
        if (null !== $raw && preg_match('/^\d{4}-(0[1-9]|1[0-2])$/', $raw)) {
            return new \DateTimeImmutable($raw.'-01');
        }

        return new \DateTimeImmutable('first day of this month midnight');
    }

    private static function monthLabel(\DateTimeImmutable $m): string
    {
        $names = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

        return $names[(int) $m->format('n') - 1].' '.$m->format('Y');
    }
}
