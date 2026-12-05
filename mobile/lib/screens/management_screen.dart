import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'expenses_screen.dart';
import 'payroll_screen.dart';
import 'planning_screen.dart';
import 'treasury_screen.dart';

/// Gestion du mois : compte de résultat, TVA, coût matière, accès aux charges et à la trésorerie.
class ManagementScreen extends StatefulWidget {
  const ManagementScreen({super.key});

  @override
  State<ManagementScreen> createState() => _ManagementScreenState();
}

class _ManagementScreenState extends State<ManagementScreen> {
  String _month = currentMonth();

  Future<void> _export() async {
    final api = SessionScope.api(context);
    final bytes = await api.bytes('/api/exports/accounting', {'month': _month});
    final name = 'mhasbi-comptabilite-$_month.zip';
    if (downloadFile(bytes, name, 'application/zip')) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$name enregistré dans vos téléchargements.')));
      return;
    }
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'application/zip', name: name)],
      fileNameOverrides: [name],
      subject: 'Comptabilité ${monthLabel(_month)}',
      text: 'Journaux d\'achats, de ventes et de charges, TVA et pièces justificatives de ${monthLabel(_month)}.',
    ));
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final isCurrent = _month == currentMonth();
    return Scaffold(
      appBar: AppBar(title: const Text('Gestion')),
      body: Column(children: [
        Material(
          color: AppColors.card,
          child: Row(children: [
            IconButton(tooltip: 'Mois précédent', icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _month = shiftMonth(_month, -1))),
            Expanded(
              child: Text(monthLabel(_month)[0].toUpperCase() + monthLabel(_month).substring(1),
                  textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            ),
            IconButton(
              tooltip: 'Mois suivant',
              icon: const Icon(Icons.chevron_right),
              onPressed: isCurrent ? null : () => setState(() => _month = shiftMonth(_month, 1)),
            ),
          ]),
        ),
        const Divider(),
        Expanded(
          child: Loader<Json>(
            key: ValueKey(_month),
            load: () async => await api.get('/api/reports/month', {'month': _month}) as Json,
            builder: (context, report, reload) => _Report(report: report, onExport: _export, inProgress: isCurrent),
          ),
        ),
      ]),
    );
  }
}

class _Report extends StatelessWidget {
  const _Report({required this.report, required this.onExport, required this.inProgress});

  final Json report;
  final Future<void> Function() onExport;
  final bool inProgress;

  @override
  Widget build(BuildContext context) {
    final income = report['incomeStatement'] as Json;
    final cogs = income['costOfGoodsSold'] as Json;
    final overhead = (income['overhead'] as List).cast<Json>();
    final vat = report['vat'] as Json;
    final material = report['materialCost'] as Json;
    final articles = (material['articles'] as List).cast<Json>();
    final previous = (report['comparison'] as Json)['previousMonth'] as Json;
    final result = income['result'] as int;

    return ScreenList(children: [
      Row(children: [
        Expanded(child: _Shortcut(icon: Icons.account_balance_wallet_outlined, label: 'Trésorerie', screen: const TreasuryScreen())),
        const SizedBox(width: 10),
        Expanded(child: _Shortcut(icon: Icons.request_quote_outlined, label: 'Charges', screen: const ExpensesScreen())),
      ]),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: _Shortcut(icon: Icons.calendar_month_outlined, label: 'Planning', screen: const PlanningScreen())),
        const SizedBox(width: 10),
        Expanded(child: _Shortcut(icon: Icons.badge_outlined, label: 'Paie', screen: const PayrollScreen())),
      ]),
      const SizedBox(height: 4),
      StatCard(
        label: inProgress ? 'Résultat du mois (en cours)' : 'Résultat du mois',
        value: dt(result),
        note: 'Mois précédent : ${dt(previous['result'] as int)}',
      ),
      const SectionTitle('Compte de résultat'),
      RowsCard(children: [
        InfoRow(label: 'Chiffre d\'affaires HT', value: dt(income['revenueExclTax'] as int), bold: true),
        InfoRow(
          label: 'Coût des marchandises vendues',
          sub: [
            'ventes ${dt(cogs['sales'] as int)}',
            if ((cogs['losses'] as int) != 0) 'pertes ${dt(cogs['losses'] as int)}',
            if ((cogs['inventory'] as int) != 0) 'inventaire ${dt(cogs['inventory'] as int)}',
          ].join(' · '),
          value: dt(-(cogs['total'] as int)),
        ),
        InfoRow(label: 'Marge brute', sub: income['grossMarginRate'] == null ? null : 'Taux ${percent(income['grossMarginRate'] as num)}', value: dt(income['grossMargin'] as int), bold: true),
        for (final o in overhead) InfoRow(label: o['category'] as String, value: dt(-(o['amount'] as int))),
        InfoRow(label: 'Résultat', value: dt(result), bold: true, valueColor: result < 0 ? AppColors.danger : AppColors.ok),
      ]),
      const SectionTitle('TVA'),
      RowsCard(children: [
        InfoRow(label: 'TVA collectée', value: dt(vat['collected'] as int)),
        InfoRow(label: 'TVA déductible', value: dt(-(vat['deductible'] as int))),
        InfoRow(label: (vat['due'] as int) >= 0 ? 'TVA à payer' : 'Crédit de TVA', value: dt((vat['due'] as int).abs()), bold: true),
      ]),
      SectionTitle('Coût matière · ${percent(material['rate'] as num?)}'),
      RowsCard(empty: 'Aucune vente ce mois-ci.', children: [
        for (final a in articles)
          InfoRow(
            label: a['article'] as String,
            sub: 'Recette ${dt(a['recipeCost'] as int)} · vendu ${dt(a['salePriceExclTax'] as int)} HT · ${a['quantitySold']} vendus',
            value: percent(a['costRate'] as num?),
            valueSub: 'marge ${dt(a['margin'] as int)}',
            valueColor: ((a['costRate'] as num?) ?? 0) > 35 ? AppColors.warn : null,
          ),
      ]),
      const SectionTitle('Pour le comptable'),
      ActionButton(label: 'Exporter le mois (ZIP)', icon: Icons.ios_share, secondary: true, onPressed: onExport),
      const SizedBox(height: 12),
      Text(report['notice'] as String, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
    ]);
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({required this.icon, required this.label, required this.screen});

  final IconData icon;
  final String label;
  final Widget screen;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(children: [
              Icon(icon, color: AppColors.accent, size: 28),
              const SizedBox(height: 6),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
}
