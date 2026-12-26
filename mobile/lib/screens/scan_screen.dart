import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'hr_daily_screens.dart' show tipsMessage;

import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'documents_screen.dart';
import 'invoice_scan_screen.dart';

enum DocKind { invoice, closure }

/// Photographier une facture fournisseur ou un bordereau de clôture, page par page.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, this.initialKind = DocKind.invoice, this.order});

  final DocKind initialKind;

  /// Livraison d'une commande : sa facture lui sera rattachée
  final DeliveredOrder? order;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _picker = ImagePicker();
  final _pages = <UploadPage>[];
  final _register = TextEditingController(text: '1');
  late DocKind _kind = widget.initialKind;
  String _businessDate = isoDate(businessToday());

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
      final files = source == ImageSource.camera ? [?await _picker.pickImage(source: source, imageQuality: 85, maxWidth: 2400)] : await _picker.pickMultiImage(imageQuality: 85, maxWidth: 2400);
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
      showError(
        context,
        ApiException(0, [
          tr('Format non pris en charge : {0}. Envoyez des photos (JPEG, PNG, WebP) ou des PDF.', [refused.join(', ')]),
        ]),
      );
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
      final result = await api.uploadOrQueue(
        '/api/closures',
        _pages,
        fields: {'register': _register.text.trim().isEmpty ? '1' : _register.text.trim(), 'businessDate': _businessDate},
        label: tr('Bordereau de clôture ({0} page(s))', [pages]),
      ) as Map<String, dynamic>?;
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
    final me = SessionScope.of(context).me;
    final float = TextEditingController(text: (me?.cashFloat ?? 0) > 0 ? dtInput(me!.cashFloat) : '');
    final amount = TextEditingController();
    final tipsField = TextEditingController();
    final counted = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Ticket envoyé. Comptez la caisse')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('Comptez toutes les espèces du tiroir, avec le fond de caisse.')),
            const SizedBox(height: 12),
            TextField(
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Espèces comptées (tout le tiroir)'), suffixText: currency),
            ),
            const SizedBox(height: 12),
            MoneyField(controller: float, label: tr('Fond de caisse du matin'), required: false),
            const SizedBox(height: 12),
            TextField(
              controller: tipsField,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Pourboires (facultatif)'), suffixText: currency, helperText: tr('La boîte à pourboires, à part de la caisse')),
            ),
          ],
        ),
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
    final tips = parseDt(tipsField.text);
    final opening = parseDt(float.text);
    amount.dispose();
    float.dispose();
    tipsField.dispose();
    if (!mounted) return;
    if (counted == null) {
      showDone(context, tr('Ticket envoyé. Le gérant comptera la caisse.'));
      return;
    }
    try {
      final res = await SessionScope.api(context).post('/api/closures/$closureId/cash-count', {'countedCash': counted, 'openingFloat': ?opening, 'tips': ?tips}) as Map;
      if (mounted) showDone(context, [tr('Merci ! Ticket et caisse enregistrés.'), ?tipsMessage(res['tips'])].join(' '));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Widget _dropZone() => DropTarget(
    onDragEntered: (_) => setState(() => _dragging = true),
    onDragExited: (_) => setState(() => _dragging = false),
    onDragDone: _drop,
    child: InkWell(
      borderRadius: BorderRadius.circular(Radii.card),
      onTap: _pickFiles,
      child: Container(
        height: 200,
        decoration: BoxDecoration(
          color: _dragging ? AppColors.accent.withValues(alpha: .08) : AppColors.card,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: _dragging ? AppColors.accent : Palette.current.borderStrong, width: _dragging ? 2 : 1),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.cloud_upload_rounded, size: 44, color: AppColors.accent),
              SizedBox(height: 10),
              Text(tr('Glissez ici les photos ou PDF du document'), style: TextStyle(fontWeight: FontWeight.w600)),
              SizedBox(height: 4),
              Text(tr('ou cliquez pour choisir des fichiers · JPEG, PNG, WebP, PDF · plusieurs pages possibles'), style: TextStyle(color: AppColors.muted)),
            ],
          ),
        ),
      ),
    ),
  );

  /// Étape : 0 type, 1 pages, 2 infos, 3 vérifier. Depuis le menu, le type est déjà choisi.
  int _step = 1;

  @override
  void didUpdateWidget(ScanScreen old) {
    super.didUpdateWidget(old);
    if (old.initialKind != widget.initialKind) {
      setState(() {
        _kind = widget.initialKind;
        _step = 1;
      });
    }
  }

  void _go(int step) => setState(() => _step = step);

  bool get _manager => SessionScope.of(context).me?.canManage ?? true;

  String get _title => _kind == DocKind.closure ? tr('Ticket de caisse (Z)') : tr('Facture fournisseur');

  @override
  Widget build(BuildContext context) {
    // La facture d'un fournisseur a sa propre page
    if (_kind == DocKind.invoice) return InvoiceScanScreen(order: widget.order);
    final steps = [tr('Type'), tr('Photos'), tr('Infos'), tr('Vérifier')];
    final body = switch (_step) {
      0 => _typeStep(),
      1 => _pagesStep(),
      2 => _infoStep(),
      _ => _checkStep(),
    };
    final canNext = _step != 1 || _pages.isNotEmpty;
    return Scaffold(
      appBar: PageBar(title: Text(_title)),
      body: Column(
        children: [
          Expanded(
            child: PageBody(
              children: [
                GuideTarget(
                  'scan.kind',
                  child: StepHeader(steps: steps, current: _step, onTap: _go),
                ),
                const SizedBox(height: Space.s),
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.open),
                  child: KeyedSubtree(
                    key: ValueKey(_step),
                    child: _step == 1 ? GuideTarget('scan.photos', child: body) : body,
                  ),
                ),
              ],
            ),
          ),
          StickyBar(
            child: Row(
              children: [
                if (_step > 0) OutlinedButton.icon(onPressed: () => _go(_step - 1), icon: const Icon(Symbols.arrow_back_rounded, size: 18), label: Text(tr('Retour'))),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Text(_pages.isEmpty ? tr('Aucune page') : tr('{0} page(s)', [_pages.length]), style: TypeScale.small, overflow: TextOverflow.ellipsis),
                ),
                if (_step < 3)
                  FilledButton.icon(onPressed: canNext ? () => _go(_step + 1) : null, icon: const Icon(Symbols.arrow_forward_rounded, size: 18), label: Text(tr('Suivant')))
                else
                  Flexible(
                    flex: 2,
                    child: GuideTarget(
                      'scan.send',
                      child: ActionButton(
                        label: _pages.isEmpty ? tr('Envoyer') : tr('Envoyer {0} page{1}', [_pages.length, _pages.length > 1 ? 's' : '']),
                        icon: Symbols.send_rounded,
                        onPressed: _pages.isEmpty ? null : _send,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepTitle(String title, String sub) => Padding(
    padding: const EdgeInsets.only(bottom: Space.m),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TypeScale.h2),
        const SizedBox(height: Space.xxs),
        Text(sub, style: TypeScale.small),
      ],
    ),
  );

  Widget _typeStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _stepTitle(tr('Quel document ?'), tr('Choisissez ce que vous envoyez.')),
      ResponsiveGrid(
        phone: 2,
        tablet: 2,
        desktop: 2,
        children: [
          ChoiceCard(
            icon: Symbols.point_of_sale_rounded,
            title: tr('Ticket de caisse'),
            sub: tr('Ticket de fin de journée'),
            selected: _kind == DocKind.closure,
            tone: PillTone.accent,
            onTap: () => setState(() {
              _kind = DocKind.closure;
              _step = 1;
            }),
          ),
          ChoiceCard(
            icon: Symbols.local_shipping_rounded,
            title: tr('Facture'),
            sub: tr('Livraison d\'un fournisseur'),
            selected: _kind == DocKind.invoice,
            tone: PillTone.accent,
            onTap: () => setState(() {
              _kind = DocKind.invoice;
              _step = 1;
            }),
          ),
        ],
      ),
    ],
  );

  Widget _pagesStep() {
    final wide = isWide(context);
    final hint = switch ((_kind, _manager)) {
      (DocKind.invoice, true) => tr('Photographiez chaque page de la facture à plat et bien éclairée, ou ajoutez le PDF reçu par e-mail. Les achats entreront en stock après votre vérification.'),
      (DocKind.closure, true) => tr(
        'Scannez le bordereau imprimé par la caisse à la clôture. Il est lu automatiquement : les produits vendus sont reconnus et sortent du stock après votre vérification.',
      ),
      (DocKind.invoice, false) => tr('Photographiez chaque page de la facture à plat et bien éclairée. Le gérant la vérifiera avant qu\'elle soit prise en compte.'),
      (DocKind.closure, false) => tr('Scannez le bordereau imprimé par la caisse à la clôture. Le gérant le vérifiera avant qu\'il soit pris en compte.'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _stepTitle(_kind == DocKind.closure ? tr('Ticket de caisse (Z)') : tr('Photo de la facture'), hint),
        if (_pages.isEmpty && wide) _dropZone(),
        if (_pages.isEmpty && !wide)
          Surface(
            onTap: () => _add(ImageSource.camera),
            padding: const EdgeInsets.symmetric(vertical: Space.xl),
            child: Column(
              children: [
                Icon(Symbols.photo_camera_rounded, size: 44, color: Palette.current.accent),
                const SizedBox(height: Space.xs),
                Text(tr('Prendre une photo'), style: TypeScale.h3),
                Text(tr('Plusieurs pages possibles'), style: TypeScale.small),
              ],
            ),
          ),
        if (_pages.isNotEmpty) _thumbs(),
        const SizedBox(height: Space.m),
        ResponsiveGrid(
          phone: wide ? 2 : 3,
          tablet: 3,
          desktop: 3,
          children: [
            if (!wide) ActionCard(icon: Symbols.photo_camera_rounded, title: _pages.isEmpty ? tr('Photo') : tr('Page +'), onTap: () => _add(ImageSource.camera)),
            if (!wide) ActionCard(icon: Symbols.photo_library_rounded, title: tr('Galerie'), onTap: () => _add(ImageSource.gallery)),
            if (!wide || _pages.isNotEmpty)
              ActionCard(
                icon: Symbols.upload_file_rounded,
                title: wide ? (_pages.isEmpty ? tr('Choisir des fichiers') : tr('Ajouter des fichiers')) : tr('Fichier'),
                sub: wide ? tr('JPEG, PNG, WebP, PDF') : null,
                onTap: _pickFiles,
              ),
          ],
        ),
        if (_pages.isNotEmpty && wide)
          SizedBox(
            height: 48,
            child: DropTarget(
              onDragDone: _drop,
              child: Center(child: Text(tr('… ou déposez-les ici'), style: TypeScale.small)),
            ),
          ),
      ],
    );
  }

  Widget _thumbs() => SizedBox(
    height: 160,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: _pages.length,
      separatorBuilder: (_, _) => const SizedBox(width: 10),
      itemBuilder: (context, i) => Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.card),
            child: _pages[i].mimeType == 'application/pdf'
                ? Container(width: 110, height: 160, color: Palette.current.surfaceAlt, child: const Icon(Symbols.picture_as_pdf_rounded, size: 40))
                : Image.memory(_pages[i].bytes, width: 110, height: 160, fit: BoxFit.cover),
          ),
          PositionedDirectional(start: 6, bottom: 6, child: StatusPill(tr('Page {0}', [i + 1]), dense: true)),
          PositionedDirectional(
            end: 0,
            top: 0,
            child: IconButton.filledTonal(tooltip: tr('Retirer la page {0}', [i + 1]), icon: const Icon(Symbols.close_rounded, size: 20), onPressed: () => setState(() => _pages.removeAt(i))),
          ),
        ],
      ),
    ),
  );

  Widget _infoStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_kind == DocKind.closure) ...[
        _stepTitle(tr('Infos de la clôture'), tr('La caisse et la journée du ticket.')),
        Surface(
          child: Row(
            children: [
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _register,
                  decoration: InputDecoration(labelText: tr('Caisse n°')),
                ),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: DateField(label: tr('Journée'), value: _businessDate, onChanged: (v) => setState(() => _businessDate = v!)),
              ),
            ],
          ),
        ),
      ] else ...[
        _stepTitle(tr('Infos de la facture'), tr('Fournisseur, date et montants sont repris de la facture.')),
        InfoHint(
          _manager ? tr('Vous pourrez corriger chaque ligne avant que les achats entrent en stock.') : tr('Le gérant vérifiera la facture avant qu\'elle soit prise en compte.'),
          icon: Symbols.fact_check_rounded,
        ),
      ],
      if (SessionScope.of(context).me?.autoReading == false) ...[
        const SizedBox(height: Space.s),
        InfoHint(tr('Lecture automatique indisponible : après l\'envoi, saisissez vous-même les informations du document.'), icon: Symbols.edit_note_rounded),
      ],
    ],
  );

  Widget _checkStep() {
    final p = Palette.current;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Row(
        children: [
          Expanded(child: Text(label, style: TypeScale.small)),
          Text(value, style: TypeScale.number),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _stepTitle(tr('Vérifiez avant d\'envoyer'), tr('Touchez une étape en haut pour la modifier.')),
        Surface(
          child: Column(
            children: [
              row(tr('Document'), _kind == DocKind.closure ? tr('Ticket de caisse') : tr('Facture')),
              Divider(height: 1, color: p.border),
              row(tr('Pages'), '${_pages.length}'),
              if (_kind == DocKind.closure) ...[
                Divider(height: 1, color: p.border),
                row(tr('Caisse n°'), _register.text.trim().isEmpty ? '1' : _register.text.trim()),
                Divider(height: 1, color: p.border),
                row(tr('Journée'), date(_businessDate, long: true)),
              ],
            ],
          ),
        ),
        if (_pages.isNotEmpty) ...[const SizedBox(height: Space.m), _thumbs()],
        if (_pages.isEmpty) ...[const SizedBox(height: Space.s), InfoHint(tr('Ajoutez au moins une page à l\'étape « Photos ».'))],
      ],
    );
  }
}
