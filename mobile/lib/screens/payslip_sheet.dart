import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import 'planning_screen.dart' show hours;

/// Le bulletin comme une feuille : identités, rémunération, retenues du salarié, net, cotisations de l'employeur,
/// coût total. Les numéros renvoient aux explications de [PayslipGuide].
/// Mentions du Code du travail tunisien (article 143) : employeur et son n° CNSS, salarié et emploi, période et jours,
/// primes, brut, retenues, net et date de paiement.
class PayslipSheet extends StatelessWidget {
  const PayslipSheet({super.key, required this.p});

  final Json p;

  static Map<String, Json> _byCode(Json p) => {for (final l in (p['lines'] as List).cast<Json>()) l['code'] as String: l};

  /// Jour, mois et année : un bulletin se garde des années.
  static String _day(String iso) => iso.substring(0, 10).split('-').reversed.join('/');

  static String _amount(int v) => v < 0 ? '−${dt(-v)}'.replaceAll(' $currency', '') : dt(v).replaceAll(' $currency', '');

  static String _base(Json? l) => l?['base'] == null
      ? '-'
      : switch (l!['baseUnit']) {
          'days' => tr('{0} j', [l['base']]),
          'minutes' => hours(l['base'] as int),
          _ => _amount(l['base'] as int),
        };

