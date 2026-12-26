<?php

namespace App\Tests\Unit;

use App\Enum\BusinessType;
use App\Enum\Feature;
use App\Service\Trade\Lexicon;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;

/** Les mots de chaque activité : complets, et sans le mot d'un autre métier. */
final class LexiconTest extends TestCase
{
    /** @return iterable<string, array{BusinessType}> */
    public static function activities(): iterable
    {
        foreach (BusinessType::cases() as $type) {
            yield $type->value => [$type];
        }
    }

    #[DataProvider('activities')]
    public function testEveryActivityHasTheSameWords(BusinessType $type): void
    {
        self::assertEqualsCanonicalizing(array_keys(Lexicon::for(BusinessType::Cafe)), array_keys(Lexicon::for($type)));
        self::assertNotEmpty(Lexicon::for($type)['promises']);
    }

    #[DataProvider('activities')]
    public function testNoWordFromAnotherTrade(BusinessType $type): void
    {
        $foreign = [
            'cafe' => '/\bplats?\b|\bcuisine\b|restaurant|épicerie|boulangerie|boutique/iu',
            'tea_room' => '/\bplats?\b|\bcuisine\b|chicha|le café|du café|restaurant|épicerie/iu',
            'restaurant' => '/chicha|le café|du café|votre café|épicerie|boutique/iu',
            'bakery' => '/\bplats?\b|\bcuisine\b|chicha|\bcarte\b|serveur|le café|restaurant|réservation/iu',
            'grocery' => '/\bplats?\b|\bcuisine\b|chicha|\bcarte\b|serveur|\btables?\b|le café|restaurant|recette|réservation/iu',
            'shop' => '/\bplats?\b|\bcuisine\b|chicha|\bcarte\b|serveur|\btables?\b|café|restaurant|recette|réservation/iu',
            'other' => '/\bplats?\b|\bcuisine\b|chicha|\bcarte\b|serveur|\btables?\b|café|restaurant|recette|réservation/iu',
        ][$type->value];
        // « Les commandes … à laisser ouvert sur une tablette » : \btables?\b ne la compte pas
        $texts = array_map(static fn (Feature $f) => $f->label($type), Feature::forActivity($type));
        $words = Lexicon::for($type);
        array_walk_recursive($words, static function (string $text) use (&$texts): void { $texts[] = $text; });
        foreach ($texts as $text) {
            self::assertDoesNotMatchRegularExpression($foreign, $text);
            self::assertDoesNotMatchRegularExpression('/\bde le\b|\bà le\b|\ble épicerie|\bdu établissement/iu', $text);
        }
    }
}
