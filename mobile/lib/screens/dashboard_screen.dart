import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'day_screen.dart';
import 'documents_screen.dart';
import 'home_shell.dart';
import 'planning_screen.dart';
import 'purchase_order_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'stock_screen.dart';
import 'summary_screen.dart';
import 'treasury_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final api = session.api;
    return Scaffold(
      appBar: AppBar(
        title: Text(session.me?.cafe ?? 'Mhasbi'),
        actions: [
          if (!isWide(context))
            IconButton(
              tooltip: tr('Planning'),
              icon: const Icon(Icons.calendar_month_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PlanningScreen())),
            ),
          if (!isWide(context))
          IconButton(
            tooltip: tr('Réglages'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: Loader<(Json, Json)>(
        load: () async {
          final results = await Future.wait([api.get('/api/dashboard'), api.get('/api/alerts')]);
          return (results[0] as Json, results[1] as Json);
        },
        builder: (context, data, reload) => _Body(dashboard: data.$1, alerts: data.$2),
      ),
    );
  }
}

const _pieColors = [AppColors.gaugeBlue, AppColors.gaugeGreen, AppColors.gaugeOrange, Color(0xFF8E5BD9), Color(0xFFE84A6F), Color(0xFF9AA5B1)];

/// Tableau de bord en tuiles : jauges, ventes de la semaine, répartition par article et listes de suivi.
class _Body extends StatelessWidget {
  const _Body({required this.dashboard, required this.alerts});

  final Json dashboard;
  final Json alerts;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final lowStock = (alerts['lowStock'] as List).cast<Json>().map(Product.fromJson).toList();
    final dues = (alerts['paymentsDue'] as List).cast<Json>().map(Due.fromJson).toList();
    final invoicesToVerify = alerts['invoicesToVerify'] as int;
    final closuresToVerify = alerts['closuresToVerify'] as int;
    final change = (dashboard['revenueChange'] as num?)?.toDouble();
    final byDay = (dashboard['revenueByDay'] as List).cast<Json>();
    final top = (dashboard['salesByArticle'] as List).cast<Json>();
    final today = isoDate(DateTime.now());
    final todayRevenue = byDay.where((d) => d['date'] == today).fold<int>(0, (s, d) => s + (d['revenue'] as int));
    final pastDays = byDay.where((d) => d['date'] != today && (d['revenue'] as int) > 0).toList();
    final average = pastDays.isEmpty ? 0 : pastDays.fold<int>(0, (s, d) => s + (d['revenue'] as int)) ~/ pastDays.length;
    final toVerify = invoicesToVerify + closuresToVerify;
    final overdue = dues.where((d) => d.overdue).toList();
    final soon = dues.where((d) => !d.overdue).toList();
    final wide = isWide(context);

    void open(Widget screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

    final gauges = [
      _Gauge(
        title: tr('Ventes du jour'),
        value: dt(todayRevenue),
        ratio: average == 0 ? 0 : todayRevenue / average,
        color: AppColors.gaugeGreen,
        icon: Icons.trending_up,
        caption: average == 0 ? tr('Pas encore de moyenne') : tr('{0} de la moyenne', [percent(100 * todayRevenue / average)]),
        onTap: () => open(const DayScreen()),
      ),
      _Gauge(
        title: tr('À vérifier'),
        value: '$toVerify',
        ratio: toVerify / 5,
        color: AppColors.gaugeBlue,
        icon: Icons.fact_check_outlined,
        caption: toVerify == 0
            ? tr('Tout est vérifié')
            : [
                if (invoicesToVerify > 0) tr('{0} facture{1}', [invoicesToVerify, invoicesToVerify > 1 ? 's' : '']),
                if (closuresToVerify > 0) tr('{0} clôture{1}', [closuresToVerify, closuresToVerify > 1 ? 's' : '']),
              ].join(' · '),
        onTap: () => open(const DocumentsScreen(onlyToVerify: true)),
      ),
      _Gauge(
        title: tr('Paiements en retard'),
        value: '${overdue.length}',
        ratio: overdue.length / 5,
        color: AppColors.gaugeRed,
        icon: Icons.timer_outlined,
        caption: overdue.isEmpty ? tr('Aucun retard') : dt(overdue.fold<int>(0, (s, d) => s + d.amount)),
        onTap: () => open(const TreasuryScreen()),
      ),
      _Gauge(
        title: tr('Stock bas'),
        value: '${lowStock.length}',
        ratio: lowStock.length / 5,
        color: AppColors.gaugeOrange,
        icon: Icons.inventory_2_outlined,
        caption: lowStock.isEmpty ? tr('Stock suffisant') : tr('Préparer la commande'),
        onTap: () => open(lowStock.isEmpty ? const StockScreen() : const PurchaseOrderScreen()),
      ),
    ];

    final actions = _Tile(
      title: tr('Actions rapides'),
      child: Column(children: [
        _ActionRow(icon: Icons.receipt_long_outlined, label: tr('Scanner une facture'), onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.invoice)),
        _ActionRow(icon: Icons.point_of_sale_outlined, label: tr('Scanner le bordereau de clôture'), onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure)),
        _ActionRow(icon: Icons.today_outlined, label: tr('Ma journée'), onTap: () async {
          final next = await Navigator.push<DocKind>(context, MaterialPageRoute(builder: (_) => const DayScreen()));
          if (next != null && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
        }),
        _ActionRow(icon: Icons.summarize_outlined, label: tr('Résumé de la journée, à partager'), onTap: () => open(const SummaryScreen()), last: true),
      ]),
    );

    final sales = _Tile(
      title: tr('Ventes · 7 derniers jours'),
      trailing: change == null
          ? null
          : Tooltip(
              message: tr('{0}{1} vs semaine précédente', [change >= 0 ? '+' : '', percent(change)]),
              child: Badge2('${change >= 0 ? '▲ +' : '▼ '}${percent(change)}', tone: change >= 0 ? Tone.ok : Tone.danger),
            ),
      child: _RevenueBars(days: byDay, total: dashboard['revenue'] as int),
    );

    final pie = _Tile(
      title: tr('Ventes par article'),
      child: top.isEmpty
          ? Padding(padding: const EdgeInsets.all(16), child: Text(tr('Aucune vente validée cette semaine.'), style: const TextStyle(color: AppColors.muted)))
          : _SalesPie(articles: top),
    );

    final duesTile = _Tile(
      title: tr('À payer sous 3 jours'),
      child: soon.isEmpty
          ? Padding(padding: const EdgeInsets.all(14), child: Text(tr('Rien à payer dans les 3 jours.'), style: const TextStyle(color: AppColors.muted)))
          : Column(children: [
              for (final d in soon)
                _ListLine(label: d.label, sub: tr('Échéance {0}', [date(d.dueDate)]), value: dt(d.amount), onTap: () => open(const TreasuryScreen())),
            ]),
    );

    final stockTile = _Tile(
      title: tr('Stock bas'),
      child: lowStock.isEmpty
          ? Padding(padding: const EdgeInsets.all(14), child: Text(tr('Stock suffisant'), style: const TextStyle(color: AppColors.muted)))
          : Column(children: [
              for (final p in lowStock)
                _ListLine(
                  label: p.name,
                  sub: tr('Seuil : {0}', [quantity(p.minThreshold, p.unit)]),
                  value: p.display,
                  valueColor: AppColors.warn,
                  onTap: () => open(ProductScreen(productId: p.id)),
                ),
            ]),
    );

    final heading = Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
      child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 2, children: [
        Text(tr('Tableau de bord'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.navy)),
        Text(
          [if (session.me?.displayName != null) tr('Bonjour {0}', [session.me!.displayName]), date(today, long: true, weekday: true)].join(' · '),
          style: const TextStyle(color: AppColors.muted, fontSize: 13),
        ),
      ]),
    );

    if (wide) {
      const gap = SizedBox(width: 12, height: 12);
      return ScreenList(maxWidth: 1280, children: [
        heading,
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, g) in gauges.indexed) ...[if (i > 0) gap, Expanded(child: g)]])),
        gap,
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: Column(children: [sales, gap, IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: duesTile), gap, Expanded(child: stockTile)]))])),
          gap,
          Expanded(flex: 2, child: Column(children: [actions, gap, pie])),
        ]),
      ]);
    }
    const gap = SizedBox(width: 10, height: 10);
    return ScreenList(children: [
      heading,
      IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: gauges[0]), gap, Expanded(child: gauges[1])])),
      gap,
      IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: gauges[2]), gap, Expanded(child: gauges[3])])),
      gap,
      actions,
      gap,
      sales,
      gap,
      pie,
      gap,
      duesTile,
      gap,
      stockTile,
    ]);
  }
}

