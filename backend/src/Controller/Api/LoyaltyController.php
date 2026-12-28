<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\LoyaltyMember;
use App\Entity\LoyaltyMove;
use App\Exception\BusinessRuleException;
use App\Service\Loyalty\Loyalty;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/** Carte de fidélité : le propriétaire et le gérant règlent et suivent ; l'équipe retrouve un client en encaissant. */
#[Route('/api/loyalty')]
final class LoyaltyController extends ApiController
{
    private const SHOWN = 200;
    private const MAX_GOAL = ['visits' => 100, 'amount' => 10_000_000];

    /** Réglage, chiffres du mois et clients, le dernier venu d'abord. ?q= : par nom ou numéro. */
    #[Route('', methods: ['GET'])]
    public function index(Request $request, Loyalty $loyalty): JsonResponse
    {
        $cafe = $this->cafe();
        $month = new \DateTimeImmutable('first day of this month midnight');
        $figures = $loyalty->counted()->join('m.member', 'c')->andWhere('c.cafe = :cafe AND m.createdAt >= :from')
            ->select("SUM(CASE WHEN m.kind = 'earn' THEN m.visits ELSE 0 END) AS visits", "SUM(CASE WHEN m.kind = 'earn' THEN m.amount ELSE 0 END) AS amount",
                "SUM(CASE WHEN m.kind = 'gift' THEN 1 ELSE 0 END) AS gifts", 'SUM(m.giftValue) AS giftValue')
            ->setParameter('cafe', $cafe)->setParameter('from', $month)->getQuery()->getSingleResult();
        $query = $this->em->createQueryBuilder()->select('c', 'MAX(m.createdAt) AS HIDDEN last', 'MAX(m.createdAt) AS lastAt')
            ->from(LoyaltyMember::class, 'c')->leftJoin(LoyaltyMove::class, 'm', 'WITH', 'm.member = c')
            ->where('c.cafe = :cafe')->setParameter('cafe', $cafe)->groupBy('c.id')->orderBy('last', 'DESC')->addOrderBy('c.id', 'DESC')->setMaxResults(self::SHOWN);
        $q = trim((string) $request->query->get('q'));
        if ('' !== $q) {
            $digits = preg_replace('/[^0-9]/', '', $q);
            $query->andWhere('LOWER(c.name) LIKE :q'.('' === $digits ? '' : ' OR c.phone LIKE :p'))->setParameter('q', '%'.addcslashes(mb_strtolower($q), '%_\\').'%');
            '' === $digits ?: $query->setParameter('p', '%'.$digits.'%');
        }
        $rows = $query->getQuery()->getResult();
        $balances = [] === $rows ? [] : $loyalty->balances(array_column($rows, 0));

        return $this->json([
            'program' => $cafe->getLoyaltyProgram(),
            'members' => $this->em->getRepository(LoyaltyMember::class)->count(['cafe' => $cafe]),
            'month' => array_map('intval', $figures),
            'list' => array_map(static fn (array $r) => ['id' => $r[0]->getId(), 'name' => $r[0]->getName(), 'phone' => $r[0]->getPhone(), 'lastAt' => null === $r['lastAt'] ? null : (new \DateTimeImmutable($r['lastAt']))->format(\DATE_ATOM)]
                + $loyalty->progress($cafe, $balances[$r[0]->getId()]), $rows),
        ]);
    }

    /** Réglage : { active, mode: "visits"|"amount", goal, maxPrice? } ; maxPrice vide : n'importe quel article. */
    #[Route('/program', methods: ['PUT'])]
    public function program(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $mode = (string) $in->string('mode', 'visits', 10);
        if (!isset(self::MAX_GOAL[$mode])) {
            throw new BusinessRuleException(['Choisissez : un nombre de visites, ou un montant dépensé.']);
        }
        $goal = (int) $in->int('goal', 0);
        if ($goal < ('visits' === $mode ? 2 : 1000) || $goal > self::MAX_GOAL[$mode]) {
            throw new BusinessRuleException(['visits' === $mode ? 'Nombre de visites : de 2 à 100.' : 'Montant dépensé : de 1 à 10 000 DT.']);
        }
        $max = $in->isNull('maxPrice') ? null : $in->positiveInt('maxPrice');
        $this->cafe()->setLoyaltyProgram((bool) $in->bool('active', true), $mode, $goal, 0 === $max ? null : $max);
        $this->em->flush();

        return $this->json($this->cafe()->getLoyaltyProgram());
    }

    /** Client reconnu à son numéro, au moment d'encaisser ; inconnu : sa carte s'ouvre avec ce premier passage. */
    #[Route('/member', methods: ['GET'])]
    public function member(Request $request, Loyalty $loyalty): JsonResponse
    {
        if (!$loyalty->isOn($this->cafe())) {
            throw new BusinessRuleException(['La fidélité n\'est pas ouverte.']);
        }
        $phone = Loyalty::phone((string) $request->query->get('phone'));
        if (null === $phone) {
            throw new BusinessRuleException(['Numéro de téléphone : 8 chiffres au moins.']);
        }

        return $this->json($loyalty->status($this->cafe(), $phone));
    }

    /** Derniers passages et cadeaux d'un client. */
    #[Route('/members/{id}', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function show(int $id, Loyalty $loyalty): JsonResponse
    {
        $member = $this->own(LoyaltyMember::class, $id);
        $moves = $loyalty->counted()->select('m')->andWhere('m.member = :member')->setParameter('member', $member)->orderBy('m.id', 'DESC')->setMaxResults(50)->getQuery()->getResult();

        return $this->json($loyalty->status($this->cafe(), $member->getPhone()) + ['id' => $id, 'since' => $member->getCreatedAt()->format(\DATE_ATOM), 'moves' => array_map(static fn (LoyaltyMove $m) => [
            'at' => $m->getCreatedAt()->format(\DATE_ATOM), 'kind' => $m->getKind(), 'visits' => $m->getVisits(), 'amount' => $m->getAmount(),
            'gift' => $m->getGiftLabel(), 'giftValue' => $m->getGiftValue(), 'by' => $m->getCreatedBy()?->getDisplayName(),
        ], $moves)]);
    }

    /** Le client ne veut plus de carte : son nom, son numéro et ses passages sont effacés ; les ventes restent. */
    #[Route('/members/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function delete(int $id): JsonResponse
    {
        $this->em->remove($this->own(LoyaltyMember::class, $id));
        $this->em->flush();

        return $this->json(['ok' => true]);
    }
}
