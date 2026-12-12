import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Comptage des ventes d'un service, pour un établissement sans caisse :
/// remplace la feuille où l'on coche les consommations de 5 en 5.
/// Chaque article a un compteur (+1, +5) ; à la fin du service, le comptage devient
/// les ventes du jour et le stock est déduit par les recettes.
class CountScreen extends StatelessWidget {
  const CountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Comptage des ventes'))),
      body: Loader<Json>(
        // Feuille de comptage : articles de la carte et services du planning (ouverte aussi aux employés choisis)
        load: () async => await api.get('/api/closures/count-sheet') as Json,
        builder: (context, data, _) => _Counter(articles: (data['articles'] as List).cast<Json>(), services: (data['services'] as List).cast<Json>(), api: api),
      ),
    );
  }
}

class _Counter extends StatefulWidget {
  const _Counter({required this.articles, required this.services, required this.api});

  final List<Json> articles;
  final List<Json> services;
  final Api api;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  final Map<int, int> _counts = {};
  String _day = isoDate(DateTime.now());
  late String _service = _currentService();

  /// Service en cours : le dernier commencé avant maintenant (Matin le matin, Soir l'après-midi).
  String _currentService() {
    if (widget.services.isEmpty) return tr('Journée');
    final now = DateTime.now().hour * 60 + DateTime.now().minute;
    int m(Object? t) => int.parse((t as String).substring(0, 2)) * 60 + int.parse(t.substring(3));
    final started = widget.services.where((s) => m(s['start']) <= now).toList();
    return (started.isEmpty ? widget.services.last : started.last)['label'] as String;
  }

  int get _items => _counts.values.fold(0, (a, b) => a + b);
  int get _total => widget.articles.fold(0, (sum, a) => sum + (a['salePrice'] as int) * (_counts[a['id']] ?? 0));

  /// Ventes par catégorie (nombre d'articles, montant), dans l'ordre de la carte.
  Map<String, ({int items, int amount})> get _byCategory {
    final out = <String, ({int items, int amount})>{};
    for (final a in widget.articles) {
      final n = _counts[a['id']] ?? 0;
      if (n == 0) continue;
      final key = (a['category'] as String?) ?? tr('Autres');
      final was = out[key] ?? (items: 0, amount: 0);
      out[key] = (items: was.items + n, amount: was.amount + n * (a['salePrice'] as int));
    }
    return out;
  }

  void _add(Json a, int delta) {
    HapticFeedback.selectionClick();
    setState(() {
      final v = (_counts[a['id'] as int] ?? 0) + delta;
      v <= 0 ? _counts.remove(a['id']) : _counts[a['id'] as int] = v;
    });
  }

  Future<void> _type(Json a) async {
    final c = TextEditingController(text: '${_counts[a['id']] ?? ''}');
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
    if (v != null) setState(() => v <= 0 ? _counts.remove(a['id']) : _counts[a['id'] as int] = v);
  }

