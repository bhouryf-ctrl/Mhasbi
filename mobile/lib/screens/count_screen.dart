import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/product_card.dart';
import '../ui/widgets.dart';
import 'closure_screen.dart';
import 'coffee_machine.dart';
import 'finish_day_screen.dart';
import 'home_shell.dart';
import 'partners_screen.dart' show showPartnerSale;
import 'service_kit.dart';

/// Comptage des ventes d'un service : un appui sur un article ajoute 1, la barre du bas corrige le dernier touché.
/// La saisie reste sur l'appareil jusqu'à « Enregistrer » ; elle devient alors les ventes du service et le stock suit les recettes.
class CountScreen extends StatefulWidget {
  const CountScreen({super.key, this.service, this.correct = false});

  /// Service ouvert en arrivant
  final String? service;

  /// Ouvre directement la correction de ce service
  final bool correct;

  @override
  State<CountScreen> createState() => _CountScreenState();
}

class _CountScreenState extends State<CountScreen> {
  Json? _sheet;
  Object? _error;
  DayView? _dayView;

  String _day = '';
  String _service = '';

  /// Comptages en cours : service → article → quantité
  final _drafts = <String, Map<int, int>>{};
  final _cards = <String, int>{};

  /// Relevé de la machine à café, par service
  final _machines = <String, MachineReading>{};

  /// Correction en cours : la vente d'origine, et les quantités changées
  Json? _editing;
  Map<int, int> _edit = {};
  int? _editCard;
  MachineReading? _editMachine;

  final _filter = MenuFilter();
  final _qty = TextEditingController();
  final _qtyFocus = FocusNode();
  int? _last;
  bool _resumed = false;
  bool _failed = false;
  bool _busy = false;

