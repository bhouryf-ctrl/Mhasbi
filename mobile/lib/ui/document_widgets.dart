import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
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
    // Sur ordinateur, les pages sont déjà affichées en grand à gauche (WithPages)
    if (count == 0 || isWide(context)) return const SizedBox.shrink();
    Widget image(int n, {BoxFit fit = BoxFit.cover}) => PageImage(path: '$basePath/pages/$n', fit: fit);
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
                appBar: AppBar(title: Text(tr('Page {0} / {1}', [i + 1, count]))),
                backgroundColor: Colors.black,
                body: InteractiveViewer(
                  maxScale: 6,
                  child: Center(child: image(i + 1, fit: BoxFit.contain)),
                ),
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Radii.field),
            child: Container(width: 88, color: AppColors.card, child: image(i + 1)),
          ),
        ),
      ),
    );
  }
}

/// Une page de document chargée par le client de l'API (jeton compris).
/// Les PDF n'ont pas d'aperçu : une icône les représente.
class PageImage extends StatefulWidget {
  const PageImage({super.key, required this.path, this.fit = BoxFit.cover, this.dark = false, this.label});

  final String path;
  final BoxFit fit;
  final bool dark;
  final String? label;

  @override
  State<PageImage> createState() => _PageImageState();
}

class _PageImageState extends State<PageImage> {
  late Future<Uint8List> _bytes = SessionScope.api(context).bytes(widget.path);

  @override
  void didUpdateWidget(PageImage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _bytes = SessionScope.api(context).bytes(widget.path);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _bytes,
    builder: (context, snap) {
      final color = widget.dark ? Colors.white70 : AppColors.muted;
      final bytes = snap.data;
      if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      final isPdf = bytes != null && bytes.length > 4 && String.fromCharCodes(bytes.sublist(0, 4)) == '%PDF';
      if (bytes == null || isPdf) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(isPdf ? Symbols.picture_as_pdf_rounded : Symbols.description_rounded, size: 40, color: color),
              if (widget.dark) ...[const SizedBox(height: 8), Text(isPdf ? tr('Document PDF : pas d\'aperçu à l\'écran') : tr('Page indisponible'), style: TextStyle(color: color))],
            ],
          ),
        );
      }
      return Image.memory(
        bytes,
        fit: widget.fit,
        semanticLabel: widget.label,
        errorBuilder: (_, _, _) => Center(child: Icon(Symbols.broken_image_rounded, color: color)),
      );
    },
  );
}

/// Sur ordinateur : le document à gauche, en grand et zoomable, la saisie à droite.
/// Sur téléphone : la saisie seule (les vignettes sont dans PagesStrip).
class WithPages extends StatefulWidget {
  const WithPages({super.key, required this.basePath, required this.count, required this.child});

  final String basePath;
  final int count;
  final Widget child;

  @override
  State<WithPages> createState() => _WithPagesState();
}

class _WithPagesState extends State<WithPages> {
  int _page = 1;

  @override
  Widget build(BuildContext context) {
    if (widget.count == 0 || !isWide(context)) return widget.child;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: ColoredBox(
            color: const Color(0xFF2B2F36),
            child: Column(
              children: [
                if (widget.count > 1)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Wrap(
                      spacing: 6,
                      children: [
                        for (var n = 1; n <= widget.count; n++) ChoiceChip(label: Text(tr('Page {0}', [n])), selected: _page == n, onSelected: (_) => setState(() => _page = n)),
                      ],
                    ),
                  ),
                Expanded(
                  child: InteractiveViewer(
                    key: ValueKey(_page),
                    maxScale: 6,
                    child: Center(
                      child: PageImage(path: '${widget.basePath}/pages/$_page', fit: BoxFit.contain, dark: true, label: tr('Page {0} du document', [_page])),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(6),
                  child: Text(tr('Molette ou pincement pour zoomer'), style: TextStyle(color: Colors.white54, fontSize: 13)),
                ),
              ],
            ),
          ),
        ),
        Expanded(flex: 4, child: widget.child),
      ],
    );
  }
}

/// La lecture automatique n'a rien donné : dire pourquoi, et proposer de relire la même photo.
class ReadingFailedBox extends StatelessWidget {
  const ReadingFailedBox({super.key, required this.error, required this.onRetry});

