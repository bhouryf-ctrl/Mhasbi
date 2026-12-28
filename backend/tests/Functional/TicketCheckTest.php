<?php

namespace App\Tests\Functional;

use App\Entity\User;
use App\Service\Reading\ClosureReading;
use App\Service\Reading\DocumentReader;
use App\Service\Reading\ReadField;

/** Café qui a déjà sa caisse : il compte ses ventes, puis le ticket final de la caisse vérifie le comptage. */
final class TicketCheckTest extends ApiTestCase
{
    private User $owner;
    /** @var array<string, int> */
    private array $articles;
    private string $day;
    private ?ClosureReading $next = null;
    private bool $readerSet = false;
    private int $photosRead = 0;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Café à caisse');
        $this->loginAs($this->owner);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_000]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 2_000]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'ticket']);
        self::assertResponseIsSuccessful();
        $this->day = $this->api('GET', '/api/day/finish')['date'];
        $this->client->disableReboot();
    }

    /** @param array<string, int> $quantities */
    private function counting(string $service, array $quantities, array $more = []): array
    {
        return $this->api('POST', '/api/closures/count', ['register' => $service, 'businessDate' => $this->day, 'lines' => array_map(
            fn (string $name, int $q) => ['articleId' => $this->articles[$name], 'quantity' => $q], array_keys($quantities), $quantities,
        )] + $more);
    }

    /**
     * Ticket photographié, lu par un faux service.
     *
     * @param list<array{0: string, 1: int, 2: ?int}> $lines libellé, quantité, montant en millimes
     */
    private function ticket(array $lines, ?int $total, array $read = [], string $register = 'Journée', ?string $day = null): array
    {
        $reading = new ClosureReading(
            businessDate: new ReadField($read['date'] ?? $this->day, 0.99),
            totalCollected: null === $total ? null : new ReadField($total, $read['sure'] ?? 0.99),
            cashAmount: isset($read['cash']) ? new ReadField($read['cash'], 0.99) : null,
            cardAmount: isset($read['card']) ? new ReadField($read['card'], 0.99) : null,
            lines: array_map(static fn (array $l) => ['label' => $l[0], 'quantity' => $l[1], 'amount' => $l[2], 'confidence' => 0.98], $lines),
            ticketNumber: isset($read['number']) ? new ReadField($read['number'], 0.99) : null,
            printedAt: isset($read['time']) ? new ReadField($read['time'], 0.99) : null,
            inputTokens: 3_000, outputTokens: 1_200, gaps: $read['gaps'] ?? [],
        );
        $this->next = $reading;
        if (!$this->readerSet) {
            $reader = $this->createStub(DocumentReader::class);
            $reader->method('readClosure')->willReturnCallback(function (array $images) {
                $this->photosRead = \count($images);

                return $this->next;
            });
            static::getContainer()->set(DocumentReader::class, $reader);
            $this->readerSet = true;
        }

        return $this->upload('/api/closures', $read['photos'] ?? 1, ['register' => $register, 'businessDate' => $day ?? $this->day, 'forService' => '1']);
    }

    /** Montant des ventes dans la base, tous documents confondus : le seul chiffre qui ne pardonne pas un double compte. */
    private function sold(): array
    {
        $db = static::getContainer()->get('doctrine')->getConnection();
        $cafe = $this->owner->getCafe()->getId();

        return [
            (int) $db->fetchOne('SELECT COALESCE(SUM(total_collected), 0) FROM cash_closure WHERE cafe_id = ?', [$cafe]),
            (int) $db->fetchOne('SELECT COALESCE(SUM(l.amount), 0) FROM sale_line l JOIN cash_closure c ON c.id = l.closure_id WHERE c.cafe_id = ?', [$cafe]),
        ];
    }

    private function stock(): int
    {
        return self::byName($this->api('GET', '/api/stock')['products'], 'Café en grain')['quantity'];
    }

    public function testTicketEqualToTheCountIsConfirmedAndSalesCountOnce(): void
    {
        $this->counting('Matin', ['Expresso' => 10]);
        self::assertResponseIsSuccessful();
        $this->counting('Soir', ['Expresso' => 20, 'Cappuccino' => 5]);
        $stock = $this->stock();

        $ticket = $this->ticket([['EXPRESSO', 30, 30_000], ['Cappuccino', 5, 10_000]], 40_000, ['number' => 'Z 12']);
        self::assertResponseStatusCodeSame(202);
        $check = $ticket['check'];
        self::assertTrue($check['match']);
        self::assertSame([40_000, 40_000, 0, 0], [$check['countedTotal'], $check['ticketTotal'], $check['gap'], $check['different']]);
        self::assertSame(['Matin', 'Soir'], array_column($check['services'], 'label'));
        // Pas encore vérifié : la journée n'est déjà comptée qu'une fois
        self::assertSame([40_000, 40_000], $this->sold());
        $steps = array_column($this->api('GET', '/api/day/finish')['steps'], null, 'key');
        self::assertSame([true, false, $ticket['id'], true], [$steps['count']['done'], $steps['check']['done'], $steps['check']['closureId'], $steps['check']['compared']]);

        $done = $this->api('POST', '/api/closures/'.$ticket['id'].'/check', ['keep' => 'count']);
        self::assertResponseIsSuccessful();
        self::assertSame(['validated', 'count'], [$done['status'], $done['check']['kept']]);
        self::assertSame([40_000, 40_000], $this->sold());
        self::assertSame($stock, $this->stock());
        self::assertTrue(array_column($this->api('GET', '/api/day/finish')['steps'], null, 'key')['check']['done']);
        // Un seul tiroir, celui des services
        self::assertCount(1, $this->api('GET', '/api/day/finish')['drawers']);
    }

    public function testDifferencesAreShownThenTheCountTakesTheTicketFigures(): void
    {
        $this->counting('Matin', ['Expresso' => 10, 'Cappuccino' => 2], ['cardAmount' => 4_000]);
        $this->counting('Soir', ['Expresso' => 20], ['cardAmount' => 1_000]);
        $ticket = $this->ticket([['EXP', 33, 33_000], ['TARTE', 2, 9_000]], 42_000, ['card' => 8_000, 'cash' => 34_000]);
        $rows = array_column($ticket['check']['rows'], 'state', 'name');
        self::assertSame(['EXP' => 'unknown', 'TARTE' => 'unknown', 'Cappuccino' => 'onlyCount', 'Expresso' => 'onlyCount'], $rows);

        // « EXP » est l'Expresso : la comparaison se refait, et le nom est retenu
        $linked = $this->api('POST', '/api/closures/'.$ticket['id'].'/link', ['label' => 'EXP', 'articleId' => $this->articles['Expresso']]);
        self::assertResponseIsSuccessful();
        $expresso = self::byName($linked['check']['rows'], 'Expresso');
        self::assertSame(['quantity', ['quantity' => 30, 'amount' => 30_000], ['quantity' => 33, 'amount' => 33_000], ['EXP']], [$expresso['state'], $expresso['counted'], $expresso['ticket'], $expresso['labels']]);
        self::assertSame(1, $linked['check']['unknown']);

        $stock = $this->stock();
        $done = $this->api('POST', '/api/closures/'.$ticket['id'].'/check', ['keep' => 'ticket']);
        self::assertResponseIsSuccessful();
        self::assertSame(['validated', 'ticket', 8_000], [$done['status'], $done['check']['kept'], $done['check']['gap']]);
        self::assertSame([42_000, 42_000], $this->sold());
        $services = array_column($this->api('GET', '/api/day/finish')['services'], null, 'label');
        // Le matin perd ses Cappuccinos, absents du ticket ; la différence d'Expresso et la tarte vont au soir
        self::assertSame([10_000, 32_000], [$services['Matin']['total'], $services['Soir']['total']]);
        self::assertLessThan($stock, $this->stock()); // trois cafés de plus sortis du stock
        $drawer = $this->api('GET', '/api/day/finish')['drawers'][0];
        self::assertSame(8_000, $drawer['card']);

        // Le ticket suivant reconnaît « EXP » tout seul
        $em = static::getContainer()->get('doctrine')->getManager();
        self::assertNotNull($em->getRepository(\App\Entity\ArticleAlias::class)->findOneBy(['labelKey' => 'exp']));

        // Rouvert : les ventes ne bougent pas, la comparaison est maintenant juste
        $again = $this->api('POST', '/api/closures/'.$ticket['id'].'/reopen');
        self::assertResponseIsSuccessful();
        self::assertSame([42_000, 42_000], $this->sold());
        self::assertTrue($again['check']['match']);
    }

    public function testTicketAloneIsTheSaleAndACountAfterItIsRefused(): void
    {
        $ticket = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000);
        self::assertNull($ticket['check']);
        $this->api('POST', '/api/closures/'.$ticket['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertSame([30_000, 30_000], $this->sold());
        $refused = $this->counting('Soir', ['Expresso' => 30]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('déjà enregistré dans les ventes', $refused['errors'][0]);
        self::assertSame([30_000, 30_000], $this->sold());
    }

    public function testTicketSentBeforeTheCountIsComparedOnceCounted(): void
    {
        $ticket = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000);
        self::assertNull($ticket['check']);
        $count = $this->counting('Soir', ['Expresso' => 28]);
        self::assertResponseIsSuccessful();
        $ticket = $this->api('GET', '/api/closures/'.$ticket['id']);
        self::assertSame(2_000, $ticket['check']['gap']);
        self::assertSame([28_000, 28_000], $this->sold());
        // Comptage supprimé : le ticket redevient la vente
        $this->api('DELETE', '/api/closures/'.$count['id']);
        $ticket = $this->api('GET', '/api/closures/'.$ticket['id']);
        self::assertNull($ticket['check']);
        self::assertSame([30_000, 1], [$ticket['totalCollected'], \count($ticket['lines'])]);
    }

    public function testSameTicketTwiceIsFlagged(): void
    {
        $this->counting('Soir', ['Expresso' => 30]);
        $first = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000, ['number' => '128']);
        $this->api('POST', '/api/closures/'.$first['id'].'/check', ['keep' => 'count']);
        $second = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000, ['number' => '128']);
        self::assertContains('sameTicket', array_column($second['issues'], 'field'));
        $this->api('POST', '/api/closures/'.$second['id'].'/check', ['keep' => 'count']);
        self::assertResponseStatusCodeSame(422);
        self::assertSame([30_000, 30_000], $this->sold());
        // Le même, envoyé par erreur pour la veille, où rien n'est compté
        $wrong = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000, ['number' => '128', 'time' => '22:10'], day: (new \DateTimeImmutable($this->day))->modify('-1 day')->format('Y-m-d'));
        self::assertSame(['ticketDate', 'sameTicket'], array_values(array_intersect(array_column($wrong['issues'], 'field'), ['ticketDate', 'sameTicket'])));
        $this->api('POST', '/api/closures/'.$wrong['id'].'/validate');
        self::assertResponseStatusCodeSame(422);
        self::assertSame(30_000, $this->sold()[0] - 30_000); // encore « à vérifier », rien n'est validé
    }

    public function testTicketPrintedAfterMidnightBelongsToTheDayChosen(): void
    {
        $next = (new \DateTimeImmutable($this->day))->modify('+1 day')->format('Y-m-d');
        $this->counting('Soir', ['Expresso' => 30]);
        $night = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000, ['date' => $next, 'time' => '01:20']);
        self::assertNotContains('ticketDate', array_column($night['issues'], 'field'));
        $this->api('DELETE', '/api/closures/'.$night['id']);
        $noon = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000, ['date' => $next, 'time' => '13:00']);
        self::assertContains('ticketDate', array_column($noon['issues'], 'field'));
    }

    public function testTotalOnlyTicketComparesTotals(): void
    {
        $this->counting('Soir', ['Expresso' => 30]);
        $ticket = $this->ticket([], 35_000, ['sure' => 0.4]);
        self::assertSame([false, 5_000, []], [$ticket['check']['detailed'], $ticket['check']['gap'], $ticket['check']['rows']]);
        self::assertContains('read.totalCollected', array_column($ticket['issues'], 'field'));
        // Le total relu et corrigé à la main
        $fixed = $this->api('PUT', '/api/closures/'.$ticket['id'], ['totalCollected' => 30_000]);
        self::assertResponseIsSuccessful();
        self::assertSame([0, true], [$fixed['check']['gap'], $fixed['check']['match']]);
        $this->api('POST', '/api/closures/'.$ticket['id'].'/check', ['keep' => 'ticket']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/closures/'.$ticket['id'].'/check', ['keep' => 'count']);
        self::assertResponseIsSuccessful();
        self::assertSame([30_000, 30_000], $this->sold());
    }

    public function testHandWrittenTotalWithoutPhoto(): void
    {
        // Sans comptage : le total est la vente, sur une ligne unique
        $yesterday = (new \DateTimeImmutable($this->day))->modify('-1 day')->format('Y-m-d');
        $sale = $this->api('POST', '/api/closures/total', ['businessDate' => $yesterday, 'totalCollected' => 100_000, 'cardAmount' => 20_000]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['validated', 80_000, true, null], [$sale['status'], $sale['cashAmount'], $sale['totalOnly'], $sale['check']]);
        $this->api('POST', '/api/closures/total', ['businessDate' => $yesterday, 'totalCollected' => 100_000]);
        self::assertResponseStatusCodeSame(422);

        // Avec un comptage : le total le vérifie
        $this->counting('Journée', ['Expresso' => 30]);
        $check = $this->api('POST', '/api/closures/total', ['totalCollected' => 31_000]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['to_verify', 1_000], [$check['status'], $check['check']['gap']]);
        self::assertSame(130_000, $this->sold()[0]);
        $this->api('POST', '/api/closures/total', ['totalCollected' => 31_000]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testCountOfAnotherCafeIsNeverCompared(): void
    {
        $this->counting('Soir', ['Expresso' => 30]);
        $ticket = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000);
        $this->loginAs($this->createCafe('Autre café'));
        $this->api('POST', '/api/closures/'.$ticket['id'].'/check', ['keep' => 'count']);
        self::assertResponseStatusCodeSame(404);
        $this->api('POST', '/api/closures/'.$ticket['id'].'/link', ['label' => 'EXPRESSO', 'articleId' => null]);
        self::assertResponseStatusCodeSame(404);
    }

    public function testEmployeeSendsTheTicketWithoutSeeingTheFigures(): void
    {
        $this->counting('Soir', ['Expresso' => 30]);
        $email = sprintf('salarie-%s@example.test', bin2hex(random_bytes(4)));
        $created = $this->api('POST', '/api/accounts', ['name' => 'Amine', 'email' => $email, 'role' => 'employee']);
        $em = static::getContainer()->get('doctrine')->getManager();
        $user = $em->getRepository(User::class)->find($created['account']['id']);
        $user->setPassword(static::getContainer()->get('security.user_password_hasher')->hashPassword($user, self::PASSWORD))->setMustChangePassword(false);
        $em->flush();
        $this->loginAs($user);
        $sent = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000);
        self::assertResponseStatusCodeSame(202);
        self::assertSame([[], false], [$sent['check'], isset($sent['totalCollected'])]);
        $this->api('POST', '/api/closures/'.$sent['id'].'/check', ['keep' => 'count']);
        self::assertResponseStatusCodeSame(403);
        $this->api('POST', '/api/closures/total', ['totalCollected' => 30_000]);
        self::assertResponseStatusCodeSame(403);
    }

    public function testOneMissingLineOnALongTicketIsSeenThenThePhotoIsAdded(): void
    {
        $this->counting('Soir', ['Expresso' => 400, 'Cappuccino' => 100]);
        $lines = [];
        for ($i = 0; $i < 100; ++$i) {
            $lines[] = ['Expresso', 4, 4_000];
            $lines[] = ['Cappuccino', 1, 2_000];
        }
        // Une ligne de 2 DT manque sur 600 DT : moins de 0,5 %, et pourtant signalée
        $ticket = $this->ticket(\array_slice($lines, 0, 199), 600_000, ['photos' => 3, 'gaps' => [[2, 3]]]);
        $issues = array_column($ticket['issues'], 'message', 'field');
        self::assertStringContainsString('Il manque 2,000 DT', $issues['totalCollected']);
        self::assertStringContainsString('photos 2 et 3', $issues['photoGap']);
        $this->api('POST', '/api/closures/'.$ticket['id'].'/check', ['keep' => 'ticket']);
        self::assertResponseStatusCodeSame(422, 'rien n\'est corrigé sans que le gérant confirme');

        // La photo du morceau manquant : tout est relu, la somme prouve que rien ne manque
        $this->next = new ClosureReading(
            businessDate: new ReadField($this->day, 0.99), totalCollected: new ReadField(600_000, 0.99), gaps: [[1, 4]],
            lines: array_map(static fn (array $l) => ['label' => $l[0], 'quantity' => $l[1], 'amount' => $l[2], 'confidence' => 0.98], $lines),
        );
        $again = $this->upload('/api/closures/'.$ticket['id'].'/pages', 1);
        self::assertResponseStatusCodeSame(202);
        self::assertSame([4, 4, true], [$this->photosRead, $again['pageCount'], $again['check']['match']]);
        self::assertSame([], array_values(array_intersect(array_column($again['issues'], 'field'), ['totalCollected', 'photoGap'])));
        self::assertSame([600_000, 600_000], $this->sold());

        $this->upload('/api/closures/'.$ticket['id'].'/pages', 12);
        self::assertResponseStatusCodeSame(422, 'quinze photos au plus');
        $this->api('POST', '/api/closures/'.$ticket['id'].'/check', ['keep' => 'count']);
        self::assertResponseIsSuccessful();
        $this->upload('/api/closures/'.$ticket['id'].'/pages', 1);
        self::assertResponseStatusCodeSame(422, 'ticket déjà vérifié');
    }

    public function testLineReadTwiceIsSeenAndPhotosOfAnotherCafeAreRefused(): void
    {
        $this->counting('Soir', ['Expresso' => 10, 'Cappuccino' => 5]);
        $ticket = $this->ticket([['Expresso', 10, 10_000], ['Cappuccino', 5, 10_000], ['Cappuccino', 5, 10_000]], 20_000);
        self::assertStringContainsString('Il y a 10,000 DT de trop', array_column($ticket['issues'], 'message', 'field')['totalCollected']);

        $partly = $this->ticket([['Expresso', 10, 10_000], ['Cappuccino', 5, null]], 20_000);
        self::assertStringContainsString('sur 1 ligne', array_column($partly['issues'], 'message', 'field')['lineAmounts']);

        $this->loginAs($this->createCafe('Voisin'));
        $this->upload('/api/closures/'.$ticket['id'].'/pages', 1);
        self::assertResponseStatusCodeSame(404);
    }

    public function testReadingCostIsKept(): void
    {
        $ticket = $this->ticket([['EXPRESSO', 30, 30_000]], 30_000);
        $em = static::getContainer()->get('doctrine')->getManager();
        $closure = $em->find(\App\Entity\CashClosure::class, $ticket['id']);
        self::assertSame([3_000, 1_200], [$closure->getInputTokens(), $closure->getOutputTokens()]);
    }
}
