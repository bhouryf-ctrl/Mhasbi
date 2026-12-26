import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'count_screen.dart';
import 'leak_screen.dart';
import 'shelf_parts.dart';

enum _Step { pick, count, review, done }

/// Inventaire en trois temps : les produits, ce qui est compté, les écarts. Rien ne part avant « Enregistrer ».
/// Le comptage est gardé sur l'appareil : une interruption ne le perd pas.
class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, required this.products, this.only});

  final List<Product> products;

  /// Un seul produit à compter, choisi dans le stock
  final int? only;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

/// Un produit compté, avec ce qui était prévu.
typedef _Row = ({Product product, int counted, int planned, int gap, int? value});

class _InventoryScreenState extends State<InventoryScreen> {
  late List<Product> _products = widget.products;
  late final Map<int, TextEditingController> _texts = {for (final p in _products) p.id: TextEditingController()};
  late final Map<int, FocusNode> _nodes = {for (final p in _products) p.id: FocusNode()};
  final _picked = <int>[];
  final _sure = <int>{};
  final _askKey = GlobalKey();
  late final Draft _draft = Draft(SessionScope.api(context).storage, draftKey(context, 'inventory'));
  _Step _step = _Step.pick;

  /// Comptage repris après une interruption
  bool _resumed = false;

  /// Services dont les ventes restent à compter ; null : rien à demander
  List<String>? _salesLeft;

  /// Compté avant (vrai) ou après (faux) ces ventes
  bool? _before;
  bool _mustAnswer = false;

  /// Réponse du serveur ; vide quand l'inventaire attend le réseau
  Json? _result;
  List<_Row> _rows = const [];

