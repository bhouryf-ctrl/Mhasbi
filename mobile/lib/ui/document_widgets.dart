import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import 'widgets.dart';

/// Vignettes des pages photographiées ; un appui ouvre la page en grand (zoom possible).
class PagesStrip extends StatelessWidget {
  const PagesStrip({super.key, required this.basePath, required this.count});

  /// « /api/invoices/12 » ; les pages sont servies sous /pages/1, /pages/2…
  final String basePath;
  final int count;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    final api = SessionScope.api(context);
    Widget image(int n, {BoxFit fit = BoxFit.cover}) => Image.network(
          api.uri('$basePath/pages/$n').toString(),
          headers: api.authHeaders,
          fit: fit,
          errorBuilder: (_, _, _) => const Center(child: Icon(Icons.description_outlined, size: 36, color: AppColors.muted)),
        );
    return SizedBox(
      height: 120,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: count,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => InkWell(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => Scaffold(
                appBar: AppBar(title: Text('Page ${i + 1} / $count')),
                backgroundColor: Colors.black,
                body: InteractiveViewer(maxScale: 6, child: Center(child: image(i + 1, fit: BoxFit.contain))),
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(width: 88, color: AppColors.card, child: image(i + 1)),
          ),
        ),
      ),
    );
  }
}

/// Liste des points à vérifier renvoyés par l'API.
class IssuesBox extends StatelessWidget {
  const IssuesBox({super.key, required this.issues});

  final List<Issue> issues;

  @override
  Widget build(BuildContext context) {
    if (issues.isEmpty) {
      return const Notice('Lecture cohérente : relisez rapidement puis validez.', tone: Tone.ok);
    }
    return Card(
      color: AppColors.warnSoft,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${issues.length} point${issues.length > 1 ? 's' : ''} à vérifier',
              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.warn)),
          const SizedBox(height: 6),
          for (final issue in issues)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('•  ', style: TextStyle(color: AppColors.warn)),
                Expanded(child: Text(issue.message, style: const TextStyle(color: AppColors.warn))),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// Réglement d'une facture ou d'une charge : payée (mode + date) ou à payer (échéance).
class PaymentEditor extends StatelessWidget {
  const PaymentEditor({super.key, required this.method, required this.paidOn, required this.onChanged});

  final String? method;
  final String? paidOn;
  final void Function(String? method, String? paidOn) onChanged;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Déjà payée'),
          value: method != null,
          onChanged: (paid) => onChanged(paid ? 'cash' : null, paid ? isoDate(DateTime.now()) : null),
        ),
        if (method != null) ...[
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final entry in paymentMethods.entries)
              ChoiceChip(label: Text(entry.value), selected: method == entry.key, onSelected: (_) => onChanged(entry.key, paidOn)),
          ]),
          const SizedBox(height: 10),
          DateField(label: 'Payée le', value: paidOn, onChanged: (v) => onChanged(method, v)),
        ],
      ]);
}

/// Feuille de règlement après validation : payer ou annuler le paiement.
Future<bool> showPaymentSheet(BuildContext context, {required String title, required int? amount, required Future<void> Function(Json body) send, bool paid = false}) async {
  String? method = 'cash';
  String? paidOn = isoDate(DateTime.now());
  final done = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          Text(dt(amount), style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          if (paid)
            ActionButton(
              label: 'Marquer comme non payée',
              secondary: true,
              onPressed: () async {
                await send({'paid': false});
                if (context.mounted) Navigator.pop(context, true);
              },
            )
          else ...[
            Wrap(spacing: 8, children: [
              for (final entry in paymentMethods.entries)
                ChoiceChip(label: Text(entry.value), selected: method == entry.key, onSelected: (_) => setState(() => method = entry.key)),
            ]),
            const SizedBox(height: 10),
            DateField(label: 'Payée le', value: paidOn, onChanged: (v) => setState(() => paidOn = v)),
            const SizedBox(height: 16),
            ActionButton(
              label: 'Enregistrer le paiement',
              onPressed: () async {
                await send({'paymentMethod': method, 'paidOn': paidOn});
                if (context.mounted) Navigator.pop(context, true);
              },
            ),
          ],
        ]),
      ),
    ),
  );
  return done == true;
}
