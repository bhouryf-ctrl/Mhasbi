import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/article_image.dart';
import '../ui/charts.dart';
import '../ui/night.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'earnings_board.dart' show dtWhole, showExactMargin;
import 'service_kit.dart' show QuietButton;

/// Le nom du mois sans l'année : « décembre ».
String monthOnly(String month) => monthLabel(month).split(' ').first;

/// Combien le mois a rapporté : le grand chiffre sur bleu nuit, une barre par jour, le meilleur jour en jaune.
class GainCard extends StatelessWidget {
  const GainCard({super.key, required this.report, required this.month, this.onTap});

  /// Le rapport des marges du mois, tel que le serveur l'envoie.
  final Json report;
  final String month;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = report['month'] as Json;
    final result = m['result'] as int? ?? 0;
    final projected = m['projectedResult'] as int?;
    final days = (report['days'] as List).cast<Json>();
    final phone = TypeScale.phone;
    final shown = phone && days.length > 14 ? days.sublist(days.length - 14) : days;
    final figure = NightFigure(
      label: result < 0 ? tr('Il vous manque en {0}', [monthOnly(month)]) : tr('Vous avez gagné en {0}', [monthOnly(month)]),
      money: result.abs(),
      note: tr('Après marchandises, salaires et charges.'),
    );
    final pill = projected == null || report['current'] != true
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(color: Palette.yellow, borderRadius: BorderRadius.circular(Radii.pill)),
            child: Text(tr('Prévu fin du mois : {0}', [dtWhole(projected)]), style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: Palette.onYellow, height: 1.2)),
          );
    return Semantics(
      button: onTap != null,
      child: GestureDetector(
        onTap: onTap,
        child: NightHero(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (phone) ...[
                figure,
                if (pill != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.xs),
                    child: Align(alignment: AlignmentDirectional.centerStart, child: pill),
                  ),
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: figure),
                    ?pill,
                  ],
                ),
              if (shown.length > 1) ...[
                const SizedBox(height: Space.m),
                DayBars(
                  height: phone ? 88 : 116,
                  bars: [
                    for (final d in shown) (label: '${DateTime.parse(d['date'] as String).day}', value: d['afterCharges'] as int, tip: '${date(d['date'] as String, weekday: true)} : ${dtWhole(d['afterCharges'] as int)}'),
                  ],
                ),
                const SizedBox(height: Space.xs),
                Text(tr('Gain de chaque jour. En jaune, le meilleur.'), style: TypeScale.small.copyWith(color: NightFigure.soft)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Une barre par jour sur bleu nuit ; un jour sans gain garde une barre très basse.
class DayBars extends StatelessWidget {
  const DayBars({super.key, required this.bars, required this.height});

  final List<({String label, int value, String tip})> bars;
  final double height;

  @override
  Widget build(BuildContext context) {
    final top = bars.fold(1, (a, b) => math.max(a, b.value));
    final best = bars.indexWhere((b) => b.value == top);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (i, b) in bars.indexed)
          Expanded(
            child: Tooltip(
              message: b.tip,
              child: Semantics(
                label: b.tip,
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      height: math.max(3, height * math.max(0, b.value) / top),
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      decoration: BoxDecoration(color: i == best ? Palette.yellow : const Color(0xFF7FA3EC), borderRadius: BorderRadius.circular(4)),
                    ),
                    const SizedBox(height: 5),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(ltr(b.label), style: TypeScale.plex(12).copyWith(color: NightFigure.soft, height: 1.1)),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Où va l'argent des ventes : ce qui reste, les marchandises, les salaires, le reste des charges.
class MoneyShare extends StatelessWidget {
  const MoneyShare({super.key, required this.report, this.onTap});

  final Json report;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = report['month'] as Json;
    final sales = m['revenueExclTax'] as int, result = m['result'] as int? ?? 0;
    final wages = m['wages'] as int? ?? 0, charges = m['charges'] as int? ?? 0;
    final goods = (m['cost'] as int) + (m['losses'] as int? ?? 0);
    return Panel(
      title: tr('Où va l\'argent de vos ventes ?'),
      children: [
        Text(tr('{0} hors taxe', [dtWhole(sales)]), style: Txt.muted),
        DonutChart(
          center: ltr('${sales == 0 ? 0 : (result * 100 / sales).round()} %'),
          centerLabel: tr('de gain'),
          format: (v) => dtWhole(v.round()),
          semantics: tr('Où va l\'argent de vos ventes ?'),
          slices: [
            if (result > 0) Slice(tr('Il vous reste'), result, Palette.yellow),
            Slice(tr('Marchandises'), goods, Charts.blue),
            Slice(tr('Salaires'), wages, Charts.sky),
            Slice(tr('Loyer et autres charges'), math.max(0, charges - wages), Charts.night),
          ],
        ),
        if (onTap != null) Align(alignment: AlignmentDirectional.centerStart, child: QuietButton(label: tr('Voir où part l\'argent'), onTap: onTap!)),
      ],
    );
  }
}

/// Les articles qui rapportent le plus : dessin, nom, montant et barre. Un appui montre le calcul.
class TopEarners extends StatelessWidget {
  const TopEarners({super.key, required this.report, this.count = 3});

  final Json report;
  final int count;

  static List<Json> of(Json report, int count) => [
    for (final x in ((report['products'] as List?) ?? const []).cast<Json>())
      if (((x['netMargin'] as int?) ?? 0) > 0) x,
  ].take(count).toList();

  @override
  Widget build(BuildContext context) {
    final top = of(report, count);
    return Panel(
      title: tr('Quels produits rapportent le plus ?'),
      trailing: Text(tr('après charges'), style: Txt.muted),
      gap: 4,
      children: [for (final (i, x) in top.indexed) _line(context, x, i, top.first['netMargin'] as int)],
    );
  }

  static Widget _line(BuildContext context, Json x, int rank, int best) {
    final p = Palette.current;
    final net = x['netMargin'] as int;
    final (icon, _) = ArticleImage.illustration(x['name'] as String, x['category'] as String?);
    return InkWell(
      onTap: () => showExactMargin(context, x),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(shape: BoxShape.circle, color: IconDisc.tint(rank == 0 ? 1 : 0)),
              child: Icon(icon, size: 21, fill: 1, color: p.isDark ? Colors.white : (rank == 0 ? p.accentInk : Palette.blue)),
            ),
            const SizedBox(width: Space.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(x['name'] as String, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.h3)),
                      const SizedBox(width: Space.xs),
                      Text(dtWhole(net), style: Txt.h3),
                    ],
                  ),
                  const SizedBox(height: 4),
                  LevelGauge(value: net / best, color: rank == 0 ? Palette.yellow : Charts.main, height: 6),
                  if (x['soldByWeight'] != true) Text(tr('{0} vendus', [x['quantity']]), style: TypeScale.small),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// L'objectif de ventes du mois : la part atteinte en petits traits, et ce qu'il manque.
class MonthGoal extends StatelessWidget {
  const MonthGoal({super.key, required this.figures, this.onTap});

  /// Les chiffres du levier « month » des analyses.
  final Json figures;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final goal = (figures['goal'] as num?)?.toInt() ?? 0, done = (figures['monthToDate'] as num?)?.toInt() ?? 0;
    final perDay = (figures['neededPerDay'] as num?)?.toInt(), left = (figures['remainingDays'] as num?)?.toInt() ?? 0;
    final share = goal <= 0 ? 0.0 : done / goal;
    final missing = goal - done;
    return Panel(
      title: tr('Objectif du mois'),
      children: [
        Row(
          children: [
            Semantics(
              label: '${(share * 100).round()} % ${tr('atteint')}',
              excludeSemantics: true,
              child: SizedBox.square(
                dimension: 112,
                child: CustomPaint(
                  painter: _TickRing(share, Charts.main, p.isDark ? p.border : const Color(0xFFD9E6FD)),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(ltr('${(share * 100).round()} %'), style: Txt.mid),
                        Text(tr('atteint'), style: TypeScale.small),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: Space.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(missing > 0 ? tr('Il manque') : tr('Objectif'), style: Txt.muted),
                  Text(dtWhole(missing > 0 ? missing : goal), style: Txt.mid),
                  if (missing > 0 && perDay != null && left > 0) Text(tr('Par jour jusqu\'à la fin du mois : {0}', [dtWhole(perDay)]), style: Txt.muted),
                ],
              ),
            ),
          ],
        ),
        if (onTap != null) Align(alignment: AlignmentDirectional.centerStart, child: QuietButton(label: tr('Voir'), onTap: onTap!)),
      ],
    );
  }
}

class _TickRing extends CustomPainter {
  const _TickRing(this.share, this.on, this.off);

  final double share;
  final Color on;
  final Color off;

  @override
  void paint(Canvas canvas, Size size) {
    const count = 28;
    final center = size.center(Offset.zero), r = size.shortestSide / 2 - 2;
    for (var i = 0; i < count; i++) {
      final a = -math.pi / 2 + 2 * math.pi * i / count;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(
        center + dir * (r - 13),
        center + dir * r,
        Paint()
          ..color = i < (share * count).round() ? on : off
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_TickRing o) => o.share != share || o.on != on || o.off != off;
}

/// Les quatre chiffres du mois, sur fonds pâles : ventes, salaires, TVA, fournisseurs. Un chiffre inconnu n'est pas montré.
List<Kpi> monthKpis({
  required String month,
  required int? sales,
  required int? openDays,
  required Json? monthReport,
  required bool wages,
  required bool vat,
  required int? owed,
  required int late,
  required void Function(String id) open,
  required VoidCallback onSuppliers,
}) {
  final pay = (monthReport?['incomeStatement'] as Json?)?['salaries'] as Json?;
  final due = (monthReport?['vat'] as Json?)?['due'] as int?;
  return [
    if (sales != null)
      Kpi(
        icon: Symbols.payments_rounded,
        label: tr('Ventes de {0}', [monthOnly(month)]),
        value: dtWhole(sales),
        note: openDays == null ? null : tr('Jours ouverts : {0}', [openDays]),
        onTap: () => open('analytics_table'),
      ),
    if (wages && pay?['pending'] is int) Kpi(icon: Symbols.groups_rounded, label: tr('Salaires à verser'), value: dtWhole(pay!['pending'] as int), note: monthLabel(month), onTap: () => open('payroll')),
    if (vat && due != null) Kpi(icon: Symbols.account_balance_rounded, label: tr('TVA à payer'), value: dtWhole(math.max(0, due)), note: monthLabel(month), onTap: () => open('vat')),
    if (owed != null)
      Kpi(
        icon: Symbols.local_shipping_rounded,
        label: tr('Dû aux fournisseurs'),
        value: dtWhole(owed),
        note: late == 0 ? null : (late == 1 ? tr('1 facture en retard') : tr('{0} factures en retard', [late])),
        onTap: onSuppliers,
      ),
  ];
}
