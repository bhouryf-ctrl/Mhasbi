import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/paper.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'finish_day_screen.dart';
import 'leak_screen.dart';
import 'service_kit.dart';
import 'shelf_parts.dart';

/// Restants et casse d'un service : ce qui reste met le stock à jour, ce qui est cassé devient une perte.
class HandoverScreen extends StatefulWidget {
  const HandoverScreen({super.key, this.service, this.correct = false, this.refresh = 0});

  final String? service;

  /// Change quand l'onglet redevient visible : le stock est relu, la saisie en cours reste
  final int refresh;

  /// Ouvre directement la correction du dernier service noté
  final bool correct;

  @override
  State<HandoverScreen> createState() => _HandoverScreenState();
}

/// Saisie d'un service, gardée en mémoire et sur l'appareil.
class _Entry {
  final rest = <int, TextEditingController>{};
  final broken = <int, int>{};

  /// Casse au poids ou au volume : saisie au clavier
  final lost = <int, TextEditingController>{};

  void dispose() {
    for (final c in [...rest.values, ...lost.values]) {
      c.dispose();
    }
  }
}

class _HandoverScreenState extends State<HandoverScreen> {
  Json? _data;
  List<Product> _stock = const [];
  Object? _error;
  DayView? _dayView;
  String _service = '';
  bool _editing = false;
  bool _resumed = false;
  bool _busy = false;
  final _entries = <String, _Entry>{};

  /// Produits ajoutés depuis la recherche, en premier dans la liste
  final _extra = <int>[];

  /// Téléphone : casse au poids ou au volume en cours de saisie
  final _lostOpen = <int>{};
  final _search = TextEditingController();
  String _query = '';
  final _focus = <int, FocusNode>{};

  /// Contrôle anti-fuite du dernier enregistrement
  List<Json> _leaks = const [];

