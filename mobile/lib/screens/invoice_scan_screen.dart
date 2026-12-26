import 'dart:async';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/offline.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'invoice_screen.dart';
import 'shelf_parts.dart';
import 'subscription_screen.dart';

/// Commande dont on reçoit la livraison : la facture lui sera rattachée.
typedef DeliveredOrder = ({int id, String? supplier});

/// « Facture fournisseur » : les photos, page par page, puis la lecture ; à côté, les factures à vérifier et les dernières.
class InvoiceScanScreen extends StatefulWidget {
  const InvoiceScanScreen({super.key, this.order});

  final DeliveredOrder? order;

  @override
  State<InvoiceScanScreen> createState() => _InvoiceScanScreenState();
}

class _InvoiceScanScreenState extends State<InvoiceScanScreen> {
  static const _types = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'pdf': 'application/pdf'};

  final _picker = ImagePicker();
  final _pages = <UploadPage>[];
  List<Invoice>? _recent;

  /// Photos du mois toutes utilisées
  bool _exhausted = false;
  bool _reading = false;
  bool _dragging = false;

  bool get _manager => SessionScope.of(context).me?.canManage ?? true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  Future<void> _load() async {
    if (!mounted || !_manager) return;
    final api = SessionScope.api(context);
    try {
      final r = await api.get('/api/invoices') as List;
      if (mounted) setState(() => _recent = [for (final i in r.cast<Json>()) Invoice.fromJson(i)]);
    } catch (_) {
      if (mounted) setState(() => _recent ??= const []);
    }
    try {
      final photos = (await api.get('/api/subscription') as Json)['photos'] as Json?;
      final limit = photos?['limit'] as int?;
      if (mounted) setState(() => _exhausted = limit != null && (photos!['used'] as int) >= limit);
    } catch (_) {
      // Sans réponse, la photo reste proposée : le serveur dira s'il en reste
    }
  }

  // --- Pages

  String _mime(XFile f) => f.mimeType ?? _types[f.name.split('.').last.toLowerCase()] ?? 'image/jpeg';

  Future<void> _shoot() async {
    try {
      final f = await _picker.pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 2400);
      if (f == null) return;
      final bytes = await f.readAsBytes();
      if (mounted) setState(() => _pages.add(UploadPage(f.name, bytes, _mime(f))));
    } catch (_) {
      if (mounted) showError(context, ApiException(0, [tr('Impossible d\'ouvrir l\'appareil photo. Vérifiez l\'autorisation dans les réglages du téléphone.')]));
    }
  }

  /// Fichiers choisis ou déposés ; les autres formats sont signalés.
  void _take(Iterable<(String, Uint8List)> files) {
    final refused = <String>[];
    setState(() {
      for (final (name, bytes) in files) {
        final type = _types[name.split('.').last.toLowerCase()];
        type == null ? refused.add(name) : _pages.add(UploadPage(name, bytes, type));
      }
    });
    if (refused.isNotEmpty) {
      showError(
        context,
        ApiException(0, [
          tr('Format non pris en charge : {0}. Envoyez des photos (JPEG, PNG, WebP) ou des PDF.', [refused.join(', ')]),
        ]),
      );
    }
  }

  Future<void> _choose() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _types.keys.toList());
    final read = [for (final f in files) (f.name, await f.readAsBytes())];
    if (mounted) _take(read);
  }

  void _removePage(int i) {
    final page = _pages[i];
    setState(() => _pages.removeAt(i));
    showDone(
      context,
      tr('Page supprimée'),
      onUndo: () {
        if (mounted) setState(() => _pages.insert(i > _pages.length ? _pages.length : i, page));
      },
    );
  }

  // --- Envoi

  Map<String, String> get _fields => {if (widget.order != null) 'orderId': '${widget.order!.id}'};

  Future<void> _continue() async {
    final api = SessionScope.api(context), manager = _manager;
    final r = await api.uploadOrQueue('/api/invoices', _pages, fields: _fields, label: '${tr('Facture')}, ${_pageCount(_pages.length)}') as Json?;
    if (!mounted) return;
    if (r == null) {
      setState(_pages.clear);
      return showDone(context, tr('Photos gardées. Elles partiront au retour du réseau.'));
    }
    if (!manager) {
      setState(_pages.clear);
      return showDone(context, tr('Facture envoyée. Le gérant la vérifiera.'));
    }
    final ready = await _waitReading(Invoice.fromJson(r));
    if (!mounted) return;
    setState(() {
      _pages.clear();
      _reading = false;
    });
    await _open(ready.id);
  }

  /// La lecture dure quelques secondes ; au-delà d'une minute, la page de vérification prend le relais.
  Future<Invoice> _waitReading(Invoice invoice) async {
    final api = SessionScope.api(context);
    var now = invoice;
    if (now.reading) setState(() => _reading = true);
    for (var i = 0; now.reading && i < 30 && mounted; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      try {
        now = Invoice.fromJson(await api.get('/api/invoices/${invoice.id}') as Json);
      } catch (_) {}
    }
    return now;
  }

  Future<void> _byHand() async {
    try {
      final api = SessionScope.api(context);
      final r = _pages.isEmpty ? await api.post('/api/invoices/manual', {'orderId': widget.order?.id}) : await api.upload('/api/invoices', _pages, {..._fields, 'manual': '1'});
      if (!mounted) return;
      setState(_pages.clear);
      await _open((r as Json)['id'] as int);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _open(int id) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceScreen(invoiceId: id)));
    if (mounted) await _load();
  }

  static String _pageCount(int n) => n == 1 ? tr('1 page') : tr('{0} pages', [n]);

  // --- Écran

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final status = SessionScope.api(context).status;
    return ListenableBuilder(
      listenable: status,
      builder: (context, _) {
        final offline = !status.online;
        final left = _left(wide), right = _right(status.pending);
        return BandPage(
          title: tr('Facture fournisseur'),
          onRefresh: _load,
          actions: [
            if (!_exhausted && !_reading) BandAction(icon: Symbols.upload_file_rounded, label: tr('Choisir un fichier'), onTap: _choose),
            if (_manager && !_reading) BandAction(icon: Symbols.edit_rounded, label: tr('Saisir à la main'), primary: _exhausted && _pages.isEmpty, onTap: _byHand),
          ],
          bar: _pages.isEmpty || _reading
              ? null
              : FootBar(
                  lead: Text(_pageCount(_pages.length), style: Txt.body),
                  children: [
                    GuideTarget(
                      'scan.send',
                      child: ActionButton(label: offline ? tr('Garder et envoyer plus tard') : tr('Continuer'), onPressed: _continue),
                    ),
                  ],
                ),
          children: [
            if (wide && right.isNotEmpty)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 11, child: Stack2(children: left)),
                  const SizedBox(width: 18),
                  Expanded(flex: 10, child: Stack2(children: right)),
                ],
              )
            else ...[
              ...left,
              ...right,
            ],
          ],
        );
      },
    );
  }

  List<Widget> _left(bool wide) => [
    if (widget.order != null) Semantics(header: true, child: Text(widget.order!.supplier == null ? tr('Livraison') : '${tr('Livraison')} : ${widget.order!.supplier}', style: Txt.h2)),
    if (_exhausted && _pages.isEmpty)
      Panel(
        children: [
          Blank(
            icon: Symbols.no_photography_rounded,
            title: tr('Photos du mois épuisées'),
            text: tr('Elles reviennent le {0}.', [_nextMonth()]),
            action: OutlinedButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
              child: Text(tr('Voir les formules')),
            ),
          ),
        ],
      )
    else
      GuideTarget(
        'scan.photos',
        child: DropTarget(
          onDragEntered: (_) => setState(() => _dragging = true),
          onDragExited: (_) => setState(() => _dragging = false),
          onDragDone: (d) async {
            final read = [for (final f in d.files) (f.name, await f.readAsBytes())];
            if (!mounted) return;
            setState(() => _dragging = false);
            _take(read);
          },
          child: _Camera(page: _pages.length + 1, last: _pages.lastOrNull, reading: _reading, dragging: _dragging, height: wide ? 560 : 430, onShoot: _shoot),
        ),
      ),
    if (_pages.isNotEmpty && !_reading)
      SizedBox(
        height: 158,
        child: ListView.separated(scrollDirection: Axis.horizontal, itemCount: _pages.length, separatorBuilder: (_, _) => const SizedBox(width: 12), itemBuilder: (context, i) => _thumb(i)),
      ),
    if (SessionScope.of(context).me?.autoReading == false) Note(tr('Lecture automatique indisponible : vous écrirez les informations vous-même.')),
  ];

  static String _nextMonth() {
    final now = businessToday();
    return date(isoDate(DateTime(now.year, now.month + 1)), long: true);
  }

  Widget _thumb(int i) => SizedBox(
    width: 92,
    child: Stack(
      children: [
        Column(
          children: [
            Container(
              width: 92,
              height: 124,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Palette.current.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Palette.current.borderStrong),
              ),
              child: _PageView(_pages[i]),
            ),
            const SizedBox(height: 4),
            Text(tr('Page {0}', [i + 1]), style: Txt.muted),
          ],
        ),
        PositionedDirectional(
          top: 0,
          end: 0,
          child: IconButton(
            tooltip: tr('Supprimer la page {0}', [i + 1]),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: () => _removePage(i),
            icon: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(color: Palette.current.hero, shape: BoxShape.circle),
              child: const Icon(Symbols.close_rounded, size: 18, color: Colors.white),
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> _right(List<PendingSend> pending) {
    final waiting = [
      for (final s in pending)
        if (s.path == '/api/invoices') s,
    ];
    final all = _recent ?? const <Invoice>[];
    final check = [
      for (final i in all)
        if (!i.validated) i,
    ];
    final last = [
      for (final i in all)
        if (i.validated) i,
    ].take(4).toList();
    return [
      if (waiting.isNotEmpty)
        Panel(
          title: tr('En attente d\'envoi'),
          gap: 6,
          children: [
            Lines(
              children: [for (final s in waiting) Line(title: tr('Facture photographiée'), sub: s.label, lead: const Icon(Symbols.schedule_send_rounded, size: 24))],
            ),
          ],
        ),
      if (check.isNotEmpty)
        Panel(
          title: tr('À vérifier'),
          gap: 6,
          children: [
            Lines(
              children: [
                for (final i in check)
                  Line(
                    title: i.supplier?.name ?? i.readSupplierName ?? tr('Fournisseur à choisir'),
                    sub: i.reading ? tr('Lecture en cours') : (i.number == null ? tr('Brouillon') : ltr(i.number!)),
                    lead: Icon(Symbols.receipt_long_rounded, size: 24, color: Palette.current.inkSecondary),
                    value: i.totalInclTax == null ? null : dt(i.totalInclTax),
                    onTap: () => _open(i.id),
                  ),
              ],
            ),
          ],
        ),
      if (last.isNotEmpty)
        Panel(
          title: tr('Dernières factures'),
          gap: 6,
          children: [
            Lines(
              children: [
                for (final i in last)
                  Line(
                    title: i.supplierName,
                    sub: i.remaining <= 0
                        ? tr('Payée')
                        : i.dueOn == null
                        ? tr('À payer')
                        : '${i.paidAmount > 0 ? tr('Reste à payer le') : tr('À payer le')} ${dayMonth(i.dueOn!)}',
                    value: dt(i.remaining > 0 ? i.remaining : i.totalInclTax),
                    onTap: () => _open(i.id),
                  ),
              ],
            ),
          ],
        ),
    ];
  }
}

/// Une page : la photo, ou une icône pour un PDF.
class _PageView extends StatelessWidget {
  const _PageView(this.page);

  final UploadPage page;

  @override
  Widget build(BuildContext context) => page.mimeType == 'application/pdf'
      ? Center(child: Icon(Symbols.picture_as_pdf_rounded, size: 40, color: Palette.current.inkSecondary))
      : Image.memory(page.bytes, fit: BoxFit.cover, alignment: Alignment.topCenter);
}

/// Cadre sombre de l'appareil photo : la dernière page prise, le numéro de la suivante, le déclencheur.
class _Camera extends StatelessWidget {
  const _Camera({required this.page, required this.last, required this.reading, required this.dragging, required this.height, required this.onShoot});

  final int page;
  final UploadPage? last;
  final bool reading;
  final bool dragging;
  final double height;
  final VoidCallback onShoot;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).height;
    final h = (screen * (height > 500 ? .62 : .54)).clamp(330.0, height);
    return Container(
      height: h,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF20242E),
        borderRadius: BorderRadius.circular(Radii.card),
        border: dragging ? Border.all(color: Palette.current.accent, width: 3) : null,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (last != null)
            Positioned(
              top: 26,
              width: 280,
              height: h,
              child: Transform.rotate(
                angle: -0.028,
                child: ColoredBox(color: Colors.white, child: _PageView(last!)),
              ),
            )
          else
            Icon(Symbols.receipt_long_rounded, size: 88, color: Colors.white.withValues(alpha: .28)),
          const Positioned.fill(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: CustomPaint(painter: _Corners()),
            ),
          ),
          if (reading)
            Positioned.fill(
              child: ColoredBox(
                color: const Color(0xB8141B2D),
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(tr('Lecture en cours'), style: Txt.strong.copyWith(color: Colors.white, fontSize: 18)),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: 200,
                        child: LinearProgressIndicator(color: Palette.current.accent, backgroundColor: const Color(0x40FFFFFF), borderRadius: BorderRadius.circular(2)),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            PositionedDirectional(
              bottom: 42,
              start: 28,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: const Color(0xD9141B2D), borderRadius: BorderRadius.circular(8)),
                child: Text(tr('Page {0}', [page]), style: Txt.strong.copyWith(fontSize: 14, color: Colors.white)),
              ),
            ),
            Positioned(
              bottom: 22,
              child: Semantics(
                button: true,
                label: tr('Photographier la page {0}', [page]),
                child: Material(
                  color: Colors.transparent,
                  shape: const CircleBorder(side: BorderSide(color: Colors.white, width: 4)),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onShoot,
                    child: Container(
                      width: 72,
                      height: 72,
                      padding: const EdgeInsets.all(9),
                      child: const DecoratedBox(
                        decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Les quatre coins du viseur.
class _Corners extends CustomPainter {
  const _Corners();

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = Colors.white
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    const l = 26.0;
    for (final (x, y, dx, dy) in [(0.0, 0.0, l, l), (s.width, 0.0, -l, l), (0.0, s.height, l, -l), (s.width, s.height, -l, -l)]) {
      canvas.drawPath(
        Path()
          ..moveTo(x + dx, y)
          ..lineTo(x, y)
          ..lineTo(x, y + dy),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_Corners old) => false;
}
