import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'documents_screen.dart';
import 'home_shell.dart';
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
            tooltip: 'Réglages',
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
        Expanded(child: _BigAction(icon: Icons.receipt_outlined, label: 'Facture\nfournisseur', onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.invoice))),
        const SizedBox(width: 10),
        Expanded(child: _BigAction(icon: Icons.point_of_sale_outlined, label: 'Clôture\nde caisse', onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure))),
      ]),
      const SizedBox(height: 12),
      Notice('Résumé de la journée, à partager', tone: Tone.info, icon: Icons.summarize_outlined,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SummaryScreen()))),
      if (invoicesToVerify + closuresToVerify > 0)
        Notice(
          '${[
            if (invoicesToVerify > 0) '$invoicesToVerify facture${invoicesToVerify > 1 ? 's' : ''}',
            if (closuresToVerify > 0) '$closuresToVerify clôture${closuresToVerify > 1 ? 's' : ''}',
          ].join(' et ')} à vérifier',
          tone: Tone.info,
          icon: Icons.fact_check_outlined,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DocumentsScreen(onlyToVerify: true))),
        ),
      if (dues.any((d) => d.overdue))
        Notice('${dues.where((d) => d.overdue).length} paiement(s) en retard',
            tone: Tone.danger, icon: Icons.schedule, onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TreasuryScreen()))),
      if (lowStock.isNotEmpty)
        Notice('Stock bas : ${lowStock.map((p) => p.name).join(', ')}',
            icon: Icons.inventory_2_outlined, onTap: () => HomeShell.goTo(context, HomeShell.stock)),
      SectionTitle('Ventes · 7 derniers jours'),
      StatCard(
        label: 'Chiffre d\'affaires TTC',
        value: dt(dashboard['revenue'] as int),
        note: change == null ? null : '${change >= 0 ? '+' : ''}${percent(change)} vs semaine précédente',
        noteColor: change == null ? null : (change >= 0 ? AppColors.ok : AppColors.danger),
      ),
      _RevenueBars(days: byDay),
    ];
    final side = <Widget>[
      if (dues.where((d) => !d.overdue).isNotEmpty) ...[
        const SectionTitle('À payer sous 3 jours'),
        RowsCard(children: [
          for (final d in dues.where((d) => !d.overdue)) InfoRow(label: d.label, sub: 'Échéance ${date(d.dueDate)}', value: dt(d.amount)),
        ]),
      ],
      const SectionTitle('Meilleures ventes'),
      RowsCard(empty: 'Aucune vente validée cette semaine.', children: [
        for (final a in top.take(5))
          InfoRow(label: a['article'] as String, sub: '${a['quantity']} vendus', value: dt(a['amount'] as int)),
      ]),
      if (lowStock.isNotEmpty) ...[
        const SectionTitle('Stock bas'),
        RowsCard(children: [
          for (final p in lowStock)
            InfoRow(
              label: p.name,
              sub: 'Seuil : ${quantity(p.minThreshold, p.unit)}',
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
                    Text(date(d['date'] as String, weekday: true).substring(0, 3), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
