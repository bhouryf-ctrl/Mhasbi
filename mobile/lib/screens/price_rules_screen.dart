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
import 'shelf_parts.dart';
import 'service_kit.dart' show Fold;

/// « −20 % », « +10 % », toujours lu de gauche à droite
String percentText(int percent) => ltr('${percent > 0 ? '+' : '−'}${percent.abs()} %');

/// « Tous les jours », « lun., mar. »
String daysText(List<int> days) => days.length == 7 ? tr('Tous les jours') : days.map((d) => tr(_days[d - 1])).join(', ');

const _days = ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];

/// Prix selon l'heure : le gérant choisit les jours, les heures, les articles et le changement de prix.
class PriceRulesScreen extends StatefulWidget {
  const PriceRulesScreen({super.key});

  @override
  State<PriceRulesScreen> createState() => _PriceRulesScreenState();
}

class _PriceRulesScreenState extends State<PriceRulesScreen> {
  final _loader = GlobalKey<BandLoaderState<Json>>();

  Future<Json> _load() async => await SessionScope.api(context).get('/api/price-rules') as Json;

  static List<Json> _rules(Json data) => (data['rules'] as List).cast<Json>();

  Future<void> _save(List<Json> rules) async {
    await SessionScope.api(context).put('/api/price-rules', {'rules': rules});
    await _loader.currentState?.reload();
  }

  Future<void> _edit(Json data, int? index) async {
    final rules = _rules(data);
    final done = await openSheet<String>(
      context,
      title: index == null ? tr('Nouvel horaire de prix') : rules[index]['name'] as String,
      builder: (_) => _RuleForm(
        rule: index == null ? null : rules[index],
        articles: (data['articles'] as List).cast<Json>(),
        save: (r) => _save(r == null ? ([...rules]..removeAt(index!)) : (index == null ? [...rules, r] : ([...rules]..[index] = r))),
      ),
    );
    if (done != null && mounted) showDone(context, done, onUndo: () => _save(rules));
  }

  String _what(Json r, List<Json> articles) {
    final names = {for (final a in articles) a['id']: a['name'] as String};
    final all = [...(r['categories'] as List).cast<String>().map(trServer), for (final id in r['articles'] as List) ?names[id]];
    return all.isEmpty ? tr('Toute la carte') : all.join(', ');
  }

  @override
  Widget build(BuildContext context) => BandLoader<Json>(
    key: _loader,
    title: tr('Prix selon l\'heure'),
    load: _load,
    builder: (context, data, reload) {
      final rules = _rules(data);
      final articles = (data['articles'] as List).cast<Json>();
      return BandPage(
        title: tr('Prix selon l\'heure'),
        sub: tr('Le prix change tout seul à l\'heure choisie'),
        onRefresh: reload,
        actions: [BandAction(icon: Symbols.add_rounded, label: tr('Ajouter un horaire'), primary: true, onTap: () => _edit(data, null))],
        children: [
          if (rules.isEmpty)
            Blank(icon: Symbols.schedule_rounded, title: tr('Aucun horaire de prix'), text: tr('Par exemple : les boissons à −20 % de 16 h à 19 h, en semaine.'))
          else
            Panel(
              children: [
                Lines(
                  children: [
                    for (final (i, r) in rules.indexed)
                      Line(
                        lead: const Icon(Symbols.schedule_rounded, size: 24),
                        title: r['name'] as String,
                        sub: '${daysText((r['days'] as List).cast<int>())} · ${ltr('${r['from']} – ${r['to']}')}\n${_what(r, articles)}',
                        value: percentText(r['percent'] as int),
                        onTap: () => _edit(data, i),
                      ),
                  ],
                ),
                if (rules.length > 1) Text(tr('Si deux horaires se croisent, le premier de la liste compte.'), style: Txt.muted),
              ],
            ),
          Note(tr('Le prix change à la caisse, à table et en ligne. Les ventes déjà faites ne bougent pas. Le comptage des ventes du soir garde le prix habituel.')),
        ],
      );
    },
  );
}

class _RuleForm extends StatefulWidget {
  const _RuleForm({required this.rule, required this.articles, required this.save});

  final Json? rule;
  final List<Json> articles;

  /// null : supprimer
  final Future<void> Function(Json?) save;

  @override
  State<_RuleForm> createState() => _RuleFormState();
}

