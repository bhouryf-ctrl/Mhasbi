import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Remise à zéro, pour le propriétaire : la journée, ou toute la base (carte gardée ou non).
/// Confirmée en écrivant EFFACER.
class ResetSection extends StatelessWidget {
  const ResetSection({super.key});

  static const word = 'EFFACER';

  Future<void> _reset(BuildContext context, {required bool all}) async {
    final confirm = TextEditingController();
    var keepCatalog = true;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(all ? tr('Réinitialiser toute la base ?') : tr('Effacer la journée ?')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  all
                      ? tr('Factures, clôtures, stock, pertes, dépenses, trésorerie, planning et paie sont effacés. Les comptes de connexion et les réglages restent.')
                      : tr(
                          'Tout ce qui a été saisi aujourd\'hui est annulé : clôtures du jour, factures envoyées aujourd\'hui, pertes, inventaire, dépenses et mouvements de trésorerie. Le stock revient à son état d\'hier.',
                        ),
                ),
                if (all) ...[
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: keepCatalog,
                    onChanged: (v) => setState(() => keepCatalog = v ?? true),
                    title: Text(tr('Garder les articles, les produits, les fournisseurs et l\'équipe')),
                    subtitle: Text(keepCatalog ? tr('Le stock de chaque produit repart de zéro.') : tr('Tout est effacé : vous repartez d\'une base vide.')),
                  ),
                ],
                const SizedBox(height: 8),
                Text(tr('Cette action ne peut pas être annulée. Pour confirmer, écrivez {0} :', [word]), style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TextField(
                  controller: confirm,
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(hintText: word),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger, minimumSize: const Size(0, 44)),
              onPressed: confirm.text.trim().toUpperCase() == word ? () => Navigator.pop(context, true) : null,
              child: Text(all ? tr('Tout effacer') : tr('Effacer la journée')),
            ),
          ],
        ),
      ),
    );
    if (go != true || !context.mounted) return;
    final session = SessionScope.of(context);
    try {
      final result = await session.api.post('/api/settings/reset', {'scope': all ? 'all' : 'day', if (all) 'keepCatalog': keepCatalog, 'confirm': confirm.text.trim()}) as Json;
      if (!context.mounted) return;
      final deleted = result['deleted'] as Json?;
      showDone(
        context,
        all
            ? tr('Base réinitialisée.')
            : tr('Journée effacée : {0} clôture(s), {1} facture(s), {2} perte(s) ou inventaire(s), {3} dépense(s).', [
                deleted?['closures'] ?? 0,
                deleted?['invoices'] ?? 0,
                deleted?['movements'] ?? 0,
                deleted?['expenses'] ?? 0,
              ]),
      );
      Navigator.of(context).popUntil((r) => r.isFirst);
      await session.refreshMe();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionTitle(tr('Remise à zéro')),
      Notice(tr('Pour repartir d\'une base propre après les essais, ou annuler une journée saisie par erreur.'), tone: Tone.info, icon: Symbols.info_rounded),
      ActionButton(label: tr('Effacer la journée'), icon: Symbols.today_rounded, secondary: true, onPressed: () => _reset(context, all: false)),
      const SizedBox(height: 8),
      ActionButton(label: tr('Réinitialiser toute la base'), icon: Symbols.delete_forever_rounded, secondary: true, onPressed: () => _reset(context, all: true)),
    ],
  );
}