  @override
  void initState() {
    super.initState();
    if (widget.only != null) {
      _picked.add(widget.only!);
      _step = _Step.count;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.only == null) unawaited(_resume());
      unawaited(_readSales());
    });
  }

  @override
  void dispose() {
    if (_keeps) _draft.flush(_state);
    for (final t in _texts.values) {
      t.dispose();
    }
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  // --- Brouillon

  bool get _keeps => widget.only == null && _step != _Step.done;

  Json _state() => {
    'step': _step.name,
    'picked': _picked,
    'values': {
      for (final id in _picked)
        if (_texts[id]!.text.isNotEmpty) '$id': _texts[id]!.text,
    },
    'sure': _sure.toList(),
    'before': _before,
  };

  void _save() {
    if (_keeps) _draft.save(_state);
  }

  Future<void> _resume() async {
    final d = await _draft.read();
    if (d == null || !mounted) return;
    final known = {for (final p in _products) p.id};
    final values = (d['values'] as Map? ?? const {}).cast<String, dynamic>();
    if (values.isEmpty) return;
    setState(() {
      _picked
        ..clear()
        ..addAll((d['picked'] as List? ?? const []).cast<int>().where(known.contains));
      values.forEach((id, v) => _texts[int.parse(id)]?.text = v as String);
      _sure.addAll((d['sure'] as List? ?? const []).cast<int>());
      _before = d['before'] as bool?;
      _step = d['step'] == 'review' ? _Step.review : _Step.count;
      _resumed = true;
      if (_picked.isEmpty) _step = _Step.pick;
    });
  }

  void _restart() {
    unawaited(_draft.clear());
    setState(() {
      for (final t in _texts.values) {
        t.clear();
      }
      _picked.clear();
      _sure.clear();
      _before = null;
      _mustAnswer = false;
      _resumed = false;
      _result = null;
      _rows = const [];
      _step = _Step.pick;
    });
    unawaited(_refresh());
  }

  // --- Lectures

  /// Sans caisse, les ventes du service peuvent ne pas être encore comptées : le stock prévu ne les comprend pas.
  Future<void> _readSales() async {
    try {
      final r = await SessionScope.api(context).get('/api/day/finish') as Json;
      final count = (r['steps'] as List).cast<Json>().where((s) => s['key'] == 'count').firstOrNull;
      if (!mounted) return;
      setState(() => _salesLeft = count == null || count['done'] == true ? null : [for (final s in (count['missing'] as List? ?? const [])) '$s']);
    } catch (_) {
      // Sans réponse, on ne demande rien : le comptage reste possible
    }
  }

  /// Le stock prévu a pu bouger pendant le comptage : on compare au stock du moment.
  Future<void> _refresh() async {
    try {
      final r = await SessionScope.api(context).get('/api/stock') as Json;
      if (!mounted) return;
      setState(() {
        final fresh = {for (final p in (r['products'] as List).cast<Json>()) p['id'] as int: Product.fromJson(p)};
        _products = [for (final p in _products) fresh[p.id] ?? p];
      });
    } catch (_) {}
  }

  // --- Calculs d'affichage

  Product _of(int id) => _products.firstWhere((p) => p.id == id);

  (int?, String?) _read(int id) => readAmount(_texts[id]!.text, _of(id).unit);

  List<int> get _counted => [
    for (final id in _picked)
      if (_read(id).$1 != null) id,
  ];

  int get _wrong => _picked.where((id) => _read(id).$2 != null).length;

  static bool _isBig(_Row r) => r.gap.abs() > (r.product.unit == 'u' ? 0 : 10) && r.gap.abs() > r.planned.abs() * .2;

  List<_Row> _compare() {
    final rows = <_Row>[
      for (final id in _counted)
        () {
          final p = _of(id), counted = _read(id).$1!, gap = counted - p.quantity, cost = p.unitCost;
          return (product: p, counted: counted, planned: p.quantity, gap: gap, value: gap == 0 ? 0 : (cost == null ? null : (gap * cost).round()));
        }(),
    ];
    return [...rows.where(_isBig), ...rows.where((r) => !_isBig(r))];
  }

  // --- Gestes

  void _to(_Step step) {
    FocusScope.of(context).unfocus();
    if (step == _Step.review && _salesLeft != null && _before != true) {
      setState(() => _mustAnswer = true);
      final c = _askKey.currentContext;
      if (c != null) Scrollable.ensureVisible(c, alignment: .3, duration: const Duration(milliseconds: 200));
      return;
    }
    setState(() {
      _step = step;
      _resumed = false;
    });
    _save();
    if (step == _Step.review) unawaited(_refresh());
  }

  void _recount(int id) {
    setState(() => _step = _Step.count);
    _save();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _nodes[id]!.requestFocus();
      _texts[id]!.selection = TextSelection(baseOffset: 0, extentOffset: _texts[id]!.text.length);
    });
  }

  Future<void> _submit() async {
    final rows = _compare();
    final r = await SessionScope.api(context).postOrQueue('/api/inventory', {
      'counts': [
        for (final x in rows) {'productId': x.product.id, 'counted': x.counted},
      ],
    }, label: tr('Inventaire'));
    if (!mounted) return;
    unawaited(_draft.clear());
    setState(() {
      _result = r as Json? ?? const {};
      _rows = r == null
          ? rows
          : [
              for (final g in (r['gaps'] as List).cast<Json>())
                (product: _of(g['productId'] as int), counted: g['counted'] as int, planned: g['theoretical'] as int, gap: g['gap'] as int, value: g['value'] as int),
            ];
      _step = _Step.done;
    });
  }

  Future<void> _cancel() async {
    try {
      await SessionScope.api(context).post('/api/inventory/${_result!['batch']}/cancel', const <String, dynamic>{});
      if (!mounted) return;
      showDone(context, tr('Inventaire annulé. Vos comptages sont gardés.'));
      setState(() {
        _result = null;
        _step = _Step.review;
      });
      _save();
      await _refresh();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  // --- Écran

  @override
  Widget build(BuildContext context) {
    final all = _picked.length == _products.length;
    return BandPage(
      title: tr('Inventaire'),
      actions: switch (_step) {
        _Step.pick => [
          BandAction(
            icon: all ? Symbols.remove_done_rounded : Symbols.done_all_rounded,
            label: all ? tr('Tout enlever') : tr('Tout choisir'),
            onTap: () => setState(() {
              _picked.clear();
              if (!all) _picked.addAll([for (final p in _products) p.id]);
            }),
          ),
        ],
        _Step.count => [BandAction(icon: Symbols.tune_rounded, label: tr('Changer les produits'), onTap: () => _to(_Step.pick))],
        _Step.review => const [],
        _Step.done => [BandAction(icon: Symbols.checklist_rounded, label: tr('Nouvel inventaire'), primary: true, onTap: _restart)],
      },
      bar: switch (_step) {
        _Step.pick => FootBar(
          lead: Text(_picked.isEmpty ? tr('Aucun produit choisi') : (_picked.length == 1 ? tr('1 produit') : tr('{0} produits', [_picked.length])), style: Txt.body),
          children: [FilledButton(onPressed: _picked.isEmpty ? null : () => _to(_Step.count), child: Text(tr('Compter')))],
        ),
        _Step.count => _countBar(),
        _Step.review => _reviewBar(_compare()),
        _Step.done => null,
      },
      children: switch (_step) {
        _Step.pick => [
          Semantics(header: true, child: Text(tr('Quels produits compter ?'), style: Txt.h2)),
          ProductTiles(
            products: _products,
            big: true,
            selected: _picked.toSet(),
            onTap: (p) => setState(() {
              if (!_picked.remove(p.id)) _picked.add(p.id);
            }),
          ),
        ],
        _Step.count => [if (_resumed) _draftNote(), if (_salesLeft != null) _salesQuestion(), _fields()],
        _Step.review => [if (_resumed) _draftNote(), ..._review(_compare())],
        _Step.done => _done(),
      },
    );
  }

  Widget _draftNote() => DraftNote(text: tr('Comptage gardé'), onRestart: _restart);

  Widget _countBar() {
    final wrong = _wrong, done = _counted.length;
    return FootBar(
      lead: Text(
        wrong > 0 ? (wrong == 1 ? tr('1 quantité à corriger') : tr('{0} quantités à corriger', [wrong])) : tr('Comptés : {0} sur {1}', [done, _picked.length]),
        style: Txt.body.copyWith(color: wrong > 0 ? Palette.current.dangerInk : null),
      ),
      children: [FilledButton(onPressed: done == 0 || wrong > 0 ? null : () => _to(_Step.review), child: Text(tr('Voir les écarts')))],
    );
  }

  /// Avant : le stock prévu est juste. Après : les ventes d'abord, sinon l'écart serait faux.
  Widget _salesQuestion() {
    final left = _salesLeft!;
    return Panel(
      key: _askKey,
      gap: 10,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(left.isEmpty ? tr('Ventes du jour : pas encore comptées') : tr('Ventes pas encore comptées : {0}', [left.map(tr).join(', ')]), style: Txt.h3),
            Text(tr('Vous comptez le stock :'), style: Txt.body),
          ],
        ),
        Seg<bool>(options: [(true, tr('Avant ces ventes')), (false, tr('Après ces ventes'))], value: _before, onPick: (v) => setState(() => (_before = v, _mustAnswer = false))),
        if (_before == false) ...[
          Text(tr('Comptez d\'abord ces ventes : l\'écart sera juste.'), style: Txt.body),
          FilledButton.icon(
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const CountScreen()));
              await _readSales();
              await _refresh();
            },
            icon: const Icon(Symbols.checklist_rounded, size: 20),
            label: Text(tr('Compter les ventes')),
          ),
        ] else if (_mustAnswer)
          Problem(tr('Choisissez avant ou après.')),
      ],
    );
  }

  Widget _fields() {
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 900 ? 2 : 1;
    return Column(
      children: [
        for (var i = 0; i < _picked.length; i += columns)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : (columns == 2 ? 12 : 8)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var j = i; j < i + columns; j++) ...[
                  if (j > i) const SizedBox(width: 12),
                  Expanded(
                    child: j < _picked.length ? _field(_picked[j], last: j == _picked.length - 1, narrow: width < 360) : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _field(int id, {required bool last, required bool narrow}) {
    final p = _of(id), error = _read(id).$2, c = Palette.current;
    OutlineInputBorder edge(double w) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(Radii.field),
      borderSide: BorderSide(color: c.danger, width: w),
    );
    return Panel(
      key: ValueKey('count-$id'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      gap: 6,
      children: [
        Row(
          children: [
            ProductThumb(p.name, size: 44),
            const SizedBox(width: 12),
            Expanded(child: Text(p.name, style: Txt.strong)),
            const SizedBox(width: 8),
            SizedBox(
              width: narrow ? 132 : 164,
              child: Semantics(
                label: '${tr('Quantité comptée')} : ${p.name}',
                child: TextField(
                  controller: _texts[id],
                  focusNode: _nodes[id],
                  textAlign: TextAlign.end,
                  textInputAction: last ? TextInputAction.done : TextInputAction.next,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9,. -]'))],
                  style: Txt.strong,
                  onChanged: (_) {
                    setState(() => _sure.remove(id));
                    _save();
                  },
                  decoration: InputDecoration(
                    suffixText: countUnit(p.unit),
                    suffixStyle: Txt.body.copyWith(color: c.inkSecondary),
                    enabledBorder: error == null ? null : edge(1),
                    focusedBorder: error == null ? null : edge(2),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (error != null) Problem(error),
      ],
    );
  }

  List<Widget> _review(List<_Row> rows) {
    final missing = _picked.length - rows.length;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final c = Palette.current;
    String money(int? v) => v == null ? '–' : dt(v, sign: v != 0);
    String gap(_Row r) => r.gap == 0 ? tr('Aucun') : signedAmount(r.gap, r.product.unit);
    Widget cell(String label, String value, {TextStyle? style, bool end = true}) => Expanded(
      child: wide
          ? Text(value, textAlign: TextAlign.end, style: style ?? Txt.body)
          : Column(
              crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Text(label, style: Txt.muted.copyWith(fontSize: 13)),
                Text(value, textAlign: end ? TextAlign.end : TextAlign.start, style: style ?? Txt.body.copyWith(fontSize: 15)),
              ],
            ),
    );
    List<Widget> cells(_Row r) => [
      cell(tr('Compté'), amountOf(r.counted, r.product.unit), end: false),
      const SizedBox(width: 8),
      cell(tr('Prévu'), amountOf(r.planned, r.product.unit), end: false),
      const SizedBox(width: 8),
      cell(
        tr('Écart'),
        gap(r),
        end: false,
        style: Txt.strong.copyWith(fontSize: wide ? 16 : 15, color: r.gap < 0 ? c.dangerInk : null),
      ),
      const SizedBox(width: 8),
      cell(tr('Valeur'), money(r.value)),
    ];
    return [
      if (missing > 0) Note(missing == 1 ? tr('1 produit non compté : stock inchangé.') : tr('{0} produits non comptés : stock inchangé.', [missing])),
      Panel(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          Lines(
            children: [
              if (wide)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: [
                      Expanded(child: Text(tr('Produit'), style: Txt.muted)),
                      for (final h in [tr('Compté'), tr('Prévu'), tr('Écart'), tr('Valeur')]) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(h, textAlign: TextAlign.end, style: Txt.muted),
                        ),
                      ],
                    ],
                  ),
                ),
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (wide)
                        Row(
                          children: [
                            Expanded(child: Text(r.product.name, style: Txt.strong)),
                            const SizedBox(width: 8),
                            ...cells(r),
                          ],
                        )
                      else ...[
                        Text(r.product.name, style: Txt.strong),
                        const SizedBox(height: 4),
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: cells(r)),
                      ],
                      if (_isBig(r)) _confirm(r, wide),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    ];
  }

  Widget _confirm(_Row r, bool wide) {
    final id = r.product.id, sure = _sure.contains(id), c = Palette.current;
    final text = sure
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.check_rounded, size: 18, color: c.successInk),
              const SizedBox(width: 4),
              Flexible(
                child: Text(tr('Quantité confirmée'), style: Txt.strong.copyWith(color: c.successInk)),
              ),
            ],
          )
        : Text(tr('Grand écart. La quantité est juste ?'), style: Txt.strong.copyWith(color: c.accentInk));
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        if (!sure)
          OutlinedButton(
            onPressed: () {
              setState(() => _sure.add(id));
              _save();
            },
            child: Text(tr('Confirmer')),
          ),
        Quiet(tr('Recompter'), onTap: () => _recount(id)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: wide
          ? Row(
              children: [
                Expanded(child: text),
                buttons,
              ],
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, const SizedBox(height: 4), buttons]),
    );
  }

  Widget _reviewBar(List<_Row> rows) {
    final left = rows.where((r) => _isBig(r) && !_sure.contains(r.product.id)).length;
    final total = rows.fold(0, (a, r) => a + (r.value ?? 0));
    return FootBar(
      lead: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            left > 0
                ? (left == 1 ? tr('1 écart à confirmer') : tr('{0} écarts à confirmer', [left]))
                : total == 0
                ? tr('Écart')
                : (total < 0 ? tr('Il manque') : tr('En plus')),
            style: Txt.muted,
          ),
          Text(dt(left > 0 ? total : total.abs()), style: Txt.mid),
        ],
      ),
      children: [
        OutlinedButton(onPressed: () => _to(_Step.count), child: Text(tr('Corriger'))),
        ActionButton(label: tr('Enregistrer'), onPressed: left > 0 || rows.isEmpty ? null : _submit),
      ],
    );
  }

  List<Widget> _done() {
    final c = Palette.current;
    final queued = _result!.isEmpty;
    final total = _rows.fold(0, (a, r) => a + (r.value ?? 0));
    final missing = [
      for (final r in _rows)
        if (r.gap < 0) r,
    ];
    final more = [
      for (final r in _rows)
        if (r.gap > 0) r,
    ];
    final same = [
      for (final r in _rows)
        if (r.gap == 0) r,
    ];
    Widget group(String title, List<_Row> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Txt.h3),
        Lines(
          children: [
            for (final r in rows)
              Line(
                title: r.product.name,
                sub: '${tr('Compté')} : ${amountOf(r.counted, r.product.unit)}',
                trailing: r.gap == 0
                    ? null
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(amountOf(r.gap.abs(), r.product.unit), style: Txt.strong),
                          if (r.value != null) Text(dt(r.value!.abs()), style: Txt.muted),
                        ],
                      ),
              ),
          ],
        ),
      ],
    );
    return [
      SideBySide(
        flex: const (1, 1),
        follow: false,
        main: Panel(
          children: [
            Row(
              children: [
                Icon(Symbols.check_circle_rounded, size: 22, color: c.successInk),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(queued ? tr('Inventaire gardé, il partira au retour du réseau') : tr('Inventaire enregistré, stock à jour'), style: Txt.strong.copyWith(color: c.successInk)),
                ),
              ],
            ),
            Text(
              total < 0
                  ? tr('Il manque {0} de produits.', [dt(-total)])
                  : total > 0
                  ? tr('Il y a {0} de produits en plus.', [dt(total)])
                  : missing.isEmpty && more.isEmpty
                  ? tr('Aucun écart sur les produits comptés.')
                  : tr('Les écarts se compensent.'),
              style: Txt.mid,
            ),
            if (missing.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LeakScreen())),
                icon: const Icon(Symbols.troubleshoot_rounded, size: 20),
                label: Text(tr('Chercher la cause')),
              ),
            if (!queued) Quiet(tr('Annuler l\'inventaire'), icon: Symbols.undo_rounded, onTap: _cancel),
          ],
        ),
        side: Panel(gap: 18, children: [if (missing.isNotEmpty) group(tr('Il manque'), missing), if (more.isNotEmpty) group(tr('En plus'), more), if (same.isNotEmpty) group(tr('Sans écart'), same)]),
      ),
    ];
  }
}
