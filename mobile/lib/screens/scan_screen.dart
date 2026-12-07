import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'documents_screen.dart';

enum DocKind { invoice, closure }

/// Photographier une facture fournisseur ou un bordereau de clôture, page par page.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, this.initialKind = DocKind.invoice});

  final DocKind initialKind;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _picker = ImagePicker();
  final _pages = <UploadPage>[];
  final _register = TextEditingController(text: '1');
  late DocKind _kind = widget.initialKind;
  String _businessDate = isoDate(DateTime.now());

  static String _mime(XFile file) {
    if (file.mimeType != null) return file.mimeType!;
    final name = file.name.toLowerCase();
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.pdf')) return 'application/pdf';
    return 'image/jpeg';
  }

  Future<void> _add(ImageSource source) async {
    try {
      final files = source == ImageSource.camera
          ? [?await _picker.pickImage(source: source, imageQuality: 85, maxWidth: 2400)]
          : await _picker.pickMultiImage(imageQuality: 85, maxWidth: 2400);
      for (final f in files) {
        final page = UploadPage(f.name, await f.readAsBytes(), _mime(f));
        setState(() => _pages.add(page));
      }
    } catch (_) {
      if (mounted) showError(context, ApiException(0, [tr('Impossible d\'ouvrir l\'appareil photo. Vérifiez l\'autorisation dans les réglages du téléphone.')]));
    }
  }

  static const _accepted = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'pdf': 'application/pdf'};

  /// Ajoute des fichiers choisis ou déposés ; les formats non pris en charge sont signalés.
  void _addFiles(Iterable<(String, Uint8List)> files) {
    final refused = <String>[];
    for (final (name, bytes) in files) {
      final type = _accepted[name.split('.').last.toLowerCase()];
      if (type == null) {
        refused.add(name);
      } else {
        setState(() => _pages.add(UploadPage(name, bytes, type)));
      }
    }
    if (refused.isNotEmpty) {
      showError(context, ApiException(0, [tr('Format non pris en charge : {0}. Envoyez des photos (JPEG, PNG, WebP) ou des PDF.', [refused.join(', ')])]));
    }
  }

  Future<void> _pickFiles() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _accepted.keys.toList());
    _addFiles([for (final f in files) (f.name, await f.readAsBytes())]);
  }

  Future<void> _drop(DropDoneDetails details) async {
    _addFiles([for (final f in details.files) (f.name, await f.readAsBytes())]);
    setState(() => _dragging = false);
  }

  bool _dragging = false;

  Future<void> _send() async {
    final session = SessionScope.of(context);
    final api = session.api;
    final employee = !(session.me?.canManage ?? true);
    final Widget next;
    final pages = _pages.length;
    if (_kind == DocKind.invoice) {
      final result = await api.uploadOrQueue('/api/invoices', _pages, label: tr('Facture ({0} page(s))', [pages])) as Map<String, dynamic>?;
      if (result == null) return _savedOffline();
      next = InvoiceScreen(invoiceId: result['id'] as int);
    } else {
      final result = await api.uploadOrQueue('/api/closures', _pages, fields: {
        'register': _register.text.trim().isEmpty ? '1' : _register.text.trim(),
        'businessDate': _businessDate,
      }, label: tr('Bordereau de clôture ({0} page(s))', [pages])) as Map<String, dynamic>?;
      if (result == null) return _savedOffline();
      next = ClosureScreen(closureId: result['id'] as int);
      if (employee && mounted) {
        setState(_pages.clear);
        await _countCash(result['id'] as int);
        return;
      }
    }
    if (!mounted) return;
    setState(_pages.clear);
    if (employee) {
      showDone(context, tr('Facture envoyée. Le gérant la vérifiera.'));
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => next));
  }

  /// Pas de réseau : les photos attendent sur le téléphone ; la vérification se fera après l'envoi.
  void _savedOffline() {
    if (!mounted) return;
    setState(_pages.clear);
    showSavedOffline(context);
  }

  /// Employé : après le bordereau de clôture, compter les espèces du tiroir (le gérant voit l'écart).
  Future<void> _countCash(int closureId) async {
    final amount = TextEditingController();
    final counted = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Ticket envoyé. Comptez la caisse')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Combien d\'espèces y a-t-il dans le tiroir, fond de caisse retiré ?')),
          const SizedBox(height: 12),
          TextField(
            controller: amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('Espèces comptées'), suffixText: currency),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Plus tard'))),
          FilledButton(
            onPressed: () {
              final value = double.tryParse(amount.text.trim().replaceAll(' ', '').replaceAll(',', '.'));
              if (value != null && value >= 0) Navigator.pop(context, (value * 1000).round());
            },
            child: Text(tr('Enregistrer')),
          ),
        ],
      ),
    );
    amount.dispose();
    if (!mounted) return;
    if (counted == null) {
      showDone(context, tr('Ticket envoyé. Le gérant comptera la caisse.'));
      return;
    }
    try {
      await SessionScope.api(context).post('/api/closures/$closureId/cash-count', {'countedCash': counted});
      if (mounted) showDone(context, tr('Merci ! Ticket et caisse enregistrés.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Widget _dropZone() => DropTarget(
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: _drop,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _pickFiles,
          child: Container(
            height: 200,
            decoration: BoxDecoration(
              color: _dragging ? AppColors.accent.withValues(alpha: .08) : AppColors.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _dragging ? AppColors.accent : const Color(0x33000000), width: _dragging ? 2 : 1),
            ),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.cloud_upload_outlined, size: 44, color: AppColors.accent),
                SizedBox(height: 10),
                Text(tr('Glissez ici les photos ou PDF du document'), style: TextStyle(fontWeight: FontWeight.w600)),
                SizedBox(height: 4),
                Text(tr('ou cliquez pour choisir des fichiers · JPEG, PNG, WebP, PDF · plusieurs pages possibles'), style: TextStyle(color: AppColors.muted)),
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(isWide(context) ? tr('Ajouter un document') : tr('Scanner'))),
        body: ScreenList(children: [
          SegmentedButton<DocKind>(
            segments: [
              ButtonSegment(value: DocKind.invoice, icon: Icon(Icons.receipt_outlined), label: Text(tr('Facture'))),
              ButtonSegment(value: DocKind.closure, icon: Icon(Icons.point_of_sale_outlined), label: Text(tr('Clôture de caisse'))),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 12),
          Text(
            switch ((_kind, SessionScope.of(context).me?.canManage ?? true)) {
              (DocKind.invoice, true) => tr('Photographiez chaque page de la facture à plat et bien éclairée, ou ajoutez le PDF reçu par e-mail. Les achats entreront en stock après votre vérification.'),
              (DocKind.closure, true) => tr('Scannez le bordereau imprimé par la caisse à la clôture. Il est lu automatiquement : les produits vendus sont reconnus et sortent du stock après votre vérification.'),
              (DocKind.invoice, false) => tr('Photographiez chaque page de la facture à plat et bien éclairée. Le gérant la vérifiera avant qu\'elle soit prise en compte.'),
              (DocKind.closure, false) => tr('Scannez le bordereau imprimé par la caisse à la clôture. Le gérant le vérifiera avant qu\'il soit pris en compte.'),
            },
            style: const TextStyle(color: AppColors.muted),
          ),
          if (SessionScope.of(context).me?.autoReading == false)
            Notice(
              tr('Lecture automatique indisponible : après l\'envoi, saisissez vous-même les informations du document.'),
              tone: Tone.warn,
              icon: Icons.edit_note,
            ),
          if (_kind == DocKind.closure) ...[
            const SizedBox(height: 16),
            Row(children: [
              SizedBox(
                width: 110,
                child: TextField(controller: _register, decoration: InputDecoration(labelText: tr('Caisse n°'))),
              ),
              const SizedBox(width: 10),
              Expanded(child: DateField(label: tr('Journée'), value: _businessDate, onChanged: (v) => setState(() => _businessDate = v!))),
            ]),
          ],
          SectionTitle(tr('Pages')),
          if (isWide(context) && _pages.isEmpty)
            _dropZone()
          else if (_pages.isEmpty)
            Card(
              child: SizedBox(
                height: 140,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.photo_camera_outlined, size: 40, color: AppColors.muted),
                    SizedBox(height: 8),
                    Text(tr('Aucune page pour l\'instant'), style: TextStyle(color: AppColors.muted)),
                  ]),
                ),
              ),
            )
          else
            SizedBox(
              height: 160,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _pages.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, i) => Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: _pages[i].mimeType == 'application/pdf'
                        ? Container(width: 110, height: 160, color: AppColors.card, child: const Icon(Icons.picture_as_pdf, size: 40))
                        : Image.memory(_pages[i].bytes, width: 110, height: 160, fit: BoxFit.cover),
                  ),
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Badge2(tr('Page {0}', [i + 1])),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: IconButton.filledTonal(
                      tooltip: tr('Retirer la page {0}', [i + 1]),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() => _pages.removeAt(i)),
                    ),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 12),
          if (isWide(context))
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file_outlined),
                  label: Text(_pages.isEmpty ? tr('Choisir des fichiers') : tr('Ajouter des fichiers')),
                  onPressed: _pickFiles,
                ),
              ),
              if (_pages.isNotEmpty) ...[
                const SizedBox(width: 10),
                Expanded(child: SizedBox(height: 48, child: DropTarget(onDragDone: _drop, child: Center(child: Text(tr('… ou déposez-les ici'), style: TextStyle(color: AppColors.muted)))))),
              ],
            ])
          else
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(_pages.isEmpty ? tr('Photo') : tr('Page +')),
                onPressed: () => _add(ImageSource.camera),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(tr('Galerie')),
                onPressed: () => _add(ImageSource.gallery),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: Text(tr('Fichier')),
                onPressed: _pickFiles,
              ),
            ),
          ]),
          const SizedBox(height: 20),
          ActionButton(
            label: _pages.isEmpty ? tr('Envoyer') : tr('Envoyer {0} page{1}', [_pages.length, _pages.length > 1 ? 's' : '']),
            icon: Icons.send,
            onPressed: _pages.isEmpty ? null : _send,
          ),
        ]),
      );
}
