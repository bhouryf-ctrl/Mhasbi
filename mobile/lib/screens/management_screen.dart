import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import '../core/download.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'month_export.dart';
import 'subscription_screen.dart';

/// Bilan du mois : résultat (ventes, achats, frais, salaires), TVA, part des ingrédients dans le prix.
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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{0} enregistré dans vos téléchargements.', [name]))));
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/zip', name: name)],
        fileNameOverrides: [name],
        subject: tr('Comptabilité {0}', [monthLabel(_month)]),
        text: tr('Journaux d\'achats, de ventes et de charges, TVA et pièces justificatives de {0}.', [monthLabel(_month)]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final isCurrent = _month == currentMonth();
    return Scaffold(
      appBar: AppBar(title: Text(tr('Bilan du mois'))),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Mois précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => setState(() => _month = shiftMonth(_month, -1))),
              Expanded(
                child: Text(
                  monthLabel(_month)[0].toUpperCase() + monthLabel(_month).substring(1),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
              IconButton(tooltip: tr('Mois suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: isCurrent ? null : () => setState(() => _month = shiftMonth(_month, 1))),
            ],
          ),
          Expanded(
            child: Loader<Json>(
              key: ValueKey(_month),
              load: () async => await api.get('/api/reports/month', {'month': _month}) as Json,
              builder: (context, report, reload) => _Report(report: report, onExport: _export, onExcel: () => exportMonth(context, _month, report), inProgress: isCurrent),
            ),
          ),
        ],
      ),
    );
  }
}

class _Report extends StatelessWidget {
  const _Report({required this.report, required this.onExport, required this.onExcel, required this.inProgress});

  final Json report;
  final Future<void> Function() onExport;
  final Future<void> Function() onExcel;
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

    final salaries = income['salaries'] as Json?;

    return ScreenList(
      children: [
        StatCard(label: inProgress ? tr('Résultat du mois (en cours)') : tr('Résultat du mois'), value: dt(result), note: tr('Mois précédent : {0}', [dt(previous['result'] as int)])),
        SectionTitle(tr('Détail du résultat')),
        RowsCard(
          children: [
            InfoRow(label: tr('Ventes HT'), value: dt(income['revenueExclTax'] as int), bold: true),
            InfoRow(
              label: tr('Marchandises utilisées'),
              sub: [
                tr('ventes {0}', [dt(cogs['sales'] as int)]),
                if ((cogs['losses'] as int) != 0) tr('pertes {0}', [dt(cogs['losses'] as int)]),
                if ((cogs['inventory'] as int) != 0) tr('inventaire {0}', [dt(cogs['inventory'] as int)]),
              ].join(' · '),
              value: dt(-(cogs['total'] as int)),
            ),
            InfoRow(
              label: tr('Marge brute'),
              sub: income['grossMarginRate'] == null ? null : tr('Taux {0}', [percent(income['grossMarginRate'] as num)]),
              value: dt(income['grossMargin'] as int),
              bold: true,
            ),
            for (final o in overhead)
              InfoRow(
                label: trServer(o['category'] as String?),
                sub: o['category'] == 'Salaires' && ((salaries?['pending'] as int?) ?? 0) > 0 ? tr('dont {0} pas encore versés', [dt(salaries!['pending'] as int)]) : null,
                value: dt(-(o['amount'] as int)),
              ),
            InfoRow(label: tr('Résultat'), value: dt(result), bold: true, valueColor: result < 0 ? AppColors.danger : AppColors.ok),
          ],
        ),
        const SectionTitle('TVA'),
        RowsCard(
          children: [
            InfoRow(label: tr('TVA collectée'), value: dt(vat['collected'] as int)),
            InfoRow(label: tr('TVA déductible'), value: dt(-(vat['deductible'] as int))),
            InfoRow(label: (vat['due'] as int) >= 0 ? tr('TVA à payer') : tr('Crédit de TVA'), value: dt((vat['due'] as int).abs()), bold: true),
          ],
        ),
        SectionTitle(tr('Ingrédients : {0} du prix de vente', [percent(material['rate'] as num?)])),
        RowsCard(
          empty: tr('Aucune vente ce mois-ci.'),
          children: [
            for (final a in articles)
              InfoRow(
                label: a['article'] as String,
                sub: tr('Ingrédients {0} · prix {1} HT · {2} vendus', [dt(a['recipeCost'] as int), dt(a['salePriceExclTax'] as int), a['quantitySold']]),
                value: percent(a['costRate'] as num?),
                valueSub: tr('marge {0}', [dt(a['margin'] as int)]),
                valueColor: ((a['costRate'] as num?) ?? 0) > 35 ? AppColors.warn : null,
              ),
          ],
        ),
        SectionTitle(tr('Pour le comptable')),
        ActionButton(label: tr('Activité du mois (Excel)'), icon: Symbols.table_chart_rounded, secondary: true, onPressed: onExcel),
        const SizedBox(height: 8),
        if (SessionScope.of(context).me?.has('exports') ?? true)
          ActionButton(label: tr('Exporter le mois (ZIP)'), icon: Symbols.ios_share_rounded, secondary: true, onPressed: onExport)
        else if (SessionScope.of(context).me?.locked('exports') ?? false)
          ActionButton(label: tr('Exporter le mois (ZIP)'), icon: Symbols.lock_rounded, secondary: true, onPressed: () async => openFeature(context, 'exports', const SizedBox())),
        const SizedBox(height: 12),
        Text(report['notice'] as String, style: TextStyle(color: AppColors.muted, fontSize: 13)),
      ],
    );
  }
}
