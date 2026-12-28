<?php

namespace App\Service\Site;

use App\Entity\Plan;
use App\Enum\BusinessType;
use App\Enum\Feature;
use App\Service\Billing\Subscriptions;
use App\Service\Pastrami\LocalGuide;
use App\Service\Pastrami\PastramiModel;
use App\Service\Pastrami\PastramiModelFactory;
use Psr\Log\LoggerInterface;
use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\RateLimiter\RateLimiterFactory;

/**
 * Assistant du site public : répond aux visiteurs sur les services, les métiers et les prix de Mhasbi.
 * Il ne lit aucune donnée d'établissement et ne garde pas les conversations.
 * Les prix viennent des formules enregistrées. Sans modèle (clé absente, plafond du jour, panne),
 * il répond avec les réponses préparées de config/site/answers.json.
 */
final class SiteAssistant
{
    public const MAX_LENGTH = 600;
    private const HISTORY = 8;

    /** Activités montrées sur le site */
    private const TRADES = [BusinessType::Cafe, BusinessType::TeaRoom, BusinessType::Restaurant, BusinessType::Bakery, BusinessType::Grocery, BusinessType::Shop];

    /** Mots qui désignent une activité, écrits comme le fait {@see normalize()} */
    private const TRADE_WORDS = [
        'tea_room' => ['salon de the', 'صالون شاي'],
        'restaurant' => ['restaurant', 'resto', 'fast food', 'pizzeria', 'مطعم'],
        'bakery' => ['boulangerie', 'patisserie', 'مخبزه'],
        'grocery' => ['epicerie', 'superette', '3attar', 'عطار'],
        'shop' => ['boutique', 'magasin', 'بوتيك'],
        'cafe' => ['cafe', '9ahwa', 'kahwa', 'قهوه'],
    ];

    private readonly ?PastramiModel $model;

    public function __construct(
        PastramiModelFactory $models,
        private readonly Subscriptions $subscriptions,
        private readonly LoggerInterface $logger,
        private readonly RateLimiterFactory $siteChatDayLimiter,
        #[Autowire('%kernel.project_dir%/config/site')] private readonly string $dir,
    ) {
        $this->model = $models->create();
    }

    /**
     * @param list<array{role: string, content: string}> $messages le dernier est la question du visiteur
     *
     * @return array{text: string, link: string|null, local: bool}
     */
    public function reply(array $messages): array
    {
        $question = $messages[array_key_last($messages)]['content'];
        if (null === $this->model || !$this->siteChatDayLimiter->create('site')->consume()->isAccepted()) {
            return $this->local($question);
        }
        try {
            $response = $this->model->reply(
                [['type' => 'text', 'text' => $this->instructions(), 'cacheControl' => ['type' => 'ephemeral']]],
                self::conversation($messages),
                [],
            );
        } catch (\Throwable $e) {
            $this->logger->warning('Assistant du site : le modèle ne répond pas ({error})', ['error' => $e->getMessage()]);

            return $this->local($question);
        }
        $text = trim(implode("\n", array_column(array_filter($response['blocks'], static fn ($b) => 'text' === $b['type']), 'text')));
        if ('' === $text || 'refusal' === $response['stop']) {
            return $this->local($question);
        }

        return ['text' => $text, 'link' => $this->match($question)['link'] ?? null, 'local' => false];
    }

    /**
     * Les derniers messages, en commençant par le visiteur et en alternant les rôles.
     *
     * @param list<array{role: string, content: string}> $messages
     *
     * @return list<array{role: string, content: string}>
     */
    private static function conversation(array $messages): array
    {
        $out = [];
        foreach (\array_slice($messages, -self::HISTORY) as $m) {
            $last = array_key_last($out);
            if (null === $last && 'user' !== $m['role']) {
                continue;
            }
            if (null !== $last && $out[$last]['role'] === $m['role']) {
                $out[$last]['content'] .= "\n".$m['content'];
            } else {
                $out[] = $m;
            }
        }

        return $out;
    }

    /** @return array{text: string, link: string|null, local: bool} */
    private function local(string $question): array
    {
        $script = LocalGuide::script($question);
        $key = [LocalGuide::ARABIC => 'ar', LocalGuide::FRENCH => 'fr'][$script] ?? 'derja';
        $found = $this->match($question);
        if (null === $found) {
            return ['text' => [
                'fr' => 'Je ne sais pas répondre à cela. Je peux vous parler des prix, de la caisse, du stock, de l’équipe ou de l’essai gratuit.',
                'derja' => 'Ma na3rafech njaweb 3la hedhi. Najjem na7kilek 3al prix, el caisse, el stock, el équipe walla el essai gratuit.',
                'ar' => 'ما نعرفش نجاوب على هذي. نجم نحكيلك على الأسعار، الكاسة، الستوك، الفريق ولا التجربة المجانية.',
            ][$key], 'link' => null, 'local' => true];
        }

        return ['text' => $found[$key] ?? $this->prices($question, $key), 'link' => $found['link'], 'local' => true];
    }

