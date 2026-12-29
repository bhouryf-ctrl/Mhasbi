<?php

namespace App\Service\Register;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\RegisterTicket;
use App\Exception\BusinessRuleException;
use App\Service\Menu\ArticleOptions;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Ticket de caisse passé au bar ou en cuisine : il rejoint les commandes des tables sur l'écran de préparation.
 * La vente et le stock sont déjà comptés à l'encaissement : rien ne change ici.
 *
 * @phpstan-type Dish array{label: string, detail: string, quantity: int, stations: list<string>, parts: array<string, string>, ready: list<string>}
 */
final class TillPreparation
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** Un second appui ne l'envoie pas deux fois. */
    public function send(RegisterTicket $ticket): void
    {
        $this->locked($ticket, function (RegisterTicket $t): void {
            if (null !== $t->getPreparation()) {
                return;
            }
            if ([] === $dishes = $this->dishes($t)) {
                throw new BusinessRuleException(['Rien à préparer sur ce ticket.']);
            }
            $t->setPreparation(['at' => (new \DateTimeImmutable())->format(\DATE_ATOM), 'lines' => $dishes]);
        });
    }

    /** « C'est prêt », ou retour en arrière : un plat, ceux d'un poste, ou tout. */
    public function markReady(RegisterTicket $ticket, ?string $station, bool $ready, ?int $line): void
    {
        $this->locked($ticket, static function (RegisterTicket $t) use ($station, $ready, $line): void {
            $prep = $t->getPreparation() ?? throw new BusinessRuleException(['Ce ticket n\'est pas en préparation.']);
            foreach ($prep['lines'] as $i => $dish) {
                if (null !== $line && $line !== $i) {
                    continue;
                }
                $done = null === $station ? $dish['stations'] : array_values(array_intersect($dish['stations'], [$station]));
                $prep['lines'][$i]['ready'] = array_values($ready ? array_unique([...$dish['ready'], ...$done]) : array_diff($dish['ready'], $done));
            }
            $t->setPreparation($prep);
        });
    }

    /** @return list<RegisterTicket> tickets du jour où il reste à préparer, le plus ancien d'abord */
    public function waiting(Cafe $cafe, ?string $station): array
    {
        $tickets = $this->em->createQueryBuilder()->select('t')->from(RegisterTicket::class, 't')
            ->where('t.cafe = :cafe AND t.businessDate = :day AND t.status = :paid AND t.preparation IS NOT NULL')
            ->setParameter('cafe', $cafe)->setParameter('day', $cafe->businessDay(), 'date_immutable')->setParameter('paid', RegisterTicket::PAID)
            ->orderBy('t.id')->getQuery()->getResult();
        $left = static fn (array $dish): array => array_diff(null === $station ? $dish['stations'] : array_intersect($dish['stations'], [$station]), $dish['ready']);
        $tickets = array_values(array_filter($tickets, static fn (RegisterTicket $t) => [] !== array_filter($t->getPreparation()['lines'], static fn (array $d) => [] !== $left($d))));
        usort($tickets, static fn (RegisterTicket $a, RegisterTicket $b) => self::sentAt($a) <=> self::sentAt($b));

        return $tickets;
    }

    public static function sentAt(RegisterTicket $ticket): ?\DateTimeImmutable
    {
        return null === $ticket->getPreparation() ? null : new \DateTimeImmutable($ticket->getPreparation()['at']);
    }

    /** @return array<string, mixed> même forme qu'une commande de table (Presenter::kitchenOrder) */
    public static function view(RegisterTicket $t, ?string $station): array
    {
        $show = static fn (int $id, array $dish, ?string $at) => ['id' => $id, 'label' => $dish['label'], 'quantity' => $dish['quantity'],
            'detail' => null === $at || [] === $dish['parts'] ? $dish['detail'] : ($dish['parts'][$at] ?? ''),
            'station' => $at ?? $dish['stations'][0],
            'ready' => [] === array_diff(null === $at ? $dish['stations'] : [$at], $dish['ready'])];
        $lines = [];
        foreach ($t->getPreparation()['lines'] ?? [] as $i => $dish) {
            if (null === $station || \in_array($station, $dish['stations'], true)) {
                $lines[] = $show($i, $dish, $station) + (null === $station && \count($dish['stations']) > 1 ? ['places' => array_map(static fn (string $s) => $show($i, $dish, $s), $dish['stations'])] : []);
            }
        }

        return ['id' => $t->getId(), 'till' => true, 'ticketNumber' => (string) $t->getTicketNumber(), 'table' => 'Caisse', 'note' => null, 'wantedAt' => null, 'takenBy' => $t->getSellerName(),
            'validatedAt' => $t->getPreparation()['at'] ?? null, 'paid' => true, 'lines' => $lines, 'changes' => []];
    }

    /** @return list<Dish> */
    private function dishes(RegisterTicket $ticket): array
    {
        $ids = array_values(array_unique(array_filter(array_column($ticket->getLines(), 'articleId'))));
        $articles = [];
        foreach ([] === $ids ? [] : $this->em->getRepository(Article::class)->findBy(['id' => $ids, 'cafe' => $ticket->getCafe()]) as $a) {
            $articles[$a->getId()] = $a;
        }
        $out = [];
        foreach ($ticket->getLines() as $line) {
            $article = $articles[$line['articleId'] ?? 0] ?? null;
            $parts = [];
            foreach ($line['parts'] ?? [] as $p) {
                $parts[$p['station']] = implode(', ', array_filter([$parts[$p['station']] ?? '', $p['label']]));
            }
            unset($parts[ArticleOptions::NONE]);
            $stations = [] !== ($line['parts'] ?? []) ? array_keys($parts) : (null === $article ? [] : array_values(array_diff([ArticleOptions::station($article)], [ArticleOptions::NONE])));
            if ([] === $stations) {
                continue;
            }
            // Le ticket écrit « Escalope · Saignant » : le choix passe sous le nom, comme pour une table
            [$label, $detail] = explode(' · ', $line['label'], 2) + [1 => ''];
            $out[] = ['label' => $label, 'detail' => $detail, 'quantity' => $line['quantity'], 'stations' => $stations, 'parts' => $parts, 'ready' => []];
        }

        return $out;
    }

    /** Le bar et la cuisine cochent parfois en même temps : chacun repart du dernier état. */
    private function locked(RegisterTicket $ticket, callable $change): void
    {
        $this->em->wrapInTransaction(function () use ($ticket, $change): void {
            $this->em->refresh($ticket, LockMode::PESSIMISTIC_WRITE);
            if (!$ticket->isPaid()) {
                throw new BusinessRuleException(['Ce ticket est annulé.']);
            }
            $change($ticket);
        });
    }
}
