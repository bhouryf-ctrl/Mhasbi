<?php

namespace App\Service\Pastrami;

/**
 * Réponses de Pastrami sans appel au modèle : reconnaît l'écriture de la question (lettres arabes,
 * derja en lettres latines, français) et l'écran dont elle parle, grâce aux mots de la carte.
 * Sert pour les questions fréquentes, quand le quota est atteint et quand le modèle est hors service.
 */
final class LocalGuide
{
    /** Derja en lettres arabes */
    public const ARABIC = 'ar';
    /** Arabe standard : une question en lettres arabes, l'application étant en « العربية » */
    public const STANDARD = 'arb';
    public const DERJA = 'derja';
    public const FRENCH = 'fr';

    /** Mots courants de la derja écrite en lettres latines. */
    private const DERJA_WORDS = ['chnouwa', 'chnowa', 'chnou', 'kifech', 'kifach', 'win', 'wein', 'nheb', 'n7eb', 't7eb', 'nhab', 'barcha', 'taw', 'lyoum', 'mta3', 'mte3', 'ena', 'ana', 'enti', '3andi', '3lech', 'ya5i', 'yekhi', 'famma', 'fama', 'chkoun', 'nzid', 'nbaddel', 'nsajjel', 'nchouf', 'nsakker', 'na3mel', 'na9ra', 'ma3neha', 'ahla', 'aslema', 'behi', 'mrigel', 'yezzi', 'wala', 'elli', 'lezem', 'nfhem', 'jebt', 'na9es', 'kol', 'chwaya', 'b9a', 'sbe7', 'la3chiya', 'bech', 'ken', 'mouch', 'yesser', 'brabi', 'sahbi'];

    /** Mots français courants qui ne sont pas de la derja. */
    private const FRENCH_WORDS = ['je', 'veux', 'comment', 'pourquoi', 'où', 'est', 'mon', 'ma', 'mes', 'le', 'la', 'les', 'une', 'un', 'des', 'faire', 'voir', 'ajouter', 'quoi', 'quel', 'quelle', 'bonjour', 'avec', 'pour', 'dans', 'sur', 'aide', 'peux', 'puis', 'faut', 'il', 'ne', 'pas', 'qu\'est-ce', 'c\'est', 'fermer'];

    public static function script(string $text): string
    {
        if (preg_match('/\p{Arabic}/u', $text)) {
            $arabic = preg_match_all('/\p{Arabic}/u', $text);
            $latin = preg_match_all('/[a-z]/i', $text);
            if ($arabic >= $latin) {
                return self::ARABIC;
            }
        }
        $words = preg_split('/[^\p{L}\p{N}\']+/u', mb_strtolower($text), -1, \PREG_SPLIT_NO_EMPTY) ?: [];
        $derja = 0;
        $french = 0;
        foreach ($words as $w) {
            // Chiffres dans un mot : 3 (ع), 7 (ح), 9 (ق), 5 (خ), 2 (ء)
            if (preg_match('/[a-z][2-9]|[2-9][a-z]/', $w)) {
                $derja += 2;
            } elseif (\in_array($w, self::DERJA_WORDS, true)) {
                ++$derja;
            } elseif (\in_array($w, self::FRENCH_WORDS, true)) {
                ++$french;
            }
        }

        return $derja > 0 && $derja >= $french ? self::DERJA : self::FRENCH;
    }

    /** Écriture de la réponse : comme la question, et en arabe standard si c'est la langue de l'application. */
    public static function scriptFor(string $text, string $lang): string
    {
        $script = self::script($text);

        return self::ARABIC === $script && self::STANDARD === $lang ? self::STANDARD : $script;
    }