  final String? error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    if (error == null) return const SizedBox.shrink();
    final text = switch (error) {
      'unreadable' => tr('La photo n\'a pas pu être lue : elle est peut-être floue, sombre ou coupée. Relisez-la, reprenez une photo, ou remplissez les champs à la main.'),
      'file' => tr('La photo est introuvable sur le serveur. Supprimez ce document et reprenez la photo, ou remplissez les champs à la main.'),
      'too_long' => tr('Ce ticket est trop long pour être lu en une fois. Écrivez son total à la main : Mhasbi le compare au comptage.'),
      'limit' => tr('La lecture automatique comprise ce mois-ci dans votre formule est épuisée. Remplissez les champs à la main, ou choisissez une formule qui en comprend plus (Réglages > Abonnement).'),
      _ => tr('La lecture automatique n\'a pas répondu. Réessayez dans un moment, ou remplissez les champs à la main.'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Notice(text, tone: Tone.warn),
          if (error != 'file' && error != 'too_long') ...[const SizedBox(height: 8), ActionButton(label: tr('Relire la photo'), icon: Symbols.refresh_rounded, onPressed: onRetry)],
        ],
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
      return Notice(tr('Lecture cohérente : relisez rapidement puis validez.'), tone: Tone.ok);
    }
    // Un long document : ce qui touche l'ensemble d'abord, le reste est signalé sur chaque ligne
    int rank(Issue i) => i.line == null ? 0 : (i.field.endsWith('.article') ? 2 : 1);
    final sorted = [for (var r = 0; r < 3; r++) ...issues.where((i) => rank(i) == r)];
    final shown = issues.length > 10 ? sorted.take(8).toList() : issues;
    return Card(
      color: AppColors.warnSoft,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('{0} point{1} à vérifier', [issues.length, issues.length > 1 ? 's' : '']),
              style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.warn),
            ),
            const SizedBox(height: 6),
            for (final issue in shown)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: TextStyle(color: AppColors.warn)),
                    Expanded(
                      child: Text(trServer(issue.message), style: TextStyle(color: AppColors.warn)),
                    ),
                  ],
                ),
              ),
            if (shown.length < issues.length)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(tr('Et {0} autres, signalés sur leur ligne.', [issues.length - shown.length]), style: TextStyle(color: AppColors.warn)),
              ),
          ],
        ),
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
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Déjà payée')),
        value: method != null,
        onChanged: (paid) => onChanged(paid ? 'cash' : null, paid ? isoDate(DateTime.now()) : null),
      ),
      if (method != null) ...[
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [for (final entry in paymentMethods.entries) ChoiceChip(label: Text(entry.value), selected: method == entry.key, onSelected: (_) => onChanged(entry.key, paidOn))],
        ),
        const SizedBox(height: 10),
        DateField(label: tr('Payée le'), value: paidOn, onChanged: (v) => onChanged(method, v)),
      ],
    ],
  );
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: AppText.h2),
            Text(dt(amount), style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 12),
            if (paid)
              ActionButton(
                label: tr('Marquer comme non payée'),
                secondary: true,
                onPressed: () async {
                  await send({'paid': false});
                  if (context.mounted) Navigator.pop(context, true);
                },
              )
            else ...[
              Wrap(
                spacing: 8,
                children: [for (final entry in paymentMethods.entries) ChoiceChip(label: Text(entry.value), selected: method == entry.key, onSelected: (_) => setState(() => method = entry.key))],
              ),
              const SizedBox(height: 10),
              DateField(label: tr('Payée le'), value: paidOn, onChanged: (v) => setState(() => paidOn = v)),
              const SizedBox(height: 16),
              ActionButton(
                label: tr('Enregistrer le paiement'),
                onPressed: () async {
                  await send({'paymentMethod': method, 'paidOn': paidOn});
                  if (context.mounted) Navigator.pop(context, true);
                },
              ),
            ],
          ],
        ),
      ),
    ),
  );
  return done == true;
}

/// Bouton « Supprimer » d'un document pas encore validé (photo floue, doublon, mauvais ticket).
/// Après confirmation, supprime le document et revient à l'écran précédent.
class DeleteDocumentButton extends StatelessWidget {
  const DeleteDocumentButton({super.key, required this.path, required this.title, required this.done, this.validated = false});

  /// « /api/invoices/12 »
  final String path;
  final String title;
  final String done;

  /// Document déjà validé : sa suppression annule aussi son effet sur le stock.
  final bool validated;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: validated ? tr('Annuler ce document') : tr('Supprimer ce document'),
    icon: const Icon(Symbols.delete_rounded),
    onPressed: () async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(
            validated
                ? tr('Le document et ses photos seront supprimés, et tout ce qu\'il avait mis à jour (stock, ventes, achats) sera annulé.')
                : tr('Le document et ses photos seront supprimés. Le stock n\'a pas encore été modifié.'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger, minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(context, true),
              child: Text(validated ? tr('Annuler le document') : tr('Supprimer')),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      try {
        await SessionScope.api(context).delete(path);
        if (!context.mounted) return;
        showDone(context, done);
        Navigator.pop(context, true);
      } catch (e) {
        if (context.mounted) showError(context, e);
      }
    },
  );
}

/// Rouvre un document validé pour le corriger : le serveur annule son effet sur le stock
/// et le document repasse « à vérifier ». [reopened] reçoit le document renvoyé.
class ReopenDocumentButton extends StatelessWidget {
  const ReopenDocumentButton({super.key, required this.path, required this.title, required this.reopened});

  /// « /api/invoices/12 »
  final String path;
  final String title;
  final void Function(Json document) reopened;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('Corriger ce document'),
    icon: const Icon(Symbols.edit_note_rounded),
    onPressed: () async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(tr('Son effet sur le stock est annulé le temps de la correction. Pensez à le valider de nouveau ensuite.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Rouvrir')),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      try {
        final document = await SessionScope.api(context).post('$path/reopen') as Json;
        if (!context.mounted) return;
        reopened(document);
        showDone(context, tr('Document rouvert : corrigez-le puis validez-le de nouveau.'));
      } catch (e) {
        if (context.mounted) showError(context, e);
      }
    },
  );
}
