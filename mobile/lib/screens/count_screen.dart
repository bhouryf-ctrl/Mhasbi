import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/article_image.dart';
import '../ui/widgets.dart';
import 'partners_screen.dart' show showPartnerSale;

/// Comptage des ventes d'un service, pour un établissement sans caisse :
/// remplace la feuille où l'on coche les consommations de 5 en 5.
/// Chaque article est une case : un appui sur le produit ajoute 1, « +5 » ajoute 5, le crayon permet de
/// saisir le nombre. Le comptage est gardé sur l'appareil jusqu'à la validation ; à la fin
/// du service, il devient les ventes du jour et le stock est déduit par les recettes.
class CountScreen extends StatelessWidget {
  const CountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final email = SessionScope.of(context).me?.email ?? '';
    return Scaffold(
      appBar: PageBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('Comptage des ventes'), style: TypeScale.h2),
            Text(tr('Touchez un produit pour l\'ajouter'), style: TypeScale.small),
          ],
        ),
      ),
      body: Loader<Json>(
        // Feuille de comptage : articles de la carte et services du planning (ouverte aussi aux employés choisis)
        load: () async => await api.get('/api/closures/count-sheet') as Json,
        builder: (context, data, _) => _Counter(
          articles: (data['articles'] as List).cast<Json>(),
          services: (data['services'] as List).cast<Json>(),
          tableOrders: (data['tableOrders'] as List? ?? const []).cast<Json>(),
          tillSales: {for (final t in (data['tillSales'] as List? ?? const []).cast<Json>()) t['articleId'] as int: t['quantity'] as int},
          api: api,
          draftKey: 'count-draft:$email',
        ),
      ),
    );
  }
}

class _Counter extends StatefulWidget {
  const _Counter({required this.articles, required this.services, required this.api, required this.draftKey, this.tableOrders = const [], this.tillSales = const {}});

  /// Sorti par la caisse aujourd'hui (article → quantité) : déjà dans les ventes, compté d'office et impossible à retirer
  final Map<int, int> tillSales;

  final List<Json> articles;
  final List<Json> services;

  /// Déjà enregistré aujourd'hui par les commandes à table : à ne pas recompter.
  final List<Json> tableOrders;
  final Api api;

  /// Comptage en cours, gardé sur l'appareil (par compte) : rien n'est perdu si l'application se ferme.
  final String draftKey;

  @override
  State<_Counter> createState() => _CounterState();
}

/// Filtre « articles comptés » parmi les onglets de catégorie.
const _sold = '\u0000sold';

class _CounterState extends State<_Counter> {
  final Map<int, int> _counts = {};
  String _day = isoDate(businessToday());
  late String _service = _currentService();

  /// Dernières actions, pour « Annuler » : article et quantité d'avant.
  final List<(int, int)> _undo = [];

  final _search = TextEditingController();
  String _query = '';
  bool _searching = false;

  /// Catégorie affichée sur téléphone (une à la fois) ; _sold = articles comptés.
  String? _category;

  /// Sur grand écran : seulement les articles comptés.
  bool _onlySold = false;

  late final Map<int, Json> _byId = {for (final a in widget.articles) a['id'] as int: a};

  @override
  void initState() {
    super.initState();
    _applyTill();
    _restore();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final saved = await widget.api.storage.read(widget.draftKey);
    if (saved == null || !mounted) return;
    try {
      final d = jsonDecode(saved) as Map<String, dynamic>;
      final counts = <int, int>{
        for (final e in (d['counts'] as Map<String, dynamic>).entries)
          if (_byId.containsKey(int.parse(e.key)) && (e.value as int) > 0) int.parse(e.key): e.value as int,
      };
      if (counts.isEmpty) return;
      setState(() {
        _counts.addAll(counts);
        _day = d['day'] as String? ?? _day;
        _service = d['service'] as String? ?? _service;
        _applyTill();
      });
      _toast(tr('Comptage en cours repris : {0} articles.', [_items]));
    } catch (_) {}
  }

