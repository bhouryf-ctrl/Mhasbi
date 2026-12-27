<?php

namespace App\Tests\Unit;

use App\Service\Customer\ArabicTexts;
use App\Service\Customer\CustomerLanguage;
use PHPUnit\Framework\TestCase;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\RequestStack;

final class CustomerLanguageTest extends TestCase
{
    public function testEveryTextOfTheCustomerPagesIsTranslated(): void
    {
        $dir = \dirname(__DIR__, 2).'/templates/';
        $missing = [];
        foreach ([...glob($dir.'menu/*.twig'), ...glob($dir.'reservations/*.twig'), $dir.'orders/table_menu.html.twig'] as $file) {
            preg_match_all("/'((?:[^'\\\\]|\\\\.)*)'\\|say|\\bsay\\((?:[\\w.]+ (?:> 1 )?\\? )?'((?:[^'\\\\]|\\\\.)*)'/", (string) file_get_contents($file), $m, \PREG_SET_ORDER);
            foreach ($m as $found) {
                $text = str_replace("\\'", "'", '' !== $found[1] ? $found[1] : $found[2]);
                if ('Texte {0}' !== $text && !isset(ArabicTexts::PAGES[$text])) {
                    $missing[] = basename($file).' : '.$text;
                }
            }
        }

        self::assertSame([], $missing);
    }

    public function testServerMessagesWithValues(): void
    {
        $arabic = self::language('ar');
        self::assertSame('الطاولة 4 + الطاولة 5', $arabic->say('Table 4 + Table 5'));
        self::assertSame('عدد الأشخاص: من 1 إلى 12.', $arabic->say('Nombre de personnes : de 1 à 12.'));
        self::assertSame('Thé de la maison', $arabic->say('Thé de la maison'));
        self::assertSame('بقي 3 مقاعد: يعرض ضيوفك رمز QR هذا في الاستقبال عند وصولهم.', $arabic->say('Il reste {0} place(s) : vos invités montrent ce QR code à l\'accueil en arrivant.', 3));
    }

    public function testFrenchStaysAsWritten(): void
    {
        $french = self::language(null);
        self::assertSame('{0} places', $french->say('{0} places'));
        self::assertSame('4 places', $french->say('{0} places', 4));
        self::assertSame([], $french->texts());
    }

    private static function language(?string $lang): CustomerLanguage
    {
        $stack = new RequestStack();
        $stack->push(new Request(null === $lang ? [] : ['lang' => $lang]));

        return new CustomerLanguage($stack);
    }
}
