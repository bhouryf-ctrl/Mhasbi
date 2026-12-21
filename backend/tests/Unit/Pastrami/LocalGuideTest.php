<?php

namespace App\Tests\Unit\Pastrami;

use App\Service\Pastrami\LocalGuide;
use App\Service\Pastrami\PlatformMap;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;

/**
 * Questions réelles en derja (lettres latines et arabes) et en français : bonne écriture reconnue,
 * bon écran proposé, bouton montré qui existe dans la carte, aucune action faite à la place de l'utilisateur.
 */
final class LocalGuideTest extends TestCase
{
    private static function screens(): array
    {
        $map = new PlatformMap(\dirname(__DIR__, 3).'/config/pastrami/platform_map.json');

        return array_map(static fn ($s) => ['locked' => false] + $s, $map->screens());
    }

    /** @return iterable<string, array{string, string, ?string}> question, écriture, écran attendu */
    public static function questions(): iterable
    {
        yield 'ventes du matin' => ['kifech nsajjel el bi3 mta3 sbe7 ?', 'derja', 'count'];
        yield 'ajouter une facture' => ['win nzid facture ?', 'derja', 'delivery'];
        yield 'stock qui manque' => ['3lech el stock na9es ?', 'derja', 'stock'];
        yield 'fuite probable' => ['chnouwa ma3neha fuite probable ?', 'derja', 'leak'];
        yield 'nouvel employé' => ['kifech nzid khadem jdid ?', 'derja', 'settings'];
        yield 'prix du capucin' => ['nheb nbaddel soum el capucin', 'derja', 'catalog'];
        yield 'planning derja' => ['kifech na3mel el planning ?', 'derja', 'planning'];
        yield 'formules en arabe' => ['شنوة الفرق بين Pro و Premium ؟', 'ar', 'subscription'];
        yield 'fermer la caisse' => ['je veux fermer la caisse', 'fr', 'closure'];
        yield 'qui est présent' => ['chkoun 7adher lyoum ?', 'derja', 'attendance'];
        yield 'crédit fournisseurs' => ['win nchouf el kridi mta3 el fournisseurs ?', 'derja', 'suppliers'];
        yield 'nouveau fournisseur' => ['win nzid fournisseur jdid ?', 'derja', 'suppliers'];
        yield 'facture du fournisseur' => ['jebt facture mta3 el fournisseur, win nsawarha ?', 'derja', 'delivery'];
        yield 'inventaire derja' => ['kifech na3mel inventaire ?', 'derja', 'stock'];
        yield 'verres cassés' => ['tkassret 3 kesset, win n7otha ?', 'derja', 'stock'];
        yield 'dépense loyer' => ['nheb nzid dépense mta3 el kra', 'derja', 'expenses'];
        yield 'commandes des tables' => ['win el commandes mta3 el tawla ?', 'derja', 'orders'];
        yield 'caisse en arabe' => ['كيفاش نسكر الكاسة ؟', 'ar', 'closure'];
        yield 'facture en arabe' => ['وين نزيد الفاتورة ؟', 'ar', 'delivery'];
        yield 'stock en arabe' => ['نحب نشوف الستوك', 'ar', 'stock'];
        yield 'planning en arabe' => ['كيفاش نعمل البلانينغ ؟', 'ar', 'planning'];
        yield 'présence en arabe' => ['شكون حاضر اليوم ؟', 'ar', 'attendance'];
        yield 'nouvel article' => ['Comment ajouter un nouvel article ?', 'fr', 'catalog'];
        yield 'factures à vérifier' => ['Où je vois les factures à vérifier ?', 'fr', 'documents'];
        yield 'planning français' => ['Comment faire le planning de la semaine ?', 'fr', 'planning'];
        yield 'bilan du mois' => ['Je veux voir le bilan du mois', 'fr', 'summary'];
        yield 'commande fournisseur' => ['Comment passer une commande fournisseur ?', 'fr', 'purchase_order'];
        yield 'fiabilité anti-fuite' => ['C\'est quoi la fiabilité dans l\'anti-fuite ?', 'fr', 'leak'];
        yield 'déclarer une perte' => ['Je veux déclarer une perte', 'fr', 'stock'];
        yield 'pointer les absents' => ['Comment pointer les absents ?', 'fr', 'attendance'];
        yield 'congé' => ['nheb nzid conji', 'derja', 'staff_requests'];
        yield 'salaires' => ['kifech nchouf el chhriya mta3 el khadma ?', 'derja', 'payroll'];
        yield 'langue' => ['win nbaddel el langue ?', 'derja', 'settings'];
        yield 'qr code des tables' => ['kifech nchouf el QR code mta3 el tawla ?', 'derja', 'tables'];
        yield 'fin de service' => ['chnouwa b9a mel fa7m ba3d el service ?', 'derja', 'handover'];
        yield 'rien de clair' => ['Bonjour', 'fr', null];
    }

    #[DataProvider('questions')]
    public function testAnswersInTheRightScriptWithTheRightScreen(string $question, string $script, ?string $screen): void
    {
        $screens = self::screens();
        self::assertSame($script, LocalGuide::script($question));
        $answer = LocalGuide::answer($question, $screens);
        self::assertSame($screen, $answer['matched']);

        foreach ($answer['actions'] as $action) {
            // Pastrami montre et emmène, il ne fait rien à la place de l'utilisateur
            self::assertContains($action['type'], ['open', 'show', 'replies', 'tour']);
            if ('show' === $action['type']) {
                self::assertTrue(PlatformMap::hasGuide($screens, $action['screen'], $action['guide_id']), 'bouton inventé : '.$action['guide_id']);
            }
            if ('open' === $action['type']) {
                self::assertNotNull(PlatformMap::find($screens, $action['screen']), 'écran inventé : '.$action['screen']);
            }
        }
        // Réponse dans l'écriture de la question
        match ($script) {
            'ar' => self::assertMatchesRegularExpression('/\p{Arabic}/u', $answer['text']),
            'fr' => self::assertDoesNotMatchRegularExpression('/\p{Arabic}|Nwasslek|Ma fhemtekch/u', $answer['text']),
            default => self::assertMatchesRegularExpression('/Nwasslek|Ma fhemtekch|mouch/u', $answer['text']),
        };
    }

    public function testOnlyTheWelcomeHasAnEmoji(): void
    {
        self::assertStringContainsString('👋', LocalGuide::welcome('fr')['text']);
        foreach (['found', 'locked', 'unknown', 'off', 'quota'] as $key) {
            self::assertDoesNotMatchRegularExpression('/[\x{1F300}-\x{1FAFF}]/u', LocalGuide::say('derja', $key, 'Stock'));
        }
    }

    public function testEveryToursStepPointsToAKnownScreenAndButton(): void
    {
        $map = new PlatformMap(\dirname(__DIR__, 3).'/config/pastrami/platform_map.json');
        $screens = self::screens();
        foreach ($map->tours() as $tour) {
            foreach ($tour['steps'] as $step) {
                self::assertNotNull(PlatformMap::find($screens, $step['screen']), $tour['id']);
                if (null !== $step['guide_id']) {
                    self::assertTrue(PlatformMap::hasGuide($screens, $step['screen'], $step['guide_id']), $tour['id'].' : '.$step['guide_id']);
                }
            }
        }
    }
}