    /**
     * Écran dont parle la question, d'après les mots de la carte. null : rien de clair.
     *
     * @param list<array<string, mixed>> $screens
     */
    public static function match(string $text, array $screens): ?array
    {
        $t = ' '.self::normalize($text).' ';
        $best = null;
        $bestScore = 0;
        foreach ($screens as $screen) {
            $score = 0;
            foreach ([...$screen['words'], $screen['name']] as $word) {
                $w = self::normalize($word);
                if ('' === $w) {
                    continue;
                }
                // Mot entier (ou expression), pour que « ma » ne trouve pas « marge »
                if (str_contains($t, ' '.$w.' ')) {
                    $score += 2 + substr_count($w, ' ');
                } elseif (mb_strlen($w) >= 5 && str_contains($t, $w)) {
                    ++$score;
                }
            }
            if ($score > $bestScore) {
                [$best, $bestScore] = [$screen, $score];
            }
        }

        return $best;
    }

    /**
     * Réponse locale complète : texte et actions (ouvrir l'écran, montrer le premier bouton).
     *
     * @param list<array<string, mixed>> $screens
     *
     * @return array{text: string, actions: list<array<string, mixed>>, matched: ?string}
     */
    public static function answer(string $question, array $screens, string $lang = 'fr', ?string $script = null): array
    {
        $script ??= self::script($question);
        $screen = self::match($question, $screens);
        if (null === $screen) {
            return ['text' => self::say($script, 'unknown'), 'actions' => self::starters($script), 'matched' => null];
        }
        $name = $screen['name'];
        if ($screen['locked'] ?? false) {
            return ['text' => self::say($script, 'locked', $name), 'actions' => [['type' => 'open', 'screen' => 'subscription', 'label' => self::label($script, 'plans')]], 'matched' => $screen['id']];
        }
        $steps = $screen['tasks'][0]['steps'] ?? [];
        $text = self::say($script, 'found', $name);
        if ([] !== $steps && self::FRENCH === $script) {
            $text .= "\n".implode("\n", array_map(static fn ($i, $s) => ($i + 1).'. '.$s, array_keys($steps), $steps));
        }
        $actions = [['type' => 'open', 'screen' => $screen['id'], 'label' => self::label($script, 'go')]];
        $first = $screen['actions'][0]['guide_id'] ?? null;
        if (null !== $first) {
            $actions[] = ['type' => 'show', 'screen' => $screen['id'], 'guide_id' => $first, 'text' => $screen['actions'][0]['label'], 'label' => self::label($script, 'show')];
        }

        return ['text' => $text, 'actions' => $actions, 'matched' => $screen['id']];
    }

    /** Bulle d'accueil (le seul message avec un emoji). */
    public static function welcome(string $lang): array
    {
        $script = \in_array($lang, [self::ARABIC, self::STANDARD], true) ? $lang : self::DERJA;

        return ['text' => self::say($script, 'welcome'), 'actions' => self::starters($script)];
    }

    /** @return list<array<string, mixed>> */
    public static function starters(string $script): array
    {
        $replies = match ($script) {
            self::ARABIC => ['نسجل البيع', 'نشوف الستوك', 'نسكر الكاسة', 'نفهم التطبيقة'],
            self::STANDARD => ['تسجيل المبيعات', 'عرض المخزون', 'إغلاق الصندوق', 'فهم التطبيق'],
            self::FRENCH => ['Enregistrer les ventes', 'Voir le stock', 'Fermer la caisse', 'Comprendre l\'app'],
            default => ['Nsajjel el bi3', 'Nchouf el stock', 'Nsakker el caisse', 'Nfhem el app'],
        };

        return [['type' => 'replies', 'replies' => $replies]];
    }