  /// Message court, au-dessus de la barre du bas sur téléphone (sans cacher « Valider »).
  void _toast(String message) {
    final narrow = MediaQuery.sizeOf(context).width < 640;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          margin: narrow ? const EdgeInsets.fromLTRB(12, 0, 12, 84) : null,
          width: narrow ? null : 420,
        ),
      );
  }

  void _save() => widget.api.storage.write(
    widget.draftKey,
    _counts.isEmpty
        ? null
        : jsonEncode({
            'day': _day,
            'service': _service,
            'counts': {for (final e in _counts.entries) '${e.key}': e.value},
          }),
  );

  /// Service en cours : le dernier commencé avant maintenant (Matin le matin, Soir l'après-midi).
  String _currentService() {
    if (widget.services.isEmpty) return tr('Journée');
    final now = DateTime.now().hour * 60 + DateTime.now().minute;
    int m(Object? t) => int.parse((t as String).substring(0, 2)) * 60 + int.parse(t.substring(3));
    final started = widget.services.where((s) => m(s['start']) <= now).toList();
    return (started.isEmpty ? widget.services.last : started.last)['label'] as String;
  }

  /// Minimum d'un article : ce qui est sorti par la caisse aujourd'hui (rien pour un autre jour)
  int _till(int id) => _day == isoDate(businessToday()) ? (widget.tillSales[id] ?? 0) : 0;

  /// Remet les ventes de la caisse dans le comptage (au moins ce qui est sorti par la caisse)
  void _applyTill() {
    for (final e in widget.tillSales.entries) {
      if (!_byId.containsKey(e.key)) continue;
      final min = _till(e.key);
      if ((_counts[e.key] ?? 0) < min) _counts[e.key] = min;
    }
  }

  int get _items => _counts.values.fold(0, (a, b) => a + b);
  int get _total => _counts.entries.fold(0, (sum, e) => sum + (_byId[e.key]!['salePrice'] as int) * e.value);

  String _categoryOf(Json a) => (a['category'] as String?) ?? tr('Autres');

  /// Ventes par catégorie (nombre d'articles, montant), dans l'ordre de la carte.
  Map<String, ({int items, int amount})> get _byCategory {
    final out = <String, ({int items, int amount})>{};
    for (final a in widget.articles) {
      final n = _counts[a['id']] ?? 0;
      if (n == 0) continue;
      final was = out[_categoryOf(a)] ?? (items: 0, amount: 0);
      out[_categoryOf(a)] = (items: was.items + n, amount: was.amount + n * (a['salePrice'] as int));
    }
    return out;
  }

  void _set(Json a, int value) {
    final id = a['id'] as int;
    final before = _counts[id] ?? 0;
    final min = _till(id);
    if (value < min) {
      _toast(tr('{0} : {1} sorti(s) par la caisse, impossible de descendre en dessous.', [a['name'], min]));
    }
    final v = value < min ? min : value;
    if (v == before) return;
    setState(() {
      _undo.add((id, before));
      if (_undo.length > 100) _undo.removeAt(0);
      v == 0 ? _counts.remove(id) : _counts[id] = v;
    });
    _save();
  }

  void _add(Json a, int delta) {
    HapticFeedback.selectionClick();
    _set(a, (_counts[a['id']] ?? 0) + delta);
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    HapticFeedback.lightImpact();
    final (id, before) = _undo.removeLast();
    final now = _counts[id] ?? 0;
    setState(() => before == 0 ? _counts.remove(id) : _counts[id] = before);
    _save();
    final delta = before - now;
    _toast(tr('Annulé : {0} {1}', [_byId[id]!['name'], delta > 0 ? '+$delta' : '$delta']));
  }

  Future<void> _type(Json a) async {
    final c = TextEditingController(text: '${_counts[a['id']] ?? ''}');
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    final v = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(a['name'] as String),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: tr('Quantité vendue')),
          onSubmitted: (t) => Navigator.pop(context, int.tryParse(t) ?? 0),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(c.text) ?? 0), child: Text(tr('OK'))),
        ],
      ),
    );
    if (v != null) _set(a, v);
  }

  Future<void> _restart() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Recommencer le comptage ?')),
        content: Text(tr('Toutes les quantités comptées seront remises à zéro, sauf ce qui est sorti par la caisse.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Remettre à zéro'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _counts.clear();
      _undo.clear();
      _applyTill();
    });
    _save();
  }

  Future<void> _validate() async {
    if (_counts.isEmpty) throw ApiException(0, [tr('Comptez au moins un article vendu.')]);
    if (!_counts.entries.any((e) => e.value > _till(e.key))) {
      throw ApiException(0, [
        tr('Rien de plus à enregistrer : ce qui est sorti par la caisse est déjà dans les ventes. Ajoutez seulement ce qui a été vendu en dehors de la caisse.'),
      ]);
    }
    final cash = TextEditingController();
    final card = TextEditingController();
    final usual = SessionScope.of(context).me?.cashFloat ?? 0;
    final float = TextEditingController(text: usual > 0 ? dtInput(usual) : '');
    final byCategory = _byCategory;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Valider le comptage ?')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('{0} · {1}', [_service, date(_day, weekday: true)]), style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 10),
              // Détail article par article, pour relire avant d'envoyer
              Flexible(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.line),
                    borderRadius: BorderRadius.circular(Radii.field),
                  ),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    children: [
                      for (final c in byCategory.entries) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  c.key,
                                  style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.navy),
                                ),
                              ),
                              Text(
                                dt(c.value.amount),
                                style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.navy),
                              ),
                            ],
                          ),
                        ),
                        for (final a in widget.articles)
                          if (_categoryOf(a) == c.key && (_counts[a['id']] ?? 0) > 0)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(18, 2, 10, 2),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _till(a['id'] as int) > 0 ? '${a['name']} · ${tr('dont {0} à la caisse', [_till(a['id'] as int)])}' : a['name'] as String,
                                      style: const TextStyle(fontSize: 13.5),
                                    ),
                                  ),
                                  Text(
                                    '× ${_counts[a['id']]}',
                                    textDirection: TextDirection.ltr,
                                    style: TextStyle(color: AppColors.muted, fontSize: 13),
                                  ),
                                  SizedBox(
                                    width: 96,
                                    child: Text(dt(_counts[a['id']]! * (a['salePrice'] as int)), textAlign: TextAlign.right, style: const TextStyle(fontSize: 13.5)),
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(tr('{0} articles · {1}', [_items, dt(_total)]), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              const SizedBox(height: 14),
              MoneyField(controller: float, label: tr('Fond de caisse du matin'), required: false),
              const SizedBox(height: 10),
              MoneyField(controller: card, label: tr('Payé par carte ou D17'), required: false),
              const SizedBox(height: 10),
              MoneyField(controller: cash, label: tr('Argent compté dans le tiroir (facultatif)'), required: false),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Continuer à compter'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Valider'))),
        ],
      ),
    );
    if (ok != true) return;
    final counted = cash.text.trim().isEmpty ? null : parseDt(cash.text);
    final closure = await widget.api.post('/api/closures/count', {
      'businessDate': _day,
      'register': _service,
      'lines': [
        // Ce qui est sorti par la caisse est déjà enregistré : seul le reste compté est envoyé
        for (final e in _counts.entries)
          if (e.value - _till(e.key) > 0) {'articleId': e.key, 'quantity': e.value - _till(e.key)},
      ],
      'cardAmount': ?parseDt(card.text),
      'countedCash': counted,
      if (counted != null) 'openingFloat': ?parseDt(float.text),
    }) as Json;
    if (!mounted) return;
    // Écart du serveur : fond de caisse retiré, remises partenaires du service déjà comptées
    final gap = closure['cashGap'] as int?;
    showDone(
      context,
      // Compté par un employé : envoyé au gérant, qui vérifie avant validation
      closure['status'] == 'to_verify'
          ? tr('Comptage envoyé au gérant pour vérification : {0}.', [dt(closure['totalCollected'] as int)])
          : gap == null || gap == 0
          ? tr('Ventes du service enregistrées : {0}.', [dt(closure['totalCollected'] as int)])
          : tr('Ventes enregistrées : {0}. Écart de caisse : {1}.', [dt(closure['totalCollected'] as int), dt(gap, sign: true)]),
    );
    setState(() {
      _counts.clear();
      _undo.clear();
      _applyTill();
      _onlySold = false;
      if (_category == _sold) _category = null;
    });
    _save();
    await showStockWarnings(context, closure['stockWarnings']);
  }

  /// « Vente partenaire » : seulement pour le service du jour (la remise est notée aujourd'hui).
  bool get _partners => (SessionScope.of(context).me?.has('partners') ?? false) && _day == isoDate(businessToday());

  Future<void> _partnerSale() async {
    final sold = await showPartnerSale(context, articles: widget.articles, register: _service);
    if (sold == null || sold.isEmpty || !mounted) return;
    // Les articles du client partenaire font partie des ventes du service : ajoutés au comptage, au prix normal
    setState(() {
      for (final e in sold.entries) {
        _counts[e.key] = (_counts[e.key] ?? 0) + e.value;
      }
      _undo.clear();
    });
    _save();
  }

  bool _matches(Json a) {
    if (_query.isEmpty) return true;
    String fold(String s) => s
        .toLowerCase()
        .replaceAll(RegExp('[àâä]'), 'a')
        .replaceAll(RegExp('[éèêë]'), 'e')
        .replaceAll(RegExp('[îï]'), 'i')
        .replaceAll(RegExp('[ôö]'), 'o')
        .replaceAll(RegExp('[ùûü]'), 'u')
        .replaceAll('ç', 'c');
    return fold(a['name'] as String).contains(fold(_query));
  }

  Widget _tiles(List<Json> articles, {bool shrink = false}) {
    if (articles.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(_query.isNotEmpty ? tr('Aucun article ne correspond.') : tr('Aucun article compté pour le moment.'), style: TextStyle(color: AppColors.muted)),
        ),
      );
    }
    return GridView.builder(
      shrinkWrap: shrink,
      physics: shrink ? const NeverScrollableScrollPhysics() : null,
      padding: shrink ? EdgeInsets.zero : const EdgeInsets.fromLTRB(10, 4, 10, 16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 210, mainAxisExtent: 210, crossAxisSpacing: 8, mainAxisSpacing: 8),
      itemCount: articles.length,
      itemBuilder: (context, i) {
        final a = articles[i];
        return _Tile(article: a, count: _counts[a['id']] ?? 0, till: _till(a['id'] as int), onAdd: (d) => _add(a, d), onType: () => _type(a));
      },
    );
  }

  /// Téléphone : onglets de catégorie (avec le nombre compté), une catégorie à la fois.
  Widget _phoneSheet(Map<String, List<Json>> categories) {
    final names = categories.keys.toList();
    final current = _category == _sold || names.contains(_category) ? _category! : names.first;
    final sold = _byCategory;
    final List<Json> shown = _query.isNotEmpty
        ? widget.articles.where(_matches).toList()
        : current == _sold
        ? widget.articles.where((a) => (_counts[a['id']] ?? 0) > 0).toList()
        : categories[current]!;
    return Column(
      children: [
        SizedBox(
          height: 50,
          child: _searching
              ? Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 4), child: _searchField(autofocus: true))
              : ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(6, 6, 10, 4),
                  children: [
                    IconButton(tooltip: tr('Rechercher un article'), icon: const Icon(Symbols.search_rounded), onPressed: () => setState(() => _searching = true)),
                    for (final n in names)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: ChoiceChip(label: Text(sold[n] == null ? n : '$n · ${sold[n]!.items}'), selected: n == current, onSelected: (_) => setState(() => _category = n)),
                      ),
                    if (_counts.isNotEmpty)
                      ChoiceChip(
                        avatar: const Icon(Symbols.checklist_rounded, size: 20),
                        label: Text(tr('Comptés · {0}', [_items])),
                        selected: current == _sold,
                        onSelected: (_) => setState(() => _category = _sold),
                      ),
                  ],
                ),
        ),
        Expanded(child: _tiles(shown)),
      ],
    );
  }

  /// Grand écran : toutes les catégories l'une sous l'autre, en cases.
  Widget _wideSheet(Map<String, List<Json>> categories) {
    final sold = _byCategory;
    final sections = <MapEntry<String, List<Json>>>[
      for (final e in categories.entries)
        if (e.value.where((a) => _matches(a) && (!_onlySold || (_counts[a['id']] ?? 0) > 0)).toList() case final items when items.isNotEmpty) MapEntry(e.key, items),
    ];
    if (sections.isEmpty) return _tiles(const []);
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 20),
      children: [
        for (final s in sections) ...[_CategoryHeader(name: s.key, sold: sold[s.key]), _tiles(s.value, shrink: true), const SizedBox(height: 8)],
      ],
    );
  }

  Widget _searchField({bool autofocus = false}) => TextField(
    controller: _search,
    autofocus: autofocus,
    onChanged: (v) => setState(() => _query = v.trim()),
    style: TypeScale.plex(15, weight: FontWeight.w500),
    decoration: InputDecoration(
      isDense: true,
      filled: true,
      fillColor: AppColors.card,
      hintText: tr('Rechercher un article (ex. café, thé…)'),
      hintStyle: TypeScale.plex(15).copyWith(color: AppColors.muted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.pill),
        borderSide: BorderSide(color: AppColors.lineStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.pill),
        borderSide: BorderSide(color: AppColors.lineStrong),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.pill),
        borderSide: BorderSide(color: AppColors.navy, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      prefixIcon: Icon(Symbols.search_rounded, size: 22, color: AppColors.navy),
      suffixIcon: _searching || _query.isNotEmpty
          ? IconButton(
              tooltip: tr('Effacer'),
              icon: const Icon(Symbols.close_rounded, size: 20),
              onPressed: () => setState(() {
                _search.clear();
                _query = '';
                _searching = false;
              }),
            )
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final categories = <String, List<Json>>{};
    for (final a in widget.articles) {
      categories.putIfAbsent(_categoryOf(a), () => []).add(a);
    }
    final services = widget.services.isEmpty ? [tr('Journée')] : [for (final s in widget.services) s['label'] as String];
    final narrow = MediaQuery.sizeOf(context).width < 640;

    final choices = GuideTarget(
      'count.services',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final s in services)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ChoiceChip(
                label: Text(s),
                selected: _service == s,
                onSelected: (_) {
                  setState(() => _service = s);
                  _save();
                },
              ),
            ),
          TextButton.icon(
            icon: const Icon(Symbols.event_rounded, size: 20),
            label: Text(_day == isoDate(businessToday()) ? tr('Aujourd\'hui') : date(_day)),
            onPressed: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: DateTime.parse(_day),
                firstDate: now.subtract(Duration(days: SessionScope.of(context).me?.isEmployee ?? false ? 3 : 60)),
                lastDate: now,
              );
              if (picked != null) {
                setState(() {
                  _day = isoDate(picked);
                  _applyTill();
                });
                _save();
              }
            },
          ),
          if (_partners)
            GuideTarget(
              'count.partner',
              child: TextButton.icon(icon: const Icon(Symbols.handshake_rounded, size: 20), label: Text(tr('Vente partenaire')), onPressed: _partnerSale),
            ),
        ],
      ),
    );
    final total = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_items == 1 ? tr('1 article') : tr('{0} articles', [_items]), style: TextStyle(color: AppColors.muted, fontSize: 13)),
        Text(
          dt(_total),
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 18, color: AppColors.navy),
        ),
      ],
    );
    final undo = IconButton.outlined(
      tooltip: _undo.isEmpty ? tr('Annuler la dernière action') : tr('Annuler : {0}', [_byId[_undo.last.$1]!['name']]),
      icon: const Icon(Symbols.undo_rounded),
      onPressed: _undo.isEmpty ? null : _undoLast,
    );
    final restart = IconButton(tooltip: tr('Recommencer le comptage'), icon: const Icon(Symbols.restart_alt_rounded), onPressed: _counts.isEmpty ? null : _restart);
    final validate = GuideTarget(
      'count.validate',
      child: ActionButton(label: narrow ? tr('Valider') : tr('Valider le service'), icon: Symbols.check_rounded, onPressed: _counts.isEmpty ? null : _validate),
    );

    final body = widget.articles.isEmpty
        ? Padding(
            padding: const EdgeInsets.all(16),
            child: Notice(tr('Ajoutez d\'abord les articles de votre carte.'), tone: Tone.info),
          )
        : narrow
        ? _phoneSheet(categories)
        : _wideSheet(categories);
    final qr = widget.tableOrders.isEmpty || _day != isoDate(businessToday())
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Notice(
              tr('Déjà compté par les commandes à table : {0}. Ne les recomptez pas.', [widget.tableOrders.map((o) => '${o['quantity']} × ${o['article']}').join(', ')]),
              tone: Tone.info,
              icon: Symbols.qr_code_2_rounded,
            ),
          );

    if (narrow) {
      return Column(
        children: [
          Material(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: choices),
              ),
            ),
          ),
          const Divider(height: 1),
          ?qr,
          Expanded(child: body),
          // En bas, sous le pouce : annuler, total, validation
          BottomBarPresence(
            child: Material(
              color: Colors.white,
              elevation: 6,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
                  child: Row(
                    children: [
                      undo,
                      restart,
                      const SizedBox(width: 4),
                      Expanded(child: total),
                      SizedBox(width: 140, child: validate),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        Material(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: choices),
                ),
                const SizedBox(width: 8),
                undo,
                restart,
                const SizedBox(width: 10),
                total,
                const SizedBox(width: 14),
                SizedBox(width: 210, child: validate),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        // Recherche sur sa propre ligne, large et bien visible
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: _searchField()),
                ),
              ),
              if (_counts.isNotEmpty) ...[
                const SizedBox(width: 10),
                FilterChip(label: Text(tr('Seulement les comptés · {0}', [_items])), selected: _onlySold, onSelected: (v) => setState(() => _onlySold = v)),
              ],
            ],
          ),
        ),
        ?qr,
        Expanded(child: body),
      ],
    );
  }
}

