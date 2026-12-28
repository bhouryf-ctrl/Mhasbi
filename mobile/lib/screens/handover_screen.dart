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
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'finish_day_screen.dart';
import 'leak_screen.dart';
import 'service_kit.dart';
import 'stock_screen.dart' show ProductThumb;

/// Restants et casse d'un service : ce qui reste met le stock à jour, ce qui est cassé devient une perte.
class HandoverScreen extends StatefulWidget {
  const HandoverScreen({super.key, this.service, this.correct = false});

  final String? service;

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

  /// Produits ajoutés avec « Autre », en premier dans leur liste
  final _extraRest = <int>[];
  final _extraLost = <int>[];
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
  void dispose() {
    for (final e in _entries.values) {
      e.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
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
  late final Map<int, ({String name, String unit})> _products = {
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

  Future<void> _add(bool rest) async {
    final shown = rest ? _restIds : _lostIds;
    final id = await openSheet<int>(
      context,
      title: tr('Choix du produit'),
      builder: (c) => Lines(
        children: [
          for (final p in _stock)
            if (!shown.contains(p.id))
              Line(lead: ProductThumb(p.name, size: 44), title: p.name, trailing: const Icon(Symbols.add_rounded, size: 22), arrow: false, onTap: () => Navigator.pop(c, p.id)),
        ],
      ),
    );
    if (id == null || !mounted) return;
    setState(() {
      (rest ? _extraRest : _extraLost).insert(0, id);
      if (!rest && _products[id]!.unit == 'u') _entry.broken[id] = 1;
      _keep();
    });
    if (rest) WidgetsBinding.instance.addPostFrameCallback((_) => _focus[id]?.requestFocus());
  }

  List<int> get _restIds => {
    ..._extraRest,
    for (final id in _entry.rest.keys)
      if (!_tracked.contains(id)) id,
    ..._tracked,
  }.toList();
  List<int> get _lostIds => {
    ..._extraLost,
    for (final id in [..._entry.broken.keys, ..._entry.lost.keys])
      if (!_tracked.contains(id)) id,
    ..._tracked,
  }.toList();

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
      _extraRest.clear();
      _extraLost.clear();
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
    final empty = data != null && _tracked.isEmpty && _records.isEmpty && _extraRest.isEmpty && _extraLost.isEmpty;
    final counting = data != null && !saved && !empty;
    return BandPage(
      title: tr('Restants et casse'),
      sub: _editing ? correctionOf(_service) : null,
      actions: [
        if (_editing)
          BandAction(icon: Symbols.close_rounded, label: tr('Abandonner la correction'), onTap: _stopEdit)
        else if (_boss && data != null)
          BandAction(icon: Symbols.checklist_rounded, label: tr('Produits à compter'), onTap: _choose),
      ],
      onRefresh: _load,
      bar: counting ? _bar(record) : null,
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
          if (_resumed && !saved && _started) KeptNote(tr('Saisie gardée'), onErase: _erase),
          if (!_editing)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width < 600 ? double.infinity : 130.0 * math.max(2, _services.length)),
                child: GuideTarget(
                  'handover.service',
                  child: Seg<String>(
                    options: [for (final s in _services) (s, checked(trServer(s), _record(s)?['counted'] == true))],
                    value: _service,
                    onPick: (s) => setState(() {
                      _service = s;
                      _leaks = const [];
                      _resumed = _record(s)?['counted'] != true && _started;
                    }),
                  ),
                ),
              ),
            ),
          if (saved) ..._saved(record!) else GuideTarget('handover.count', child: _lists()),
        ],
      ],
    );
  }

  List<Widget> _saved(Json r) => [
    Panel(
      children: [
        SavedHead(title: tr('Restants enregistrés : {0}', [trServer(_service)]), by: r['by'] as String?, at: r['at'] as String?, pending: r['pend'] == true),
        LeftoverLines(r),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              NextButton(_dayView),
              if (_boss && r['pend'] != true)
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
          ),
        ),
      ],
    ),
    if (_leaks.isNotEmpty)
      Panel(
        title: tr('À surveiller'),
        children: [
          Lines(
            children: [
              for (final r in _leaks)
                Line(
                  title: r['product'] as String,
                  sub: tr('Prévu {0}, sorti {1}', [quantity((r['leak'] as Json)['expected'] as int, r['unit'] as String), quantity((r['leak'] as Json)['real'] as int, r['unit'] as String)]),
                  trailing: leakPill((r['leak'] as Json)['status'] as String?),
                ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LeakScreen())),
              child: Text(tr('Voir le contrôle anti-fuite')),
            ),
          ),
        ],
      ),
  ];

  Widget _lists() {
    Widget? other(bool rest) => _boss ? QuietButton(icon: Symbols.add_rounded, label: tr('Autre'), onTap: () => _add(rest)) : null;
    final rest = Panel(
      title: tr('Ce qui reste'),
      trailing: other(true),
      children: [
        Lines(children: [for (final id in _restIds) _restRow(id)]),
      ],
    );
    final lost = Panel(
      title: tr('Cassé ou perdu'),
      trailing: other(false),
      children: [
        Lines(children: [for (final id in _lostIds) _lostRow(id)]),
      ],
    );
    if (MediaQuery.sizeOf(context).width < Breakpoints.tablet) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [rest, const SizedBox(height: 14), lost]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: rest),
        const SizedBox(width: 16),
        Expanded(child: lost),
      ],
    );
  }

  Widget _input(int id, Map<int, TextEditingController> fields, String kind, {FocusNode? focus}) {
    final p = _products[id]!;
    final c = fields.putIfAbsent(id, TextEditingController.new);
    return SizedBox(
      width: 112,
      child: SmallField(
        controller: c,
        focusNode: focus,
        name: '${p.name}, $kind',
        unit: p.unit == 'u' ? null : countUnit(p.unit),
        decimal: p.unit != 'u',
        bad: _errorOf(c.text, p.unit) != null,
        onChanged: (_) => setState(_keep),
      ),
    );
  }

  Widget _row(int id, Widget end, {String? error}) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 64),
    child: Row(
      children: [
        ProductThumb(_products[id]!.name, size: 44),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_products[id]!.name, style: Txt.strong),
              if (error != null) Text(error, style: Txt.muted.copyWith(color: Palette.current.dangerInk)),
            ],
          ),
        ),
        const SizedBox(width: 10),
        end,
      ],
    ),
  );

  Widget _restRow(int id) => _row(id, _input(id, _entry.rest, tr('ce qui reste'), focus: _focus.putIfAbsent(id, FocusNode.new)), error: _errorOf(_entry.rest[id]?.text ?? '', _products[id]!.unit));

  Widget _lostRow(int id) {
    final p = _products[id]!;
    if (p.unit != 'u') return _row(id, _input(id, _entry.lost, tr('cassé ou perdu')), error: _errorOf(_entry.lost[id]?.text ?? '', p.unit));
    return _row(
      id,
      Stepper3(
        name: p.name,
        value: _entry.broken[id] ?? 0,
        onChanged: (d) => setState(() {
          final v = (_entry.broken[id] ?? 0) + d;
          v > 0 ? _entry.broken[id] = v : _entry.broken.remove(id);
          _keep();
        }),
      ),
    );
  }

  Widget _bar(Json? record) {
    final n = _restCount;
    final b = _brokenCount;
    final can = !_busy && !_bad && (_editing ? n + b > 0 || record != null : _changed(_entry, record));
    return Row(
      children: [
        Expanded(
          child: BarSum(value: n > 0 ? noted(n) : (b > 0 ? tr('Restants à noter') : tr('Rien de noté')), sub: broken(b)),
        ),
        const SizedBox(width: 12),
        GuideTarget(
          'handover.validate',
          child: FilledButton.icon(onPressed: can ? _save : null, icon: const Icon(Symbols.check_rounded, size: 20), label: Text(tr('Enregistrer'))),
        ),
      ],
    );
  }
}