  Future<void> _validate() async {
    if (_counts.isEmpty) throw ApiException(0, [tr('Comptez au moins un article vendu.')]);
    final cash = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Valider le comptage ?')),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('{0} · {1}', [_service, date(_day, weekday: true)])),
              const SizedBox(height: 6),
              const SizedBox(height: 10),
              for (final c in _byCategory.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(child: Text(c.key)),
                      Text(c.value.items == 1 ? tr('{0} vendu', [c.value.items]) : tr('{0} vendus', [c.value.items]), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                      SizedBox(
                        width: 100,
                        child: Text(
                          dt(c.value.amount),
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              const Divider(height: 14),
              Text(tr('{0} articles · {1}', [_items, dt(_total)]), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 14),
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
        for (final e in _counts.entries) {'articleId': e.key, 'quantity': e.value},
      ],
      'countedCash': counted,
    }) as Json;
    if (!mounted) return;
    final gap = counted == null ? null : counted - (closure['totalCollected'] as int);
    showDone(
      context,
      // Compté par un employé : envoyé au gérant, qui vérifie avant validation
      closure['status'] == 'to_verify'
          ? tr('Comptage envoyé au gérant pour vérification : {0}.', [dt(closure['totalCollected'] as int)])
          : gap == null || gap == 0
          ? tr('Ventes du service enregistrées : {0}.', [dt(closure['totalCollected'] as int)])
          : tr('Ventes enregistrées : {0}. Écart de caisse : {1}.', [dt(closure['totalCollected'] as int), dt(gap, sign: true)]),
    );
    setState(_counts.clear);
    await showStockWarnings(context, closure['stockWarnings']);
  }

  /// Catégorie affichée quand toute la carte ne tient pas (téléphone) : une à la fois, par onglets.
  String? _category;

  /// Tout sur un seul écran, sans défilement, comme la feuille papier : les catégories coulent
  /// en colonnes et la hauteur des lignes s'adapte. Si la carte entière ne tient pas (téléphone),
  /// une barre d'onglets montre une catégorie à la fois.
  Widget _sheet(BoxConstraints box, Map<String, List<Json>> categories) {
    final all = _fit(box.maxWidth, box.maxHeight, categories);
    if (all != null) return _grid(all.$1, all.$2);

    const tabs = 50.0;
    final names = categories.keys.toList();
    final current = names.contains(_category) ? _category! : names.first;
    final one = {current: categories[current]!};
    final fit = _fit(box.maxWidth, box.maxHeight - tabs, one);
    return Column(
      children: [
        SizedBox(
          height: tabs,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            children: [
              for (final n in names)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: ChoiceChip(label: Text(_byCategory[n] == null ? n : '$n · ${_byCategory[n]!.items}'), selected: n == current, onSelected: (_) => setState(() => _category = n)),
                ),
            ],
          ),
        ),
        Expanded(
          // Une catégorie très longue sur un très petit écran : dernier recours, elle défile
          child: fit != null ? _grid(fit.$1, fit.$2) : SingleChildScrollView(child: _grid(_columns(one, 1000), 40)),
        ),
      ],
    );
  }

  static const _pad = 10.0, _gap = 8.0;

  /// Répartition en colonnes : une catégorie n'est coupée que si elle dépasse une colonne.
  List<List<(String, Json?)>> _columns(Map<String, List<Json>> categories, int capacity) {
    final out = <List<(String, Json?)>>[[]];
    for (final MapEntry(key: name, value: items) in categories.entries) {
      if (out.last.isNotEmpty && out.last.length + 1 + items.length > capacity && 1 + items.length <= capacity) out.add([]);
      var first = true;
      for (final a in [null, ...items]) {
        if (out.last.length >= capacity) {
          out.add([]);
          if (a != null) out.last.add((name, null)); // titre répété en haut de la colonne suivante
        }
        if (a == null && !first) continue;
        out.last.add((name, a));
        first = false;
      }
    }
    return out;
  }

  /// Le moins de colonnes possible avec des lignes d'au moins 30 px ; null si rien ne tient.
  (List<List<(String, Json?)>>, double)? _fit(double width, double height, Map<String, List<Json>> categories) {
    const minColumn = 240.0, minRow = 30.0, maxRow = 46.0;
    final rows = categories.values.fold(0, (t, items) => t + 1 + items.length);
    final maxColumns = ((width - 2 * _pad + _gap) / (minColumn + _gap)).floor().clamp(1, 8);
    for (var n = 1; n <= maxColumns; n++) {
      var capacity = (rows / n).ceil();
      while (_columns(categories, capacity).length > n) {
        capacity++;
      }
      final h = (height - 2 * _pad) / capacity;
      if (h >= minRow) return (_columns(categories, capacity), h.clamp(minRow, maxRow));
    }
    return null;
  }

  Widget _grid(List<List<(String, Json?)>> layout, double rowHeight) => Padding(
    padding: const EdgeInsets.all(_pad),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < layout.length; i++) ...[
          if (i > 0) const SizedBox(width: _gap),
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.line),
              ),
              child: Column(
                children: [
                  for (final (name, a) in layout[i])
                    SizedBox(
                      height: rowHeight,
                      child: a == null
                          ? _CategoryHeader(name: name, sold: _byCategory[name])
                          : _CountRow(article: a, count: _counts[a['id']] ?? 0, onAdd: (d) => _add(a, d), onType: () => _type(a), height: rowHeight),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final categories = <String, List<Json>>{};
    for (final a in widget.articles) {
      categories.putIfAbsent((a['category'] as String?) ?? tr('Autres'), () => []).add(a);
    }
    final services = widget.services.isEmpty ? [tr('Journée')] : [for (final s in widget.services) s['label'] as String];
    final narrow = MediaQuery.sizeOf(context).width < 640;

    final choices = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in services)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 6),
            child: ChoiceChip(label: Text(s), selected: _service == s, onSelected: (_) => setState(() => _service = s)),
          ),
        TextButton.icon(
          icon: const Icon(Icons.event_outlined, size: 18),
          label: Text(_day == isoDate(DateTime.now()) ? tr('Aujourd\'hui') : date(_day)),
          onPressed: () async {
            final now = DateTime.now();
            final picked = await showDatePicker(context: context, initialDate: DateTime.parse(_day), firstDate: now.subtract(const Duration(days: 60)), lastDate: now);
            if (picked != null) setState(() => _day = isoDate(picked));
          },
        ),
      ],
    );
    final total = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(tr('{0} articles', [_items]), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
        Text(
          dt(_total),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: AppColors.navy),
        ),
      ],
    );
    final validate = SizedBox(
      width: 220,
      child: ActionButton(label: tr('Valider le service'), icon: Icons.check, onPressed: _counts.isEmpty ? null : _validate),
    );

    return PopScope(
      canPop: _counts.isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('Abandonner le comptage ?')),
            content: Text(tr('Les quantités comptées seront perdues.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Rester'))),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Abandonner'))),
            ],
          ),
        );
        if (leave == true && context.mounted) Navigator.pop(context);
      },
      child: Column(
        children: [
          // Une seule barre : service, jour, total, validation
          Material(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: narrow
                  ? Column(
                      children: [
                        SingleChildScrollView(scrollDirection: Axis.horizontal, child: choices),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: Align(alignment: AlignmentDirectional.centerStart, child: total),
                            ),
                            validate,
                          ],
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: choices),
                        ),
                        total,
                        const SizedBox(width: 14),
                        validate,
                      ],
                    ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: widget.articles.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Notice(tr('Ajoutez d\'abord les articles de votre carte.'), tone: Tone.info),
                  )
                : LayoutBuilder(builder: (context, box) => _sheet(box, categories)),
          ),
        ],
      ),
    );
  }
}

