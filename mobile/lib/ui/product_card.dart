/// Cartes « produit » : catégories avec leur dessin et leur nombre, puis une carte par article (photo, nom, prix, moins et plus).
library;

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/timed_price.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import 'article_image.dart';
import 'kit.dart' show Amount;
import 'pieces.dart';
import 'tokens.dart';

/// Une catégorie à choisir ; [key] null : toute la carte.
typedef CategoryChoice = ({String? key, String label, int count});

/// Catégories en cartes : deux rangées au plus, sinon (et sur téléphone) une seule qui défile.
class CategoryCards extends StatelessWidget {
  const CategoryCards({super.key, required this.options, required this.value, required this.onPick});

  final List<CategoryChoice> options;
  final String? value;
  final ValueChanged<String?> onPick;

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    final cards = [for (final o in options) _CategoryCard(option: o, selected: o.key == value, small: phone, onTap: () => onPick(o.key))];
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final n = ((box.maxWidth + gap) / (176 + gap)).floor().clamp(1, 8);
        if (phone || cards.length > 2 * n) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                for (final (i, c) in cards.indexed) ...[if (i > 0) const SizedBox(width: gap), c],
              ],
            ),
          );
        }
        final width = (box.maxWidth - gap * (n - 1)) / n;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final c in cards) SizedBox(width: width - .01, child: c)],
        );
      },
    );
  }
}

/// Catégories qui suivent le défilement : une colonne ([axis] vertical) ou une bande. La catégorie en cours reste toujours visible.
class CategoryRail extends StatefulWidget {
  const CategoryRail({super.key, required this.options, required this.value, required this.onPick, this.axis = Axis.vertical, this.narrow = false, this.slim = false});

  final List<CategoryChoice> options;
  final String? value;
  final ValueChanged<String?> onPick;
  final Axis axis;

  /// Le nom seul, sur une ligne basse
  final bool slim;

  /// Colonne étroite (tablette) : le dessin au-dessus du nom.
  final bool narrow;

  @override
  State<CategoryRail> createState() => _CategoryRailState();
}

class _CategoryRailState extends State<CategoryRail> {
  final _scroll = ScrollController();
  final _current = GlobalKey();

