import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/article_image.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'article_form.dart';
import 'shelf_parts.dart';

/// Menu à prix fixe : un article dont les choix sont d'autres articles de la carte.
bool isFixedMenu(Article? a) => a != null && a.options.any((g) => (g['choices'] as List).cast<Json>().any((c) => c['articleId'] != null));

/// Une étape du menu et les articles entre lesquels le client choisit.
class _Course {
  _Course(String name, {this.required = true, Map<int, int> extras = const {}}) : name = TextEditingController(text: name) {
    for (final MapEntry(:key, :value) in extras.entries) {
      choices[key] = TextEditingController(text: value == 0 ? '' : dtInput(value));
    }
  }

  final TextEditingController name;
  bool required;

  /// Article et supplément à payer en plus du menu
  final choices = <int, TextEditingController>{};

  void dispose() {
    name.dispose();
    for (final c in choices.values) {
      c.dispose();
    }
  }
}

/// Nom, prix et étapes du menu. Rend l'article enregistré.
class FixedMenuForm extends StatefulWidget {
  const FixedMenuForm({super.key, this.menu, required this.articles, this.onPhoto});

  final Article? menu;
  final List<Article> articles;
  final VoidCallback? onPhoto;

  @override
  State<FixedMenuForm> createState() => _FixedMenuFormState();
}

class _FixedMenuFormState extends State<FixedMenuForm> {
  late final _name = TextEditingController(text: widget.menu?.name);
  late final _price = TextEditingController(text: dtInput(widget.menu?.salePrice));
  late bool _visible = widget.menu?.visibleOnMenu ?? true;
  late bool _photo = widget.menu?.hasPhoto ?? false;
  late final List<_Course> _courses = widget.menu == null
      ? [for (final c in trade.list('courses')) _Course(c)]
      : [
          for (final g in widget.menu!.options)
            _Course(
              g['name'] as String,
              required: g['required'] == true,
              extras: {
                for (final c in (g['choices'] as List).cast<Json>())
                  if (c['articleId'] != null) c['articleId'] as int: c['price'] as int? ?? 0,
              },
            ),
        ];
  bool _tried = false;

