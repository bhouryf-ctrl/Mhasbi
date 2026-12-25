<?php

namespace App\Tests\Functional;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\SaleLine;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Service\Analytics\SalesForecast;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\HttpFoundation\File\UploadedFile;

/**
 * Banque : relevé importé et pointé, commission sur les cartes, argent prévu à 30 et 60 jours.
 */
final class BankTest extends ApiTestCase
{
    private User $owner;
    private array $categories;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Café Banque');
        $this->loginAs($this->owner);
        $this->api('PUT', '/api/treasury/opening', ['cash' => 100_000, 'bank' => 1_000_000, 'startsOn' => $this->day(-30)]);
        $this->categories = array_column($this->api('GET', '/api/expense-categories'), 'id', 'name');
    }

    private function day(int $offset, string $format = 'Y-m-d'): string
    {
        return (new \DateTimeImmutable(sprintf('today %+d days', $offset)))->format($format);
    }

    private function cardSale(int $offset, int $card, int $cash = 0): void
    {
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $cafe = $em->find(Cafe::class, $this->owner->getCafe()->getId());
        $closure = new CashClosure($cafe, 'C1');
        $closure->setBusinessDate(new \DateTimeImmutable($this->day($offset)));
        $closure->setAmounts($card + $cash, $cash, $card);
        $line = new SaleLine('Expresso', 10, $card + $cash);
        $line->setArticle($em->getRepository(Article::class)->findOneBy(['cafe' => $cafe, 'name' => 'Expresso']));
        $closure->addLine($line);
        $closure->setStatus(DocumentStatus::Validated);
        $em->persist($closure);
        $em->flush();
    }

    private function statement(string $content, string $name = 'releve.csv'): array
    {
        $path = tempnam(sys_get_temp_dir(), 'releve');
        file_put_contents($path, $content);
        $this->client->request('POST', '/api/treasury/statement', [], ['file' => new UploadedFile($path, $name, 'text/csv', null, true)], $this->headers());

        return $this->decode();
    }

    private function line(array $overview, string $label): array
    {
        return array_values(array_filter($overview['lines'], static fn ($l) => str_contains($l['label'], $label)))[0];
    }

    public function testStatementIsImportedOnceAndMatched(): void
    {
        $this->cardSale(-6, 300_000);
        $this->cardSale(-5, 200_000);
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer', 'amountExclTax' => 400_000, 'date' => $this->day(-8), 'paidOn' => $this->day(-8), 'paymentMethod' => 'transfer']);
        self::assertResponseIsSuccessful();
        // Fichier de banque : en-tête libre, Windows-1252, débit et crédit, soldes
        $csv = mb_convert_encoding(implode("\r\n", [
            'Relevé de compte;;;;', 'Date opération;Date valeur;Libellé;Débit;Crédit;Solde',
            $this->day(-7, 'd/m/Y').';'.$this->day(-7, 'd/m/Y').';VIR LOYER;400,000;;600,000',
            $this->day(-3, 'd/m/Y').';'.$this->day(-3, 'd/m/Y').';REMISE TPE;;492,500;1 092,500',
            $this->day(-2, 'd/m/Y').';'.$this->day(-2, 'd/m/Y').';FRAIS TENUE DE COMPTE;12,000;;1 080,500',
            ';;Total;412,000;492,500;',
        ]), 'Windows-1252', 'UTF-8');
        self::assertSame(['added' => 3, 'known' => 0, 'skipped' => 1], $this->statement($csv));
        self::assertSame(['added' => 0, 'known' => 3, 'skipped' => 1], $this->statement($csv));

        $view = $this->api('GET', '/api/treasury/statement');
        self::assertSame([3, 1], [$view['todo'], $view['sure']]);
        self::assertTrue($this->line($view, 'LOYER')['suggestion']['sure']);
        $card = $this->line($view, 'TPE');
        self::assertSame([7_500, false], [$card['suggestion']['fee'], $card['suggestion']['sure']]);
        self::assertCount(2, $card['suggestion']['keys']);
        self::assertNull($this->line($view, 'FRAIS')['suggestion']);
        // Mhasbi compte 500 par carte sans commission ni frais : 19,500 de trop
        self::assertSame(['date' => $this->day(-2), 'statement' => 1_080_500, 'mhasbi' => 1_100_000, 'gap' => -19_500], $view['balance']);

        self::assertSame(1, $this->api('POST', '/api/treasury/statement/match-sure')['matched']);
        $this->api('POST', '/api/treasury/statement/'.$card['id'], ['keys' => $card['suggestion']['keys']]);
        self::assertResponseIsSuccessful();
        $view = $this->api('POST', '/api/treasury/statement/'.$this->line($view, 'FRAIS')['id'], ['expense' => ['categoryId' => $this->categories['Frais bancaires'], 'label' => 'Tenue de compte']]);
        self::assertSame([0, 0, 150], [$view['todo'], $view['balance']['gap'], $view['measuredFeeRate']]);
        self::assertSame([], $view['missing']);

        // Commission au bon compte dans la comptabilité (627), la banque retombe sur le relevé
        $fee = array_values(array_filter($this->api('GET', '/api/treasury')['movements'], static fn ($m) => 'Commission sur les cartes' === $m['label']));
        self::assertSame(-7_500, $fee[0]['amount']);

        // Dépointer retire la commission créée
        $view = $this->api('POST', '/api/treasury/statement/'.$card['id'], ['keys' => []]);
        self::assertSame([1, 7_500 * -1], [$view['todo'], $view['balance']['gap']]);
    }

    /** Journées entières avant un morceau de journée ; à prix égal, le numéro de facture départage. */
    public function testSuggestionsFollowWholeDaysAndInvoiceNumbers(): void
    {
        foreach ([[-6, 105_000], [-6, 99_000], [-5, 102_000], [-5, 90_000]] as [$day, $card]) {
            $this->cardSale($day, $card);
        }
        foreach (['LAI-2430', 'LAI-2431'] as $number) {
            $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Laiterie n° '.$number, 'amountExclTax' => 15_000, 'date' => $this->day(-8), 'paidOn' => $this->day(-8), 'paymentMethod' => 'transfer']);
        }
        $this->statement(implode("\n", ['Date;Libellé;Débit;Crédit', $this->day(-7, 'd/m/Y').';VIR LAITERIE LAI 2431;15,000;', $this->day(-5, 'd/m/Y').';VERSEMENT TPE;;200,940']));
        $view = $this->api('GET', '/api/treasury/statement');

        $card = $this->line($view, 'TPE')['suggestion'];
        self::assertSame([[$this->day(-6), $this->day(-6)], 3_060], [array_column($card['moves'], 'date'), $card['fee']]);
        $invoice = $this->line($view, 'LAITERIE')['suggestion'];
        self::assertSame(['Laiterie n° LAI-2431', true], [$invoice['moves'][0]['label'], $invoice['sure']]);
    }

    public function testWrongMatchesAreRefused(): void
    {
        $this->cardSale(-4, 300_000);
        $this->cardSale(-3, 100_000);
        $a = $this->api('POST', '/api/treasury/statement', ['date' => $this->day(-1), 'label' => 'REMISE', 'amount' => 300_000])['id'];
        $b = $this->api('POST', '/api/treasury/statement', ['date' => $this->day(-1), 'label' => 'AUTRE', 'amount' => 80_000])['id'];
        $view = $this->api('GET', '/api/treasury/statement');
        $keys = array_column($view['free'], 'key', 'amount');
        $this->api('POST', "/api/treasury/statement/$a", ['keys' => [$keys[300_000]]]);
        self::assertResponseIsSuccessful();
        // Déjà pointé, commission de 20 %, mouvement inconnu
        foreach ([[$keys[300_000]], [$keys[100_000]], ['card:999999']] as $bad) {
            $this->api('POST', "/api/treasury/statement/$b", ['keys' => $bad]);
            self::assertResponseStatusCodeSame(422);
        }
        $view = $this->api('POST', "/api/treasury/statement/$b", ['ignored' => true]);
        self::assertSame(0, $view['todo']);
        // Un autre établissement ne touche pas à ces lignes
        $this->loginAs($this->createCafe('Voisin'));
        $this->api('POST', "/api/treasury/statement/$b", ['keys' => []]);
        self::assertResponseStatusCodeSame(404);
        $this->statement("bonjour;monde\n1;2");
        self::assertResponseStatusCodeSame(422);
    }

    public function testForecastAddsSalesAndTakesOutWhatIsDue(): void
    {
        foreach ([-28, -21, -14, -7] as $d) {
            $this->cardSale($d, 100_000, 100_000);
        }
        $this->api('PUT', '/api/treasury/card-fee', ['rate' => 200]);
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Caution', 'amountExclTax' => 5_000_000, 'date' => $this->day(0), 'dueDate' => $this->day(10)]);
        self::assertResponseIsSuccessful();
        $f = $this->api('GET', '/api/treasury/forecast');
        self::assertCount(61, $f['curve']);
        self::assertSame($this->api('GET', '/api/treasury')['balances']['total'], $f['start']);
        // Un même jour par semaine à 200 DT ; un jour sans passé comparable (Ramadan) compte comme un jour moyen
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $days = static::getContainer()->get(SalesForecast::class)->revenue($em->find(Cafe::class, $this->owner->getCafe()->getId()), new \DateTimeImmutable('tomorrow'), new \DateTimeImmutable($this->day(60)), new \DateTimeImmutable('today'));
        $known = array_filter(array_column($days, 'revenue'), static fn ($v) => null !== $v);
        self::assertSame(200_000, max($known));
        self::assertSame(60 - \count($known), $f['unknownDays']);
        self::assertSame(array_sum($known) + $f['unknownDays'] * (int) round(array_sum($known) / \count($known)), $f['totals60']['sales']);
        self::assertEqualsWithDelta(-$f['totals30']['sales'] * 0.5 * 0.02, $f['totals30']['fees'], 30);
        self::assertSame(-5_000_000, $f['totals30']['due']);
        self::assertSame($f['start'] + array_sum($f['totals30']), $f['at30']);
        self::assertSame($f['start'] + array_sum($f['totals60']), $f['at60']);
        self::assertSame($this->day(10), $f['negativeOn']);
    }

    public function testForecastCountsSalariesForTheOwnerOnly(): void
    {
        $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000, 'salaryBasis' => 'net', 'hiredOn' => $this->day(-200)]);
        self::assertResponseIsSuccessful();
        $f = $this->api('GET', '/api/treasury/forecast');
        self::assertLessThan(0, $f['totals60']['salaries']);
        self::assertSame(0, $f['totals60']['salaries'] % 900_000);
        $email = sprintf('gerant-%s@example.test', bin2hex(random_bytes(4)));
        $password = $this->api('POST', '/api/accounts', ['email' => $email, 'name' => 'Gérant', 'role' => 'manager'])['temporaryPassword'];
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => $email, 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-perso']);
        $this->api('GET', '/api/treasury/forecast');
        self::assertResponseStatusCodeSame(403);
    }
}
