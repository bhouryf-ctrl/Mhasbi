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
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'closure_screen.dart';
import 'finish_day_screen.dart';
import 'service_kit.dart';

/// Ticket de caisse : photos page par page à gauche, contenu à droite.
/// La lecture automatique remplit les articles ; sans elle, on recopie les quantités.
class TicketScreen extends StatefulWidget {
  const TicketScreen({super.key, this.service});

  final String? service;

  @override
  State<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends State<TicketScreen> {
  final _picker = ImagePicker();
  final _pages = <UploadPage>[];
  int _shown = 0;
  bool _dragging = false;

  DayView? _day;
  List<Article> _articles = const [];
  Object? _error;
  bool _full = false;

  /// Les tickets ont leur propre limite (Essentiel d'un café) ; sinon ils comptent dans les photos.
  bool _ownCount = false;
  bool _busy = false;

  String? _service;

  /// Ticket d'une caisse numérotée (plusieurs caisses), au lieu d'un service
  String? _register;
  String _date = isoDate(businessToday());

  final _total = TextEditingController();
  final _card = TextEditingController();
  final _qty = <int, TextEditingController>{};

  Api get _api => SessionScope.api(context);
  Me? get _me => SessionScope.of(context).me;
  bool get _boss => _me?.canManage ?? true;
  bool get _today => _date == isoDate(businessToday());

  /// Établissement qui a sa propre caisse : un seul ticket pour toute la journée, il vérifie le comptage.
  bool get _own => _me?.salesMode == 'ticket';

  /// Recopier aussi les produits d'un ticket que Mhasbi ne lit pas
  bool _copy = false;

  /// Les quantités se saisissent ici : pas de photo, ou pas de lecture automatique.
  bool get _byHand => _boss && ((_pages.isEmpty && (_own || (_me?.canCountSales ?? false))) || (_pages.isNotEmpty && (_full || _me?.ticketReading == false)));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    for (final c in [_total, _card, ..._qty.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    try {
      final day = await loadDay(context);
      final articles = _boss ? (await _api.get('/api/articles') as List).cast<Json>().map(Article.fromJson).toList() : const <Article>[];
      if (!mounted) return;
      setState(() {
        _day = day;
        _articles = articles;
        _error = null;
        final names = _names;
        _service = names.contains(widget.service) ? widget.service : (day.services.where((s) => s['planned'] == true && s['done'] != true).firstOrNull?['label'] as String? ?? names.lastOrNull);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
    if (_me?.isOwner ?? false) {
      try {
        final tickets = (await _api.get('/api/subscription') as Json)['tickets'] as Json?;
        final limit = tickets?['limit'] as int?;
        if (mounted && limit != null) {
          setState(() {
            _full = (tickets!['used'] as int) >= limit;
            _ownCount = tickets['ownCount'] == true;
          });
        }
      } catch (_) {}
    }
  }

  List<String> get _names => [
    for (final s in _day?.services ?? const <Json>[])
      if (s['planned'] == true) s['label'] as String,
  ];

  /// Articles à recopier : toujours, sauf quand le comptage se fait déjà à part.
  bool get _withItems => !_own || (_copy && _pages.isNotEmpty);

  /// Déjà compté pour ce service : le ticket va le vérifier.
  Json? get _old => _own || !_today || _register != null ? null : _day?.services.where((s) => s['label'] == _service && s['done'] == true && s['kind'] == 'count').firstOrNull;

  // ----- photos -----

  static const _accepted = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'pdf': 'application/pdf'};

  static String _mime(XFile f) => f.mimeType ?? _accepted[f.name.split('.').last.toLowerCase()] ?? 'image/jpeg';

  Future<void> _take(ImageSource source, {int? replace}) async {
    try {
      final files = source == ImageSource.camera || replace != null
          ? [?await _picker.pickImage(source: source, imageQuality: 85, maxWidth: 2400)]
          : await _picker.pickMultiImage(imageQuality: 85, maxWidth: 2400);
      for (final f in files) {
        final page = UploadPage(f.name, await f.readAsBytes(), _mime(f));
        if (!mounted) return;
        if (replace == null) {
          _addPages([page]);
        } else {
          final old = _pages[replace];
          setState(() => _pages[replace] = page);
          showDone(context, tr('Page {0} reprise', [replace + 1]), onUndo: () => setState(() => _pages[replace] = old));
        }
      }
    } catch (_) {
      if (mounted) showError(context, ApiException(0, [tr('L\'appareil photo ne s\'ouvre pas. Vérifiez l\'autorisation dans les réglages du téléphone.')]));
    }
  }

  void _addPages(List<UploadPage> pages) {
    if (pages.isEmpty) return;
    setState(() {
      _pages.addAll(pages);
      _shown = _pages.length - 1;
    });
    showDone(
      context,
      tr('Page {0} ajoutée', [_pages.length]),
      onUndo: () => setState(() {
        _pages.removeWhere(pages.contains);
        _shown = 0;
      }),
    );
  }

  void _addFiles(Iterable<(String, Uint8List)> files) {
    final refused = <String>[];
    final pages = <UploadPage>[];
    for (final (name, bytes) in files) {
      final type = _accepted[name.split('.').last.toLowerCase()];
      type == null ? refused.add(name) : pages.add(UploadPage(name, bytes, type));
    }
    _addPages(pages);
    if (refused.isNotEmpty) {
      showError(
        context,
        ApiException(0, [
          tr('Format refusé : {0}. Envoyez des photos ou des PDF.', [refused.join(', ')]),
        ]),
      );
    }
  }

  Future<void> _pickFiles() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _accepted.keys.toList());
    final read = [for (final f in files) (f.name, await f.readAsBytes())];
    if (mounted) _addFiles(read);
  }

  void _photo() => MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? _pickFiles() : _take(ImageSource.camera);

  void _removePage(int i) {
    final page = _pages[i];
    setState(() {
      _pages.removeAt(i);
      _shown = 0;
    });
    showDone(context, tr('Page enlevée'), onUndo: () => setState(() => _pages.insert(i, page)));
  }

  // ----- quantités -----

  Map<int, int> get _counts => {
    for (final e in _qty.entries)
      if (wholeError(e.value.text) == null && (int.tryParse(e.value.text.trim()) ?? 0) > 0) e.key: int.parse(e.value.text.trim()),
  };

  int get _sum => _counts.entries.fold(0, (a, e) => a + _articles.firstWhere((x) => x.id == e.key).salePrice * e.value);
  int? get _printed => moneyError(_total.text) == null ? parseDt(_total.text) : null;
  int get _paidByCard => moneyError(_card.text) == null ? parseDt(_card.text) ?? 0 : 0;

  String? get _cardError {
    final e = moneyError(_card.text);
    final top = _printed ?? (_sum > 0 ? _sum : null);
    return e ?? (top != null && _paidByCard > top ? tr('Plus que le total, {0}', [dt(top)]) : null);
  }

  bool get _valid => moneyError(_total.text) == null && _cardError == null && _qty.values.every((c) => wholeError(c.text) == null);

  // ----- envoi -----

  Future<void> _save() => whenDayOpen(context, () async {
    if (_busy) return;
    final counts = _counts;
    final sum = _sum;
    final printed = _printed;
    final old = _old;
    final total = _onlyTotal;
    final differs = _byHand && !total && printed != null && printed != sum;
    // Sans photo, les quantités recopiées remplacent le comptage ; une photo ou un total seul le vérifie
    final replaces = old != null && _pages.isEmpty && !total;
    if (differs || replaces) {
      final ok = await confirmSheet(
        context,
        title: differs ? tr('Les totaux sont différents') : tr('Remplacer le comptage ?'),
        content: SumList([
          if (differs) ...[SumRow(tr('Total du ticket'), dt(printed)), SumRow(tr('Total des articles'), dt(sum), total: true)],
          if (replaces) SumRow(tr('Comptage remplacé'), old['total'] == null ? articles(old['items'] as num) : dt(old['total'] as int)),
        ]),
        ok: _byHand ? tr('Enregistrer {0}', [dt(sum)]) : tr('Remplacer'),
        cancel: tr('Corriger'),
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await (_pages.isNotEmpty
          ? _sendPhotos(counts, sum)
          : total
          ? _sendTotal(printed!)
          : _sendCount(counts, sum, old));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  });

  String get _label => _register ?? (_own ? 'Journée' : _service ?? '1');

  /// Ticket sans détail recopié : seul le total est écrit.
  bool get _onlyTotal => _byHand && _counts.isEmpty && (_printed ?? 0) > 0;

  /// Sans photo : le total écrit à la main vérifie le comptage, ou devient la vente du jour.
  Future<void> _sendTotal(int total) async {
    final result = await _api.postOrQueue('/api/closures/total', {'businessDate': _date, 'register': _label, 'totalCollected': total, 'cardAmount': _paidByCard}, label: '${tr('Ticket de caisse')} · ${dt(total)}') as Json?;
    if (!mounted) return;
    if (result?['check'] != null) {
      _total.clear();
      _card.clear();
      return _openAfter(ClosureScreen(closureId: result!['id'] as int));
    }
    showDone(context, result == null ? tr('Gardé ici, envoi au retour du réseau') : tr('Ticket enregistré'));
    if (result != null) await showStockWarnings(context, result['stockWarnings']);
    if (mounted) _finish();
  }

  /// Sans photo : le ticket recopié est un comptage.
  Future<void> _sendCount(Map<int, int> counts, int sum, Json? old) async {
    final result = await _api.postOrQueue('/api/closures/count', {
      'businessDate': _date,
      'register': _label,
      if (old != null) 'closureId': old['closureId'],
      'lines': [
        for (final e in counts.entries) {'articleId': e.key, 'quantity': e.value},
      ],
      'cardAmount': _paidByCard,
      'clientTotal': sum,
      'clientAt': DateTime.now().toIso8601String(),
    }, label: '${tr('Ticket de caisse')} · ${trServer(_label)}');
    if (!mounted) return;
    showDone(context, result == null ? tr('Gardé ici, envoi au retour du réseau') : tr('Ticket enregistré'));
    _finish();
  }

  Future<void> _sendPhotos(Map<int, int> counts, int sum) async {
    final byHand = _byHand;
    final result = await _api.uploadOrQueue(
      '/api/closures',
      _pages,
      fields: {'register': _label, 'businessDate': _date, if (_register == null) 'forService': '1'},
      label: '${tr('Ticket de caisse')} · ${tr('{0} p.', [_pages.length])}',
    ) as Json?;
    if (!mounted) return;
    if (result == null) {
      setState(_pages.clear);
      showDone(context, tr('Gardé ici, envoi au retour du réseau'));
      return;
    }
    final id = result['id'] as int;
    if (!_boss) {
      setState(_pages.clear);
      // Le tiroir se compte avec le comptage quand le ticket ne fait que le vérifier
      if (mounted && !_own && result['check'] == null) await employeeDrawer(context, id, before: result['drawerBefore'] as String?);
      if (mounted && _own) showDone(context, tr('Ticket envoyé'));
      if (mounted) _finish();
      return;
    }
    if (!byHand) {
      if (mounted) _openAfter(ClosureScreen(closureId: id));
      return;
    }
    final total = _printed ?? sum;
    final saved = await _api.put('/api/closures/$id', {
      'register': _label,
      'businessDate': _date,
      'totalCollected': total,
      'cashAmount': total - _paidByCard,
      'cardAmount': _paidByCard,
      'lines': [
        for (final a in _articles)
          if (counts[a.id] case final n?) {'label': a.name, 'quantity': n, 'amount': n * a.salePrice, 'articleId': a.id},
      ],
    }) as Json;
    // Rien n'est validé sans que le gérant ait vu la comparaison, ou un doute sur le ticket
    if (mounted && (saved['check'] != null || Closure.fromJson(saved).doubts.isNotEmpty)) return _openAfter(ClosureScreen(closureId: id));
    final done = await _api.post('/api/closures/$id/validate', {'confirm': true}) as Json;
    if (!mounted) return;
    showDone(context, tr('Ticket enregistré'));
    await showStockWarnings(context, done['stockWarnings']);
    if (mounted) _finish();
  }

  void _openAfter(Widget screen) {
    setState(_pages.clear);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)).then((_) => _load());
  }

  void _finish() {
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _pages.clear();
      _total.clear();
      _card.clear();
      for (final c in _qty.values) {
        c.clear();
      }
    });
    _load();
  }