class _RuleFormState extends State<_RuleForm> {
  late final _name = TextEditingController(text: widget.rule?['name'] as String? ?? '');
  late final _percent = TextEditingController(text: '${(widget.rule?['percent'] as int? ?? -20).abs()}');
  late bool _lower = (widget.rule?['percent'] as int? ?? -20) < 0;
  late final Set<int> _picked = {...((widget.rule?['days'] as List?) ?? const [1, 2, 3, 4, 5]).cast<int>()};
  late String _from = widget.rule?['from'] as String? ?? '16:00';
  late String _to = widget.rule?['to'] as String? ?? '19:00';
  late final Set<String> _categories = {...((widget.rule?['categories'] as List?) ?? const []).cast<String>()};
  late final Set<int> _articles = {...((widget.rule?['articles'] as List?) ?? const []).cast<int>()};
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _name.dispose();
    _percent.dispose();
    super.dispose();
  }

  int? get _value {
    final v = int.tryParse(_percent.text.trim());
    return v == null || v < 1 || v > (_lower ? 90 : 100) ? null : (_lower ? -v : v);
  }

  /// Même arrondi que le serveur : 50 millimes
  static int _changed(int price, int percent) {
    final p = (price * (100 + percent) / 100 / 50).round() * 50;
    return p < 50 ? 50 : p;
  }

  Json? get _example => widget.articles.where((a) => (_categories.isEmpty && _articles.isEmpty) || _categories.contains(a['category']) || _articles.contains(a['id'])).firstOrNull;

  Future<void> _time(bool start) async {
    final parts = (start ? _from : _to).split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null || !mounted) return;
    final text = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => start ? _from = text : _to = text);
  }

  Future<void> _send({bool remove = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final name = _name.text.trim();
    try {
      await widget.save(
        remove
            ? null
            : {
                'id': ?widget.rule?['id'],
                'name': name,
                'days': _picked.toList()..sort(),
                'from': _from,
                'to': _to,
                'percent': _value,
                'categories': _categories.toList(),
                'articles': _articles.toList(),
              },
      );
      if (mounted) Navigator.pop(context, remove ? tr('Horaire supprimé') : tr('Horaire enregistré : {0}', [name]));
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = {for (final a in widget.articles) ?a['category'] as String?}.toList()..sort();
    final value = _value, example = _example;
    final night = _to.compareTo(_from) < 0;
    Widget clock(String label, String time, bool start) => Expanded(
      child: InkWell(
        onTap: () => _time(start),
        child: InputDecorator(
          decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Symbols.schedule_rounded, size: 20)),
          child: Text(time, style: Txt.strong),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Field(label: tr('Nom'), controller: _name, hint: tr('Happy hour, tarif du soir…'), onChanged: (_) => setState(() {})),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var d = 1; d <= 7; d++)
              FilterChip(
                showCheckmark: false,
                label: Text(tr(_days[d - 1])),
                selected: _picked.contains(d),
                onSelected: (on) => setState(() => on ? _picked.add(d) : _picked.remove(d)),
              ),
          ],
        ),
        Row(children: [clock(tr('Début'), _from, true), const SizedBox(width: 10), clock(night ? tr('Fin (le lendemain)') : tr('Fin'), _to, false)]),
        Seg<bool>(options: [(true, tr('Prix plus bas')), (false, tr('Prix plus haut'))], value: _lower, onPick: (v) => setState(() => _lower = v)),
        Field(
          label: tr('De combien'),
          controller: _percent,
          unit: '%',
          whole: true,
          error: value == null ? tr('De 1 à {0} %.', [_lower ? 90 : 100]) : null,
          onChanged: (_) => setState(() {}),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(_categories.isEmpty && _articles.isEmpty ? tr('Sur toute la carte. Touchez une catégorie pour choisir.') : tr('Seulement sur :'), style: Txt.muted),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in categories) FilterChip(label: Text(trServer(c)), selected: _categories.contains(c), onSelected: (on) => setState(() => on ? _categories.add(c) : _categories.remove(c))),
              ],
            ),
            Fold(
              title: _articles.isEmpty ? tr('Choisir des articles') : tr('Articles choisis : {0}', [_articles.length]),
              builder: (_) => Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final a in widget.articles)
                    FilterChip(
                      label: Text(a['name'] as String),
                      selected: _articles.contains(a['id']),
                      onSelected: (on) => setState(() => on ? _articles.add(a['id'] as int) : _articles.remove(a['id'])),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (value != null && example != null)
          Note(tr('{0} : {1} au lieu de {2}', [example['name'], dt(_changed(example['salePrice'] as int, value)), dt(example['salePrice'] as int)])),
        if (_error case final e?) Note(e is ApiException ? '$e' : tr('Une erreur est survenue. Réessayez.'), mood: Mood.bad),
        FilledButton(onPressed: _busy || value == null || _picked.isEmpty || _name.text.trim().isEmpty ? null : _send, child: Text(tr('Enregistrer'))),
        if (widget.rule != null) TextButton(onPressed: _busy ? null : () => _send(remove: true), child: Text(tr('Supprimer cet horaire'))),
      ],
    );
  }
}