  Api get _api => SessionScope.api(context);
  String get _email => SessionScope.of(context).me?.draftKey ?? '';
  bool get _boss => SessionScope.of(context).me?.canManage ?? false;
  bool get _money => SessionScope.of(context).me?.canSeeMoney ?? _boss;
  bool get _isToday => _day == isoDate(businessToday());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(first: true));
  }

  @override
  void dispose() {
    _filter.dispose();
    _qty.dispose();
    _qtyFocus.dispose();
    super.dispose();
  }

  Future<void> _load({bool first = false}) async {
    if (!mounted) return;
    try {
      final sheet = jsonDecode(jsonEncode(await _api.get('/api/closures/count-sheet'))) as Json;
      if (!mounted) return;
      _overlayPending(sheet);
      if (first) {
        _day = isoDate(businessToday());
        await _readDrafts();
      }
      if (!mounted) return;
      setState(() {
        _sheet = sheet;
        _error = null;
        if (first) {
          _service = widget.service != null && _services.contains(widget.service) ? widget.service! : _currentService();
          _applyTill();
          _resumed = _typed > 0;
          final old = _recorded(_service);
          if (widget.correct && old != null && old['pend'] != true) _startEdit(old);
        }
      });
      await _refreshDay();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// La suite du soir (« Noter les restants »…), pour le bouton après l'enregistrement.
  Future<void> _refreshDay() async {
    try {
      final day = await loadDay(context);
      if (mounted) setState(() => _dayView = day);
    } catch (_) {}
  }

  /// Comptages gardés hors connexion : déjà affichés comme enregistrés.
  void _overlayPending(Json sheet) {
    final names = {for (final a in (sheet['articles'] as List).cast<Json>()) a['id']: a};
    final recorded = (sheet['recorded'] as List? ?? []).cast<Json>().toList();
    for (final p in _api.status.pending.where((p) => p.path == '/api/closures/count')) {
      final b = (p.body as Map).cast<String, dynamic>();
      if (b['businessDate'] != isoDate(businessToday())) continue;
      recorded
        ..removeWhere((r) => r['label'] == b['register'])
        ..add({
          'label': b['register'],
          'pend': true,
          'status': 'validated',
          'by': SessionScope.of(context).me?.displayName,
          'at': b['clientAt'],
          'total': b['clientTotal'],
          'cardAmount': b['cardAmount'] ?? 0,
          'lines': [
            for (final l in (b['lines'] as List).cast<Map>())
              if (names[l['articleId']] case final a?) {'articleId': a['id'], 'label': a['name'], 'quantity': l['quantity'], 'amount': (a['salePrice'] as int) * (l['quantity'] as int)},
          ],
        });
    }
    sheet['recorded'] = recorded;
  }

  // ----- saisie gardée -----

  String get _draftKey => _isToday ? ServiceDrafts.countKey(_email) : '${ServiceDrafts.countKey(_email)}:$_day';

  Future<void> _readDrafts() async {
    _drafts.clear();
    _cards.clear();
    _machines.clear();
    final raw = await _api.storage.read(_draftKey);
    if (raw == null) return;
    try {
      final d = jsonDecode(raw) as Json;
      if (d['day'] != _day) return;
      final all = d['services'] as Json? ?? (d['service'] == null ? const {} : {d['service'] as String: d['counts']});
      for (final e in all.entries) {
        _drafts[e.key] = {
          for (final q in (e.value as Json).entries)
            if ((q.value as int) > 0) int.parse(q.key): q.value as int,
        };
      }
      for (final e in (d['cards'] as Json? ?? const {}).entries) {
        _cards[e.key] = e.value as int;
      }
      for (final e in (d['machines'] as Json? ?? const {}).entries) {
        _machines[e.key] = MachineReading.fromJson(e.value as Json);
      }
    } catch (_) {}
  }

  void _keep() {
    if (_editing != null) return;
    final full = {
      for (final e in _drafts.entries)
        if (e.value.entries.any((q) => q.value > _till(q.key))) e.key: {for (final q in e.value.entries) '${q.key}': q.value},
    };
    _api.storage.write(_draftKey, full.isEmpty ? null : jsonEncode({'day': _day, 'services': full, 'cards': _cards, 'machines': {for (final e in _machines.entries) e.key: e.value.toJson()}}));
  }

  // ----- lecture -----

  List<Json> get _articles => (_sheet!['articles'] as List).cast<Json>();
  late final Map<int, Json> _byId = {for (final a in _articles) a['id'] as int: a};
  List<String> get _services {
    final s = [for (final s in (_sheet!['services'] as List).cast<Json>()) s['label'] as String];
    return s.isEmpty ? ['Journée'] : s;
  }

  Json? _recorded(String service) => !_isToday ? null : (_sheet!['recorded'] as List).cast<Json>().where((r) => (r['label'] as String).toLowerCase() == service.toLowerCase()).firstOrNull;

  /// Déjà encaissé à la caisse : compris d'office, on ne descend pas dessous.
  int _till(int id) {
    if (!_isToday || _editing != null) return 0;
    for (final t in (_sheet!['tillSales'] as List? ?? const []).cast<Json>()) {
      if (t['articleId'] == id) return t['quantity'] as int;
    }
    return 0;
  }

  int get _tillItems => _editing != null || !_isToday ? 0 : _counts.keys.fold(0, (a, id) => a + _till(id));

  /// Le dernier service commencé et pas encore enregistré.
  String _currentService() {
    final all = (_sheet!['services'] as List).cast<Json>();
    if (all.isEmpty) return 'Journée';
    final now = DateTime.now().hour * 60 + DateTime.now().minute;
    int m(Object? t) => int.parse((t as String).substring(0, 2)) * 60 + int.parse(t.substring(3));
    final open = [
      for (final s in all)
        if (_recorded(s['label'] as String) == null) s,
    ];
    if (open.isEmpty) return all.last['label'] as String;
    final started = open.where((s) => m(s['start']) <= now);
    return (started.isEmpty ? open.first : started.last)['label'] as String;
  }

  Map<int, int> get _counts => _editing != null ? _edit : _drafts.putIfAbsent(_service, () => {});
  int get _items => _counts.values.fold(0, (a, b) => a + b);
  int get _typed => _items - _tillItems;

  /// Une correction garde les prix du jour de la vente.
  int _price(int id) {
    final old = (_editing?['lines'] as List?)?.cast<Json>().where((l) => l['articleId'] == id).firstOrNull;
    if (old != null && (old['quantity'] as int) > 0) return (old['amount'] as int) ~/ (old['quantity'] as int);
    return _byId[id]?['salePrice'] as int? ?? 0;
  }

  int get _total => _counts.entries.fold(0, (a, e) => a + _price(e.key) * e.value);
  int get _card => _editing != null ? (_editCard ?? 0) : (_cards[_service] ?? 0);

  // ----- machine à café -----

  /// null : pas de machine pour cette activité, ou ventes déjà passées par la caisse ou les tables (le compteur les mélange).
  MachineSetup? get _setup {
    final m = _sheet?['machine'] as Json?;
    if (m == null || _isToday && ((_sheet!['tillSales'] as List? ?? const []).isNotEmpty || (_sheet!['tableOrders'] as List? ?? const []).isNotEmpty)) return null;
    return MachineSetup.fromJson(m);
  }

  MachineReading? get _machine => _editing != null ? _editMachine : _machines[_service];

  void _keepMachine(MachineReading? r) {
    if (_editing != null) {
      _editMachine = r;
    } else {
      r == null ? _machines.remove(_service) : _machines[_service] = r;
    }
  }

  /// Express mis d'après la machine : ils suivent les cappuccinos et les directs. Corrigés à la main, ils ne la suivent plus.
  void _followMachine(int changed) {
    final (setup, r) = (_setup, _machine);
    if (setup == null || r == null || !r.filled || setup.express == null) return;
    if (changed == setup.express) {
      _keepMachine(r.byHand());
    } else if ((setup.cups[changed] ?? 0) > 0) {
      final left = math.max(0, setup.left(r, _counts));
      left > 0 ? _counts[setup.express!] = left : _counts.remove(setup.express);
    }
  }

  Future<void> _openMachine() async {
    var setup = _setup!;
    if (setup.express == null) {
      if (!_boss) {
        showError(context, ApiException(0, [tr('Le gérant doit d\'abord choisir les articles faits à la machine.')]));
        return;
      }
      if (!await _openSetup() || !mounted) return;
      setup = _setup!;
    }
    final r = await askMachine(
      context,
      setup: setup,
      express: _byId[setup.express]?['name'] as String? ?? '',
      counts: _counts,
      day: _editing == null ? _day : isoDate(businessToday()),
      old: _machine,
      closureId: _editing?['closureId'] as int?,
    );
    if (r == null || !mounted) return;
    setState(() {
      final before = _machine;
      if (r.filled) {
        final left = setup.left(r, _counts);
        left > 0 ? _counts[setup.express!] = left : _counts.remove(setup.express);
      } else if (before?.filled ?? false) {
        // « Garder les cochés » après avoir mis ceux de la machine : les coches reviennent
        before!.ticked > 0 ? _counts[setup.express!] = before.ticked : _counts.remove(setup.express);
      }
      _keepMachine(r);
      _last = null;
      _keep();
    });
  }

  Future<bool> _openSetup() async {
    final saved = await setupMachine(context, setup: _setup!, articles: _articles);
    if (saved == null || !mounted) return false;
    setState(() => _sheet!['machine'] = saved);
    return true;
  }

  Widget _machineLine() {
    final (setup, r) = (_setup!, _machine);
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 4),
      children: [
        Line(
          lead: const Icon(Symbols.coffee_maker_rounded, size: 24),
          title: tr('Machine à café'),
          sub: r == null ? tr('Relever le compteur') : tr('{0} cafés sortis', [r.made]),
          value: r == null ? null : '${_byId[setup.express]?['name'] ?? ''} ${_counts[setup.express] ?? 0}',
          onTap: _openMachine,
        ),
      ],
    );
  }

  void _applyTill() {
    if (_recorded(_service) != null) return;
    for (final a in _articles) {
      final id = a['id'] as int;
      final min = _till(id);
      if (min > 0 && (_counts[id] ?? 0) < min) _counts[id] = min;
    }
  }

  // ----- gestes -----

  void _set(int id, int value, {bool typing = false}) => setState(() {
    final v = math.max(_till(id), math.min(9999, value));
    v > 0 ? _counts[id] = v : _counts.remove(id);
    _followMachine(id);
    _last = id;
    if (!typing) _qty.text = '$v';
    _keep();
  });

  void _bump(int id, int by) => _set(id, (_counts[id] ?? 0) + by);

  String? get _qtyError {
    if (_last == null) return null;
    final e = wholeError(_qty.text);
    if (e != null || _qty.text.trim().isEmpty) return e;
    final min = _till(_last!);
    return int.parse(_qty.text.trim()) < min ? tr('{0} déjà encaissés', [min]) : null;
  }

  void _type(String text) {
    if (wholeError(text) == null) {
      _set(_last!, int.tryParse(text.trim()) ?? 0, typing: true);
    } else {
      setState(() {});
    }
  }

  void _pickService(String s) => setState(() {
    _service = s;
    _last = null;
    _failed = false;
    _applyTill();
    _resumed = _recorded(s) == null && _typed > 0;
  });

  void _erase() {
    final before = Map.of(_counts);
    final machine = _machine;
    setState(() {
      _counts.clear();
      _keepMachine(null);
      _applyTill();
      _resumed = false;
      _last = null;
      _keep();
    });
    showDone(
      context,
      _tillItems > 0 ? tr('Saisie effacée, les {0} encaissés restent', [_tillItems]) : tr('Saisie effacée'),
      onUndo: () => setState(() {
        _counts
          ..clear()
          ..addAll(before);
        _keepMachine(machine);
        _resumed = true;
        _keep();
      }),
    );
  }

  void _startEdit(Json old) {
    _editing = old;
    _edit = {
      for (final l in (old['lines'] as List).cast<Json>())
        if (l['articleId'] != null) l['articleId'] as int: l['quantity'] as int,
    };
    _editCard = old['cardAmount'] as int?;
    _editMachine = old['machine'] == null ? null : MachineReading.fromJson(old['machine'] as Json);
    _service = old['label'] as String;
    _last = null;
    _filter.reset();
  }

  Future<void> _correct(Json old) async {
    if (old['ticket'] == true) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ClosureScreen(closureId: old['closureId'] as int)));
      await _load();
      return;
    }
    await whenDayOpen(context, () async => setState(() => _startEdit(old)));
  }

  void _stopEdit() {
    final (old, kept, card, machine) = (_editing!, _edit, _editCard, _editMachine);
    setState(() => (_editing = null, _last = null));
    showDone(
      context,
      tr('Correction abandonnée'),
      onUndo: () => setState(() {
        _editing = old;
        _edit = kept;
        _editCard = card;
        _editMachine = machine;
      }),
    );
  }

  Json _body(Iterable<MapEntry<int, int>> counts, int card, {Json? correct}) => {
    'businessDate': _day,
    'register': _service,
    if (correct != null) 'closureId': correct['closureId'],
    'lines': [
      for (final e in counts)
        if (e.value - _till(e.key) > 0) {'articleId': e.key, 'quantity': e.value - _till(e.key)},
    ],
    'cardAmount': card,
    if (_machine != null) 'machine': _machine!.toJson(),
  };

  Future<void> _save() => whenDayOpen(context, () async {
    if (_busy) return;
    if (_typed == 0) {
      showError(context, ApiException(0, [tr('Tout est déjà encaissé. Ajoutez seulement ce qui a été vendu hors de la caisse.')]));
      return;
    }
    if (_card > _total) {
      showError(context, ApiException(0, [tr('Le montant payé par carte dépasse le total.')]));
      return;
    }
    final old = _editing;
    final sent = _body(_counts.entries, _card, correct: old);
    final service = _service;
    setState(() => (_busy = true, _failed = false));
    try {
      final result = await _api.postOrQueue('/api/closures/count', {
        ...sent,
        'clientTotal': _counts.entries.fold<int>(0, (a, e) => a + _price(e.key) * (e.value - _till(e.key))),
        'clientAt': DateTime.now().toIso8601String(),
      }, label: '${tr('Comptage')} · ${trServer(service)}') as Json?;
      if (!mounted) return;
      final counted = Map.of(_counts);
      final machine = _machine;
      _editing = null;
      _drafts.remove(service);
      _cards.remove(service);
      _machines.remove(service);
      _keep();
      _last = null;
      _resumed = false;
      _filter.reset();
      if (!_isToday) {
        _day = isoDate(businessToday());
        await _readDrafts();
      }
      await _load();
      if (!mounted) return;
      if (result == null) {
        showDone(context, tr('Gardé ici, envoi au retour du réseau'));
        return;
      }
      showDone(
        context,
        old != null
            ? tr('Correction enregistrée')
            : result['status'] == 'to_verify'
            ? tr('Envoyé au gérant : {0}', [salesOf(service)])
            : savedOf(service),
        onUndo: !_boss
            ? null
            : () => _undo(() async {
                if (old != null) {
                  await _api.post('/api/closures/count', {
                    'closureId': old['closureId'],
                    'register': service,
                    'cardAmount': old['cardAmount'],
                    if (old['machine'] != null) 'machine': MachineReading.fromJson(old['machine'] as Json).toJson(),
                    'lines': [
                      for (final l in (old['lines'] as List).cast<Json>()) {'articleId': l['articleId'], 'quantity': l['quantity']},
                    ],
                  });
                } else {
                  await _api.delete('/api/closures/${result['id']}');
                  _drafts[service] = counted;
                  _cards[service] = sent['cardAmount'] as int;
                  if (machine != null) _machines[service] = machine;
                  _keep();
                }
              }),
      );
      await showStockWarnings(context, result['stockWarnings']);
    } catch (e) {
      if (mounted) {
        setState(() => _failed = true);
        showError(context, e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  });

  Future<void> _undo(Future<void> Function() send) async {
    try {
      await send();
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _pickDay() async {
    final now = businessToday();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_day),
      firstDate: now.subtract(Duration(days: _boss ? 60 : 3)),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    _day = isoDate(picked);
    await _readDrafts();
    if (mounted) _pickService(_service);
  }

  /// Les articles d'un client partenaire font partie des ventes du service, au prix normal.
  Future<void> _partnerSale() async {
    final sold = await showPartnerSale(context, articles: _articles, register: _service);
    if (sold == null || sold.isEmpty || !mounted) return;
    setState(() {
      for (final e in sold.entries) {
        _counts[e.key] = (_counts[e.key] ?? 0) + e.value;
      }
      _keep();
    });
  }

  // ----- écran -----

  @override
  Widget build(BuildContext context) {
    final sheet = _sheet;
    final saved = sheet == null || _editing != null ? null : _recorded(_service);
    final counting = sheet != null && _articles.isNotEmpty && saved == null;
    final me = SessionScope.of(context).me;
    final side = counting && MediaQuery.sizeOf(context).width >= 1200;
    final title = tr('Comptage des ventes');
    final sub = _editing != null
        ? correctionOf(_service)
        : sheet != null && !_isToday
        ? tr('Journée du {0}', [date(_day, long: true)])
        : null;
    final actions = [
      if (_editing != null)
        BandAction(icon: Symbols.close_rounded, label: tr('Abandonner la correction'), onTap: _stopEdit)
      else if (sheet != null && _articles.isNotEmpty) ...[
        BandAction(icon: Symbols.event_rounded, label: _isToday ? tr('Autre jour') : date(_day), onTap: _pickDay),
        if (counting && _isToday && (me?.has('partners') ?? false)) BandAction(icon: Symbols.handshake_rounded, label: tr('Vente partenaire'), guideId: 'count.partner', onTap: _partnerSale),
        if (counting && _boss && _setup != null) BandAction(icon: Symbols.coffee_maker_rounded, label: tr('Régler la machine'), onTap: _openSetup),
      ],
    ];
    final content = <Widget>[
      if (sheet == null)
        _error == null ? const SizedBox(height: 320, child: PageSkeleton()) : FailNote(tr('La carte ne se charge pas.'), onRetry: () => _load(first: true))
      else if (_articles.isEmpty)
        Blank(
          icon: Symbols.menu_book_rounded,
          title: tr('Aucun article à compter'),
          action: _boss ? FilledButton(onPressed: () => HomeShell.open(context, 'catalog'), child: Text(tr('Ajouter un article'))) : null,
        )
      else ...[
        ..._notes(),
        if (_editing == null || counting) _tools(finder: counting),
        if (counting && _setup != null) _machineLine(),
        if (saved != null) _savedCards(saved) else if (counting) _tiles(),
      ],
    ];
    if (!side) return BandPage(title: title, sub: sub, actions: actions, onRefresh: _load, bar: counting ? _bar() : null, children: content);
    return BandPage(
      title: title,
      sub: sub,
      actions: actions,
      bar: _bar(),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Breakpoints.content),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsetsDirectional.fromSTEB(Space.l, 20, 0, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, c) in content.indexed) ...[if (i > 0) const SizedBox(height: 18), c],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 18),
              SizedBox(
                width: 300,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(0, 20, 0, 24),
                  child: Panel(
                    title: salesOf(_service),
                    children: [
                      if (_counts.isEmpty) Text(tr('Rien de compté'), style: Txt.muted) else ...[_lines(), _cardLine()],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: Space.l),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _notes() {
    final orders = _isToday && _editing == null ? (_sheet!['tableOrders'] as List? ?? const []).cast<Json>() : const <Json>[];
    return [
      if (_failed)
        FailNote(tr('L\'enregistrement n\'est pas passé. Le comptage est gardé ici.'), onRetry: _save)
      else if (_resumed && _editing == null && _typed > 0 && _recorded(_service) == null)
        KeptNote(tr('{0} déjà comptés', [articles(_typed)]), onErase: _erase),
      if (orders.isNotEmpty && _recorded(_service) == null)
        Note(tr('Déjà dans les ventes, par les tables : {0}. Ne les recomptez pas.', [orders.map((o) => countedName('${o['quantity']} ${o['article']}')).join(', ')])),
    ];
  }

  Widget _tools({required bool finder}) {
    final seg = _editing != null
        ? null
        : GuideTarget(
            'count.services',
            child: Seg<String>(options: [for (final s in _services) (s, checked(trServer(s), _recorded(s) != null))], value: _service, onPick: _pickService),
          );
    final find = finder ? MenuFinder(filter: _filter, articles: _articles, onChanged: () => setState(() {})) : null;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    if (seg == null || find == null || !wide || _services.length > 3) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [?seg, if (seg != null && find != null) const SizedBox(height: 10), ?find]);
    }
    return Row(
      children: [
        SizedBox(width: 130.0 * _services.length, child: seg),
        const SizedBox(width: 16),
        Expanded(child: find),
      ],
    );
  }

  Widget _tiles() {
    final shown = _filter.pick(_articles);
    final large = MediaQuery.sizeOf(context).width >= 1200;
    return TileGrid(
      count: shown.length,
      height: ProductCard.heightOf(context, sub: true),
      phone: ProductCard.perRow(MediaQuery.sizeOf(context).width),
      minWidth: ProductCard.minWidth,
      gap: large ? 10 : 8,
      builder: (context, i) {
        final id = shown[i]['id'] as int;
        return ProductCard(
          article: shown[i],
          count: _counts[id] ?? 0,
          min: _till(id),
          sub: trServer(MenuFilter.categoryOf(shown[i])),
          last: _last == id,
          onAdd: () => _bump(id, 1),
          onRemove: () => _bump(id, -1),
        );
      },
    );
  }

  /// Articles comptés, dans l'ordre de la carte pour ne pas bouger sous le doigt.
  Widget _lines([VoidCallback? after]) => Lines(
    children: [
      for (final a in _articles)
        if ((_counts[a['id']] ?? 0) > 0)
          ItemLine(
            name: a['name'] as String,
            count: _counts[a['id']]!,
            min: _till(a['id'] as int),
            sub: [
              if (_money) dt(_counts[a['id']]! * _price(a['id'] as int)),
              if (_till(a['id'] as int) > 0) tr('dont {0} encaissés', [_till(a['id'] as int)]),
            ].join(' · '),
            onChanged: (d) {
              _bump(a['id'] as int, d);
              after?.call();
            },
          ),
    ],
  );

  Widget _cardLine([VoidCallback? after]) => Line(
    title: tr('Payé par carte ou D17'),
    value: dt(_card),
    onTap: () async {
      final v = await askMoney(context, title: tr('Payé par carte ou D17'), value: _card, max: _total);
      if (v == null || !mounted) return;
      setState(() {
        if (_editing != null) {
          _editCard = v;
        } else {
          v == 0 ? _cards.remove(_service) : _cards[_service] = v;
          _keep();
        }
      });
      after?.call();
    },
  );

  void _detail() => openSheet<void>(
    context,
    title: salesOf(_service),
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        void again() => _counts.isEmpty ? Navigator.pop(c) : set(() {});
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [_lines(again), const SizedBox(height: 4), _cardLine(again)]);
      },
    ),
  );

  Widget _bar() {
    final total = _total;
    final (int diff, int more) = _editing == null
        ? (0, 0)
        : (total - (_editing!['total'] as int? ?? total), _items - (_editing!['lines'] as List).cast<Json>().fold<int>(0, (a, l) => a + (l['quantity'] as int)));
    final sum = BarSum(
      value: _money ? dt(total) : articles(_items),
      sub: [
        _money ? articles(_items) : trServer(_service),
        if (_tillItems > 0) tr('dont {0} encaissés', [_tillItems]),
        if (_money && diff != 0) dt(diff, sign: true) else if (!_money && more != 0) ltr('${more > 0 ? '+' : ''}$more'),
      ].join(' · '),
      onTap: _items == 0 ? null : _detail,
    );
    final save = GuideTarget(
      'count.validate',
      child: FilledButton.icon(onPressed: _items == 0 || _qtyError != null || _busy ? null : _save, icon: const Icon(Symbols.check_rounded, size: 20), label: Text(tr('Enregistrer'))),
    );
    final end = Row(
      children: [
        Expanded(child: sum),
        const SizedBox(width: 12),
        save,
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 640
          ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [_lastRow(), const SizedBox(height: 8), end])
          : Row(
              children: [
                Expanded(child: _lastRow()),
                const SizedBox(width: 20),
                Expanded(child: end),
              ],
            ),
    );
  }

  /// Le dernier article touché, toujours à la même place : −1, la quantité, +5.
  Widget _lastRow() {
    final p = Palette.current;
    final id = _last;
    if (id == null || (_items == 0 && !_qtyFocus.hasFocus)) {
      return SizedBox(
        height: 50,
        child: Row(
          children: [
            Icon(Symbols.touch_app_rounded, size: 24, color: p.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                tr('Touchez un article, corrigez ici'),
                style: Txt.body.copyWith(color: p.inkSecondary, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      );
    }
    final name = _byId[id]!['name'] as String;
    final value = _counts[id] ?? 0;
    final min = _till(id);
    final error = _qtyError;
    Widget button(String text, String label, VoidCallback? onTap) => SizedBox(
      width: 48,
      height: 46,
      child: Semantics(
        label: '$name, $label',
        button: true,
        excludeSemantics: true,
        onTap: onTap,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: const Size(48, 46),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: onTap,
          child: Text(text, textDirection: TextDirection.ltr),
        ),
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: error == null ? 2 : 1, overflow: TextOverflow.ellipsis, style: Txt.strong.copyWith(height: 1.2)),
                if (error != null)
                  Text(error, style: Txt.muted.copyWith(color: p.dangerInk, height: 1.2))
                else if (min > 0)
                  Text(tr('dont {0} encaissés', [min]), style: Txt.muted.copyWith(height: 1.2)),
              ],
            ),
          ),
          const SizedBox(width: 6),
          button('−1', tr('enlever 1'), value > min ? () => _bump(id, -1) : null),
          const SizedBox(width: 6),
          SizedBox(
            width: 64,
            height: 46,
            child: Semantics(
              label: '$name, ${tr('quantité')}',
              child: TextField(
                controller: _qty,
                focusNode: _qtyFocus,
                onTap: () => _qty.selection = TextSelection(baseOffset: 0, extentOffset: _qty.text.length),
                onChanged: _type,
                textAlign: TextAlign.center,
                textAlignVertical: TextAlignVertical.center,
                keyboardType: TextInputType.number,
                inputFormatters: [LengthLimitingTextInputFormatter(6)],
                cursorColor: error == null ? Colors.white : p.dangerInk,
                style: Txt.h2.copyWith(fontSize: 20, fontWeight: FontWeight.w700, height: 1.1, color: error == null ? Colors.white : p.dangerInk),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: error == null ? p.hero : p.dangerSoft,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: error == null ? BorderSide.none : BorderSide(color: p.danger, width: 2),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          button('+5', tr('ajouter 5'), () => _bump(id, 5)),
        ],
      ),
    );
  }

  Widget _savedCards(Json r) {
    final lines = (r['lines'] as List).cast<Json>();
    final n = lines.fold<num>(0, (a, l) => a + (l['quantity'] as num));
    final verify = r['status'] == 'to_verify';
    final head = Panel(
      gap: 10,
      children: [
        SavedHead(title: savedOf(_service), by: r['by'] as String?, at: r['at'] as String?, pending: r['pend'] == true),
        if (_money) Text(dt(r['total'] as int?), style: Txt.big),
        Text(articles(n), style: _money ? Txt.muted : Txt.mid),
        if (_money && (r['cardAmount'] as int? ?? 0) > 0) Text(tr('dont {0} par carte ou D17', [dt(r['cardAmount'] as int)]), style: Txt.muted),
        if (verify)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Tag(_boss ? tr('À vérifier') : tr('Le gérant doit vérifier'), mood: Mood.warn),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (verify && _boss)
                FilledButton(
                  onPressed: () async {
                    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ClosureScreen(closureId: r['closureId'] as int)));
                    await _load();
                  },
                  child: Text(tr('Vérifier')),
                )
              else
                NextButton(_dayView),
              if (_boss && r['pend'] != true) OutlinedButton.icon(onPressed: () => _correct(r), icon: const Icon(Symbols.edit_rounded, size: 20), label: Text(tr('Corriger'))),
            ],
          ),
        ),
      ],
    );
    final sold = Panel(
      title: tr('Détail'),
      children: [SoldLines(lines, money: _money)],
    );
    final machine = r['machine'] as Json?;
    final detail = machine == null ? sold : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [MachinePanel(machine), const SizedBox(height: 14), sold]);
    if (MediaQuery.sizeOf(context).width < 900) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, const SizedBox(height: 14), detail]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 10, child: head),
        const SizedBox(width: 18),
        Expanded(flex: 13, child: detail),
      ],
    );
  }
}
