<?php

namespace App\Service\Document;

use App\Entity\Article;
use App\Entity\ArticleAlias;
use App\Entity\CashClosure;
use App\Entity\SaleLine;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Repository\ArticleAliasRepository;
use App\Service\Partners\Partners;
use App\Service\Register\ServiceDrawer;
use App\Service\Text;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Établissement qui a déjà sa caisse : il compte ses ventes dans Mhasbi, puis le ticket final de sa caisse vérifie
 * ce comptage, article par article.
 *
 * Le ticket qui vérifie ne porte aucun montant de vente (voir CashClosure::$ticketCheck) : les ventes restent celles
 * du comptage, au besoin corrigées d'après le ticket. Elles ne sont donc jamais comptées deux fois.
 */
final class TicketCheck
{
    public const COUNT = 'count';
    public const TICKET = 'ticket';

    /** Service d'un ticket qui couvre toute la journée */
    public const WHOLE_DAY = 'Journée';

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ClosureValidator $validator,
        private readonly ArticleAliasRepository $aliases,
        private readonly Partners $partners,
        private readonly ServiceDrawer $drawer,
    ) {
    }

    /**
     * Comptages du jour que ce ticket vérifie : tous s'il couvre la journée, sinon celui du même service.
     *
     * @return list<CashClosure>
     */
    public function counts(CashClosure $ticket): array
    {
        $day = $ticket->getBusinessDate();
        if (null === $day) {
            return [];
        }

        return array_values(array_filter(
            $this->em->getRepository(CashClosure::class)->findBy(['cafe' => $ticket->getCafe(), 'businessDate' => $day], ['id' => 'ASC']),
            static fn (CashClosure $c) => $c !== $ticket && $c->isCount() && self::covers($ticket, $c),
        ));
    }

    private static function covers(CashClosure $ticket, CashClosure $count): bool
    {
        return 'ticket' === $ticket->getCafe()->getSalesMode()
            || Text::key($ticket->getRegister()) === Text::key(self::WHOLE_DAY)
            || Text::key($ticket->getRegister()) === Text::key($count->getRegister());
    }

    /**
     * Un ticket lu, corrigé ou déplacé d'un jour : il vérifie les comptages s'il y en a, sinon il est la vente.
     */
    public function settle(CashClosure $ticket): void
    {
        if (DocumentStatus::ToVerify !== $ticket->getStatus() || (!$ticket->isTicket() && !$ticket->isCheck())) {
            return;
        }
        $counted = [] !== $this->counts($ticket);
        if ($counted && !$ticket->isCheck()) {
            $this->setAside($ticket);
        } elseif (!$counted && $ticket->isCheck()) {
            $this->restore($ticket);
        }
    }

    /** Un comptage arrive ou disparaît : les tickets du jour encore à vérifier changent de rôle. */
    public function settleDay(\App\Entity\Cafe $cafe, ?\DateTimeImmutable $day): void
    {
        if (null === $day) {
            return;
        }
        foreach ($this->em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day, 'status' => DocumentStatus::ToVerify]) as $c) {
            $this->settle($c);
        }
    }

    /** Le ticket du jour est déjà enregistré comme vente : un comptage en plus compterait la journée deux fois. */
    public function assertNotSold(CashClosure $count): void
    {
        foreach ($this->em->getRepository(CashClosure::class)->findBy(['cafe' => $count->getCafe(), 'businessDate' => $count->getBusinessDate(), 'status' => DocumentStatus::Validated]) as $c) {
            if (!$c->isCheck() && $c->isTicket() && self::covers($c, $count)) {
                throw new BusinessRuleException([sprintf('Le ticket de caisse du %s est déjà enregistré dans les ventes. Pour compter à la place, annulez d\'abord ce ticket.', $count->getBusinessDate()?->format('d/m/Y'))]);
            }
        }
    }

    /** Le ticket sort des ventes : ses montants sont gardés à part. */
    public function setAside(CashClosure $ticket): void
    {
        $ticket->setTicketCheck([
            'state' => 'pending', 'total' => $ticket->getTotalCollected(), 'cash' => $ticket->getCashAmount(), 'card' => $ticket->getCardAmount(),
            'lines' => $ticket->isTotalOnly() ? [] : array_values($ticket->getLines()->map(static fn (SaleLine $l) => [
                'label' => $l->getLabel(), 'quantity' => $l->getQuantity(), 'amount' => $l->getAmount(), 'articleId' => $l->getArticle()?->getId(), 'confidence' => $l->getConfidence(),
            ])->toArray()),
        ]);
        $ticket->clearLines();
        $ticket->setAmounts(null);
    }

    /** Plus aucun comptage ce jour-là : le ticket redevient une vente à vérifier. */
    public function restore(CashClosure $ticket): void
    {
        $view = $this->view($ticket);
        $ticket->setTicketCheck(null);
        $ticket->setAmounts($view->getTotalCollected(), $view->getCashAmount(), $view->getCardAmount());
        foreach ($view->getLines()->toArray() as $line) {
            $ticket->addLine($line);
        }
    }

    /** Le ticket tel qu'il a été lu, pour l'afficher et le contrôler ; jamais enregistré. */
    public function view(CashClosure $ticket): CashClosure
    {
        $check = $ticket->getTicketCheck() ?? [];
        $articles = $this->articles($ticket, array_column($check['lines'] ?? [], 'articleId'));
        $view = $ticket->detachedCopy();
        $view->setAmounts($check['total'] ?? null, $check['cash'] ?? null, $check['card'] ?? null);
        foreach ($check['lines'] ?? [] as $l) {
            $view->addLine((new SaleLine($l['label'], $l['quantity'], $l['amount'], $l['confidence'] ?? []))->setArticle($articles[$l['articleId'] ?? 0] ?? null));
        }

        return $view;
    }

    /** « EXP » du ticket est l'article « Express » : retenu pour les prochains tickets. */
    public function link(CashClosure $ticket, string $label, ?Article $article): void
    {
        $this->assertPending($ticket);
        $check = $ticket->getTicketCheck();
        $found = false;
        foreach ($check['lines'] as $i => $l) {
            if (Text::key($l['label']) === Text::key($label)) {
                $check['lines'][$i]['articleId'] = $article?->getId();
                $found = true;
            }
        }
        if (!$found) {
            throw new BusinessRuleException(['Cette ligne n\'est plus sur le ticket : rechargez la page.']);
        }
        $ticket->setTicketCheck($check);
        if (null !== $article) {
            $this->learn($ticket, $label, $article);
        }
    }

    /**
     * Le comptage et le ticket côte à côte. Une fois la vérification finie, ce qui a été comparé ce jour-là.
     *
     * rows : state = same, quantity, amount (même quantité, autre montant), onlyTicket, onlyCount, unknown (nom du ticket à relier).
     *
     * @return array<string, mixed>
     */
    public function compare(CashClosure $ticket): array
    {
        $check = $ticket->getTicketCheck() ?? throw new BusinessRuleException(['Ce ticket est enregistré comme une vente : il n\'y a pas de comptage à vérifier.']);
        if ('pending' !== $check['state']) {
            return $check['result'];
        }
        $counts = $this->counts($ticket);
        $rows = [];
        foreach ($counts as $c) {
            foreach ($c->getLines() as $l) {
                $key = null === $l->getArticle() ? 'l'.Text::key($l->getLabel()) : 'a'.$l->getArticle()->getId();
                $rows[$key] ??= self::row($l->getArticle()?->getId(), $l->getArticle()?->getName() ?? $l->getLabel());
                $rows[$key]['counted'] = self::plus($rows[$key]['counted'], $l->getQuantity(), $l->getAmount());
            }
        }
        foreach ($this->view($ticket)->getLines() as $l) {
            $article = $l->getArticle();
            $key = null === $article ? 'l'.Text::key($l->getLabel()) : 'a'.$article->getId();
            $rows[$key] ??= self::row($article?->getId(), $article?->getName() ?? $l->getLabel());
            if (!\in_array($l->getLabel(), $rows[$key]['labels'], true)) {
                $rows[$key]['labels'][] = $l->getLabel();
            }
            $rows[$key]['ticket'] = self::plus($rows[$key]['ticket'], $l->getQuantity(), $l->getAmount());
        }
        foreach ($rows as &$r) {
            $r['state'] = match (true) {
                null === $r['articleId'] && null === $r['counted'] => 'unknown',
                null === $r['ticket'] => 'onlyCount',
                null === $r['counted'] => 'onlyTicket',
                $r['ticket']['quantity'] !== $r['counted']['quantity'] => 'quantity',
                null !== $r['ticket']['amount'] && null !== $r['counted']['amount'] && abs($r['ticket']['amount'] - $r['counted']['amount']) > 10 => 'amount',
                default => 'same',
            };
        }
        unset($r);
        $order = array_flip(['unknown', 'quantity', 'onlyTicket', 'onlyCount', 'amount', 'same']);
        // Un ticket sans détail ne dit rien des articles : seuls les totaux se comparent
        $detailed = [] !== $check['lines'];
        $rows = $detailed ? array_values($rows) : [];
        usort($rows, static fn (array $a, array $b) => [$order[$a['state']], mb_strtolower($a['name'])] <=> [$order[$b['state']], mb_strtolower($b['name'])]);
        $counted = (int) array_sum(array_map(static fn (CashClosure $c) => $c->getTotalCollected() ?? 0, $counts));
        $total = $check['total'] ?? ($detailed && !\in_array(null, array_column($check['lines'], 'amount'), true) ? array_sum(array_column($check['lines'], 'amount')) : null);
        $states = array_count_values(array_column($rows, 'state'));
        $unknown = $states['unknown'] ?? 0;
        $different = \count($rows) - ($states['same'] ?? 0);

        return [
            'services' => array_map(static fn (CashClosure $c) => ['closureId' => $c->getId(), 'label' => $c->getRegister(), 'total' => $c->getTotalCollected() ?? 0, 'by' => $c->getRecordedBy()?->getDisplayName()], $counts),
            'countedTotal' => $counted, 'ticketTotal' => $total, 'gap' => null === $total ? null : $total - $counted,
            'countedCard' => (int) array_sum(array_map(static fn (CashClosure $c) => $c->getCardAmount() ?? 0, $counts)), 'ticketCard' => $check['card'],
            'detailed' => $detailed, 'rows' => $rows, 'different' => $different, 'unknown' => $unknown,
            'match' => null !== $total && abs($total - $counted) <= 10 && 0 === $different,
            'kept' => null, 'keptAt' => null, 'keptBy' => null,
        ];
    }

    /**
     * Fin de la vérification : on garde le comptage tel quel, ou on le corrige d'après le ticket.
     * Dans les deux cas les comptages sont validés, et le ticket reste joint à la journée avec ce qui a été comparé.
     */
    public function keep(CashClosure $ticket, string $which, ?User $by): void
    {
        $this->assertPending($ticket);
        $result = $this->compare($ticket);
        $counts = $this->counts($ticket);
        if ([] === $counts) {
            throw new BusinessRuleException(['Le comptage de ce jour n\'existe plus : rechargez la page.']);
        }
        if (self::TICKET === $which) {
            if (!$result['detailed']) {
                throw new BusinessRuleException(['Ce ticket ne donne que le total : corrigez les quantités dans le comptage.']);
            }
            $this->correct($ticket, $counts);
        } else {
            foreach ($counts as $c) {
                if (!$c->isValidated()) {
                    $this->validator->validate($c);
                }
            }
        }
        foreach ($this->view($ticket)->getLines() as $l) {
            if (null !== $l->getArticle()) {
                $this->learn($ticket, $l->getLabel(), $l->getArticle());
            }
        }
        $ticket->setTicketCheck([
            'state' => $which,
            'result' => ['kept' => $which, 'keptAt' => (new \DateTimeImmutable())->format(\DATE_ATOM), 'keptBy' => $by?->getDisplayName()] + $result,
        ] + $ticket->getTicketCheck());
        $ticket->setStatus(DocumentStatus::Validated);
        $this->em->flush();
        foreach ($counts as $c) {
            $this->drawer->sync($c->getCountedWith() ?? $c);
        }
        $this->em->flush();
    }

    /** Vérification à refaire : les ventes, elles, ne bougent pas. */
    public function reopen(CashClosure $ticket): void
    {
        $check = $ticket->getTicketCheck();
        unset($check['result']);
        $ticket->setTicketCheck(['state' => 'pending'] + $check);
        $ticket->setStatus(DocumentStatus::ToVerify);
        $this->settle($ticket);
    }

    /**
     * Les comptages prennent les quantités et les montants du ticket. Chaque service garde ses ventes et son tiroir :
     * la différence va au dernier service où l'article a été compté, ou au dernier de la journée.
     *
     * @param non-empty-list<CashClosure> $counts
     */
    private function correct(CashClosure $ticket, array $counts): void
    {
        $view = $this->view($ticket);
        $wanted = [];
        foreach ($view->getLines() as $l) {
            $key = $l->getArticle()?->getId() ?? 'l'.Text::key($l->getLabel());
            $wanted[$key] ??= ['article' => $l->getArticle(), 'label' => $l->getArticle()?->getName() ?? $l->getLabel(), 'quantity' => 0, 'amount' => 0];
            $wanted[$key]['quantity'] += max(0, $l->getQuantity());
            $wanted[$key]['amount'] = null === $l->getAmount() || null === $wanted[$key]['amount'] ? null : $wanted[$key]['amount'] + $l->getAmount();
        }
        $held = [];
        $prices = [];
        foreach ($counts as $i => $c) {
            foreach ($c->getLines() as $l) {
                $key = $l->getArticle()?->getId() ?? 'l'.Text::key($l->getLabel());
                $held[$key][$i] = ($held[$key][$i] ?? 0) + $l->getQuantity();
                if ($l->getQuantity() > 0 && null !== $l->getAmount()) {
                    $prices[$key] = intdiv($l->getAmount(), $l->getQuantity());
                }
            }
        }
        $last = \count($counts) - 1;
        $lines = array_fill(0, \count($counts), []);
        foreach ($wanted as $key => $w) {
            if (0 === $w['quantity']) {
                continue;
            }
            $by = $held[$key] ?? [$last => 0];
            $left = $w['quantity'] - array_sum($by);
            foreach (array_reverse(array_keys($by)) as $i) {
                $change = max(-$by[$i], $left);
                $by[$i] += $change;
                $left -= $change;
            }
            $by = array_filter($by, static fn (int $q) => $q > 0);
            $amount = $w['amount'] ?? $w['quantity'] * ($prices[$key] ?? $w['article']?->getSalePrice() ?? 0);
            $given = 0;
            foreach ($by as $i => $q) {
                $part = $i === array_key_last($by) ? $amount - $given : (int) round($amount * $q / $w['quantity']);
                $given += $part;
                $lines[$i][] = (new SaleLine($w['label'], $q, $part))->setArticle($w['article']);
            }
        }
        foreach ($counts as $i => $c) {
            if ([] === $lines[$i]) {
                throw new BusinessRuleException([sprintf('D\'après le ticket, il ne resterait aucune vente dans « %s ». Corrigez ce comptage à la main, ou supprimez-le.', $c->getRegister())]);
            }
        }

        $sum = static fn (array $ls): int => (int) array_sum(array_map(static fn (SaleLine $l) => $l->getAmount() ?? 0, $ls));
        $totals = self::spread(array_map($sum, $lines), $view->getTotalCollected());
        $cards = self::spread(array_map(static fn (CashClosure $c) => $c->getCardAmount() ?? 0, $counts), $view->getCardAmount());
        // Espèces imprimées sur le ticket ; sinon tout ce qui n'est pas payé par carte
        $cashes = self::spread(array_map(static fn (int $t, int $card) => max(0, $t - $card), $totals, $cards), $view->getCashAmount());
        foreach ($counts as $i => $c) {
            if ($c->isValidated()) {
                $this->validator->reopen($c);
            }
            $c->clearLines();
            $this->em->flush();
            foreach ($lines[$i] as $line) {
                $c->addLine($line);
            }
            $c->setAmounts($totals[$i], $cashes[$i], $cards[$i]);
            $this->partners->syncClosure($c);
            $this->validator->validate($c);
        }

        // Les articles créés à cette occasion : le ticket les reconnaît aussi, s'il faut refaire la comparaison
        $new = [];
        foreach ($counts as $c) {
            foreach ($c->getLines() as $l) {
                if (null !== $l->getArticle()) {
                    $new[Text::key($l->getLabel())] = $l->getArticle()->getId();
                }
            }
        }
        $check = $ticket->getTicketCheck();
        foreach ($check['lines'] as $i => $l) {
            $check['lines'][$i]['articleId'] ??= $new[Text::key($l['label'])] ?? null;
        }
        $ticket->setTicketCheck($check);
    }

    /**
     * Montants par service ramenés au montant du ticket : la différence va au dernier service, puis au précédent s'il n'en a pas assez.
     *
     * @param list<int> $amounts
     *
     * @return list<int>
     */
    private static function spread(array $amounts, ?int $target): array
    {
        $left = null === $target ? 0 : $target - (int) array_sum($amounts);
        for ($i = \count($amounts) - 1; $i >= 0; --$i) {
            $change = max(-$amounts[$i], $left);
            $amounts[$i] += $change;
            $left -= $change;
        }

        return $amounts;
    }

    private function learn(CashClosure $ticket, string $label, Article $article): void
    {
        if (Text::key($label) === Text::key($article->getName())) {
            return;
        }
        $alias = $this->aliases->findFor($ticket->getCafe(), $label);
        null === $alias ? $this->em->persist(new ArticleAlias($label, $article)) : $alias->setArticle($article);
        $this->em->flush();
    }

    private function assertPending(CashClosure $ticket): void
    {
        if (!$ticket->isCheck() || DocumentStatus::ToVerify !== $ticket->getStatus()) {
            throw new BusinessRuleException(['Ce ticket est déjà vérifié : rouvrez-le pour refaire la comparaison.']);
        }
    }

    /**
     * @param list<?int> $ids
     *
     * @return array<int, Article>
     */
    private function articles(CashClosure $ticket, array $ids): array
    {
        $ids = array_values(array_unique(array_filter($ids)));
        $out = [];
        foreach ([] === $ids ? [] : $this->em->getRepository(Article::class)->findBy(['cafe' => $ticket->getCafe(), 'id' => $ids]) as $a) {
            $out[$a->getId()] = $a;
        }

        return $out;
    }

    /** @return array<string, mixed> */
    private static function row(?int $articleId, string $name): array
    {
        return ['articleId' => $articleId, 'name' => $name, 'labels' => [], 'counted' => null, 'ticket' => null, 'state' => 'same'];
    }

    /**
     * @param ?array{quantity: int, amount: ?int} $sum
     *
     * @return array{quantity: int, amount: ?int}
     */
    private static function plus(?array $sum, int $quantity, ?int $amount): array
    {
        return ['quantity' => ($sum['quantity'] ?? 0) + $quantity, 'amount' => null === $amount || (null !== $sum && null === $sum['amount']) ? null : ($sum['amount'] ?? 0) + $amount];
    }
}
