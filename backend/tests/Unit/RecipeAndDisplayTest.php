<?php

namespace App\Tests\Unit;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Product;
use App\Entity\SaleLine;
use App\Enum\Unit;
use App\Enum\ValuationMethod;
use App\Service\Stock\RecipeExploder;
use App\Service\Stock\StockDisplay;
use App\Service\Stock\StockValuator;
use App\Service\Text;
use PHPUnit\Framework\TestCase;

final class RecipeAndDisplayTest extends TestCase
{
    public function testSalesAreConvertedIntoIngredientsAndCumulated(): void
    {
        $cafe = new Cafe('Test');
        $coffee = new Product($cafe, 'Café en grain', Unit::Gram);
        $milk = new Product($cafe, 'Lait', Unit::Milliliter);
        $espresso = (new Article($cafe, 'Expresso'))->setIngredient($coffee, 14);
        $cappuccino = (new Article($cafe, 'Cappuccino'))->setIngredient($coffee, 14)->setIngredient($milk, 120);
        $noRecipe = new Article($cafe, 'Croissant');

        $closure = (new CashClosure($cafe))
            ->addLine((new SaleLine('EXPRESSO', 40))->setArticle($espresso))
            ->addLine((new SaleLine('CAPPUC', 10))->setArticle($cappuccino))
            ->addLine((new SaleLine('CROISSANT', 5))->setArticle($noRecipe))
            ->addLine(new SaleLine('INCONNU', 3));

        $result = (new RecipeExploder())->explode($closure->getLines());
        $byName = [];
        foreach ($result as $row) {
            $byName[$row['product']->getName()] = $row['quantity'];
        }

        self::assertSame(['Café en grain' => 50 * 14, 'Lait' => 10 * 120], $byName);
    }

    public function testSettingAnIngredientToZeroRemovesIt(): void
    {
        $cafe = new Cafe('Test');
        $milk = new Product($cafe, 'Lait', Unit::Milliliter);
        $article = (new Article($cafe, 'Noisette'))->setIngredient($milk, 20)->setIngredient($milk, 30);
        self::assertSame(30, $article->getRecipe()->first()->getQuantity());

        $article->setIngredient($milk, 0);
        self::assertFalse($article->hasRecipe());
    }

    /** 70 cl par bouteille, 20 ml par dose : 3 bouteilles entrées, 50 doses vendues. */
    public function testSyrupShowsFullBottlesAndOpenedBottle(): void
    {
        $syrup = (new Product(new Cafe('Test'), 'Sirop', Unit::Milliliter))->setContainerSize(700);
        $valuator = new StockValuator();
        $valuator->receive($syrup, 3 * 700, 12.0, new \DateTimeImmutable());
        $valuator->consume($syrup, 50 * 20, ValuationMethod::Fifo);

        self::assertSame(1100, $syrup->getQuantity());
        self::assertSame('1 plein + entamé : 400 ml', (new StockDisplay())->describe($syrup));
    }

    public function testDisplayUsesReadableUnits(): void
    {
        $display = new StockDisplay();
        $cafe = new Cafe('Test');
        $coffee = new Product($cafe, 'Café', Unit::Gram);
        $coffee->setQuantity(2500);
        $cans = new Product($cafe, 'Canette', Unit::Piece);
        $cans->setQuantity(12);

        self::assertSame('2,5 kg', $display->describe($coffee));
        self::assertSame('12 unités', $display->describe($cans));
    }

    public function testLabelKeyIgnoresCaseAccentsAndSpacing(): void
    {
        self::assertSame(Text::key('Café  grain LAVAZZA'), Text::key('cafe grain lavazza'));
        self::assertSame('the vert', Text::key('  Thé-vert '));
    }
}
