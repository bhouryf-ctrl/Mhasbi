<?php

namespace App\Service\Summary;

use App\Entity\Cafe;
use App\Service\Money;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Résumé du soir pour le propriétaire (WhatsApp, e-mail, carte « Résumé du soir » de Ma journée).
 * Tous les chiffres sont calculés ici, à partir des données de l'application ; le texte est
 * écrit en derja (par défaut), en français ou en arabe.
 */
final class EveningDigest
{
    /** Écart de caisse jugé anormal : plus de 2 DT, ou plus de 1 % de l'encaissé */
    public const ABNORMAL_GAP = 2000;

    private const DAYS = [
        'derja' => ['', 'lethnin', 'thleth', 'larb3a', 'lkhmis', 'jem3a', 'sebt', 'a7ad'],
        'fr' => ['', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'],
        'ar' => ['', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'],
    ];

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly DailySummary $daily,
        private readonly DayReport $dayReport,
        private readonly PartnerDiscounts $partners,
    ) {
    }

    /**
     * @param array{language: string, items: array<string, bool>}|null $settings
     *
     * @return array<string, mixed>
     */
    public function build(Cafe $cafe, \DateTimeImmutable $day, ?array $settings = null): array
    {
        $settings ??= $cafe->getEveningSummarySettings();
        $day = $day->setTime(0, 0);
        $s = $this->daily->build($cafe, $day);
        $before = $this->daily->build($cafe, $day->modify('-7 days'));

        $revenue = $s['revenue'];
        $previous = $before['revenue'];
        $tableOrders = array_sum(array_map(static fn ($c) => $c['tableOrders'] ? ($c['totalCollected'] ?? 0) : 0, $s['closures']));
        // Comparaison seulement quand toutes les caisses de la semaine dernière sont aussi fermées aujourd'hui
        $registersToday = array_column($s['closures'], 'register');
        $complete = [] !== $before['closures'] && [] === array_diff(array_column($before['closures'], 'register'), $registersToday);
        $change = $complete && $previous > 0 ? (int) round(($revenue - $previous) / $previous * 100) : null;

        $registers = [];
        foreach ($s['closures'] as $c) {
            if ($c['tableOrders']) {
                continue;
            }
            $collected = $c['totalCollected'] ?? 0;
            $registers[] = [
                'register' => $c['register'],
                'gap' => $c['cashGap'],
                'abnormal' => null !== $c['cashGap'] && abs($c['cashGap']) > max(self::ABNORMAL_GAP, intdiv($collected, 100)),
                'countedBy' => $c['countedBy'],
            ];
        }

        $leak = null;
        if (null !== $s['leak']) {
            $leak = [
                'total' => $s['leak']['total'],
                'incomplete' => 0 === $s['leak']['counted'] && 0 === $s['leak']['money'],
                'product' => $s['leak']['products'][0]['product'] ?? null,
                'productGap' => $s['leak']['products'][0]['gapValue'] ?? null,
            ];
        }

        // Mêmes chiffres que « Ma journée » : sorties d'argent payées et solde de la journée
        $report = $this->dayReport->build($cafe, $day);
        $data = [
            'date' => $day->format('Y-m-d'),
            'cafe' => $cafe->getName(),
            'revenue' => $revenue,
            'tableOrders' => $tableOrders,
            'closed' => [] !== $s['closures'],
            'previous' => $previous,
            'change' => $change,
            'outflows' => $report['cashOut'],
            'balance' => $revenue - $report['cashOut'],
            'registers' => $registers,
            'leak' => $leak,
            'partners' => $this->partners->forDay($cafe, $day),
            'toVerify' => $s['toVerify'],
        ];
        $data['attention'] = self::attention($data);
        $data['alert'] = [] !== array_filter($data['attention'], static fn ($a) => $a['alert']);
        $lang = $settings['language'];
        $data['language'] = $lang;
        $data['lines'] = self::lines($data, $settings['items'], $lang);
        if ('ar' === $lang) {
            $data['lines'] = array_map(static fn (array $l) => ['text' => str_replace(' DT', ' د.ت', $l['text'])] + $l, $data['lines']);
        }
        $data['title'] = self::title($data, $lang);
        $data['text'] = $data['title']."\n\n".implode("\n", array_column($data['lines'], 'text'));

        return $data;
    }

    /**
     * Un ou deux points d'attention, du plus important au moins important.
     *
     * @return list<array{key: string, alert: bool, text: array<string, string>}>
     */
    private static function attention(array $d): array
    {
        $out = [];
        foreach ($d['registers'] as $r) {
            if ($r['abnormal']) {
                $gap = ($r['gap'] > 0 ? '+' : '').Money::format($r['gap']);
                $out[] = ['key' => 'cash', 'alert' => true, 'text' => [
                    'derja' => sprintf('Caisse %s fiha écart %s, thabbet m3a elli 3add.', $r['register'], $gap),
                    'fr' => sprintf('Écart de %s sur la caisse %s : vérifiez avec la personne qui a compté.', $gap, $r['register']),
                    'ar' => sprintf('فارق %s في صندوق %s، تحقّق مع من قام بالعدّ.', $gap, $r['register']),
                ]];
            }
        }
        if (!$d['closed']) {
            $out[] = ['key' => 'closure', 'alert' => true, 'text' => [
                'derja' => 'Ma tsakkret 7atta caisse lyoum.',
                'fr' => 'Aucune caisse fermée aujourd\'hui.',
                'ar' => 'لم يُغلق أي صندوق اليوم.',
            ]];
        }
        if (null !== $d['leak'] && !$d['leak']['incomplete'] && null !== $d['leak']['product'] && $d['leak']['total'] > 0) {
            $out[] = ['key' => 'leak', 'alert' => true, 'text' => [
                'derja' => sprintf('%s fih écart, a3mel comptage ghodwa.', $d['leak']['product']),
                'fr' => sprintf('Écart sur %s : faites un comptage demain.', $d['leak']['product']),
                'ar' => sprintf('فارق في %s، قم بجرد غدًا.', $d['leak']['product']),
            ]];
        }
        if (null !== $d['change'] && $d['change'] <= -30) {
            $out[] = ['key' => 'sales', 'alert' => true, 'text' => [
                'derja' => sprintf('El bi3a hbatt %d %% 3la el semaine elli fetet.', abs($d['change'])),
                'fr' => sprintf('Ventes en baisse de %d %% par rapport à la semaine dernière.', abs($d['change'])),
                'ar' => sprintf('انخفضت المبيعات %d %% مقارنة بالأسبوع الماضي.', abs($d['change'])),
            ]];
        }
        if ($d['toVerify'] > 0) {
            $out[] = ['key' => 'documents', 'alert' => false, 'text' => [
                'derja' => sprintf('%d document(s) yestannew vérification.', $d['toVerify']),
                'fr' => sprintf('%d document%s à vérifier.', $d['toVerify'], $d['toVerify'] > 1 ? 's' : ''),
                'ar' => sprintf('%d وثيقة في انتظار المراجعة.', $d['toVerify']),
            ]];
        }

        return \array_slice($out, 0, 2);
    }

    private static function title(array $d, string $lang): string
    {
        $date = \DateTimeImmutable::createFromFormat('!Y-m-d', $d['date']);
        $dayName = self::DAYS[$lang][(int) $date->format('N')];

        return match ($lang) {
            'fr' => sprintf('📊 %s – résumé du %s', $d['cafe'], DailySummary::longDate($date)),
            'ar' => sprintf('📊 %s – ملخّص %s %s', $d['cafe'], $dayName, $date->format('d/m')),
            default => sprintf('📊 %s – résumé mta3 %s %s', $d['cafe'], $dayName, $date->format('d/m')),
        };
    }

    /**
     * Lignes du résumé, dans l'ordre : ventes, sorties, solde, caisse, fuite, remises, attention.
     *
     * @param array<string, bool> $items
     *
     * @return list<array{key: string, text: string, alert: bool}>
     */
    private static function lines(array $d, array $items, string $lang): array
    {
        $t = static fn (string $derja, string $fr, string $ar) => match ($lang) { 'fr' => $fr, 'ar' => $ar, default => $derja };
        $m = static fn (int $v) => Money::format($v);
        $lines = [];

        if ($items['sales'] ?? true) {
            if (!$d['closed']) {
                $text = $t('💰 Bi3a lyoum : ma famma 7atta caisse msakra', '💰 Ventes du jour : aucune caisse fermée', '💰 مبيعات اليوم: لا صندوق مغلق');
            } else {
                $cmp = null === $d['change']
                    ? $t(' (ma famma ch nqarnou)', ' (pas encore de comparaison)', ' (لا مقارنة بعد)')
                    : sprintf(' (%s%d %% %s)', $d['change'] > 0 ? '+' : ($d['change'] < 0 ? '−' : ''), abs($d['change']), $t('3la nafs nhar el semaine elli fetet', 'vs même jour la semaine dernière', 'مقارنة باليوم نفسه من الأسبوع الماضي'));
                $text = $t('💰 Bi3a lyoum : ', '💰 Ventes du jour : ', '💰 مبيعات اليوم: ').$m($d['revenue']).$cmp;
                if ($d['tableOrders'] > 0) {
                    $text .= $t(' – menhom commandes à table ', ' – dont commandes à table ', ' – منها طلبات الطاولات ').$m($d['tableOrders']);
                }
            }
            $lines[] = ['key' => 'sales', 'text' => $text, 'alert' => null !== $d['change'] && $d['change'] <= -30];
        }
        if ($items['outflows'] ?? true) {
            $lines[] = ['key' => 'outflows', 'text' => $t('💸 Flous kharjet : ', '💸 Sorties d\'argent : ', '💸 الأموال الخارجة: ').$m($d['outflows']), 'alert' => false];
        }
        if ($items['balance'] ?? true) {
            $lines[] = ['key' => 'balance', 'text' => $t('🏦 Solde mta3 lyoum : ', '🏦 Solde de la journée : ', '🏦 رصيد اليوم: ').$m($d['balance']), 'alert' => $d['balance'] < 0];
        }
        if (($items['cash'] ?? true) && [] !== $d['registers']) {
            $parts = array_map(static function ($r) use ($t, $m) {
                $state = null === $r['gap'] ? $t('ma t3addetch', 'non comptée', 'لم يُعدّ')
                    : (0 === $r['gap'] ? $t('s7i7a', 'juste', 'مطابق') : $t('écart ', 'écart ', 'فارق ').($r['gap'] > 0 ? '+' : '').$m($r['gap']).($r['abnormal'] ? ' ⚠️' : ''));

                return sprintf('%s %s', $r['register'], $state);
            }, $d['registers']);
            $lines[] = ['key' => 'cash', 'text' => $t('🧮 Caisse : ', '🧮 Caisse : ', '🧮 الصندوق: ').implode(' · ', $parts), 'alert' => [] !== array_filter($d['registers'], static fn ($r) => $r['abnormal'])];
        }
        if (($items['leak'] ?? true) && null !== $d['leak']) {
            $l = $d['leak'];
            $text = $l['incomplete']
                ? $t('🛡️ Fuite : données incomplètes (ma famma ch comptage)', '🛡️ Fuite estimée : données incomplètes', '🛡️ التسرّب: بيانات ناقصة')
                : $t('🛡️ Fuite estimée : ', '🛡️ Fuite estimée : ', '🛡️ التسرّب المقدّر: ').$m($l['total']).(null !== $l['product'] ? $t(' – akther produit : ', ' – produit le plus en écart : ', ' – المنتج الأكثر فارقًا: ').$l['product'] : '');
            $lines[] = ['key' => 'leak', 'text' => $text, 'alert' => !$l['incomplete'] && $l['total'] > 0];
        }
        if (($items['partners'] ?? true) && null !== $d['partners'] && $d['partners']['count'] > 0) {
            $lines[] = ['key' => 'partners', 'text' => sprintf('%s%s (%d)', $t('🤝 Remises partenaires : ', '🤝 Remises partenaires : ', '🤝 تخفيضات الشركاء: '), $m($d['partners']['discount']), $d['partners']['count']), 'alert' => false];
        }
        if (($items['attention'] ?? true) && [] !== $d['attention']) {
            $lines[] = ['key' => 'attention', 'text' => $t('👀 Ras balek : ', '👀 À surveiller : ', '👀 للانتباه: ').implode(' ', array_map(static fn ($a) => $a['text'][$lang] ?? $a['text']['fr'], $d['attention'])), 'alert' => $d['alert'] ?? false];
        }

        return $lines;
    }
}
