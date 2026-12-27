import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'service_kit.dart';

/// Une ligne du panier : un article, ses options et sa remarque. Le même article avec d'autres options fait une autre ligne.
class DishLine {
  DishLine(this.article, {this.options = const [], this.note = '', this.quantity = 1, this.grams});

  final Json article;

  /// Choix faits : { group, choice, price }
  final List<Json> options;
  final String note;
  int quantity;

  /// Vendu au poids : grammes d'une part ; le prix de l'article est au kilo
  final int? grams;

  int get articleId => article['id'] as int;
  int get _price => article['salePrice'] as int? ?? 0;
  int get unitPrice => (grams == null ? _price : (_price * grams! / 1000).round()) + options.fold<int>(0, (s, o) => s + (o['price'] as int? ?? 0));
  int get amount => unitPrice * quantity;

  /// « Saignant, Frites · sans sel »
  String get detail => [if (grams != null) weightText(grams!), if (options.isNotEmpty) options.map((o) => o['choice']).join(', '), if (note.isNotEmpty) note].join(' · ');
  String get key => '$articleId|$detail';

  Json get body => {
    'articleId': articleId,
    'quantity': quantity,
    'grams': ?grams,
    if (options.isNotEmpty)
      'options': [
        for (final o in options) {'group': o['group'], 'choice': o['choice']},
      ],
    if (note.isNotEmpty) 'note': note,
  };
}

/// « 350 g », « 1,245 kg » : le poids exact, écrit comme sur le ticket
String weightText(int grams) => grams >= 1000 ? '${decimal(grams / 1000, digits: 3)} ${tr('kg')}' : '$grams g';

List<Json> optionsOf(Json? article) => ((article?['options'] as List?) ?? const []).cast<Json>();

/// Ajoute une ligne au panier, ou augmente la même ligne si elle y est déjà.
void addDish(List<DishLine> cart, DishLine line) {
  for (final l in cart) {
    if (l.key == line.key) {
      l.quantity += line.quantity;
      return;
    }
  }
  cart.add(line);
}

/// Le vendeur ou le serveur écrit les grammes lus sur la balance ; null si on ferme la fenêtre.
Future<int?> askWeight(BuildContext context, Json a) async {
  final c = TextEditingController();
  final grams = await openSheet<int>(
    context,
    title: a['name'] as String,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, set) {
        final v = int.tryParse(c.text.trim());
        final ok = v != null && v > 0 && v <= 20000;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('{0} le kilo', [dt(a['salePrice'] as int)]), style: Txt.muted),
            const SizedBox(height: 14),
            Field(
              label: tr('Grammes lus sur la balance'),
              controller: c,
              unit: 'g',
              whole: true,
              autofocus: true,
              error: wholeError(c.text) ?? (v != null && v > 20000 ? tr('20 kg au plus') : null),
              onChanged: (_) => set(() {}),
            ),
            const SizedBox(height: 14),
            FilledButton(onPressed: ok ? () => Navigator.pop(sheet, v) : null, child: Text(ok ? tr('Ajouter · {0}', [dt(((a['salePrice'] as int) * v / 1000).round())]) : tr('Ajouter'))),
          ],
        );
      },
    ),
  );
  Future<void>.delayed(const Duration(seconds: 1), c.dispose);
  return grams;
}

/// Choix des options d'un plat (et remarque) ; null si on ferme la fenêtre.
Future<DishLine?> askOptions(BuildContext context, Json article, {bool withNote = true, int? grams}) {
  final sheet = _OptionsSheet(article: article, withNote: withNote, grams: grams);
  return isWide(context)
      ? showDialog<DishLine>(
          context: context,
          builder: (_) => Dialog(
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: sheet),
          ),
        )
      : showModalBottomSheet<DishLine>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => sheet);
}

class _OptionsSheet extends StatefulWidget {
  const _OptionsSheet({required this.article, required this.withNote, this.grams});

  final Json article;
  final bool withNote;
  final int? grams;

  @override
  State<_OptionsSheet> createState() => _OptionsSheetState();
}