/// Titre d'une catégorie, avec son total (articles vendus, montant), comme au bas des blocs de la feuille.
class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.name, required this.sold});

  final String name;
  final ({int items, int amount})? sold;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.navy, fontSize: 15),
          ),
        ),
        if (sold != null)
          Text(
            sold!.items == 1 ? tr('{0} vendu · {1}', [1, dt(sold!.amount)]) : tr('{0} vendus · {1}', [sold!.items, dt(sold!.amount)]),
            style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600, fontSize: 13),
          ),
      ],
    ),
  );
}

/// Une case par article : un appui sur le produit ajoute 1 ; en bas, −1, saisie du nombre et +5.
class _Tile extends StatelessWidget {
  const _Tile({required this.article, required this.count, required this.onAdd, required this.onType, this.till = 0});

  final Json article;
  final int count;

  /// Sorti par la caisse : compté d'office, on ne peut pas descendre en dessous
  final int till;
  final ValueChanged<int> onAdd;
  final VoidCallback onType;

  @override
  Widget build(BuildContext context) {
    final on = count > 0;
    final price = dt(article['salePrice'] as int);
    Widget small(Widget child, VoidCallback? onTap, {bool filled = false, String? tooltip}) => Expanded(
      child: Tooltip(
        message: tooltip ?? '',
        child: SizedBox(
          height: 40,
          child: Material(
            color: filled ? AppColors.navy : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.field),
              side: BorderSide(color: filled ? AppColors.navy : AppColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Center(
                child: DefaultTextStyle.merge(
                  // Police intégrée : sans elle, la version web va chercher Roboto en ligne (boutons vides hors ligne)
                  style: TextStyle(
                    fontFamily: 'IBMPlexSans',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: filled ? Colors.white : (onTap == null ? AppColors.line : AppColors.navy),
                  ),
                  child: IconTheme.merge(
                    data: IconThemeData(size: 17, color: onTap == null ? AppColors.line : AppColors.muted),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      label: tr('{0} : {1} vendus. Toucher pour ajouter 1.', [article['name'], count]),
      child: Material(
        color: on ? AppColors.accentSoft : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.field),
          side: BorderSide(color: on ? AppColors.accent.withValues(alpha: .45) : AppColors.line, width: on ? 1.4 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onAdd(1),
          onLongPress: onType,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Photo de l'article (ou photo d'illustration), avec le nombre compté posé dessus
              SizedBox(
                height: 92,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ArticleImage(
                      articleId: article['id'] as int,
                      name: article['name'] as String,
                      category: article['category'] as String?,
                      hasPhoto: article['hasPhoto'] == true,
                      iconSize: 36,
                    ),
                    if (!on) DecoratedBox(decoration: BoxDecoration(color: Colors.white.withValues(alpha: .08))),
                    PositionedDirectional(
                      top: 6,
                      end: 6,
                      child: Bump(
                        value: count,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          constraints: const BoxConstraints(minWidth: 34),
                          height: 34,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: on ? AppColors.accent : Colors.black.withValues(alpha: .45),
                            borderRadius: BorderRadius.circular(Radii.pill),
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: Text(
                            '$count',
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(fontFamily: 'IBMPlexSans', fontWeight: FontWeight.w600, fontSize: 16, height: 1, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              article['name'] as String,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, height: 1.2),
                            ),
                            const SizedBox(height: 2),
                            Text(price, style: TextStyle(color: AppColors.muted, fontSize: 13)),
                            if (till > 0)
                              Row(
                                children: [
                                  Icon(Symbols.lock_rounded, size: 12, color: AppColors.navy),
                                  const SizedBox(width: 3),
                                  Flexible(
                                    child: Text(
                                      tr('{0} à la caisse', [till]),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: AppColors.navy, fontSize: 13, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          // « −1 » et « +5 » restent ainsi en arabe (de droite à gauche, ils deviendraient « 1− », « 5+ »)
                          small(const Text('−1', textDirection: TextDirection.ltr), count <= till ? null : () => onAdd(-1)),
                          const SizedBox(width: 5),
                          small(const Icon(Symbols.edit_rounded), onType, tooltip: tr('Saisir la quantité')),
                          const SizedBox(width: 5),
                          small(const Text('+5', textDirection: TextDirection.ltr), () => onAdd(5), filled: true),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