  /// Un menu ne contient ni menu, ni article au poids, ni article sans prix
  late final List<Article> _possible = [
    for (final a in widget.articles)
      if (a.id != widget.menu?.id && !a.soldByWeight && a.salePrice > 0 && !isFixedMenu(a)) a,
  ];

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    for (final c in _courses) {
      c.dispose();
    }
    super.dispose();
  }

  Article? _article(int id) => widget.articles.where((a) => a.id == id).firstOrNull;

  /// Prix des mêmes articles pris séparément : le moins cher et le plus cher
  (int, int)? get _separately {
    var low = 0, high = 0;
    for (final c in _courses.where((c) => c.required && c.choices.isNotEmpty)) {
      final prices = [for (final id in c.choices.keys) _article(id)?.salePrice ?? 0]..sort();
      low += prices.first;
      high += prices.last;
    }
    return high == 0 ? null : (low, high);
  }

  Future<void> _choose(_Course course) async {
    final picked = await openSheet<Set<int>>(
      context,
      title: course.name.text.trim().isEmpty ? tr('Choisir des articles') : course.name.text.trim(),
      builder: (_) => _ArticlePicker(articles: _possible, picked: course.choices.keys.toSet()),
    );
    if (picked == null || !mounted) return;
    setState(() {
      course.choices.removeWhere((id, _) => !picked.contains(id));
      for (final id in picked) {
        course.choices.putIfAbsent(id, TextEditingController.new);
      }
    });
  }

  Future<void> _save() async {
    setState(() => _tried = true);
    final (price, _) = readPrice(_price.text);
    if (_name.text.trim().isEmpty || price == null || _courses.isEmpty || _courses.any((c) => c.choices.isEmpty || c.name.text.trim().isEmpty)) return;
    final body = <String, Object?>{
      'name': _name.text.trim(),
      'salePrice': price,
      'visibleOnMenu': _visible,
      if (widget.menu == null) 'category': 'Menus',
      'options': [
        for (final c in _courses)
          {
            'name': c.name.text.trim(),
            'multiple': false,
            'required': c.required,
            'choices': [
              for (final MapEntry(:key, :value) in c.choices.entries) {'articleId': key, 'price': parseDt(value.text) ?? 0},
            ],
          },
      ],
    };
    final api = SessionScope.api(context);
    final json = widget.menu == null ? await api.post('/api/articles', body) : await api.patch('/api/articles/${widget.menu!.id}', body);
    if (mounted) Navigator.pop(context, Article.fromJson(json as Json));
  }

  @override
  Widget build(BuildContext context) {
    final (price, wrong) = readPrice(_price.text);
    final apart = _separately;
    final m = widget.menu;
    return Stack2(
      gap: 16,
      children: [
        Field(label: tr('Nom'), hint: tr('Menu du midi'), controller: _name, error: _tried && _name.text.trim().isEmpty ? tr('Nom à saisir') : null, onChanged: (_) => setState(() {})),
        Field(
          label: tr('Prix du menu'),
          controller: _price,
          decimal: true,
          unit: currency,
          error: _tried && price == null ? wrong ?? tr('Prix à saisir') : null,
          onChanged: (_) => setState(() {}),
        ),
        for (final c in _courses) _course(c),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Quiet(tr('Ajouter une étape'), icon: Symbols.add_rounded, onTap: _courses.length >= 6 ? null : () => setState(() => _courses.add(_Course('')))),
        ),
        if (_tried && _courses.isEmpty) Problem(tr('Ajoutez au moins une étape')),
        if (apart != null) Pair(tr('Pris séparément'), apart.$1 == apart.$2 ? dt(apart.$1) : tr('de {0} à {1}', [dt(apart.$1), dt(apart.$2)])),
        Note(tr('Chaque article choisi sort du stock et compte dans les ventes avec sa part du prix.')),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _visible, onChanged: (v) => setState(() => _visible = v), title: Text(tr('Visible en ligne par les clients'), style: Txt.body)),
        if (m != null)
          ArticlePhotoActions(
            articleId: m.id,
            hasPhoto: _photo,
            onChanged: () {
              if (mounted) setState(() => _photo = !_photo);
              widget.onPhoto?.call();
            },
          ),
        ActionButton(label: tr('Enregistrer'), onPressed: _save),
      ],
    );
  }

  Widget _course(_Course c) {
    final p = Palette.current;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(Radii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Field(label: tr('Étape'), controller: c.name, error: _tried && c.name.text.trim().isEmpty ? tr('Nom à saisir') : null, onChanged: (_) => setState(() {})),
              ),
              IconButton(tooltip: tr('Retirer cette étape'), constraints: const BoxConstraints(minWidth: 44, minHeight: 44), icon: const Icon(Symbols.delete_rounded), onPressed: () => setState(() => _courses.remove(c))),
            ],
          ),
          for (final MapEntry(key: id, value: extra) in c.choices.entries)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Expanded(child: Text(_article(id)?.name ?? tr('Article retiré'), style: Txt.body)),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 124,
                    child: MoneyField(controller: extra, label: tr('Supplément'), required: false),
                  ),
                  IconButton(
                    tooltip: '${tr('Enlever')} : ${_article(id)?.name ?? ''}',
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                    icon: const Icon(Symbols.close_rounded, size: 22),
                    onPressed: () => setState(() => c.choices.remove(id)),
                  ),
                ],
              ),
            ),
          if (_tried && c.choices.isEmpty) ...[const SizedBox(height: 6), Problem(tr('Choisissez au moins un article'))],
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => _choose(c), icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Choisir des articles'))),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: c.required, onChanged: (v) => setState(() => c.required = v), title: Text(tr('Choix obligatoire'), style: Txt.body)),
        ],
      ),
    );
  }
}

/// Les articles de la carte à cocher, par catégorie.
class _ArticlePicker extends StatefulWidget {
  const _ArticlePicker({required this.articles, required this.picked});

  final List<Article> articles;
  final Set<int> picked;

  @override
  State<_ArticlePicker> createState() => _ArticlePickerState();
}

class _ArticlePickerState extends State<_ArticlePicker> {
  late final _picked = {...widget.picked};
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final found = widget.articles.where((a) => a.name.toLowerCase().contains(_search.trim().toLowerCase()));
    final groups = <String, List<Article>>{};
    for (final a in found) {
      groups.putIfAbsent(a.category ?? '', () => []).add(a);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchBox(label: tr('Chercher un article'), onChanged: (v) => setState(() => _search = v)),
        for (final MapEntry(:key, :value) in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 4),
            child: Text(key.isEmpty ? tr('Sans catégorie') : trServer(key), style: Txt.strong),
          ),
          for (final a in value)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _picked.contains(a.id),
              onChanged: (on) => setState(() => on == true ? _picked.add(a.id) : _picked.remove(a.id)),
              title: Text(a.name, style: Txt.body),
              secondary: Text(dt(a.salePrice), style: Txt.muted),
            ),
        ],
        const SizedBox(height: 14),
        FilledButton(onPressed: () => Navigator.pop(context, _picked), child: Text(tr('Garder {0}', [_picked.length]))),
      ],
    );
  }
}