class _OptionsSheetState extends State<_OptionsSheet> {
  late final _groups = optionsOf(widget.article);
  final _picked = <String, Set<String>>{};
  final _note = TextEditingController();
  int _quantity = 1;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Json? get _missing => _groups.where((g) => g['required'] == true && (_picked[g['name']] ?? const {}).isEmpty).firstOrNull;

  DishLine get _line => DishLine(
    widget.article,
    grams: widget.grams,
    quantity: _quantity,
    note: _note.text.trim(),
    options: [
      for (final g in _groups)
        for (final c in (g['choices'] as List).cast<Json>())
          if ((_picked[g['name']] ?? const {}).contains(c['name'])) {'group': g['name'], 'choice': c['name'], 'price': c['price'] ?? 0},
    ],
  );

  void _toggle(Json g, String choice) => setState(() {
    final set = _picked.putIfAbsent(g['name'] as String, () => {});
    if (set.contains(choice)) {
      set.remove(choice);
    } else {
      if (g['multiple'] != true) set.clear();
      set.add(choice);
    }
  });

  @override
  Widget build(BuildContext context) {
    final missing = _missing;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.article['name'] as String, style: TypeScale.h2),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final g in _groups) ...[
                      const SizedBox(height: Space.m),
                      Text(
                        [g['name'], if (g['required'] == true) tr('obligatoire') else if (g['multiple'] == true) tr('plusieurs choix possibles')].join(' · '),
                        style: TypeScale.plex(14, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: Space.xs),
                      Wrap(
                        spacing: Space.xs,
                        runSpacing: Space.xs,
                        children: [
                          for (final c in (g['choices'] as List).cast<Json>())
                            ChoiceChip(
                              label: Text((c['price'] as int? ?? 0) > 0 ? '${c['name']} +${dt(c['price'] as int)}' : c['name'] as String),
                              selected: (_picked[g['name']] ?? const {}).contains(c['name']),
                              onSelected: (_) => _toggle(g, c['name'] as String),
                            ),
                        ],
                      ),
                    ],
                    if (widget.withNote) ...[
                      const SizedBox(height: Space.m),
                      TextField(
                        controller: _note,
                        maxLength: 120,
                        decoration: InputDecoration(labelText: tr('Remarque pour cet article (facultatif)')),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: Space.s),
            Row(
              children: [
                IconButton(tooltip: tr('Un de moins'), onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null, icon: const Icon(Symbols.remove_circle_rounded)),
                Text(ltr('$_quantity'), style: TypeScale.h2),
                IconButton(tooltip: tr('Un de plus'), onPressed: _quantity < 50 ? () => setState(() => _quantity++) : null, icon: const Icon(Symbols.add_circle_rounded)),
                const SizedBox(width: Space.s),
                Expanded(
                  child: FilledButton(
                    onPressed: missing != null ? null : () => Navigator.pop(context, _line),
                    child: Text(missing != null ? tr('Choisissez : {0}', [missing['name']]) : tr('Ajouter · {0}', [dt(_line.amount)])),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Réglage des options d'un article dans la carte : groupes, choix et suppléments de prix.
class OptionsEditor extends StatefulWidget {
  const OptionsEditor({super.key, required this.groups});

  /// Modifiée sur place : l'écran de l'article l'envoie à l'enregistrement
  final List<OptionGroup> groups;

  @override
  State<OptionsEditor> createState() => _OptionsEditorState();
}

class OptionGroup {
  OptionGroup({String name = '', this.multiple = false, this.required = false, List<OptionChoice>? choices}) : name = TextEditingController(text: name), choices = choices ?? [OptionChoice()];

  factory OptionGroup.fromJson(Json j) => OptionGroup(
    name: j['name'] as String,
    multiple: j['multiple'] == true,
    required: j['required'] == true,
    choices: [for (final c in (j['choices'] as List).cast<Json>()) OptionChoice(name: c['name'] as String, price: c['price'] as int? ?? 0)],
  );

  final TextEditingController name;
  bool multiple;
  bool required;
  final List<OptionChoice> choices;

  /// null si le groupe est vide (rien à enregistrer)
  Json? get body {
    final filled = [
      for (final c in choices)
        if (c.name.text.trim().isNotEmpty) {'name': c.name.text.trim(), 'price': parseDt(c.price.text) ?? 0},
    ];
    if (name.text.trim().isEmpty && filled.isEmpty) return null;
    return {'name': name.text.trim(), 'multiple': multiple, 'required': required, 'choices': filled};
  }

  void dispose() {
    name.dispose();
    for (final c in choices) {
      c.dispose();
    }
  }
}

class OptionChoice {
  OptionChoice({String name = '', int price = 0}) : name = TextEditingController(text: name), price = TextEditingController(text: price == 0 ? '' : dtInput(price));

  final TextEditingController name;
  final TextEditingController price;

  void dispose() {
    name.dispose();
    price.dispose();
  }
}

class _OptionsEditorState extends State<OptionsEditor> {
  void _preset(String name, List<String> choices, {bool multiple = false, bool required = false}) => setState(
    () => widget.groups.add(
      OptionGroup(
        name: name,
        multiple: multiple,
        required: required,
        choices: [for (final c in choices) OptionChoice(name: c)],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Choix proposés à la commande : cuisson, sucre, suppléments payants.'), style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: Space.xs),
        for (final (i, g) in widget.groups.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: g.name,
                          maxLength: 40,
                          decoration: InputDecoration(labelText: tr('Nom du groupe (Cuisson, Sucre…)'), counterText: ''),
                        ),
                      ),
                      IconButton(tooltip: tr('Retirer ce groupe'), icon: const Icon(Symbols.delete_rounded), onPressed: () => setState(() => widget.groups.removeAt(i))),
                    ],
                  ),
                  const SizedBox(height: Space.xs),
                  for (final (j, c) in g.choices.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.xs),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: c.name,
                              maxLength: 40,
                              decoration: InputDecoration(labelText: tr('Choix {0}', [j + 1]), counterText: ''),
                            ),
                          ),
                          const SizedBox(width: Space.xs),
                          SizedBox(
                            width: 120,
                            child: MoneyField(controller: c.price, label: tr('Supplément')),
                          ),
                          IconButton(tooltip: tr('Retirer'), icon: const Icon(Symbols.close_rounded), onPressed: g.choices.length == 1 ? null : () => setState(() => g.choices.removeAt(j))),
                        ],
                      ),
                    ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(onPressed: () => setState(() => g.choices.add(OptionChoice())), icon: const Icon(Symbols.add_rounded, size: 18), label: Text(tr('Ajouter un choix'))),
                  ),
                  Wrap(
                    spacing: Space.xs,
                    children: [
                      FilterChip(label: Text(tr('Choix obligatoire')), selected: g.required, onSelected: (v) => setState(() => g.required = v)),
                      FilterChip(label: Text(tr('Plusieurs choix possibles')), selected: g.multiple, onSelected: (v) => setState(() => g.multiple = v)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        Wrap(
          spacing: Space.xs,
          runSpacing: Space.xs,
          children: [
            ActionChip(
              avatar: const Icon(Symbols.outdoor_grill_rounded, size: 18),
              label: Text(tr('Cuisson')),
              onPressed: () => _preset(tr('Cuisson'), [tr('Saignant'), tr('À point'), tr('Bien cuit')], required: true),
            ),
            ActionChip(avatar: const Icon(Symbols.coffee_rounded, size: 18), label: Text(tr('Sucre')), onPressed: () => _preset(tr('Sucre'), [tr('Sans sucre'), tr('Peu sucré'), tr('Normal')])),
            ActionChip(avatar: const Icon(Symbols.add_circle_rounded, size: 18), label: Text(tr('Suppléments')), onPressed: () => _preset(tr('Suppléments'), [''], multiple: true)),
            ActionChip(avatar: const Icon(Symbols.tune_rounded, size: 18), label: Text(tr('Autre groupe')), onPressed: () => _preset('', [''])),
          ],
        ),
      ],
    );
  }
}
