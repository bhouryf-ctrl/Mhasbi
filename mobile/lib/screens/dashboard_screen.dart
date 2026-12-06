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

class _Body extends StatelessWidget {
  const _Body({required this.dashboard, required this.alerts});

  final Json dashboard;
  final Json alerts;

  @override
  Widget build(BuildContext context) {
    final lowStock = (alerts['lowStock'] as List).cast<Json>().map(Product.fromJson).toList();
    final dues = (alerts['paymentsDue'] as List).cast<Json>().map(Due.fromJson).toList();
    final invoicesToVerify = alerts['invoicesToVerify'] as int;
    final closuresToVerify = alerts['closuresToVerify'] as int;
    final change = (dashboard['revenueChange'] as num?)?.toDouble();
    final byDay = (dashboard['revenueByDay'] as List).cast<Json>();
    final top = (dashboard['salesByArticle'] as List).cast<Json>();

    final main = <Widget>[
      // Actions principales : les deux documents du quotidien
      Row(children: [
        Expanded(child: _BigAction(icon: Icons.receipt_outlined, label: tr('Facture\nfournisseur'), onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.invoice))),
        const SizedBox(width: 10),
        Expanded(child: _BigAction(icon: Icons.point_of_sale_outlined, label: tr('Clôture\nde caisse'), onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure))),
      ]),
      const SizedBox(height: 12),
      _MyDay(dashboard: dashboard),
      const SizedBox(height: 8),
      Notice(tr('Résumé de la journée, à partager'), tone: Tone.info, icon: Icons.summarize_outlined,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SummaryScreen()))),
      if (invoicesToVerify + closuresToVerify > 0)
        Notice(
          tr('{0} à vérifier', [[
            if (invoicesToVerify > 0) tr('{0} facture{1}', [invoicesToVerify, invoicesToVerify > 1 ? 's' : '']),
            if (closuresToVerify > 0) tr('{0} clôture{1}', [closuresToVerify, closuresToVerify > 1 ? 's' : '']),
          ].join(' et ')]),
          tone: Tone.info,
          icon: Icons.fact_check_outlined,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DocumentsScreen(onlyToVerify: true))),
        ),
      if (dues.any((d) => d.overdue))
        Notice(tr('{0} paiement(s) en retard', [dues.where((d) => d.overdue).length]),
            tone: Tone.danger, icon: Icons.schedule, onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TreasuryScreen()))),
      if (lowStock.isNotEmpty)
        Notice(tr('Stock bas : {0}. Préparer la commande', [lowStock.map((p) => p.name).join(', ')]),
            icon: Icons.inventory_2_outlined, onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchaseOrderScreen()))),
      SectionTitle(tr('Ventes · 7 derniers jours')),
      StatCard(
        label: tr('Chiffre d\'affaires TTC'),
        value: dt(dashboard['revenue'] as int),
        note: change == null ? null : tr('{0}{1} vs semaine précédente', [change >= 0 ? '+' : '', percent(change)]),
        noteColor: change == null ? null : (change >= 0 ? AppColors.ok : AppColors.danger),
      ),
      _RevenueBars(days: byDay),
    ];
    final side = <Widget>[
      if (dues.where((d) => !d.overdue).isNotEmpty) ...[
        SectionTitle(tr('À payer sous 3 jours')),
        RowsCard(children: [
          for (final d in dues.where((d) => !d.overdue)) InfoRow(label: d.label, sub: tr('Échéance {0}', [date(d.dueDate)]), value: dt(d.amount)),
        ]),
      ],
      SectionTitle(tr('Meilleures ventes')),
      RowsCard(empty: tr('Aucune vente validée cette semaine.'), children: [
        for (final a in top.take(5))
          InfoRow(label: a['article'] as String, sub: tr('{0} vendus', [a['quantity']]), value: dt(a['amount'] as int)),
      ]),
      if (lowStock.isNotEmpty) ...[
        SectionTitle(tr('Stock bas')),
        RowsCard(children: [
          for (final p in lowStock)
            InfoRow(
              label: p.name,
              sub: tr('Seuil : {0}', [quantity(p.minThreshold, p.unit)]),
              value: p.display,
              valueColor: AppColors.warn,
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProductScreen(productId: p.id))),
            ),
        ]),
      ],
    ];

    if (isWide(context)) {
      // Ordinateur : l'activité à gauche, les échéances et le stock à droite
      return ScreenList(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: main)),
          const SizedBox(width: 20),
          Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: side)),
        ]),
      ]);
    }
    return ScreenList(children: [...main, ...side]);
  }
}

class _BigAction extends StatelessWidget {
  const _BigAction({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.accent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            height: 104,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, color: Colors.white, size: 30),
              const SizedBox(height: 6),
              Text(label, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
}

/// Histogramme simple du chiffre d'affaires par jour.
class _RevenueBars extends StatelessWidget {
  const _RevenueBars({required this.days});

  final List<Json> days;

  @override
  Widget build(BuildContext context) {
    final max = days.fold<int>(1, (m, d) => (d['revenue'] as int) > m ? d['revenue'] as int : m);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
        child: SizedBox(
          height: 130,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final d in days)
              Expanded(
                child: Semantics(
                  label: '${date(d['date'] as String, weekday: true)} : ${dt(d['revenue'] as int)}',
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Text(decimal((d['revenue'] as int) / 1000, digits: 0), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                    const SizedBox(height: 4),
                    Container(
                      height: 80 * (d['revenue'] as int) / max,
                      margin: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: const BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.vertical(top: Radius.circular(4))),
                    ),
                    const SizedBox(height: 4),
                    Text(shortDays()[DateTime.parse(d['date'] as String).weekday - 1].replaceAll('.', ''), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Entrée « Ma journée » : les ventes d'hier et d'aujourd'hui, produit par produit.
class _MyDay extends StatelessWidget {
  const _MyDay({required this.dashboard});

  final Json dashboard;

  Future<void> _open(BuildContext context) async {
    final next = await Navigator.push<DocKind>(context, MaterialPageRoute(builder: (_) => const DayScreen()));
    if (next != null && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
  }

  @override
  Widget build(BuildContext context) {
    final byDay = (dashboard['revenueByDay'] as List).cast<Json>();
    final today = isoDate(DateTime.now());
    final todayRevenue = byDay.where((d) => d['date'] == today).fold<int>(0, (s, d) => s + (d['revenue'] as int));
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: AppColors.line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _open(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.today_outlined, color: AppColors.accent, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Ma journée'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text(
                  todayRevenue > 0 ? tr('Aujourd\'hui : {0} de ventes', [dt(todayRevenue)]) : tr('Produits vendus et dépenses, jour par jour'),
                  style: const TextStyle(color: AppColors.muted),
                ),
              ]),
            ),
            const Icon(Icons.chevron_right, color: AppColors.muted),
          ]),
        ),
      ),
    );
  }
}