/// Titre d'une catégorie, avec son total (articles vendus, montant), comme au bas des blocs de la feuille.
class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.name, required this.sold});

  final String name;
  final ({int items, int amount})? sold;

  @override
  Widget build(BuildContext context) => Container(
    color: AppColors.bg,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    alignment: AlignmentDirectional.centerStart,
    child: Row(
      children: [
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy, fontSize: 13.5),
          ),
        ),
        if (sold != null)
          Text(
            sold!.items == 1 ? tr('{0} vendu · {1}', [1, dt(sold!.amount)]) : tr('{0} vendus · {1}', [sold!.items, dt(sold!.amount)]),
            style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w700, fontSize: 12),
          ),
      ],
    ),
  );
}

class _CountRow extends StatelessWidget {
  const _CountRow({required this.article, required this.count, required this.onAdd, required this.onType, required this.height});

  final Json article;
  final int count;
  final ValueChanged<int> onAdd;
  final VoidCallback onType;
  final double height;

  @override
  Widget build(BuildContext context) {
    final h = (height - 6).clamp(24.0, 36.0);
    Widget button(String label, int delta, {bool filled = false}) {
      final style = ButtonStyle(
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        minimumSize: WidgetStatePropertyAll(Size(34, h)),
        // Police intégrée : sans elle, la version web va chercher Roboto en ligne (boutons vides hors ligne)
        textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 13, fontWeight: FontWeight.w700)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      return Padding(
        padding: const EdgeInsetsDirectional.only(start: 4),
        child: SizedBox(
          width: 34,
          height: h,
          child: filled
              // « +1 » reste « +1 » en arabe (de droite à gauche, il deviendrait « 1+ »)
              ? FilledButton(style: style, onPressed: () => onAdd(delta), child: Text(label, textDirection: TextDirection.ltr))
              : OutlinedButton(style: style, onPressed: delta < 0 && count == 0 ? null : () => onAdd(delta), child: Text(label, textDirection: TextDirection.ltr)),
        ),
      );
    }

    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.line, width: .5)),
      ),
      padding: const EdgeInsetsDirectional.only(start: 10, end: 6),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: dt(article['salePrice'] as int),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: article['name'] as String,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                    ),
                    TextSpan(
                      // Prix sans la devise (DT ou د.ت), isolé pour ne pas se mêler au nom en arabe
                      text: '  \u2066${dt(article['salePrice'] as int).replaceAll(RegExp(r'\s*(DT|د\.ت)\s*'), '').trim()}\u2069',
                      style: const TextStyle(color: AppColors.muted, fontSize: 11.5),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          button('−1', -1),
          Semantics(
            button: true,
            label: tr('Saisir la quantité'),
            child: InkWell(
              onTap: onType,
              borderRadius: BorderRadius.circular(6),
              child: Container(
                width: 40,
                height: h,
                margin: const EdgeInsetsDirectional.only(start: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: count > 0 ? AppColors.accentSoft : AppColors.bg, borderRadius: BorderRadius.circular(6)),
                child: Text(
                  '$count',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: count > 0 ? AppColors.navy : AppColors.muted),
                ),
              ),
            ),
          ),
          button('+1', 1),
          button('+5', 5, filled: true),
        ],
      ),
    );
  }
}
