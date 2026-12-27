<?php

namespace App\Service\Customer;

use Symfony\Component\HttpFoundation\RequestStack;
use Twig\Extension\AbstractExtension;
use Twig\TwigFilter;
use Twig\TwigFunction;

/**
 * Langue des pages ouvertes par les clients : français, ou arabe standard avec ?lang=ar.
 * Le choix reste dans l'adresse (aucun cookie), et suit le client d'une page à l'autre.
 */
final class CustomerLanguage extends AbstractExtension
{
    /** Lettres fixes minimum pour reconnaître un message avec des valeurs : « le {0} » irait avec n'importe quoi */
    private const MIN_LETTERS = 5;

    public function __construct(private readonly RequestStack $requests)
    {
    }

    public function getFilters(): array
    {
        return [new TwigFilter('say', $this->say(...))];
    }

    public function getFunctions(): array
    {
        return [
            new TwigFunction('customer_lang', $this->lang(...)),
            new TwigFunction('customer_query', fn (): string => 'ar' === $this->lang() ? '?lang=ar' : ''),
            new TwigFunction('customer_texts', $this->texts(...)),
        ];
    }

    public function lang(): string
    {
        return 'ar' === ($this->requests->getMainRequest()?->query->all()['lang'] ?? null) ? 'ar' : 'fr';
    }

    /** Un texte de la page (ou un message du serveur) dans la langue du client ; inconnu, il reste tel quel. */
    public function say(?string $fr, string|int|null ...$args): string
    {
        $text = $fr ?? '';
        if ('ar' === $this->lang()) {
            $text = $this->texts()[$text] ?? self::fromPattern($text) ?? preg_replace('/\bTable (\d+)/u', 'الطاولة $1', $text);
        }

        return strtr($text, array_combine(array_map(static fn (int $i) => '{'.$i.'}', array_keys($args)), array_map(strval(...), $args)));
    }

    /** @return array<string, string> textes à donner au JavaScript de la page ; vide en français */
    public function texts(): array
    {
        return 'ar' === $this->lang() ? ArabicTexts::PAGES + ArabicTexts::SERVER : [];
    }

    private static function fromPattern(string $text): ?string
    {
        $best = null;
        $score = self::MIN_LETTERS - 1;
        foreach (ArabicTexts::SERVER as $fr => $ar) {
            if (!str_contains($fr, '{')) {
                continue;
            }
            $letters = preg_match_all('/\p{L}/u', (string) preg_replace('/\{\d+\}/', '', $fr));
            $pattern = '/^'.preg_replace('/\\\\\{(\d+)\\\\\}/', '(.*)', preg_quote($fr, '/')).'$/u';
            if ($letters <= $score || !preg_match($pattern, $text, $m)) {
                continue;
            }
            preg_match_all('/\{(\d+)\}/', $fr, $slots);
            $values = [];
            foreach ($slots[1] as $i => $slot) {
                $values['{'.$slot.'}'] = str_replace(' DT', ' د.ت', $m[$i + 1]);
            }
            [$best, $score] = [strtr($ar, $values), $letters];
        }

        return $best;
    }
}