    public static function say(string $script, string $key, string $name = ''): string
    {
        $texts = [
            self::DERJA => [
                'welcome' => 'Ahla bik ! Ana Pastrami 👋 Chnouwa t7eb ta3mel lyoum ?',
                'found' => "Hedhi fi « $name ». Nwasslek ghadi ?",
                'locked' => "« $name » mouch fi el formule mta3ek. Tnajjem tchouf el formules bech ta3ref chnouwa tzid.",
                'unknown' => 'Ma fhemtekch belgdé. Chnouwa t7eb ta3mel ?',
                'off' => 'Pastrami yer9od chwaya… 3awed ba3d chwaya. Ama hedha elli na3rfou :',
                'quota' => 'Lyoum 7kina barcha ! El quota mta3 lyoum wfé, 3awed ghodwa. Ama hedha elli na3rfou :',
            ],
            self::ARABIC => [
                'welcome' => 'أهلا بيك! أنا Pastrami 👋 شنوة تحب تعمل اليوم؟',
                'found' => "هذي في « $name ». نوصلك غادي؟",
                'locked' => "« $name » موش في الفورمول متاعك. تنجم تشوف الفورمولات باش تعرف شنوة تزيد.",
                'unknown' => 'ما فهمتكش بالقدا. شنوة تحب تعمل؟',
                'off' => 'Pastrami يرقد شوية… عاود بعد شوية. أما هذا اللي نعرفو:',
                'quota' => 'اليوم حكينا برشا! الكوطا متاع اليوم وفات، عاود غدوة. أما هذا اللي نعرفو:',
            ],
            self::STANDARD => [
                'welcome' => 'مرحبًا! أنا Pastrami 👋 ماذا تريد أن تفعل اليوم؟',
                'found' => "تجد ذلك في « $name ». هل آخذك إلى هناك؟",
                'locked' => "« $name » غير مشمولة في باقتك. اطّلع على الباقات لترى ما تضيفه.",
                'unknown' => 'لم أفهم جيدًا. ماذا تريد أن تفعل؟',
                'off' => 'يأخذ Pastrami قيلولة قصيرة… أعد المحاولة لاحقًا. هذا ما أعرفه الآن:',
                'quota' => 'تحدّثنا كثيرًا اليوم! بلغنا حدّ اليوم، عد غدًا. هذا ما أعرفه الآن:',
            ],
            self::FRENCH => [
                'welcome' => 'Salut ! Moi c\'est Pastrami 👋 Qu\'est-ce que tu veux faire aujourd\'hui ?',
                'found' => "C'est dans « $name ». Je t'y emmène ?",
                'locked' => "« $name » n'est pas dans ta formule. Regarde les formules pour voir ce qu'elle apporte.",
                'unknown' => 'Je n\'ai pas bien compris. Qu\'est-ce que tu veux faire ?',
                'off' => 'Pastrami fait une petite sieste… Réessaie plus tard. Voici ce que je sais déjà :',
                'quota' => 'On a beaucoup parlé aujourd\'hui ! Le quota du jour est atteint, reviens demain. Voici ce que je sais déjà :',
            ],
        ];

        return $texts[$script][$key];
    }

    public static function label(string $script, string $key): string
    {
        return [
            self::DERJA => ['go' => 'Wassalni lghadi', 'show' => 'Warrini win', 'plans' => 'Nchouf el formules'],
            self::ARABIC => ['go' => 'وصلني لغادي', 'show' => 'وريني وين', 'plans' => 'نشوف الفورمولات'],
            self::STANDARD => ['go' => 'خذني إلى هناك', 'show' => 'أرني أين', 'plans' => 'عرض الباقات'],
            self::FRENCH => ['go' => 'Emmène-moi', 'show' => 'Montre-moi où', 'plans' => 'Voir les formules'],
        ][$script][$key];
    }

    private static function normalize(string $text): string
    {
        $t = mb_strtolower(trim($text));
        $t = strtr($t, ['é' => 'e', 'è' => 'e', 'ê' => 'e', 'à' => 'a', 'â' => 'a', 'ô' => 'o', 'î' => 'i', 'ï' => 'i', 'ù' => 'u', 'û' => 'u', 'ç' => 'c', '’' => "'", 'أ' => 'ا', 'إ' => 'ا', 'آ' => 'ا', 'ة' => 'ه', 'ى' => 'ي']);
        $t = preg_replace('/[^\p{L}\p{N}\' ]+/u', ' ', $t) ?? $t;

        return trim(preg_replace('/\s+/u', ' ', $t) ?? $t);
    }
}
