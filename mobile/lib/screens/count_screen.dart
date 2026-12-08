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
  final _search = TextEditingController();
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
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final shown = widget.articles.where((a) => q.isEmpty || (a['name'] as String).toLowerCase().contains(q)).toList();
    final categories = <String, List<Json>>{};
    for (final a in shown) {
      categories.putIfAbsent((a['category'] as String?) ?? tr('Autres'), () => []).add(a);
    }
    final services = widget.services.isEmpty ? [tr('Journée')] : [for (final s in widget.services) s['label'] as String];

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
          Material(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: maxContentWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final s in services)
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(end: 6),
                                      child: ChoiceChip(label: Text(s), selected: _service == s, onSelected: (_) => setState(() => _service = s)),
                                    ),
                                ],
                              ),
                            ),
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
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(isDense: true, hintText: tr('Chercher un article'), prefixIcon: const Icon(Icons.search)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ScreenList(
              bottom: 100,
              children: [
                if (widget.articles.isEmpty) Notice(tr('Ajoutez d\'abord les articles de votre carte.'), tone: Tone.info),
                for (final entry in categories.entries) ...[
                  SectionTitle(
                    entry.key,
                    // Total de la catégorie, comme en bas de chaque bloc de la feuille papier
                    trailing: _byCategory[entry.key] == null
                        ? null
                        : Text(
                            _byCategory[entry.key]!.items == 1
                                ? tr('{0} vendu · {1}', [1, dt(_byCategory[entry.key]!.amount)])
                                : tr('{0} vendus · {1}', [_byCategory[entry.key]!.items, dt(_byCategory[entry.key]!.amount)]),
                            style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                  ),
                  RowsCard(
                    children: [for (final a in entry.value) _CountRow(article: a, count: _counts[a['id']] ?? 0, onAdd: (d) => _add(a, d), onType: () => _type(a))],
                  ),
                ],
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('{0} articles', [_items]), style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
                        Text(
                          dt(_total),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20, color: AppColors.navy),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 190,
                    child: ActionButton(label: tr('Valider le service'), icon: Icons.check, onPressed: _counts.isEmpty ? null : _validate),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CountRow extends StatelessWidget {
  const _CountRow({required this.article, required this.count, required this.onAdd, required this.onType});

  final Json article;
  final int count;
  final ValueChanged<int> onAdd;
  final VoidCallback onType;

  @override
  Widget build(BuildContext context) {
    Widget button(String label, int delta, {bool filled = false}) => Padding(
      padding: const EdgeInsetsDirectional.only(start: 6),
      child: SizedBox(
        width: 44,
        height: 40,
        child: filled
            ? FilledButton(
                style: FilledButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(44, 40)),
                onPressed: () => onAdd(delta),
                child: Text(label),
              )
            : OutlinedButton(
                style: OutlinedButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(44, 40)),
                onPressed: delta < 0 && count == 0 ? null : () => onAdd(delta),
                child: Text(label),
              ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(article['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(dt(article['salePrice'] as int), style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
              ],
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
                width: 52,
                height: 40,
                margin: const EdgeInsetsDirectional.only(start: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: count > 0 ? AppColors.accentSoft : AppColors.bg, borderRadius: BorderRadius.circular(6)),
                child: Text(
                  '$count',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: count > 0 ? AppColors.navy : AppColors.muted),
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