  // ----- écran -----

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final ready = _day != null;
    return BandPage(
      title: tr('Ticket de caisse'),
      actions: [
        if (ready)
          BandAction(
            icon: Symbols.photo_camera_rounded,
            label: _pages.isEmpty ? tr('Photographier le ticket') : tr('Ajouter la page {0}', [_pages.length + 1]),
            primary: _pages.isEmpty && !_full,
            guideId: 'ticket.photos',
            onTap: _photo,
          ),
        if (ready && MediaQuery.sizeOf(context).width < Breakpoints.desktop) BandAction(icon: Symbols.photo_library_rounded, label: tr('Galerie'), onTap: () => _take(ImageSource.gallery)),
      ],
      bar: ready ? _bar() : null,
      children: [
        if (!ready)
          _error == null ? const SizedBox(height: 320, child: PageSkeleton()) : FailNote(tr('La journée ne se charge pas.'), onRetry: _load)
        else ...[
          if (_full) Note(tr(_ownCount ? 'Tickets lus du mois épuisés. Ils reviennent le {0}.' : 'Photos du mois épuisées. Elles reviennent le {0}.', [date(isoDate(DateTime(DateTime.now().year, DateTime.now().month + 1)))]), mood: Mood.warn),
          // Sans ce message, une photo que personne ne lira passe pour un scan en panne
          if (!_full && _boss && _me?.ticketReading == false) Note(tr('Lecture automatique indisponible : vous écrirez les informations vous-même.'), mood: Mood.warn),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: _photos()),
                const SizedBox(width: 14),
                Expanded(flex: 5, child: _form()),
              ],
            )
          else ...[
            _photos(),
            _form(),
          ],
        ],
      ],
    );
  }

  Widget _photos() {
    final p = Palette.current;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final offline = !_api.status.online;
    final shown = _shown.clamp(0, _pages.isEmpty ? 0 : _pages.length - 1);
    Widget image(int i, {BoxFit fit = BoxFit.cover}) => _pages[i].mimeType == 'application/pdf'
        ? ColoredBox(
            color: p.surfaceAlt,
            child: const Center(child: Icon(Symbols.picture_as_pdf_rounded, size: 34)),
          )
        : Image.memory(_pages[i].bytes, fit: fit, semanticLabel: tr('Page {0}', [i + 1]));
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (d) async {
        final files = [for (final f in d.files) (f.name, await f.readAsBytes())];
        if (!mounted) return;
        setState(() => _dragging = false);
        _addFiles(files);
      },
      child: Panel(
        title: tr('Photos'),
        trailing: _pages.isEmpty
            ? null
            : Text(
                [
                  _pages.length > 1 ? tr('{0} pages', [_pages.length]) : tr('1 page'),
                  if (offline) tr('à envoyer'),
                ].join(' · '),
                style: Txt.muted,
              ),
        children: [
          if (_pages.isEmpty)
            InkWell(
              onTap: _full ? null : _photo,
              borderRadius: BorderRadius.circular(10),
              child: CustomPaint(
                foregroundPainter: _dragging ? null : DashedBorder(p.borderStrong),
                child: Container(
                  constraints: BoxConstraints(minHeight: wide ? 200 : 64),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                  foregroundDecoration: _dragging
                      ? BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.primary, width: 2),
                        )
                      : null,
                  child: Flex(
                    direction: wide ? Axis.vertical : Axis.horizontal,
                    mainAxisAlignment: wide ? MainAxisAlignment.center : MainAxisAlignment.start,
                    children: [
                      Icon(Symbols.receipt_long_rounded, size: wide ? 34 : 24, color: p.inkSecondary),
                      const SizedBox(width: 12, height: 12),
                      Flexible(
                        child: Text(_full ? tr('Recopiez le ticket à la main') : tr('Aucune page'), style: Txt.body.copyWith(color: p.inkSecondary)),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            SizedBox(
              height: 128,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _pages.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, i) => Semantics(
                  button: true,
                  selected: i == shown,
                  child: InkWell(
                    onTap: () {
                      setState(() => _shown = i);
                      if (!wide) {
                        openSheet<void>(
                          context,
                          title: tr('Page {0}', [i + 1]),
                          builder: (_) => ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 520),
                            child: InteractiveViewer(child: image(i, fit: BoxFit.contain)),
                          ),
                        );
                      }
                    },
                    child: Column(
                      children: [
                        Container(
                          width: 84,
                          height: 96,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: i == shown ? p.primary : p.borderStrong, width: i == shown ? 2 : 1),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: image(i),
                        ),
                        const SizedBox(height: 5),
                        Text(tr('Page {0}', [i + 1]), style: Txt.muted),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (wide)
              Container(
                constraints: const BoxConstraints(maxHeight: 420, minHeight: 220),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: p.primarySoft, borderRadius: BorderRadius.circular(10)),
                child: InteractiveViewer(
                  child: Center(child: image(shown, fit: BoxFit.contain)),
                ),
              ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (!wide && !_full)
                  FilledButton.icon(
                    onPressed: _photo,
                    icon: const Icon(Symbols.add_a_photo_rounded, size: 20),
                    label: Text(tr('Photo de la suite')),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _take(MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? ImageSource.gallery : ImageSource.camera, replace: shown),
                  icon: const Icon(Symbols.refresh_rounded, size: 20),
                  label: Text(tr('Reprendre la page {0}', [shown + 1])),
                ),
                QuietButton(icon: Symbols.delete_rounded, label: tr('Enlever'), onTap: () => _removePage(shown)),
              ],
            ),
          ],
          if (!_full)
            Text(
              _pages.isEmpty
                  ? tr('Ticket long ? Prenez plusieurs photos, de haut en bas.')
                  : tr('Commencez la photo suivante sur les 2 ou 3 dernières lignes de celle-ci. Elles ne seront comptées qu\'une fois.'),
              style: Txt.muted,
            ),
          if (!wide && !_full)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: QuietButton(icon: Symbols.upload_file_rounded, label: tr('Choisir un fichier'), onTap: _pickFiles),
            ),
        ],
      ),
    );
  }

  Widget _form() {
    final names = _names;
    final old = _old;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final other = [
      if (_register != null) tr('Caisse {0}', [_register]),
      if (!_today) date(_date, long: true),
    ].join(' · ');
    return Panel(
      title: tr('Contenu du ticket'),
      children: [
        if (!_own && _register == null && names.length > 1) Seg<String>(options: [for (final s in names) (s, trServer(s))], value: _service, onPick: (s) => setState(() => _service = s)),
        if (other.isNotEmpty) Text(other, style: Txt.strong),
        if (old != null)
          Note(
            old['total'] == null
                ? tr('{0} : déjà compté. Le ticket va le vérifier.', [trServer(old['label'] as String)])
                : tr('{0} : déjà compté, {1}. Le ticket va le vérifier.', [trServer(old['label'] as String), dt(old['total'] as int)]),
          ),
        if (_byHand) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Field(label: tr('Total du ticket'), controller: _total, unit: currency, hint: '0,000', decimal: true, error: moneyError(_total.text), onChanged: (_) => setState(() {})),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Field(label: tr('Payé par carte'), controller: _card, unit: currency, hint: '0,000', decimal: true, error: _cardError, onChanged: (_) => setState(() {})),
              ),
            ],
          ),
          if (_own) Text(tr('Le total suffit. Mhasbi le compare à votre comptage.'), style: Txt.muted),
          if (_own && _pages.isNotEmpty && !_copy)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: QuietButton(icon: Symbols.edit_note_rounded, label: tr('Recopier aussi les produits'), onTap: () => setState(() => _copy = true)),
            ),
          if (_withItems) Text(tr('Articles vendus'), style: Txt.h3),
          if (!_withItems)
            const SizedBox.shrink()
          else if (_articles.isEmpty)
            Text(tr('Aucun article à compter'), style: Txt.muted)
          else
            LayoutBuilder(
              builder: (context, box) {
                final two = wide && box.maxWidth >= 560;
                if (!two) return Lines(children: [for (final a in _articles) _item(a)]);
                return Column(
                  children: [
                    for (var i = 0; i < _articles.length; i += 2) ...[
                      if (i > 0) Divider(height: 1, color: Palette.current.border),
                      Row(
                        children: [
                          Expanded(child: _item(_articles[i])),
                          const SizedBox(width: 32),
                          Expanded(child: i + 1 < _articles.length ? _item(_articles[i + 1]) : const SizedBox.shrink()),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
        ] else
          Text(
            _pages.isEmpty
                ? tr('Prenez le ticket en photo.')
                : _boss
                ? (_own ? tr('Mhasbi lit les produits et les prix, puis les compare à votre comptage.') : tr('Les articles sont lus sur la photo. Vous les vérifiez ensuite.'))
                : tr('Le gérant vérifiera le ticket.'),
            style: Txt.body,
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: QuietButton(icon: Symbols.tune_rounded, label: tr('Autre jour ou autre caisse'), onTap: _other),
        ),
      ],
    );
  }

  Widget _item(Article a) {
    final c = _qty.putIfAbsent(a.id, TextEditingController.new);
    final error = wholeError(c.text);
    final n = _counts[a.id] ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.name, style: Txt.strong),
                Text(error ?? dt(a.salePrice), style: Txt.muted.copyWith(color: error == null ? null : Palette.current.dangerInk)),
              ],
            ),
          ),
          if (n > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(dt(n * a.salePrice), style: Txt.muted),
            ),
          SizedBox(
            width: 76,
            child: SmallField(controller: c, name: '${a.name}, ${tr('quantité')}', bad: error != null, hint: '0', onChanged: (_) => setState(() {})),
          ),
        ],
      ),
    );
  }

  Future<void> _other() async {
    final number = TextEditingController(text: _register ?? '');
    var day = _date;
    final ok = await openSheet<bool>(
      context,
      title: tr('Autre jour ou autre caisse'),
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DateField(label: tr('Journée'), value: day, onChanged: (v) => set(() => day = v ?? day)),
            const SizedBox(height: 12),
            Field(label: tr('Numéro de la caisse'), controller: number, hint: tr('facultatif')),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Choisir'))),
          ],
        ),
      ),
    );
    final text = number.text.trim();
    Future<void>.delayed(const Duration(seconds: 1), number.dispose);
    if (ok != true || !mounted) return;
    setState(() {
      _date = day;
      _register = text.isEmpty ? null : text;
    });
  }

  Widget _bar() {
    final counts = _counts;
    final sum = _sum;
    final left = _printed == null ? null : _printed! - sum;
    final p = Palette.current;
    final by = _byHand;
    final (String sub, Color? color) = !by
        ? (_pages.isEmpty ? tr('Prenez une photo') : trServer(_label), null)
        : counts.isEmpty
        ? (_onlyTotal ? tr('Total seul, sans les produits') : (_own ? tr('Photo, ou total du ticket') : tr('Saisissez les quantités ou le total')), null)
        : left == null
        ? (articles(counts.values.fold(0, (a, b) => a + b)), null)
        : left == 0
        ? (tr('Égal au ticket'), p.successInk)
        : left > 0
        ? (tr('Reste {0} à saisir', [dt(left)]), p.warningInk)
        : (tr('{0} de plus que le ticket', [dt(-left)]), p.warningInk);
    final value = by ? dt(_onlyTotal ? _printed! : sum) : (_pages.isEmpty ? tr('Aucune page') : (_pages.length > 1 ? tr('{0} pages', [_pages.length]) : tr('1 page')));
    final can = !_busy && (by ? (counts.isNotEmpty || _onlyTotal) && _valid : _pages.isNotEmpty);
    return Row(
      children: [
        Expanded(
          child: BarSum(value: value, sub: sub, color: color),
        ),
        const SizedBox(width: 12),
        GuideTarget(
          'ticket.send',
          child: FilledButton.icon(onPressed: can ? _save : null, icon: Icon(by ? Symbols.check_rounded : Symbols.send_rounded, size: 20), label: Text(by ? tr('Enregistrer') : tr('Envoyer'))),
        ),
      ],
    );
  }
}