  @override
  Widget build(BuildContext context) {
    final pal = Palette.current;
    final lines = (p['lines'] as List).cast<Json>();
    final by = _byCode(p);
    final e = p['employee'] as Json, cafe = p['cafe'] as Json, d = p['days'] as Json;
    final payments = (p['payments'] as List? ?? const []).cast<Json>();
    final planned = p['hours'] as int? ?? 0, advances = p['advances'] as int? ?? 0, tips = p['tips'] as int? ?? 0;
    final gains = lines.where((l) => l['kind'] == 'gain' && l['code'] != 'severance' && l['employee'] != null).toList();

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 560;
        final widths = wide ? const [96.0, 92.0, 112.0] : const [66.0, 56.0, 74.0];
        final size = wide ? 14.0 : 12.0;

        Widget row(
          String label, {
          int? n,
          String? sub,
          String base = '-',
          String rate = '-',
          required String amount,
          Color? fill,
          Color? ink,
          bool strong = false,
          bool big = false,
          bool merged = false,
        }) {
          final style = TypeScale.plex(big ? size + 2 : size, weight: strong ? FontWeight.w600 : FontWeight.w400).copyWith(color: ink ?? pal.ink, fontFeatures: const [FontFeature.tabularFigures()]);
          Widget cell(String text, double w) => Container(
            width: w,
            alignment: AlignmentDirectional.centerEnd,
            padding: EdgeInsets.symmetric(horizontal: wide ? Space.xs : 4),
            decoration: BoxDecoration(
              border: BorderDirectional(start: BorderSide(color: fill == pal.hero ? Colors.transparent : pal.border)),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text, maxLines: 1, style: style, textDirection: TextDirection.ltr),
            ),
          );
          return Container(
            constraints: BoxConstraints(minHeight: big ? 48 : 36),
            decoration: BoxDecoration(
              color: fill,
              border: Border(top: BorderSide(color: pal.border)),
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: wide ? 40 : 26,
                    child: n == null ? null : Center(child: StepDot(n, size: wide ? 22 : 18)),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: style),
                          if (sub != null) Text(sub, style: TypeScale.small.copyWith(color: ink ?? pal.inkMuted)),
                        ],
                      ),
                    ),
                  ),
                  if (!merged) ...[cell(base, widths[0]), cell(rate, widths[1])],
                  cell(amount, merged ? widths[2] + 24 : widths[2]),
                ],
              ),
            ),
          );
        }

        Widget band(String label, int amount, {int? n, bool big = false}) => row(label, n: n, amount: _amount(amount), fill: pal.accentSoft, strong: true, big: big);
        Widget section(String title, String who) => Container(
          padding: EdgeInsetsDirectional.fromSTEB(wide ? 40 : 26, Space.xs, Space.xs, Space.xs),
          decoration: BoxDecoration(
            color: pal.surfaceAlt,
            border: Border(top: BorderSide(color: pal.border)),
          ),
          child: Text.rich(
            TextSpan(
              text: title,
              style: TypeScale.plex(size, weight: FontWeight.w600),
              children: [TextSpan(text: ' $who', style: TypeScale.small)],
            ),
          ),
        );
        String rate(Json l, String key) => trServer(l[key] as String? ?? '-').replaceAll(' DT', '');

        Widget who(List<(String, String)> rows) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 128, child: Text(label, style: TypeScale.small)),
                    Expanded(child: Text(value, style: TypeScale.plex(13, weight: FontWeight.w500))),
                  ],
                ),
              ),
          ],
        );
        String known(Object? v) => v is String && v.isNotEmpty ? v : '–';
        final person = who([
          (tr('Salarié'), e['name'] as String),
          (tr('Emploi'), known(e['role'])),
          if (e['category'] != null) (tr('Catégorie'), known(e['category'])),
          (tr('Contrat'), trServer(known(e['contractLabel']))),
          (tr('N° CNSS du salarié'), known(e['cnssNumber'])),
        ]);
        final employer = who([
          (tr('Employeur'), known(cafe['name'])),
          (tr('Adresse'), known(cafe['address'])),
          (tr('N° CNSS employeur'), known(cafe['employerCnss'])),
          if (e['hiredOn'] != null) (tr('Entrée le'), _day(e['hiredOn'] as String)),
          (tr('Temps payé'), '${tr('{0} jour(s) sur {1}', [d['paid'], d['working']])}${planned > 0 ? ' · ${tr('{0} h', [planned])}' : ''}'),
        ]);

        return CardBox(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.all(wide ? Space.l : Space.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: Space.s,
                      children: [
                        Semantics(header: true, child: Text(tr('BULLETIN DE PAIE'), style: TypeScale.plex(wide ? 24 : 20, weight: FontWeight.w700))),
                        Text(tr('Mois : {0}', [monthLabel(p['month'] as String)]), style: TypeScale.plex(14, weight: FontWeight.w500)),
                      ],
                    ),
                    const Divider(height: Space.l),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: person),
                          const SizedBox(width: Space.l),
                          Expanded(child: employer),
                        ],
                      )
                    else ...[person, employer],
                  ],
                ),
              ),
              row(tr('ÉLÉMENTS DE RÉMUNÉRATION'), base: tr('BASE'), rate: tr('TAUX'), amount: tr('MONTANT'), fill: pal.hero, ink: Colors.white, strong: true),
              for (final l in gains)
                row(
                  trServer(l['label'] as String),
                  n: l['code'] == 'base' ? 1 : (l == gains.skipWhile((g) => const ['base', 'unpaid', 'outside'].contains(g['code'])).firstOrNull ? 2 : null),
                  base: _base(l),
                  rate: rate(l, 'employeeRateLabel'),
                  amount: _amount(l['employee'] as int),
                ),
              band(tr('SALAIRE BRUT'), by['gross']!['employee'] as int, n: 3),
              if (tips > 0) row(tr('Dont pourboires reversés par l\'employeur'), amount: _amount(tips)),
              if (by['sivp'] != null)
                Padding(
                  padding: const EdgeInsets.all(Space.s),
                  child: Text(trServer(by['sivp']!['label'] as String), style: TypeScale.small),
                ),
              if (by['cnss'] != null) ...[
                section(tr('RETENUES SALARIALES'), tr('(à la charge du salarié)')),
                row(tr('CNSS'), n: 4, base: _base(by['cnss']), rate: rate(by['cnss']!, 'employeeRateLabel'), amount: _amount(by['cnss']!['employee'] as int)),
                band(tr('SALAIRE IMPOSABLE'), by['taxable']!['employee'] as int),
                for (final code in const ['irpp', 'css'])
                  row(trServer(by[code]!['label'] as String), n: code == 'irpp' ? 5 : null, base: _base(by[code]), rate: rate(by[code]!, 'employeeRateLabel'), amount: _amount(by[code]!['employee'] as int)),
                band(tr('TOTAL DES RETENUES'), by['deductions']!['employee'] as int),
              ],
              if (by['severance'] != null) row(trServer(by['severance']!['label'] as String), amount: _amount(by['severance']!['employee'] as int)),
              band(tr('NET À PAYER'), by['net']!['employee'] as int, n: 6, big: true),
              if (advances > 0) ...[row(tr('Déjà versé ce mois (avances)'), amount: _amount(-advances)), band(tr('RESTE À PAYER'), p['netToPay'] as int)],
              if (by['cnss'] != null) ...[
                section(tr('COTISATIONS PATRONALES'), tr('(à la charge de l\'employeur)')),
                for (final l in lines.where((l) => l['kind'] == 'contribution' && l['employer'] != null))
                  row(trServer(l['label'] as String), n: l['code'] == 'cnss' ? 7 : null, base: _base(l), rate: rate(l, 'employerRateLabel'), amount: _amount(l['employer'] as int)),
                band(tr('TOTAL DES COTISATIONS PATRONALES'), by['deductions']!['employer'] as int),
              ],
              row(
                tr('COÛT TOTAL POUR L\'EMPLOYEUR'),
                n: 8,
                sub: tr('(salaire brut + cotisations patronales)'),
                amount: _amount(by['cost']!['employer'] as int),
                fill: pal.hero,
                ink: Colors.white,
                merged: true,
                strong: true,
                big: true,
              ),
              Padding(
                padding: const EdgeInsets.all(Space.s),
                child: Text(
                  payments.isEmpty
                      ? tr('Montants en dinars. Date de paiement : pas encore payé.')
                      : tr('Montants en dinars. Payé : {0}.', [payments.map((v) => '${_day(v['paidOn'] as String)} (${dt(v['amount'] as int)})').join(', ')]),
                  style: TypeScale.small,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Pastille numérotée, la même sur la feuille et dans les explications.
class StepDot extends StatelessWidget {
  const StepDot(this.n, {super.key, this.size = 22});

  final int n;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    // Orange foncé et bleu : un chiffre blanc reste lisible sur les deux
    decoration: BoxDecoration(shape: BoxShape.circle, color: n.isOdd ? const Color(0xFFB3590A) : Charts.blue, border: n == 8 ? Border.all(color: Colors.white) : null),
    child: Text('$n', textScaler: TextScaler.noScaling, style: TypeScale.plex(size * .55, weight: FontWeight.w700).copyWith(color: Colors.white, height: 1)),
  );
}

/// À côté de la feuille : ce que veut dire chaque ligne numérotée, puis où va le coût total.
class PayslipGuide extends StatelessWidget {
  const PayslipGuide({super.key, required this.p});

  final Json p;

  @override
  Widget build(BuildContext context) {
    final by = PayslipSheet._byCode(p);
    final lines = (p['lines'] as List).cast<Json>();
    final s = p['slip'] as Json;
    final contributions = by['cnss'] != null;
    final extras = lines.any((l) => l['kind'] == 'gain' && !const ['base', 'unpaid', 'outside', 'severance'].contains(l['code']));
    final net = by['net']!['employee'] as int, cost = by['cost']!['employer'] as int;
    final held = contributions ? -(by['deductions']!['employee'] as int) : 0;
    final charges = contributions ? by['deductions']!['employer'] as int : 0;
    final notes = <(int, IconData, String, String)>[
      (1, Symbols.payments_rounded, tr('Salaire de base'), tr('Le salaire du contrat pour un mois complet de {0} jours.', [(p['days'] as Json)['working']])),
      if (extras) (2, Symbols.bar_chart_rounded, tr('Primes et heures en plus'), tr('Elles s\'ajoutent au salaire et comptent dans le brut.')),
      (3, Symbols.functions_rounded, tr('Salaire brut'), tr('Tout ce qui est gagné, avant les retenues. Il sert de base aux cotisations.')),
      if (contributions) ...[
        (4, Symbols.groups_rounded, tr('CNSS du salarié'), tr('Retenue sur le brut. Elle finance la retraite, la maladie et les allocations.')),
        (5, Symbols.receipt_long_rounded, tr('Impôt : IRPP et CSS'), tr('Retenu chaque mois, puis reversé à l\'État par l\'employeur.')),
      ],
      (6, Symbols.account_balance_wallet_rounded, tr('Net à payer'), tr('Ce que le salarié reçoit pour le mois, avances comprises.')),
      if (contributions) (7, Symbols.shield_rounded, tr('Cotisations patronales'), tr('CNSS, accident du travail, formation et logement : l\'employeur les paie en plus du brut.')),
      (8, Symbols.calculate_rounded, tr('Coût total'), tr('Le vrai coût du salarié pour l\'entreprise ce mois-ci.')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BentoPanel(
          title: tr('Comprendre le bulletin'),
          child: Column(
            children: [
              for (final (i, (n, icon, title, text)) in notes.indexed) ...[
                if (i > 0) const Divider(height: Space.m),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    StepDot(n),
                    const SizedBox(width: Space.s),
                    Icon(icon, size: 22, color: Palette.current.inkMuted),
                    const SizedBox(width: Space.s),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: TypeScale.plex(14, weight: FontWeight.w600)),
                          Text(text, style: TypeScale.small),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (cost > 0 && contributions) ...[
          const SizedBox(height: Space.s),
          BentoPanel(
            title: tr('Où va le coût total ?'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DonutChart(
                  slices: [
                    Slice(tr('Net du salarié'), net, Charts.green),
                    Slice(tr('CNSS et impôt retenus'), held, Charts.orange),
                    Slice(tr('Cotisations patronales'), charges, Charts.blue),
                  ],
                  center: amountShort(cost),
                  centerLabel: currency,
                  format: dtShort,
                  semantics: tr('Où va le coût total ?'),
                ),
                if (net > 0) Verdict(tr('Pour 100 DT reçus par le salarié, l\'entreprise dépense {0} DT.', [decimal(cost / net * 100, digits: 0)])),
              ],
            ),
          ),
        ],
        if ((s['unpaidDays'] as int? ?? 0) > 0) ...[
          const SizedBox(height: Space.s),
          Notice(tr('{0} journée(s) non payée(s) ce mois-ci : elles baissent le brut, donc le net.', [s['unpaidDays']]), tone: Tone.info, icon: Symbols.event_busy_rounded),
        ],
      ],
    );
  }
}
