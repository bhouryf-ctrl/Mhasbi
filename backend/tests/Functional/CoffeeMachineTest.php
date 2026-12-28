<?php

namespace App\Tests\Functional;

use App\Entity\User;
use App\Enum\BusinessType;

/** Café populaire : le compteur de la machine à café donne les express, et montre les cafés sortis sans être vendus. */
final class CoffeeMachineTest extends ApiTestCase
{
    private User $owner;
    /** @var array<string, int> */
    private array $articles;
    private string $day;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Café du coin');
        $this->loginAs($this->owner);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->day = $this->api('GET', '/api/day/finish')['date'];
        $this->client->disableReboot();
    }

    /** @param array<string, int> $sold */
    private function counting(string $service, array $sold, ?array $machine, array $more = []): array
    {
        return $this->api('POST', '/api/closures/count', ['register' => $service, 'businessDate' => $this->day, 'lines' => array_map(
            fn (string $name, int $q) => ['articleId' => $this->articles[$name], 'quantity' => $q], array_keys($sold), $sold,
        )] + (null === $machine ? [] : ['machine' => $machine]) + $more);
    }

    private function grains(): int
    {
        return self::byName($this->api('GET', '/api/stock')['products'], 'Café en grain')['quantity'];
    }

    public function testTheMenuIsRecognisedAndTheNextCounterStartsWhereThisOneStopped(): void
    {
        $machine = $this->api('GET', '/api/closures/count-sheet')['machine'];
        self::assertFalse($machine['configured']);
        self::assertSame($this->articles['Expresso'], $machine['express']);
        self::assertContains($this->articles['Cappuccino'], array_column($machine['articles'], 'id'));
        self::assertSame([], $machine['readings']);

        $this->counting('Matin', ['Expresso' => 60, 'Cappuccino' => 40], ['start' => 12_000, 'end' => 12_100]);
        self::assertResponseIsSuccessful();
        self::assertSame(12_100, $this->api('GET', '/api/closures/count-sheet')['machine']['readings'][0]['end']);

        // Des cafés sortis entre les deux comptages : le compteur repris plus haut le dit
        $evening = $this->counting('Soir', ['Expresso' => 10], ['start' => 12_106, 'end' => 12_116]);
        self::assertSame(['ok', 6], [$evening['machine']['state'], $evening['machine']['skipped']]);
    }

    public function testExpressIsWhatIsLeftAndTheTicksShowTheGap(): void
    {
        // 200 sortis, 8 non vendus, 40 cappuccinos : 152 express, alors que 145 étaient cochés
        $m = $this->counting('Matin', ['Expresso' => 152, 'Cappuccino' => 40], [
            'start' => 1_000, 'end' => 1_200, 'offered' => 3, 'wasted' => 1, 'staff' => 4, 'filled' => true, 'ticked' => 145,
        ])['machine'];
        self::assertResponseIsSuccessful();
        self::assertSame([200, 40, 152, 145, 7, 'gap'], [$m['made'], $m['others'], $m['left'], $m['ticked'], $m['gap'], $m['state']]);

        // Sans coches, rien ne contrôle ce chiffre : on ne dit pas « tout va bien »
        $m = $this->counting('Soir', ['Expresso' => 50], ['start' => 1_200, 'end' => 1_250, 'filled' => true])['machine'];
        self::assertSame([null, 'unchecked'], [$m['gap'], $m['state']]);
    }

    public function testCoffeesNotSoldLeaveTheStockAsAKnownLossAndACorrectionPutsThemBack(): void
    {
        $before = $this->grains();
        $id = $this->counting('Matin', ['Expresso' => 10], ['start' => 0, 'end' => 13, 'offered' => 2, 'staff' => 1])['id'];
        self::assertSame($before - 13 * 14, $this->grains());

        $fixed = $this->counting('Matin', ['Expresso' => 12], null, ['closureId' => $id]);
        self::assertResponseIsSuccessful();
        self::assertSame($before - 15 * 14, $this->grains());
        self::assertSame(['over', -2], [$fixed['machine']['state'], $fixed['machine']['gap']]);

        $this->counting('Matin', ['Expresso' => 12], ['start' => 0, 'end' => 12], ['closureId' => $id]);
        self::assertSame($before - 12 * 14, $this->grains());
        $this->api('DELETE', '/api/closures/'.$id);
        self::assertSame($before, $this->grains());
    }

    public function testDoublesCountForTwoAndTheOwnerChoosesTheArticles(): void
    {
        $double = $this->api('POST', '/api/articles', ['name' => 'Express double', 'salePrice' => 1_800])['id'];
        $this->articles['Express double'] = $double;
        $this->api('PUT', '/api/closures/machine', ['express' => $double, 'articles' => [['id' => $this->articles['Expresso'], 'cups' => 1]]]);
        self::assertResponseStatusCodeSame(422);
        $set = $this->api('PUT', '/api/closures/machine', ['express' => $this->articles['Expresso'], 'articles' => [['id' => $this->articles['Expresso'], 'cups' => 1], ['id' => $double, 'cups' => 2]]]);
        self::assertResponseIsSuccessful();
        self::assertTrue($set['configured']);
        $m = $this->counting('Matin', ['Expresso' => 6, 'Express double' => 2], ['start' => 0, 'end' => 10])['machine'];
        self::assertSame([4, 6, 'ok'], [$m['others'], $m['left'], $m['state']]);
    }

    public function testImpossibleReadingsAreRefused(): void
    {
        foreach ([['start' => 100, 'end' => 90], ['start' => 0, 'end' => 5, 'offered' => 6], ['start' => 0, 'end' => 5, 'staff' => -1], ['start' => 0, 'end' => 200_000]] as $bad) {
            $this->counting('Matin', ['Expresso' => 1], $bad);
            self::assertResponseStatusCodeSame(422);
        }
    }

    public function testOtherTradesHaveNoCoffeeMachine(): void
    {
        $this->loginAs($this->createCafe('Boutique', null, BusinessType::Shop));
        self::assertNull($this->api('GET', '/api/closures/count-sheet')['machine']);
        $this->api('PUT', '/api/closures/machine', ['express' => 1, 'articles' => []]);
        self::assertResponseStatusCodeSame(422);
    }
}
