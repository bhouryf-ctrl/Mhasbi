import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import 'kit.dart';
import 'tokens.dart';

/// Une colonne de [ListTable] : son titre, sa part de la largeur, son contenu, et la valeur qui sert au tri.
class ListColumn<T> {
  const ListColumn(this.label, {required this.cell, this.flex = 1, this.sort, this.end = false});

  final String label;
  final int flex;
  final Widget Function(T row) cell;

  /// Valeur comparée quand on touche le titre ; nulle : la colonne ne se trie pas.
  final Comparable<Object>? Function(T row)? sort;

  /// Aligné à la fin de la colonne (montants).
  final bool end;
}

/// Tableau blanc à en-tête gris : colonnes triables, une ligne par personne ou par mois, pages en bas.
/// Sur une largeur étroite il reste un tableau, avec les seules colonnes de [compact].
class ListTable<T> extends StatefulWidget {
  const ListTable({super.key, required this.rows, required this.columns, required this.compact, this.onTap, this.menu, this.pageSize = 10, this.wideFrom = 760, this.selected});

  final List<T> rows;
  final List<ListColumn<T>> columns;
  final List<ListColumn<T>> compact;
  final void Function(T row)? onTap;

  /// Bouton « ⋮ » au bout de la ligne (tableau large).
  final Widget Function(T row)? menu;
  final int pageSize;
  final double wideFrom;

  /// Ligne montrée à côté du tableau : fond bleu très pâle.
  final bool Function(T row)? selected;

  @override
  State<ListTable<T>> createState() => _ListTableState<T>();
}

class _ListTableState<T> extends State<ListTable<T>> {
  String? _by;
  bool _down = false;
  int _page = 0;

  void _sort(ListColumn<T> c) => setState(() {
    if (_by != c.label) {
      _by = c.label;
      _down = false;
    } else if (!_down) {
      _down = true;
    } else {
      _by = null;
    }
    _page = 0;
  });

  List<T> _sorted() {
    final by = [...widget.columns, ...widget.compact].where((c) => c.label == _by && c.sort != null).firstOrNull;
    if (by == null) return widget.rows;
    return [...widget.rows]..sort((a, b) {
      final x = by.sort!(a), y = by.sort!(b);
      // Les lignes sans valeur restent en bas, dans les deux sens
      if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1);
      return _down ? y.compareTo(x) : x.compareTo(y);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= widget.wideFrom;
        final columns = wide ? widget.columns : widget.compact;
        final rows = _sorted();
        final pages = math.max(1, (rows.length / widget.pageSize).ceil());
        final page = math.min(_page, pages - 1);
        final first = page * widget.pageSize;
        final shown = rows.skip(first).take(widget.pageSize).toList();
        final side = EdgeInsets.symmetric(horizontal: wide ? Space.m : Space.s);
        final menu = wide ? widget.menu : null;
        Widget line(List<Widget> cells, {Widget? last}) => Row(
          children: [
            for (final (i, c) in columns.indexed)
              Expanded(
                flex: c.flex,
                child: Padding(
                  padding: EdgeInsetsDirectional.only(end: i == columns.length - 1 ? 0 : Space.xs),
                  child: Align(alignment: c.end ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart, child: cells[i]),
                ),
              ),
            if (menu != null) SizedBox(width: 48, child: last),
          ],
        );
        return CardBox(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: p.surfaceAlt,
                child: Padding(padding: side, child: line([for (final c in columns) _head(c)])),
              ),
              for (final r in shown) ...[
                const Divider(height: 1),
                Ink(
                  color: widget.selected?.call(r) ?? false ? p.primarySoft : null,
                  child: InkWell(
                  onTap: widget.onTap == null ? null : () => widget.onTap!(r),
                  child: Padding(
                    padding: side.add(const EdgeInsets.symmetric(vertical: 10)),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 40),
                      child: line([for (final c in columns) c.cell(r)], last: menu?.call(r)),
                    ),
                  ),
                  ),
                ),
              ],
              if (pages > 1) ...[
                const Divider(height: 1),
                Padding(
                  padding: side.add(const EdgeInsets.symmetric(vertical: Space.xs)),
                  child: Row(
                    children: [
                      Expanded(child: Text(tr('{0} à {1} sur {2}', [first + 1, first + shown.length, rows.length]), style: TypeScale.small)),
                      IconButton(tooltip: tr('Page précédente'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: page == 0 ? null : () => setState(() => _page = page - 1)),
                      for (var i = 0; i < pages; i++)
                        if (pages <= 5 || (i - page).abs() <= 1 || i == 0 || i == pages - 1) _number(i, i == page),
                      IconButton(tooltip: tr('Page suivante'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: page == pages - 1 ? null : () => setState(() => _page = page + 1)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _head(ListColumn<T> c) {
    final p = Palette.current;
    final on = _by == c.label;
    final text = Text(
      c.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TypeScale.small.copyWith(color: on ? p.ink : p.inkSecondary, fontWeight: FontWeight.w600),
    );
    if (c.sort == null) return ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: Align(widthFactor: 1, alignment: AlignmentDirectional.centerStart, child: text));
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () => _sort(c),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: text),
              const SizedBox(width: 2),
              Icon(on ? (_down ? Symbols.arrow_downward_rounded : Symbols.arrow_upward_rounded) : Symbols.unfold_more_rounded, size: 16, color: on ? p.ink : p.inkSecondary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _number(int i, bool on) {
    final p = Palette.current;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        onTap: () => setState(() => _page = i),
        borderRadius: BorderRadius.circular(Radii.field),
        child: Container(
          constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: on ? p.primary : null, borderRadius: BorderRadius.circular(Radii.field)),
          child: Text(
            ltr('${i + 1}'),
            style: TypeScale.small.copyWith(color: on ? p.onPrimary : p.inkSecondary, fontWeight: on ? FontWeight.w600 : null),
          ),
        ),
      ),
    );
  }
}