/// Tuile du tableau de bord : un en-tête sobre souligné, puis le contenu.
class _Tile extends StatelessWidget {
  const _Tile({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.line),
          boxShadow: const [BoxShadow(color: Color(0x0A000000), blurRadius: 6, offset: Offset(0, 2))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
            child: Row(children: [
              Expanded(child: Semantics(header: true, child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AppColors.navy)))),
              if (trailing != null) Flexible(child: trailing!),
            ]),
          ),
          const Divider(),
          child,
        ]),
      );
}

/// Jauge en demi-cercle avec icône, valeur et libellé.
class _Gauge extends StatelessWidget {
  const _Gauge({required this.title, required this.value, required this.ratio, required this.color, required this.icon, required this.caption, required this.onTap});

  final String title;
  final String value;
  final double ratio;
  final Color color;
  final IconData icon;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: AppColors.line)),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Semantics(
            button: true,
            label: '$title : $value. $caption',
            child: ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                child: Column(children: [
                  Builder(builder: (context) {
                    final w = isWide(context) ? 170.0 : 124.0;
                    return SizedBox(
                      width: w,
                      height: w * .62,
                      child: CustomPaint(
                        painter: _ArcPainter(ratio: ratio.clamp(0, 1).toDouble(), color: color),
                        child: Align(
                          alignment: const Alignment(0, .55),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(icon, color: color, size: w * .15),
                            const SizedBox(height: 2),
                            FittedBox(
                              child: Text(value, style: TextStyle(fontSize: w * .15, fontWeight: FontWeight.w800, color: AppColors.navy, fontFeatures: const [FontFeature.tabularFigures()])),
                            ),
                          ]),
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 6),
                  Text(title, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.text)),
                  const SizedBox(height: 2),
                  Text(caption, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
                ]),
              ),
            ),
          ),
        ),
      );
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.ratio, required this.color});

  final double ratio;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * .085;
    final radius = size.width / 2 - stroke / 2;
    final rect = Rect.fromCircle(center: Offset(size.width / 2, radius + stroke / 2), radius: radius);
    final track = Paint()
      ..color = AppColors.gaugeTrack
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 3.14159 * .9, 3.14159 * 1.2, false, track);
    if (ratio > 0) {
      canvas.drawArc(rect, 3.14159 * .9, 3.14159 * 1.2 * ratio, false, track..color = color);
    }
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.ratio != ratio || old.color != color;
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.icon, required this.label, required this.onTap, this.last = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool last;

  @override
  Widget build(BuildContext context) => Column(children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(6)),
                child: Icon(icon, color: AppColors.navy, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
              Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left : Icons.chevron_right, color: AppColors.muted),
            ]),
          ),
        ),
        if (!last) const Divider(indent: 14, endIndent: 14),
      ]);
}