  Api get _api => SessionScope.api(context);
  bool get _boss => SessionScope.of(context).me?.canManage ?? false;
  String get _key => ServiceDrafts.leftoversKey(SessionScope.of(context).me?.draftKey ?? '');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(first: true));
  }

  @override
  void didUpdateWidget(HandoverScreen old) {
    super.didUpdateWidget(old);
    if (old.refresh != widget.refresh && _data != null) unawaited(_load());
  }

  @override
  void dispose() {
    for (final e in _entries.values) {
      e.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool first = false}) async {
    if (!mounted) return;
    try {
      final data = jsonDecode(jsonEncode(await _api.get('/api/handover'))) as Json;
      // Le stock attendu et les autres produits : réservés au gérant
      final stock = _boss ? (((await _api.get('/api/stock')) as Json)['products'] as List).cast<Json>().map(Product.fromJson).toList() : const <Product>[];
      if (!mounted) return;
      _overlayPending(data);
      final drafts = first ? await ServiceDrafts.leftovers(_api, SessionScope.of(context).me?.draftKey ?? '', isoDate(businessToday())) : const <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _data = data;
        _stock = stock;
        _products = _known();
        _error = null;
        if (!first) return;
        for (final e in drafts.entries) {
          final entry = _entries[e.key] = _Entry();
          final d = e.value as Json;
          for (final r in (d['rest'] as Json? ?? const {}).entries) {
            entry.rest[int.parse(r.key)] = TextEditingController(text: r.value as String);
          }
          for (final b in (d['broken'] as Json? ?? const {}).entries) {
            entry.broken[int.parse(b.key)] = b.value as int;
          }
          for (final l in (d['lost'] as Json? ?? const {}).entries) {
            entry.lost[int.parse(l.key)] = TextEditingController(text: l.value as String);
          }
        }
        final wanted = widget.service ?? (widget.correct ? (_records.lastOrNull?['service'] as String?) : null);
        _service = _services.contains(wanted) ? wanted! : _currentService();
        final done = _record(_service);
        if (widget.correct && done != null && done['pend'] != true) {
          _fill(done);
          _editing = true;
        } else {
          _resumed = done?['counted'] != true && _started;
        }
      });
      final day = await loadDay(context);
      if (mounted) setState(() => _dayView = day);
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  /// Noté hors connexion : déjà affiché comme enregistré.
  void _overlayPending(Json data) {
    final names = {
      for (final p in [...(data['products'] as List).cast<Json>(), ...(_api.status.pending.isEmpty ? const <Json>[] : const [])]) p['id']: p,
    };
    final recorded = (data['recorded'] as List? ?? []).cast<Json>().toList();
    for (final p in _api.status.pending.where((p) => p.path == '/api/handover')) {
      final b = (p.body as Map).cast<String, dynamic>();
      final counts = (b['counts'] as List).cast<Map>();
      recorded
        ..removeWhere((r) => r['service'] == b['service'])
        ..add({
          'service': b['service'],
          'pend': true,
          'counted': counts.any((c) => c['remaining'] != null),
          'at': b['clientAt'],
          'by': SessionScope.of(context).me?.displayName,
          'rows': [
            for (final c in counts)
              {
                'productId': c['productId'],
                'product': names[c['productId']]?['name'] ?? c['clientName'] ?? '',
                'unit': names[c['productId']]?['unit'] ?? 'u',
                'remaining': c['remaining'],
                'broken': c['broken'] ?? 0,
              },
          ],
        });
    }
    data['recorded'] = recorded;
  }

  List<String> get _services {
    final s = [for (final s in (_data!['services'] as List).cast<Json>()) s['label'] as String];
    return s.isEmpty ? ['Journée'] : s;
  }

  List<Json> get _records => (_data!['recorded'] as List).cast<Json>();
  Json? _record(String service) => _records.where((r) => (r['service'] as String).toLowerCase() == service.toLowerCase()).firstOrNull;

  /// Le dernier service commencé et pas encore compté.
  String _currentService() {
    final all = (_data!['services'] as List).cast<Json>();
    if (all.isEmpty) return 'Journée';
    final open = [
      for (final s in all)
        if (_record(s['label'] as String)?['counted'] != true) s,
    ];
    if (open.isEmpty) return all.last['label'] as String;
    final now = DateTime.now().hour * 60 + DateTime.now().minute;
    int m(Object? t) => int.parse((t as String).substring(0, 2)) * 60 + int.parse(t.substring(3));
    final started = open.where((s) => m(s['start']) <= now);
    return (started.isEmpty ? open.first : started.last)['label'] as String;
  }

  /// Produits suivis à chaque service, puis ceux du stock.
  Map<int, ({String name, String unit})> _products = const {};

  Map<int, ({String name, String unit})> _known() => {
    for (final p in _stock) p.id: (name: p.name, unit: p.unit),
    for (final r in _records)
      for (final x in (r['rows'] as List).cast<Json>()) x['productId'] as int: (name: x['product'] as String, unit: x['unit'] as String),
    for (final p in (_data!['products'] as List).cast<Json>()) p['id'] as int: (name: p['name'] as String, unit: p['unit'] as String),
  };

  List<int> get _tracked => [for (final p in (_data!['products'] as List).cast<Json>()) p['id'] as int];

  // ----- saisie -----

  _Entry get _entry => _entries.putIfAbsent(_service, () {
    final e = _Entry();
    // Casse déjà notée, restants à compléter : elle est reprise
    for (final r in ((_record(_service)?['rows'] as List?) ?? const []).cast<Json>()) {
      _putBroken(e, r);
    }
    return e;
  });

  void _putBroken(_Entry e, Json r) {
    final broken = r['broken'] as int;
    if (broken <= 0) return;
    final id = r['productId'] as int;
    r['unit'] == 'u' ? e.broken[id] = broken : e.lost[id] = TextEditingController(text: countText(broken, r['unit'] as String));
  }

  void _fill(Json record) {
    _entries.remove(_service)?.dispose();
    final e = _entries[_service] = _Entry();
    for (final r in (record['rows'] as List).cast<Json>()) {
      if (r['remaining'] != null) e.rest[r['productId'] as int] = TextEditingController(text: countText(r['remaining'] as int, r['unit'] as String));
      _putBroken(e, r);
    }
  }

  bool get _started => _changed(_entries[_service], _record(_service));

  bool _changed(_Entry? e, Json? record) {
    if (e == null) return false;
    if (e.rest.values.any((c) => c.text.trim().isNotEmpty)) return true;
    final before = {for (final r in ((record?['rows'] as List?) ?? const []).cast<Json>()) r['productId'] as int: r['broken'] as int};
    final now = {
      for (final id in {...e.broken.keys, ...e.lost.keys, ...before.keys}) id: _brokenOf(e, id),
    };
    return now.entries.any((x) => x.value != (before[x.key] ?? 0));
  }

  int _brokenOf(_Entry e, int id) => e.broken[id] ?? parseCount(e.lost[id]?.text ?? '', _products[id]?.unit ?? 'u') ?? 0;

  void _keep() {
    if (_editing) return;
    final all = {
      for (final e in _entries.entries)
        if (_changed(e.value, _record(e.key)))
          e.key: {
            'rest': {
              for (final r in e.value.rest.entries)
                if (r.value.text.trim().isNotEmpty) '${r.key}': r.value.text,
            },
            'broken': {for (final b in e.value.broken.entries) '${b.key}': b.value},
            'lost': {
              for (final l in e.value.lost.entries)
                if (l.value.text.trim().isNotEmpty) '${l.key}': l.value.text,
            },
          },
    };
    _api.storage.write(_key, all.isEmpty ? null : jsonEncode({'day': isoDate(businessToday()), 'services': all}));
  }

  String? _errorOf(String text, String unit) {
    if (text.trim().isEmpty) return null;
    if (RegExp(r'^\s*[-−]').hasMatch(text)) return tr('Pas de quantité négative');
    if (unit == 'u') return wholeError(text);
    return parseCount(text, unit) == null ? tr('Écrivez un nombre') : null;
  }

  int get _restCount => _entry.rest.values.where((c) => c.text.trim().isNotEmpty).length;
  int get _brokenCount => _entry.broken.values.fold(0, (a, b) => a + b) + _entry.lost.values.where((c) => c.text.trim().isNotEmpty).length;
  bool get _bad => [..._entry.rest.entries, ..._entry.lost.entries].any((e) => _errorOf(e.value.text, _products[e.key]?.unit ?? 'u') != null);

  void _erase() {
    final before = _entries.remove(_service);
    setState(() => _resumed = false);
    _keep();
    showDone(
      context,
      tr('Saisie effacée'),
      onUndo: () => setState(() {
        _entries[_service] = before!;
        _resumed = true;
        _keep();
      }),
    );
  }

  void _stopEdit() {
    final before = _entries.remove(_service)!;
    setState(() => _editing = false);
    showDone(
      context,
      tr('Correction abandonnée'),
      onUndo: () => setState(() {
        _entries[_service] = before;
        _editing = true;
      }),
    );
  }

  /// Un autre produit du stock, trouvé par la recherche : il rejoint la liste, prêt à compter.
  void _add(int id) {
    setState(() {
      _extra.insert(0, id);
      _search.clear();
      _query = '';
    });
    _goTo(id);
  }

  /// Place le curseur sur un produit et l'amène à l'écran.
  void _goTo(int id) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final node = _focus[id];
    if (!mounted || node?.context == null) return;
    node!.requestFocus();
    Scrollable.ensureVisible(node.context!, alignment: .4, duration: Motion.of(context, Motion.open));
  });

  /// Une seule liste : les produits ajoutés, ceux déjà notés, puis ceux suivis à chaque service.
  List<int> get _ids => {
    ..._extra,
    for (final id in _entry.rest.entries.where((e) => e.value.text.trim().isNotEmpty).map((e) => e.key).followedBy(_entry.broken.keys).followedBy(_entry.lost.entries.where((e) => e.value.text.trim().isNotEmpty).map((e) => e.key)))
      if (!_tracked.contains(id)) id,
    ..._tracked,
  }.toList();

  bool _isCounted(int id) => (_entry.rest[id]?.text ?? '').trim().isNotEmpty;

  // ----- envoi -----

  /// Restants très loin du stock attendu : à confirmer. L'employé compte sans connaître l'attendu, le gérant relira.
  List<(int, int, int)> _odd(Map<int, int> rest) {
    if (!_boss || (_dayView?.missing.any((s) => s.kind == StepKind.sales) ?? true)) return const [];
    final old = {for (final r in ((_record(_service)?['rows'] as List?) ?? const []).cast<Json>()) r['productId'] as int: r['broken'] as int};
    return [
      for (final e in rest.entries)
        if (_stock.where((p) => p.id == e.key).firstOrNull case final p?)
          if (p.quantity + (old[e.key] ?? 0) - _brokenOf(_entry, e.key) case final expected)
            if ((e.value - expected).abs() > math.max(p.unit == 'u' ? 10 : 1000, expected.abs() * .25)) (e.key, e.value, expected),
    ];
  }

  Future<void> _save() => whenDayOpen(context, () async {
    if (_busy) return;
    final entry = _entry;
    final rest = {for (final e in entry.rest.entries) e.key: ?parseCount(e.value.text, _products[e.key]!.unit)};
    final odd = _odd(rest);
    if (odd.isNotEmpty) {
      final ok = await confirmSheet(
        context,
        title: tr('Vérifiez ces quantités'),
        content: Lines(
          children: [
            for (final (id, v, expected) in odd)
              Line(
                lead: ProductThumb(_products[id]!.name, size: 44),
                title: _products[id]!.name,
                sub: tr('Attendu : {0}', [quantity(expected, _products[id]!.unit)]),
                value: quantity(v, _products[id]!.unit),
              ),
          ],
        ),
        ok: tr('C\'est juste'),
        cancel: tr('Corriger'),
      );
      if (!ok || !mounted) return;
    }
    final old = _record(_service);
    final service = _service;
    final ids = {
      ...rest.keys,
      for (final id in [...entry.broken.keys, ...entry.lost.keys])
        if (_brokenOf(entry, id) > 0) id,
    };
    Json body(List<Json> counts, {required bool replace}) => {'service': service, 'counts': counts, if (replace) 'replace': true};
    setState(() => _busy = true);
    try {
      final result = await _api.postOrQueue('/api/handover', {
        ...body([
          for (final id in ids) {'productId': id, 'remaining': ?rest[id], 'broken': _brokenOf(entry, id), 'clientName': _products[id]!.name},
        ], replace: old != null),
        'date': isoDate(businessToday()),
        'clientAt': DateTime.now().toIso8601String(),
      }, label: '${tr('Restants et casse')} · ${trServer(service)}') as Json?;
      if (!mounted) return;
      _entries.remove(service);
      _editing = false;
      _resumed = false;
      _extra.clear();
      _lostOpen.clear();
      _keep();
      _leaks = [
        for (final r in ((result?['rows'] as List?) ?? const []).cast<Json>())
          if (r['leak'] is Json && ['leak', 'watch'].contains((r['leak'] as Json)['status'])) r,
      ];
      await _load();
      if (!mounted) return;
      if (result == null) {
        showDone(context, tr('Gardé ici, envoi au retour du réseau'));
        return;
      }
      final n = [for (final id in ids) _brokenOf(entry, id)].fold(0, (a, b) => a + b);
      showDone(
        context,
        rest.isNotEmpty ? tr('Restants et casse enregistrés') : (n > 0 ? tr('Casse enregistrée, restants à noter') : tr('Casse effacée')),
        onUndo: !_boss
            ? null
            : () async {
                try {
                  await _api.post(
                    '/api/handover',
                    body([
                      for (final r in ((old?['rows'] as List?) ?? const []).cast<Json>()) {'productId': r['productId'], 'remaining': ?r['remaining'], 'broken': r['broken']},
                    ], replace: true),
                  );
                  if (old == null) {
                    _entries[service] = entry;
                    _keep();
                  }
                  await _load();
                } catch (e) {
                  if (mounted) showError(context, e);
                }
              },
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  });

  /// Produits comptés à chaque service (gérant).
  Future<void> _choose() async {
    final chosen = _tracked.toSet();
    final before = {...chosen};
    final ok = await openSheet<bool>(
      context,
      title: tr('Produits à compter'),
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final p in _stock)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: chosen.contains(p.id),
                title: Text(p.name, style: Txt.strong),
                subtitle: Text(p.display, style: Txt.muted),
                onChanged: (v) => set(() => v == true ? chosen.add(p.id) : chosen.remove(p.id)),
              ),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Enregistrer'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      for (final p in _stock) {
        if (before.contains(p.id) != chosen.contains(p.id)) await _api.patch('/api/products/${p.id}', {'shiftCheck': chosen.contains(p.id)});
      }
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  // ----- écran -----

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final record = data == null ? null : _record(_service);
    final saved = record?['counted'] == true && !_editing;
    final empty = data != null && _tracked.isEmpty && _records.isEmpty && _extra.isEmpty;
    final ready = data != null && !empty;
    final title = tr('Restants et casse');
    final sub = _editing ? correctionOf(_service) : null;
    final actions = [
      if (_editing)
        BandAction(icon: Symbols.close_rounded, label: tr('Abandonner la correction'), onTap: _stopEdit)
      else if (_boss && data != null)
        BandAction(icon: Symbols.checklist_rounded, label: tr('Produits à compter'), onTap: _choose),
    ];
    // Ordinateur : la liste à gauche, le ticket du service toujours visible à droite
    if (ready && MediaQuery.sizeOf(context).width >= Breakpoints.desktop) {
      return BandPage(
        title: title,
        sub: sub,
        actions: actions,
        body: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, 8, Space.l, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _load,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Stack2(gap: 12, children: [..._top(saved, wide: true), saved ? _savedTable(record!) : _table()]),
                  ),
                ),
              ),
              const SizedBox(width: 18),
              SizedBox(
                width: 332,
                child: Padding(padding: const EdgeInsets.only(bottom: 14), child: saved ? _savedTicket(record!, fixed: true) : _ticket(record)),
              ),
            ],
          ),
        ),
      );
    }
    return BandPage(
      title: title,
      sub: sub,
      actions: actions,
      onRefresh: _load,
      bar: ready && !saved ? _bar(record) : null,
      children: [
        if (data == null)
          _error == null ? const SizedBox(height: 320, child: PageSkeleton()) : FailNote(tr('Les produits ne se chargent pas.'), onRetry: () => _load(first: true))
        else if (empty)
          Blank(
            icon: Symbols.checklist_rounded,
            title: tr('Aucun produit à compter'),
            text: _boss ? tr('Choisissez ceux qui se cassent ou se perdent facilement.') : tr('Le gérant choisit les produits à compter.'),
            action: _boss ? FilledButton(onPressed: _choose, child: Text(tr('Choisir les produits'))) : null,
          )
        else ...[
          Stack2(
            gap: 12,
            children: [
              ..._top(saved, wide: false),
              if (saved) ...[_savedTicket(record!, fixed: false), _savedTable(record)] else _table(),
            ],
          ),
        ],
      ],
    );
  }

  /// Le service, la recherche, et la saisie reprise s'il y en a une.
  List<Widget> _top(bool saved, {required bool wide}) {
    final picker = GuideTarget(
      'handover.service',
      child: Seg<String>(
        options: [for (final s in _services) (s, checked(trServer(s), _record(s)?['counted'] == true))],
        value: _service,
        onPick: (s) => setState(() {
          _service = s;
          _leaks = const [];
          _lostOpen.clear();
          _resumed = _record(s)?['counted'] != true && _started;
        }),
      ),
    );
    final search = SearchBox(label: _boss ? tr('Chercher ou ajouter un produit') : tr('Chercher un produit'), controller: _search, onChanged: (v) => setState(() => _query = v));
    final find = !saved && (_boss || _tracked.length > 8);
    return [
      if (wide && !_editing)
        Row(
          children: [
            SizedBox(width: 130.0 * math.max(2, _services.length), child: picker),
            const SizedBox(width: 14),
            Expanded(child: find ? search : const SizedBox.shrink()),
          ],
        )
      else ...[
        if (!_editing) picker,
        if (find) search,
      ],
      if (_resumed && !saved && _started) KeptNote(tr('Saisie gardée'), onErase: _erase),
    ];
  }

  // Colonnes : large, tout tient sur une ligne ; sur téléphone, « + » note la casse et ouvre une deuxième ligne.
  static const _wideRow = 520.0;

  Widget _head(List<(String, double)> columns) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
    child: Row(
      children: [
        Expanded(child: Text(tr('Produit'), style: Txt.muted)),
        for (final (label, width) in columns) ...[
          const SizedBox(width: 10),
          SizedBox(
            width: width,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: Txt.muted.copyWith(color: Palette.current.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ],
    ),
  );

  /// Un produit par ligne : ce qui reste, et à côté ce qui est cassé.
  Widget _table() {
    final p = Palette.current;
    final ids = [
      for (final id in _ids)
        if (matches(_products[id]!.name, _query)) id,
    ];
    final others = [
      if (_boss && _query.trim().isNotEmpty)
        for (final x in _stock)
          if (!_ids.contains(x.id) && matches(x.name, _query)) x,
    ];
    if (ids.isEmpty && others.isEmpty) {
      return Panel(children: [Blank(icon: Symbols.search_off_rounded, title: tr('Aucun produit trouvé'))]);
    }
    return GuideTarget(
      'handover.count',
      child: Stack2(
        gap: 12,
        children: [
          if (ids.isNotEmpty)
            Panel(
              gap: 0,
              padding: EdgeInsets.zero,
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
                    final wide = box.maxWidth >= _wideRow * scale;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _head([(tr('Ce qui reste'), wide ? 130 : 92), (wide ? tr('Cassé ou perdu') : tr('Cassé'), wide ? 150 : 52)]),
                        for (final (n, id) in ids.indexed) ...[
                          Divider(height: 1, color: p.border),
                          _row(id, wide: wide, next: ids.skip(n + 1).firstOrNull),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          if (others.isNotEmpty)
            Panel(
              title: tr('Autres produits du stock'),
              gap: 6,
              children: [
                Lines(
                  children: [
                    for (final x in others) Line(lead: ProductThumb(x.name, size: 40), title: x.name, trailing: const Icon(Symbols.add_rounded, size: 22), arrow: false, onTap: () => _add(x.id)),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }

  void _break(int id, int by) => setState(() {
    final v = (_entry.broken[id] ?? 0) + by;
    v > 0 ? _entry.broken[id] = v : _entry.broken.remove(id);
    _keep();
  });

  Widget _row(int id, {required bool wide, int? next}) {
    final x = _products[id]!, p = Palette.current, unit = x.unit == 'u';
    TextEditingController text(Map<int, TextEditingController> m) => m.putIfAbsent(id, TextEditingController.new);
    final rest = text(_entry.rest);
    final error = _errorOf(rest.text, x.unit) ?? _errorOf(_entry.lost[id]?.text ?? '', x.unit);
    final restField = SmallField(
      controller: rest,
      focusNode: _focus.putIfAbsent(id, FocusNode.new),
      name: '${x.name}, ${tr('ce qui reste')}',
      unit: unit ? null : countUnit(x.unit),
      decimal: !unit,
      bad: _errorOf(rest.text, x.unit) != null,
      onNext: next == null ? null : () => _goTo(next),
      onChanged: (_) => setState(_keep),
    );
    Widget lostField({bool focus = false}) {
      final c = text(_entry.lost);
      return SmallField(controller: c, autofocus: focus, name: '${x.name}, ${tr('cassé ou perdu')}', unit: countUnit(x.unit), decimal: true, bad: _errorOf(c.text, x.unit) != null, onChanged: (_) => setState(_keep));
    }

    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(x.name, style: Txt.strong),
        if (error != null) Text(error, style: Txt.muted.copyWith(color: p.dangerInk)),
      ],
    );
    final n = _entry.broken[id] ?? 0;
    final lostText = (_entry.lost[id]?.text ?? '').trim();
    final open = !unit && (_lostOpen.contains(id) || lostText.isNotEmpty);
    final Widget line;
    if (wide) {
      line = Row(
        children: [
          ProductThumb(x.name, size: 44),
          const SizedBox(width: 12),
          Expanded(child: name),
          const SizedBox(width: 10),
          SizedBox(width: 130, child: restField),
          const SizedBox(width: 10),
          SizedBox(
            width: 150,
            child: Center(child: unit ? Stepper3(name: x.name, value: n, onChanged: (d) => _break(id, d)) : SizedBox(width: 128, child: lostField())),
          ),
        ],
      );
    } else {
      line = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ProductThumb(x.name, size: 40),
              const SizedBox(width: 10),
              Expanded(child: name),
              const SizedBox(width: 10),
              SizedBox(width: 92, child: restField),
              const SizedBox(width: 10),
              SizedBox(
                width: 52,
                height: 48,
                child: IconButton.outlined(
                  tooltip: '${x.name}, ${tr('cassé ou perdu')}',
                  style: IconButton.styleFrom(
                    foregroundColor: p.isDark ? p.ink : p.primary,
                    backgroundColor: p.surfaceAlt,
                    side: BorderSide(color: p.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: unit
                      ? () => _break(id, 1)
                      : open
                      ? null
                      : () => setState(() => _lostOpen.add(id)),
                  icon: const Icon(Symbols.add_rounded, size: 22),
                ),
              ),
            ],
          ),
          if (n > 0 || open)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 6, start: 50),
              child: Row(
                children: [
                  Expanded(child: Text(unit ? broken(n) : tr('Cassé ou perdu'), style: Txt.strong.copyWith(fontSize: 15))),
                  if (!unit) ...[SizedBox(width: 92, child: lostField(focus: lostText.isEmpty)), const SizedBox(width: 10)],
                  SizedBox(
                    width: 52,
                    height: 44,
                    child: IconButton(
                      tooltip: '${x.name}, ${unit ? tr('enlever 1') : tr('Effacer')}',
                      padding: EdgeInsets.zero,
                      icon: Icon(unit ? Symbols.remove_rounded : Symbols.close_rounded, size: 22, color: p.isDark ? p.ink : p.primary),
                      onPressed: unit
                          ? () => _break(id, -1)
                          : () => setState(() {
                              _lostOpen.remove(id);
                              _entry.lost[id]?.clear();
                              _keep();
                            }),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    return ColoredBox(
      key: ValueKey('count-$id'),
      color: _isCounted(id) ? p.surfaceAlt : Colors.transparent,
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), child: line),
    );
  }

  // ----- le ticket du service -----

  Widget _paper({required Widget head, required Widget middle, required List<Widget> foot, required bool fixed}) => PaperTicket(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: fixed ? MainAxisSize.max : MainAxisSize.min,
        children: [
          head,
          const SizedBox(height: 12),
          const DashedRule(),
          if (fixed) Expanded(child: SingleChildScrollView(child: middle)) else middle,
          const DashedRule(),
          const SizedBox(height: 12),
          ...foot,
        ],
      ),
    ),
  );

  Widget _slip(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text(title, style: Txt.strong)),
        const SizedBox(height: 4),
        ...children,
      ],
    ),
  );

  Widget _slipLine(String name, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(name, style: Txt.body.copyWith(fontSize: 15))),
        const SizedBox(width: 8),
        Text(value, style: Txt.strong.copyWith(fontSize: 15)),
      ],
    ),
  );

  String _progress() => tr('Comptés : {0} sur {1}', [_restCount, _ids.length]);

  /// Ordinateur : où en est le comptage, ce qui est cassé, et ce qu'il reste à compter.
  Widget _ticket(Json? record) {
    final p = Palette.current;
    final ids = _ids;
    final lost = [
      for (final id in ids)
        if (_brokenOf(_entry, id) > 0) id,
    ];
    final left = [
      for (final id in ids)
        if (!_isCounted(id)) id,
    ];
    return _paper(
      fixed: true,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(header: true, child: Text(trServer(_service), style: Txt.h2)),
          const SizedBox(height: 4),
          Semantics(liveRegion: true, child: Text(_progress(), style: Txt.muted)),
          const SizedBox(height: 8),
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: ids.isEmpty ? 0 : _restCount / ids.length, minHeight: 6, color: Palette.blueMid, backgroundColor: p.border),
            ),
          ),
        ],
      ),
      middle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slip(tr('Cassé ou perdu'), [
            if (lost.isEmpty) Text(tr('Rien de cassé'), style: Txt.muted),
            for (final id in lost) _slipLine(_products[id]!.name, _amount(_brokenOf(_entry, id), _products[id]!.unit)),
          ]),
          const DashedRule(),
          _slip(left.isEmpty ? tr('Tout est compté') : tr('Pas encore comptés'), [
            for (final id in left)
              InkWell(
                onTap: () {
                  setState(() {
                    _search.clear();
                    _query = '';
                  });
                  _goTo(id);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(_products[id]!.name, style: Txt.body.copyWith(fontSize: 15, color: p.inkSecondary)),
                ),
              ),
          ]),
        ],
      ),
      foot: [_saveButton(record)],
    );
  }

  static String _amount(int v, String unit) => unit == 'u' ? decimal(v) : quantity(v, unit);

  Widget _saveButton(Json? record) {
    final can = !_busy && !_bad && (_editing ? _restCount + _brokenCount > 0 || record != null : _changed(_entry, record));
    return GuideTarget(
      'handover.validate',
      child: FilledButton.icon(
        style: can ? FilledButton.styleFrom(backgroundColor: Palette.yellow, foregroundColor: Palette.onYellow, iconColor: Palette.onYellow) : null,
        onPressed: can ? _save : null,
        icon: const Icon(Symbols.check_rounded, size: 20),
        label: Text(tr('Enregistrer')),
      ),
    );
  }

  Widget _bar(Json? record) => Row(
    children: [
      Expanded(
        child: BarSum(value: _progress(), sub: broken(_brokenCount)),
      ),
      const SizedBox(width: 12),
      _saveButton(record),
    ],
  );

  // ----- service déjà noté -----

  Widget _savedTable(Json r) {
    final p = Palette.current;
    final rows = (r['rows'] as List).cast<Json>();
    return Panel(
      gap: 0,
      padding: EdgeInsets.zero,
      children: [
        _head([(tr('Ce qui reste'), 92), (tr('Cassé'), 72)]),
        for (final x in rows) ...[
          Divider(height: 1, color: p.border),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Row(
              children: [
                ProductThumb(x['product'] as String, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(x['product'] as String, style: Txt.strong),
                      if (x['remaining'] != null)
                        if (x['gap'] case final int gap when gap != 0)
                          Text(
                            gap < 0 ? tr('Il manque {0}', [quantity(-gap, x['unit'] as String)]) : tr('{0} en trop', [quantity(gap, x['unit'] as String)]),
                            style: Txt.muted.copyWith(color: gap < 0 ? p.dangerInk : p.warningInk),
                          ),
                    ],
                  ),
                ),
                for (final (v, width) in [(x['remaining'] as int?, 92.0), ((x['broken'] as int) > 0 ? x['broken'] as int : null, 72.0)]) ...[
                  const SizedBox(width: 10),
                  SizedBox(
                    width: width,
                    child: Text(
                      v == null ? '–' : _amount(v, x['unit'] as String),
                      textAlign: TextAlign.center,
                      style: v == null ? Txt.muted : Txt.strong,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _savedTicket(Json r, {required bool fixed}) {
    final rows = (r['rows'] as List).cast<Json>();
    final lost = [
      for (final x in rows)
        if ((x['broken'] as int) > 0) x,
    ];
    return _paper(
      fixed: fixed,
      head: SavedHead(title: tr('Restants enregistrés : {0}', [trServer(_service)]), by: r['by'] as String?, at: r['at'] as String?, pending: r['pend'] == true),
      middle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slip(noted(rows.where((x) => x['remaining'] != null).length), const []),
          const DashedRule(),
          _slip(tr('Cassé ou perdu'), [
            if (lost.isEmpty) Text(tr('Rien de cassé'), style: Txt.muted),
            for (final x in lost) _slipLine(x['product'] as String, _amount(x['broken'] as int, x['unit'] as String)),
          ]),
          if (_leaks.isNotEmpty) ...[
            const DashedRule(),
            _slip(tr('À surveiller'), [
              for (final x in _leaks)
                Line(
                  title: x['product'] as String,
                  sub: tr('Prévu {0}, sorti {1}', [quantity((x['leak'] as Json)['expected'] as int, x['unit'] as String), quantity((x['leak'] as Json)['real'] as int, x['unit'] as String)]),
                  trailing: leakPill((x['leak'] as Json)['status'] as String?),
                ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LeakScreen())),
                child: Text(tr('Voir le contrôle anti-fuite')),
              ),
            ]),
          ],
        ],
      ),
      foot: [
        NextButton(_dayView),
        if (_boss && r['pend'] != true) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => whenDayOpen(
              context,
              () async => setState(() {
                _fill(r);
                _editing = true;
              }),
            ),
            icon: const Icon(Symbols.edit_rounded, size: 20),
            label: Text(tr('Corriger')),
          ),
        ],
      ],
    );
  }
}
