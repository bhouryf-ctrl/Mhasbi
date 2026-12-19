import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import '../core/download.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'attendance_screen.dart';
import 'catalog_screen.dart';
import 'count_screen.dart';
import 'handover_screen.dart';
import 'expenses_screen.dart';
import 'orders_screen.dart';
import 'payroll_screen.dart';
import 'month_export.dart';
import 'planning_screen.dart';
import 'subscription_screen.dart';
import 'suppliers_screen.dart';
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
      appBar: AppBar(title: Text(tr('Gestion'))),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Mois précédent'), icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _month = shiftMonth(_month, -1))),
              Expanded(
                child: Text(
                  monthLabel(_month)[0].toUpperCase() + monthLabel(_month).substring(1),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
              IconButton(tooltip: tr('Mois suivant'), icon: const Icon(Icons.chevron_right), onPressed: isCurrent ? null : () => setState(() => _month = shiftMonth(_month, 1))),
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

    // Hors formule : le propriétaire voit le raccourci avec un cadenas, qui mène aux formules
    bool shows(String feature) => SessionScope.of(context).me?.shows(feature) ?? true;

    return ScreenList(
      children: [
        _ShortcutGrid(
          children: [
            if (shows('express_order'))
              _Shortcut(feature: 'express_order', icon: Icons.room_service_outlined, label: tr('Commandes'), sub: tr('Commandes des tables (QR code)'), screen: const OrdersScreen()),
            if (shows('treasury'))
              _Shortcut(feature: 'treasury', icon: Icons.account_balance_wallet_outlined, label: tr('Trésorerie'), sub: tr('Paiements et échéances'), screen: const TreasuryScreen()),
            if (shows('treasury')) _Shortcut(feature: 'treasury', icon: Icons.request_quote_outlined, label: tr('Charges'), sub: tr('Loyer, électricité, dépenses'), screen: const ExpensesScreen()),
            if (shows('planning')) _Shortcut(feature: 'planning', icon: Icons.calendar_month_outlined, label: tr('Planning'), sub: tr('Les services de l\'équipe'), screen: const PlanningScreen()),
            if (shows('planning')) _Shortcut(feature: 'planning', icon: Icons.how_to_reg_outlined, label: tr('Présence'), sub: tr('Feuille de présence du jour'), screen: const AttendanceScreen()),
            if (shows('payroll')) _Shortcut(feature: 'payroll', icon: Icons.badge_outlined, label: tr('Paie'), sub: tr('Salaires du mois'), screen: const PayrollScreen()),
            if ((SessionScope.of(context).me?.canCountSales ?? false) || (SessionScope.of(context).me?.locked('sales_count') ?? false))
              _Shortcut(feature: 'sales_count', icon: Icons.calculate_outlined, label: tr('Comptage des ventes'), sub: tr('Sans caisse, service par service'), screen: const CountScreen()),
            if (shows('handover')) _Shortcut(feature: 'handover', icon: Icons.swap_horiz, label: tr('Passation'), sub: tr('Restant et casse en fin de service'), screen: const HandoverScreen()),
            _Shortcut(icon: Icons.restaurant_menu, label: tr('Carte et prix'), sub: tr('Recettes et marges'), screen: const CatalogScreen()),
            _Shortcut(icon: Icons.local_shipping_outlined, label: tr('Fournisseurs'), sub: tr('Contacts et achats'), screen: const SuppliersScreen()),
          ],
        ),
        const SizedBox(height: 6),
        StatCard(label: inProgress ? tr('Résultat du mois (en cours)') : tr('Résultat du mois'), value: dt(result), note: tr('Mois précédent : {0}', [dt(previous['result'] as int)])),
        SectionTitle(tr('Compte de résultat')),
        RowsCard(
          children: [
            InfoRow(label: tr('Chiffre d\'affaires HT'), value: dt(income['revenueExclTax'] as int), bold: true),
            InfoRow(
              label: tr('Coût des marchandises vendues'),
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
            for (final o in overhead) InfoRow(label: trServer(o['category'] as String?), value: dt(-(o['amount'] as int))),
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
        SectionTitle(tr('Coût matière · {0}', [percent(material['rate'] as num?)])),
        RowsCard(
          empty: tr('Aucune vente ce mois-ci.'),
          children: [
            for (final a in articles)
              InfoRow(
                label: a['article'] as String,
                sub: tr('Recette {0} · vendu {1} HT · {2} vendus', [dt(a['recipeCost'] as int), dt(a['salePriceExclTax'] as int), a['quantitySold']]),
                value: percent(a['costRate'] as num?),
                valueSub: tr('marge {0}', [dt(a['margin'] as int)]),
                valueColor: ((a['costRate'] as num?) ?? 0) > 35 ? AppColors.warn : null,
              ),
          ],
        ),
        SectionTitle(tr('Pour le comptable')),
        ActionButton(label: tr('Activité du mois (Excel)'), icon: Icons.table_chart_outlined, secondary: true, onPressed: onExcel),
        const SizedBox(height: 8),
        if (SessionScope.of(context).me?.has('exports') ?? true)
          ActionButton(label: tr('Exporter le mois (ZIP)'), icon: Icons.ios_share, secondary: true, onPressed: onExport)
        else if (SessionScope.of(context).me?.locked('exports') ?? false)
          ActionButton(label: tr('Exporter le mois (ZIP)'), icon: Icons.lock_outline, secondary: true, onPressed: () async => openFeature(context, 'exports', const SizedBox())),
        const SizedBox(height: 12),
        Text(report['notice'] as String, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
      ],
    );
  }
}

/// Raccourcis sur deux colonnes (trois sur grand écran).
class _ShortcutGrid extends StatelessWidget {
  const _ShortcutGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 760 ? 3 : (box.maxWidth >= 360 ? 2 : 1);
      final width = (box.maxWidth - 10 * (columns - 1)) / columns;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [for (final c in children) SizedBox(width: width, child: c)],
      );
    },
  );
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({required this.icon, required this.label, required this.sub, required this.screen, this.feature});

  final IconData icon;
  final String? feature;
  final String label;
  final String sub;
  final Widget screen;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.card,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: const BorderSide(color: AppColors.line),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => feature == null ? Navigator.push(context, MaterialPageRoute(builder: (_) => screen)) : openFeature(context, feature!, screen),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(6)),
                  child: Icon(icon, color: AppColors.navy, size: 22),
                ),
                const Spacer(),
                if (feature != null && (SessionScope.of(context).me?.locked(feature!) ?? false))
                  const LockMark()
                else
                  Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left : Icons.chevron_right, color: AppColors.muted),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppColors.navy),
            ),
            const SizedBox(height: 2),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ],
        ),
      ),
    ),
  );
}