class _ListLine extends StatelessWidget {
  const _ListLine({required this.label, required this.sub, required this.value, required this.onTap, this.valueColor});

  final String label;
  final String sub;
  final String value;
  final VoidCallback onTap;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(sub, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
              ]),
            ),
            const SizedBox(width: 8),
            Text(value, style: TextStyle(fontWeight: FontWeight.w700, color: valueColor ?? AppColors.navy, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        ),
      );
}

/// Répartition des ventes de la semaine : anneau et légende avec montants.
class _SalesPie extends StatelessWidget {
  const _SalesPie({required this.articles});

  final List<Json> articles;

  @override
  Widget build(BuildContext context) {
    final sorted = [...articles]..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
    final parts = <(String, int)>[
      for (final a in sorted.take(5)) (a['article'] as String, a['amount'] as int),
      if (sorted.length > 5) (tr('Autres'), sorted.skip(5).fold<int>(0, (s, a) => s + (a['amount'] as int))),
    ];
    final total = parts.fold<int>(0, (s, p) => s + p.$2);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        SizedBox(
          width: 120,
          height: 120,
          child: CustomPaint(
            painter: _PiePainter(values: [for (final p in parts) p.$2.toDouble()]),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(tr('Total'), style: const TextStyle(color: AppColors.muted, fontSize: 11)),
                FittedBox(child: Text(decimal(total / 1000, digits: 0), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy, fontSize: 16))),
                Text(currency, style: const TextStyle(color: AppColors.muted, fontSize: 11)),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(children: [
            for (final (i, p) in parts.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: _pieColors[i % _pieColors.length], borderRadius: BorderRadius.circular(2))),
                  const SizedBox(width: 8),
                  Expanded(child: Text(p.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                  Text(total == 0 ? '—' : percent(100 * p.$2 / total), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.navy)),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }
}

class _PiePainter extends CustomPainter {
  _PiePainter({required this.values});

  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<double>(0, (s, v) => s + v);
    if (total <= 0) return;
    final stroke = size.width * .2;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - stroke / 2);
    var start = -3.14159 / 2;
    for (final (i, v) in values.indexed) {
      final sweep = 2 * 3.14159 * v / total;
      canvas.drawArc(rect, start, sweep, false, Paint()
        ..color = _pieColors[i % _pieColors.length]
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_PiePainter old) => old.values != values;
}

/// Chiffre d'affaires de la semaine et histogramme par jour (aujourd'hui en vert).
class _RevenueBars extends StatelessWidget {
  const _RevenueBars({required this.days, required this.total});

  final List<Json> days;
  final int total;

  @override
  Widget build(BuildContext context) {
    final max = days.fold<int>(1, (m, d) => (d['revenue'] as int) > m ? d['revenue'] as int : m);
    final today = isoDate(DateTime.now());
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Chiffre d\'affaires TTC'), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        Text(dt(total), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.navy, fontFeatures: [FontFeature.tabularFigures()])),
        const SizedBox(height: 12),
        SizedBox(
          height: 120,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final d in days)
              Expanded(
                child: Semantics(
                  label: '${date(d['date'] as String, weekday: true)} : ${dt(d['revenue'] as int)}',
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Text(decimal((d['revenue'] as int) / 1000, digits: 0), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                    const SizedBox(height: 4),
                    Container(
                      height: 72 * (d['revenue'] as int) / max,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: d['date'] == today ? AppColors.gaugeGreen : AppColors.gaugeBlue,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(shortDays()[DateTime.parse(d['date'] as String).weekday - 1].replaceAll('.', ''), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}