    /** @return array<string, mixed>|null réponse préparée qui partage le plus de mots avec la question */
    private function match(string $question): ?array
    {
        $q = self::normalize($question);
        $best = null;
        $top = 0;
        foreach ($this->answers() as $answer) {
            $score = 0;
            foreach ($answer['words'] as $word) {
                // Une expression de plusieurs mots est plus précise qu'un mot seul
                $score += str_contains($q, ' '.$word.' ') ? 1 + 2 * substr_count($word, ' ') : 0;
            }
            if ($score > $top) {
                [$best, $top] = [$answer, $score];
            }
        }

        return $best;
    }

    private function prices(string $question, string $key): string
    {
        $q = self::normalize($question);
        foreach (self::TRADE_WORDS as $value => $words) {
            foreach ($words as $word) {
                if (!str_contains($q, ' '.$word.' ')) {
                    continue;
                }
                $type = BusinessType::from($value);
                $list = implode(', ', array_map(static fn (Plan $p) => $p->getName().' '.self::dinars($p->price('month', $type)), $this->plansOf($type)));

                return [
                    'fr' => sprintf('Prix TTC par mois : %s. À l’année, vous payez 10 mois au lieu de 12. L’essai de 30 jours est gratuit.', $list),
                    'derja' => sprintf('El prix TTC fech chhar : %s. Bel 3am, tkhalles 10 chhour 3oudh 12. El essai 30 jours blech.', $list),
                    'ar' => sprintf('السعر TTC في الشهر: %s. بالعام تخلص 10 شهور عوض 12. التجربة 30 يوم بلاش.', $list),
                ][$key];
            }
        }
        $all = [];
        foreach (self::TRADES as $type) {
            foreach ($this->plansOf($type) as $plan) {
                $all[] = $plan->price('month', $type);
            }
        }
        [$low, $high] = [] === $all ? ['', ''] : [self::dinars(min($all)), self::dinars(max($all))];

        return [
            'fr' => sprintf('De %s à %s TTC par mois, selon votre métier et la formule. Quel est votre métier ?', $low, $high),
            'derja' => sprintf('Men %s l %s TTC fech chhar, 7asb el métier w el formule. Chnouwa el métier mta3ek ?', $low, $high),
            'ar' => sprintf('من %s إلى %s TTC في الشهر، حسب الخدمة والفورمول. شنوة خدمتك؟', $low, $high),
        ][$key];
    }

    /** Règles, réponses vérifiées et formules : tout ce que le modèle a le droit de dire. */
    private function instructions(): string
    {
        $facts = array_values(array_filter(array_column($this->answers(), 'fr')));
        $plans = [];
        foreach (self::TRADES as $type) {
            foreach ($this->plansOf($type) as $plan) {
                $plans[$type->label()][$plan->getName()] = [
                    'prix' => self::dinars($plan->price('month', $type)).' TTC par mois ou '.self::dinars($plan->price('year', $type)).' TTC par an',
                    'comprend' => array_values(array_map(static fn (Feature $f) => $f->label($type), array_filter(Feature::forActivity($type), static fn (Feature $f) => $plan->includes($f, $type)))),
                ];
            }
        }
        $features = [];
        foreach (Feature::cases() as $feature) {
            $features[$feature->label()] = $feature->description();
        }

        return trim((string) file_get_contents($this->dir.'/system_prompt.md'))
            ."\n\n# Réponses vérifiées\n- ".implode("\n- ", $facts)
            ."\n\n# Fonctions\n".json_encode($features, \JSON_UNESCAPED_UNICODE)
            ."\n\n# Formules et prix par métier (un établissement)\n".json_encode($plans, \JSON_UNESCAPED_UNICODE);
    }

    /** @return list<Plan> */
    private function plansOf(BusinessType $type): array
    {
        return array_values(array_filter($this->subscriptions->plans(), static fn (Plan $p) => $p->isOfferedTo($type)));
    }

    /** @return list<array<string, mixed>> */
    private function answers(): array
    {
        return json_decode((string) file_get_contents($this->dir.'/answers.json'), true, 16, \JSON_THROW_ON_ERROR);
    }

    private static function dinars(int $millimes): string
    {
        return number_format($millimes / 1000, 0, ',', ' ').' DT';
    }

    /** Minuscules sans accents ni ponctuation, entre deux espaces pour chercher des mots entiers. */
    private static function normalize(string $text): string
    {
        $t = strtr(mb_strtolower($text), ['é' => 'e', 'è' => 'e', 'ê' => 'e', 'à' => 'a', 'â' => 'a', 'ô' => 'o', 'î' => 'i', 'ï' => 'i', 'ù' => 'u', 'û' => 'u', 'ç' => 'c', '’' => "'", 'أ' => 'ا', 'إ' => 'ا', 'آ' => 'ا', 'ة' => 'ه', 'ى' => 'ي', '-' => ' ']);
        $t = preg_replace('/[^\p{L}\p{N}\']+/u', ' ', $t) ?? $t;
        // « l'essai » compte aussi comme « essai »
        $t .= ' '.preg_replace("/\\b[a-z]{1,2}'/u", ' ', $t);
        // « القهوة » compte aussi comme « قهوة »
        $t .= ' '.preg_replace('/(?<!\p{L})(وال|بال|لل|ال)(?=\p{L}{3})/u', '', $t);

        return ' '.trim(preg_replace('/\s+/u', ' ', $t) ?? $t).' ';
    }
}
