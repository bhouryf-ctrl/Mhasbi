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
  const CategoryRail({super.key, required this.options, required this.value, required this.onPick, this.axis = Axis.vertical, this.narrow = false});

  final List<CategoryChoice> options;
  final String? value;
  final ValueChanged<String?> onPick;
  final Axis axis;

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
          child: _CategoryCard(option: o, selected: o.key == widget.value, small: !column, stacked: column && widget.narrow, counted: column, onTap: () => widget.onPick(o.key)),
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
  const _CategoryCard({required this.option, required this.selected, required this.small, required this.onTap, this.stacked = false, this.counted = true});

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
    final ink = selected ? p.onPrimary : p.ink;
    final icon = option.key == null ? Symbols.restaurant_menu_rounded : ArticleImage.illustration(option.key!, null).$1;
    final side = small ? 34.0 : 42.0;
    final picture = Container(
      width: side,
      height: side,
      decoration: BoxDecoration(color: selected ? p.onPrimary : p.surfaceAlt, borderRadius: BorderRadius.circular(10)),
      child: Icon(icon, size: small ? 20 : 24, color: p.isDark ? (selected ? p.primary : p.ink) : p.primary),
    );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? p.primary : p.surface,
        elevation: p.isDark ? 0 : Shadows.card,
        shadowColor: p.shadow.withValues(alpha: 0.28),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.field),
          side: BorderSide(color: selected ? p.primary : p.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: stacked
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
                  child: Column(
                    children: [
                      picture,
                      const SizedBox(height: 6),
                      Text(
                        option.label,
                        maxLines: 2,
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
                                style: Txt.muted.copyWith(height: 1.25, color: selected ? p.onPrimary.withValues(alpha: .85) : null),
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

/// Article indisponible : grisé, sans couleur. [out] faux : tel quel.
class Greyed extends StatelessWidget {
  const Greyed({super.key, required this.out, required this.child});

  final bool out;
  final Widget child;

  static const _grey = ColorFilter.matrix([.2126, .7152, .0722, 0, 0, .2126, .7152, .0722, 0, 0, .2126, .7152, .0722, 0, 0, 0, 0, 0, 1, 0]);

  @override
  Widget build(BuildContext context) => out ? Opacity(opacity: .5, child: ColorFiltered(colorFilter: _grey, child: child)) : child;
}

/// Un article à vendre ou à compter. Toute la carte ajoute 1 ; « moins » enlève 1.
class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.article, required this.count, required this.onAdd, required this.onRemove, this.min = 0, this.sub, this.showPrice = true, this.last = false});

  final Json article;
  final int count;

  /// On ne descend pas plus bas (déjà encaissés)
  final int min;
  final String? sub;
  final bool showPrice;

  /// Dernier article touché
  final bool last;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  static bool compact(BuildContext context) => MediaQuery.sizeOf(context).width < Breakpoints.tablet;

  /// Hauteur d'une carte, la même pour toute la grille.
  static double heightOf(BuildContext context) => compact(context) ? 130 : 150;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final small = compact(context);
    final name = article['name'] as String;
    final price = priceNow(article), usual = article['salePrice'] as int? ?? 0;
    final byWeight = article['soldByWeight'] == true;
    final on = count > 0;
    final out = article['unavailable'] == true;
    final money = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Amount(price, size: small ? 17 : 22),
          if (byWeight) Text('/kg', style: Txt.muted),
          // Prix de l'heure : l'habituel reste lisible, barré s'il baisse
          if (price < usual) ...[const SizedBox(width: 6), Text(dt(usual), style: Txt.muted.copyWith(decoration: TextDecoration.lineThrough))],
        ],
      ),
    );
    return Material(
      color: last ? Color.alphaBlend(p.primarySoft.withValues(alpha: .45), p.surface) : p.surface,
      elevation: p.isDark ? 0 : (on ? 4 : Shadows.card),
      shadowColor: p.shadow.withValues(alpha: 0.28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: on ? p.primary : p.border, width: on ? 1.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        excludeFromSemantics: true,
        onTap: () {
          HapticFeedback.selectionClick();
          onAdd();
        },
        child: Padding(
          padding: EdgeInsets.all(small ? 9 : 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  label: [tr('{0}, ajouter 1, {1}', [name, count]), if (out) tr('Indisponible')].join(', '),
                  excludeSemantics: true,
                  onTap: onAdd,
                  child: Greyed(
                    out: out,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox.square(
                            dimension: small ? 52 : 70,
                            child: ArticleImage(articleId: article['id'] as int, name: name, category: article['category'] as String?, hasPhoto: article['hasPhoto'] == true, iconSize: small ? 24 : 30),
                          ),
                        ),
                        SizedBox(width: small ? 8 : 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Flexible(
                                child: Text(
                                  name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Txt.strong.copyWith(fontSize: small ? 15 : 17, height: 1.2),
                                ),
                              ),
                              if (small && showPrice)
                                Padding(padding: const EdgeInsets.only(top: 2), child: money)
                              else if (!small && sub != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.muted),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  if (!small || !out || on) Expanded(child: !small && showPrice ? ExcludeSemantics(child: Greyed(out: out, child: money)) : const SizedBox.shrink()),
                  const SizedBox(width: 6),
                  // Rien sur le ticket : la mention prend la place des boutons, la carte reste touchable
                  if (out && !on)
                    Flexible(
                      child: SizedBox(
                        height: 44,
                        child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Tag(tr('Indisponible'))),
                      ),
                    )
                  else
                    _Steps(name: name, count: count, min: min, onAdd: onAdd, onRemove: onRemove),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Moins, le nombre, plus : deux ronds de 44 px sur une piste grise.
class _Steps extends StatelessWidget {
  const _Steps({required this.name, required this.count, required this.min, required this.onAdd, required this.onRemove});

  final String name;
  final int count;
  final int min;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final on = count > 0;
    Widget round(IconData icon, bool plus, VoidCallback? tap) => SizedBox.square(
      dimension: 44,
      child: Center(
        child: Material(
          color: plus && on ? p.primary : p.field,
          shape: CircleBorder(side: BorderSide(color: plus && on ? p.primary : p.border)),
          clipBehavior: Clip.antiAlias,
          child: InkResponse(
            onTap: tap,
            containedInkWell: true,
            child: SizedBox.square(dimension: 38, child: Icon(icon, size: 21, color: tap == null ? p.inkMuted.withValues(alpha: .45) : (plus && on ? p.onPrimary : (p.isDark ? p.ink : p.primary)))),
          ),
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(22)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            enabled: count > min,
            label: '$name, ${tr('enlever 1')}',
            excludeSemantics: true,
            onTap: count > min ? onRemove : null,
            child: round(Symbols.remove_rounded, false, count > min ? onRemove : null),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 24),
            child: ExcludeSemantics(
              child: Text(
                '$count',
                textAlign: TextAlign.center,
                style: Txt.strong.copyWith(height: 1.1, color: on ? null : p.inkSecondary, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
              ),
            ),
          ),
          ExcludeSemantics(child: round(Symbols.add_rounded, true, onAdd)),
        ],
      ),
    );
  }
}
