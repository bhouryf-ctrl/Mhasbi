import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import 'band.dart';
import 'kit.dart';
import 'bento.dart' show EqualRow;
import 'tokens.dart';

/// Bloc bleu nuit d'une page : le grand chiffre et sa courbe.
class NightHero extends StatelessWidget {
  const NightHero({super.key, required this.child, this.last = true});

  final Widget child;

  /// Faux : un autre bloc bleu nuit suit.
  final bool last;

  /// Espace entre le bandeau et le premier bloc d'une page.
  static double gap(BuildContext context) => MediaQuery.sizeOf(context).width >= Breakpoints.tablet ? Space.l : Space.m;

  @override
  Widget build(BuildContext context) => Container(
    margin: EdgeInsets.only(bottom: last ? 0 : Space.s),
    padding: EdgeInsets.all(MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? Space.l : Space.m),
    decoration: BoxDecoration(gradient: Palette.nightGradient, borderRadius: BorderRadius.circular(Radii.hero)),
    child: Material(
      type: MaterialType.transparency,
      child: Theme(
        data: PageBand.theme(context),
        child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: child),
      ),
    ),
  );
}

/// Le grand chiffre d'un bloc bleu nuit : ce que c'est, le montant, une précision.
class NightFigure extends StatelessWidget {
  const NightFigure({super.key, required this.label, this.money, this.value, this.unit, this.note});

  final String label;

  /// Montant en millimes.
  final int? money;
  final String? value;
  final String? unit;
  final String? note;

  static const soft = Color(0xFFD3DEF5);

  static Widget _figure(String number, String? unit) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(text: number, style: TypeScale.plex(46, weight: FontWeight.w700).copyWith(color: Colors.white, height: 1.1)),
          if (unit != null) TextSpan(text: '\u00a0$unit', style: TypeScale.plex(20).copyWith(color: soft)),
        ],
      ),
      maxLines: 1,
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: TypeScale.plex(15).copyWith(color: soft)),
      const SizedBox(height: Space.xxs),
      if (money != null)
        CountUp(
          value: money!,
          builder: (_, v) => _figure(decimal((v / 1000).round(), digits: 0).replaceAll(' ', '\u00a0'), currency),
        )
      else
        _figure(value ?? '', unit),
      if (note != null)
        Padding(
          padding: const EdgeInsets.only(top: Space.xxs),
          child: Text(note!, style: TypeScale.plex(15).copyWith(color: soft)),
        ),
    ],
  );
}

/// Choix d'une vue, en haut d'une page : la vue ouverte est bleue.
class ViewTabs<T> extends StatelessWidget {
  const ViewTabs({super.key, required this.items, required this.selected, required this.onSelect});

  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
        ),
        child: Row(
          children: [
            for (final (value, label) in items)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: value == selected,
                  child: Material(
                    color: value == selected ? Palette.blue : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => onSelect(value),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 40),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TypeScale.plex(15, weight: FontWeight.w600).copyWith(color: value == selected ? Colors.white : p.inkSecondary),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Les chiffres clés d'une page, côte à côte, sur fonds pâles bleus et jaunes.
class BlueTiles extends StatelessWidget {
  const BlueTiles({super.key, required this.tiles, this.first = 0});

  final List<({IconData icon, String label, String value, String? note, VoidCallback? onTap})> tiles;

  /// Rang de couleur du premier chiffre.
  final int first;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 640 ? tiles.length : 2;
      final gap = box.maxWidth >= 640 ? Space.m : Space.s;
      return Column(
        children: [
          for (var i = 0; i < tiles.length; i += columns) ...[
            if (i > 0) SizedBox(height: gap),
            EqualRow(
              columns: columns,
              gap: gap,
              spans: [for (var j = i; j < tiles.length && j < i + columns; j++) 1],
              children: [
                for (var j = i; j < tiles.length && j < i + columns; j++)
                  HueScope(
                    index: j + first,
                    child: CardBox(
                      color: IconDisc.tint(j + first),
                      padding: EdgeInsets.all(TypeScale.phone ? Space.s : Space.m),
                      onTap: tiles[j].onTap,
                      child: FigureBlock(icon: tiles[j].icon, label: tiles[j].label, value: tiles[j].value, note: tiles[j].note),
                    ),
                  ),
              ],
            ),
          ],
        ],
      );
    },
  );
}
