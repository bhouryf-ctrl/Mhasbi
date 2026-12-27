import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'leak_screen.dart';

/// Résumé d'une journée : ce que le propriétaire reçoit chaque soir, à partager sur WhatsApp.
class SummaryScreen extends StatefulWidget {
  const SummaryScreen({super.key});

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  DateTime _day = DateTime.now();
  var _loader = GlobalKey<LoaderState<Json>>();

  void _shift(int days) => setState(() {
    _day = DateTime(_day.year, _day.month, _day.day + days);
    _loader = GlobalKey();
  });

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final today = isoDate(businessToday());
    final day = isoDate(_day);
    final label = date(day, weekday: true);
    return Scaffold(
      appBar: PageBar(title: Text(tr('Résumé de la journée'))),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Jour précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => _shift(-1)),
              Expanded(
                child: Column(
                  children: [
                    Text(label[0].toUpperCase() + label.substring(1), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                    if (day == today) Text(tr('Aujourd\'hui'), style: TextStyle(color: AppColors.muted, fontSize: 13)),
                  ],
                ),
              ),
              IconButton(tooltip: tr('Jour suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: day == today ? null : () => _shift(1)),
            ],
          ),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/summary', {'date': day}) as Json,
              builder: (context, s, _) => _Body(summary: s),
            ),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.summary});

  final Json summary;

  @override
  Widget build(BuildContext context) {
    final closures = (summary['closures'] as List).cast<Json>();
    final losses = (summary['losses'] as List).cast<Json>();
    final invoices = (summary['invoices'] as List).cast<Json>();
    final tomorrow = (summary['tomorrow'] as List).cast<Json>();
    final gap = summary['cashGap'] as int?;
    final text = summary['text'] as String;

    return ScreenList(
      children: [
        Row(
          children: [
            Expanded(
              child: StatCard(label: tr('Ventes'), value: dt(summary['revenue'] as int), note: tr('{0} caisse(s) fermée(s)', [closures.where((c) => c['tableOrders'] != true).length]), compact: true),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: StatCard(
                label: tr('Écart de caisse'),
                value: gap == null ? '—' : dt(gap, sign: true),
                note: gap == null ? tr('caisse non comptée') : (gap == 0 ? tr('caisse juste') : null),
                noteColor: gap == 0 ? AppColors.ok : null,
                compact: true,
              ),
            ),
          ],
        ),
        LeakDayLine(summary['leak'] as Json?),
        if ((summary['toVerify'] as int) > 0) ...[
          const SizedBox(height: 10),
          Notice(tr('{0} document(s) à vérifier', [summary['toVerify']]), tone: Tone.info, icon: Symbols.fact_check_rounded),
        ],
        SectionTitle(tr('Caisse')),
        RowsCard(
          empty: tr('Caisse pas encore fermée.'),
          children: [
            for (final c in closures)
              InfoRow(
                label: c['tableOrders'] == true ? tr('Commandes à table') : tr('Caisse {0}', [trServer(c['register'] as String?)]),
                sub: c['tableOrders'] == true ? tr('par QR code') : (c['countedBy'] == null ? tr('non comptée') : tr('comptée par {0}', [c['countedBy']])),
                value: dt(c['totalCollected'] as int?),
                valueSub: c['cashGap'] == null ? null : (c['cashGap'] == 0 ? tr('juste') : tr('écart {0}', [dt(c['cashGap'] as int, sign: true)])),
                valueColor: (c['cashGap'] as int? ?? 0) < 0 ? AppColors.danger : null,
              ),
          ],
        ),
        SectionTitle(tr('Pertes déclarées')),
        RowsCard(
          empty: tr('Aucune perte.'),
          children: [for (final l in losses) InfoRow(label: countedName('${l['quantity']} ${l['product']}'), sub: l['reason'] == null ? null : trServer(l['reason'] as String), value: dt(l['value'] as int))],
        ),
        SectionTitle(tr('Factures reçues')),
        RowsCard(
          empty: tr('Aucune facture.'),
          children: [
            for (final i in invoices)
              InfoRow(
                label: i['supplier'] as String? ?? tr('Fournisseur à vérifier'),
                value: dt(i['totalInclTax'] as int?),
                leading: i['status'] == 'validated' ? null : Badge2(tr('À vérifier'), tone: Tone.warn),
              ),
          ],
        ),
        if (tomorrow.isNotEmpty) ...[
          SectionTitle(tr('Équipe du lendemain')),
          RowsCard(
            children: [for (final t in tomorrow) InfoRow(label: t['employee'] as String, value: ltr('${t['start']} – ${t['end']}'))],
          ),
        ],
        SectionTitle(tr('Message à envoyer')),
        Card(
          child: Padding(padding: const EdgeInsets.all(14), child: SelectableText(text)),
        ),
        const SizedBox(height: 12),
        ActionButton(
          label: tr('Partager (WhatsApp, SMS…)'),
          icon: Symbols.share_rounded,
          onPressed: () async => SharePlus.instance.share(ShareParams(text: text, subject: tr('Résumé de la journée'))),
        ),
        const SizedBox(height: 10),
        ActionButton(
          label: tr('Copier le message'),
          icon: Symbols.content_copy_rounded,
          secondary: true,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) showDone(context, tr('Message copié'));
          },
        ),
      ],
    );
  }
}