  @override
  void didUpdateWidget(CategoryRail old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Seule la bande bouge : Scrollable.ensureVisible ferait aussi défiler les articles.
  void _show() {
    final box = _current.currentContext?.findRenderObject();
    if (!mounted || box == null || !_scroll.hasClients) return;
    final still = MediaQuery.disableAnimationsOf(context);
    _scroll.position.ensureVisible(box, alignment: .5, duration: still ? Duration.zero : const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final column = widget.axis == Axis.vertical;
    final cards = [
      for (final (i, o) in widget.options.indexed) ...[
        if (i > 0) SizedBox.square(dimension: column ? 8 : 10),
        KeyedSubtree(
          key: o.key == widget.value ? _current : null,
          child: _CategoryCard(option: o, selected: o.key == widget.value, small: !column, slim: widget.slim, stacked: !column || widget.narrow, counted: column, onTap: () => widget.onPick(o.key)),
        ),
      ],
    ];
    return SingleChildScrollView(
      controller: _scroll,
      scrollDirection: widget.axis,
      clipBehavior: column ? Clip.hardEdge : Clip.none,
      // Place pour l'ombre des cartes
      padding: column ? const EdgeInsets.fromLTRB(4, 4, 4, 12) : EdgeInsets.zero,
      child: column ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cards) : Row(children: cards),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.option, required this.selected, required this.small, required this.onTap, this.stacked = false, this.counted = true, this.slim = false});

  /// Le nom seul
  final bool slim;

  final CategoryChoice option;
  final bool selected;
  final bool small;

  /// Dessin au-dessus du nom
  final bool stacked;

  /// Nombre d'articles sous le nom
  final bool counted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final ink = selected ? Colors.white : p.ink;
    final icon = option.key == null ? Symbols.restaurant_menu_rounded : ArticleImage.illustration(option.key!, null).$1;
    final side = small ? 34.0 : 42.0;
    final hue = selected ? Palette.yellow : (p.isDark ? p.ink : Palette.blue);
    final picture = stacked
        ? Icon(icon, size: 26, fill: 1, color: hue)
        : Container(
            width: side,
            height: side,
            decoration: BoxDecoration(color: selected ? const Color(0x26FFFFFF) : p.surfaceAlt, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: small ? 20 : 24, fill: 1, color: hue),
          );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? Palette.blue : p.surface,
        elevation: p.isDark ? 0 : Shadows.card,
        shadowColor: p.shadow.withValues(alpha: 0.28),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.field),
          side: BorderSide(color: selected ? Palette.blue : p.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: slim
              ? Container(
                  height: 44,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(option.label, maxLines: 1, style: Txt.strong.copyWith(fontSize: 14, height: 1.15, color: ink)),
                )
              : stacked
              ? Container(
                  constraints: small ? const BoxConstraints(minWidth: 78, maxWidth: 112) : null,
                  padding: EdgeInsets.fromLTRB(small ? 10 : 6, small ? 8 : 12, small ? 10 : 6, small ? 8 : 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      picture,
                      const SizedBox(height: 4),
                      Text(
                        option.label,
                        maxLines: small ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Txt.strong.copyWith(fontSize: 14, height: 1.15, color: ink),
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(small ? 8 : 10, small ? 7 : 10, 12, small ? 7 : 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      picture,
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              option.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Txt.strong.copyWith(fontSize: 15, height: 1.25, color: ink),
                            ),
                            if (counted)
                              Text(
                                option.count == 1 ? tr('1 article') : tr('{0} articles', [option.count]),
                                maxLines: 1,
                                style: Txt.muted.copyWith(height: 1.25, color: selected ? const Color(0xFFDCE6FB) : null),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// Nom d'une catégorie, posé comme une touche au début de ses articles : le repère bleu qui les fait retrouver.
class CategoryKey extends StatelessWidget {
  const CategoryKey({super.key, required this.category, required this.label});

  final String category;
  final String label;

  /// Coupé à l'espace le plus proche du milieu : « Boissons / fraîches ».
  static String _lines(String text) {
    final gaps = [for (final m in ' '.allMatches(text)) m.start];
    if (gaps.isEmpty || text.length < 9) return text;
    final at = gaps.reduce((a, b) => (a - text.length / 2).abs() <= (b - text.length / 2).abs() ? a : b);
    return '${text.substring(0, at)}\n${text.substring(at + 1)}';
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      header: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        decoration: BoxDecoration(color: p.isDark ? p.surfaceAlt : Palette.blue, borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(ArticleImage.illustration(category, null).$1, size: 28, fill: 1, color: Palette.yellow),
            const SizedBox(height: 4),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(_lines(label), textAlign: TextAlign.center, style: Txt.strong.copyWith(fontSize: 14, height: 1.15, color: Colors.white)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Article indisponible : grisé, sans couleur. [out] faux : tel quel.
class Greyed extends StatelessWidget {
  const Greyed({super.key, required this.out, required this.child});

  final bool out;
  final Widget child;

  static const _grey = ColorFilter.matrix([.2126, .7152, .0722, 0, 0, .2126, .7152, .0722, 0, 0, .2126, .7152, .0722, 0, 0, 0, 0, 0, 1, 0]);

  @override
  Widget build(BuildContext context) => out ? Opacity(opacity: .5, child: ColorFiltered(colorFilter: _grey, child: child)) : child;
}

/// Un article à vendre ou à compter : photo ronde, nom, prix. Toute la carte ajoute 1. Dès qu'il est choisi, son nombre s'affiche
/// en jaune dans un coin et le « moins » dans l'autre.
class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.article, required this.count, required this.onAdd, required this.onRemove, this.min = 0, this.sub, this.showPrice = true, this.last = false, this.dense = false});

  final Json article;
  final int count;

  /// On ne descend pas plus bas (déjà encaissés)
  final int min;

  /// Précision sous le nom, sur grand écran seulement
  final String? sub;
  final bool showPrice;

  /// Touche de caisse : petite photo, nom sur trois lignes, pour voir le plus d'articles à la fois
  final bool dense;

  /// Dernier article touché
  final bool last;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  static bool compact(BuildContext context) => MediaQuery.sizeOf(context).width < Breakpoints.tablet;

  /// Hauteur d'une carte, la même pour toute la grille ; plus haute quand l'écran agrandit les textes.
  static double heightOf(BuildContext context, {bool sub = false}) {
    final small = compact(context);
    final text = MediaQuery.textScalerOf(context).scale(small ? 86 : 76) + (sub && !small ? 18 : 0);
    return _photoSize(small) + text + (small ? 26 : 32);
  }

  static double _photoSize(bool small) => small ? 58 : 72;

  /// Largeur la plus petite sur grand écran.
  static const minWidth = 136.0;

  /// Touches de caisse : hauteur, largeur la plus petite, et nombre par ligne sur téléphone.
  static double denseHeight(BuildContext context) => 40 + MediaQuery.textScalerOf(context).scale(12.5) * 4.1;
  static const denseWidth = 92.0;
  static int densePerRow(double width) => width < 340 ? 3 : 4;

  /// Articles par ligne sur téléphone.
  static int perRow(double width) => width < 320 ? 2 : 3;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final small = compact(context);
    final name = article['name'] as String;
    final on = count > 0;
    final out = article['unavailable'] == true;
    final sub = small ? null : this.sub;
    final size = dense ? 28.0 : _photoSize(small);
    return Material(
      color: last ? Color.alphaBlend(p.primarySoft.withValues(alpha: .45), p.surface) : p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(dense ? 12 : 14),
        side: BorderSide(color: on ? p.primary : p.border, width: on ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              button: true,
              label: [tr('{0}, ajouter 1, {1}', [name, count]), if (out) tr('Indisponible')].join(', '),
              excludeSemantics: true,
              onTap: onAdd,
              child: InkWell(
                excludeFromSemantics: true,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onAdd();
                },
                child: Padding(
                  padding: dense ? const EdgeInsets.fromLTRB(4, 6, 4, 4) : EdgeInsets.fromLTRB(6, small ? 10 : 12, 6, 8),
                  child: Column(
                    children: [
                      ClipOval(child: SizedBox.square(dimension: size, child: _photo(context, name, out, size))),
                      SizedBox(height: dense ? 2 : 6),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                name,
                                maxLines: dense ? 3 : 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: Txt.strong.copyWith(fontSize: dense ? _denseFont(name) : (small ? 13.5 : 15), height: dense ? 1.08 : 1.15, color: out ? p.inkMuted : null),
                              ),
                            ),
                            if (sub != null) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.muted.copyWith(fontSize: 13, height: 1.2)),
                            if (!dense) const SizedBox(height: 2),
                            if (out && !on)
                              SizedBox(
                                height: dense ? 15 : 20,
                                child: FittedBox(fit: BoxFit.scaleDown, child: Tag(tr('Indisponible'))),
                              )
                            else if (showPrice)
                              _money(small, dense),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (on) ...[
            PositionedDirectional(
              top: dense ? 4 : 6,
              end: dense ? 4 : 6,
              child: ExcludeSemantics(
                child: IgnorePointer(
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 26),
                    height: 26,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: Palette.yellow, borderRadius: BorderRadius.circular(13)),
                    child: Text('$count', style: TypeScale.plex(14, weight: FontWeight.w700).copyWith(color: Palette.onYellow, height: 1)),
                  ),
                ),
              ),
            ),
            PositionedDirectional(top: 0, start: 0, child: _Minus(name: name, dense: dense, onRemove: count > min ? onRemove : null)),
          ],
        ],
      ),
    );
  }

  /// Un nom ou un mot long rétrécit au lieu d'être coupé.
  static double _denseFont(String name) => name.length > 22 ? 10.5 : (name.split(RegExp(r'[\s-]')).any((w) => w.length > 10) ? 11 : 12.5);

  Widget _photo(BuildContext context, String name, bool out, double size) => ExcludeSemantics(
    child: Greyed(
      out: out,
      child: ArticleImage(
        articleId: article['id'] as int,
        name: name,
        category: article['category'] as String?,
        hasPhoto: article['hasPhoto'] == true,
        iconSize: dense ? 20 : 26,
        decodeHeight: size,
      ),
    ),
  );

  Widget _money(bool small, bool dense) {
    final price = priceNow(article), usual = article['salePrice'] as int? ?? 0;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Amount(price, size: dense ? 12.5 : (small ? 14 : 16), color: Palette.current.isDark ? Palette.current.primary : Palette.blue),
          if (article['soldByWeight'] == true) Text('/kg', style: Txt.muted),
          // Prix de l'heure : l'habituel reste lisible, barré s'il baisse
          if (price < usual) ...[const SizedBox(width: 6), Text(dt(usual), style: Txt.muted.copyWith(decoration: TextDecoration.lineThrough))],
        ],
      ),
    );
  }
}

/// Le « moins » d'un article choisi, dans le coin de sa carte.
class _Minus extends StatelessWidget {
  const _Minus({required this.name, required this.onRemove, this.dense = false});

  final bool dense;

  final String name;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      button: true,
      enabled: onRemove != null,
      label: '$name, ${tr('enlever 1')}',
      excludeSemantics: true,
      onTap: onRemove,
      child: InkWell(
        // Au minimum, un appui ici n'ajoute rien non plus
        onTap: onRemove ?? () {},
        customBorder: const CircleBorder(),
        child: SizedBox.square(
          dimension: dense ? 36 : 42,
          child: Center(
            child: Container(
              width: dense ? 26 : 28,
              height: dense ? 26 : 28,
              decoration: BoxDecoration(color: p.primary.withValues(alpha: onRemove == null ? .4 : 1), shape: BoxShape.circle),
              child: Icon(Symbols.remove_rounded, size: 20, color: p.onPrimary),
            ),
          ),
        ),
      ),
    );
  }
}
