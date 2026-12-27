import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import 'band.dart';
import 'kit.dart';
import 'bento.dart' show EqualRow;
import 'tokens.dart';

/// Suite du bandeau bleu nuit dans la page : le grand chiffre et sa courbe.
/// Téléphone et tablette : toute la largeur, collée au bandeau ; ordinateur : un bloc arrondi.
class NightHero extends StatelessWidget {
  const NightHero({super.key, required this.child, this.above = 0, this.last = true});

  final Widget child;

  /// Hauteur vide entre ce bloc et le bleu nuit d'au-dessus, à recouvrir.
  final double above;

  /// Faux : un autre bloc bleu nuit suit.
  final bool last;

  /// Espace entre le bandeau et le premier bloc d'une page.
  static double gap(BuildContext context) => MediaQuery.sizeOf(context).width >= Breakpoints.tablet ? Space.l : Space.m;

  static bool _block(BuildContext context) => MediaQuery.sizeOf(context).width >= Breakpoints.desktop;

  @override
  Widget build(BuildContext context) {
    final color = Palette.current.hero;
    final content = Theme(
      data: PageBand.theme(context),
      child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: child),
    );
    if (_block(context)) {
      return Container(
        margin: EdgeInsets.only(bottom: last ? 0 : Space.s),
        padding: const EdgeInsets.all(Space.l),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(Radii.hero)),
        child: Material(type: MaterialType.transparency, child: content),
      );
    }
    return CustomPaint(
      painter: _Bleed(color, above),
      child: Padding(
        padding: EdgeInsets.only(bottom: last ? Space.l : 0),
        child: Material(type: MaterialType.transparency, child: content),
      ),
    );
  }
}

/// Peint jusqu'aux bords de l'écran : la page qui défile coupe ce qui dépasse.
class _Bleed extends CustomPainter {
  const _Bleed(this.color, this.above);

  final Color color;
  final double above;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(Rect.fromLTRB(-2000, -above - 1, size.width + 2000, size.height), Paint()..color = color);

  @override
  bool shouldRepaint(_Bleed old) => old.color != color || old.above != above;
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

  static const soft = Color(0xFFC5CFE6);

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

/// Choix d'une vue sur le bleu nuit : la vue ouverte est blanche.
class NightTabs<T> extends StatelessWidget {
  const NightTabs({super.key, required this.items, required this.selected, required this.onSelect});

  final List<(T, String)> items;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 520),
    child: Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0x1FFFFFFF), borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          for (final (value, label) in items)
            Expanded(
              child: Semantics(
                button: true,
                selected: value == selected,
                child: Material(
                  color: value == selected ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onSelect(value),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TypeScale.plex(15, weight: value == selected ? FontWeight.w600 : FontWeight.w500).copyWith(color: value == selected ? const Color(0xFF14203F) : const Color(0xFFD9E0F0)),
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

/// Les chiffres clés sous un bloc bleu nuit, côte à côte : le premier en bleu, les autres en bleu clair.
class BlueTiles extends StatelessWidget {
  const BlueTiles({super.key, required this.tiles});

  final List<({IconData icon, String label, String value, String? note, VoidCallback? onTap})> tiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 640 ? tiles.length : 2;
      return Column(
        children: [
          for (var i = 0; i < tiles.length; i += columns) ...[
            if (i > 0) const SizedBox(height: Space.s),
            EqualRow(
              columns: columns,
              gap: Space.s,
              spans: [for (var j = i; j < tiles.length && j < i + columns; j++) 1],
              children: [for (var j = i; j < tiles.length && j < i + columns; j++) _tile(tiles[j], j == 0)],
            ),
          ],
        ],
      );
    },
  );

  static Widget _tile(({IconData icon, String label, String value, String? note, VoidCallback? onTap}) t, bool strong) {
    final dark = Palette.current.isDark;
    final back = strong ? const Color(0xFF2F55B8) : (dark ? Palette.current.primarySoft : const Color(0xFFDCE6FB));
    final ink = strong || dark ? Colors.white : const Color(0xFF14203F);
    final small = strong ? const Color(0xFFE4EBFB) : (dark ? const Color(0xFFC5CFE6) : const Color(0xFF33436B));
    return Material(
      color: back,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: t.onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(t.icon, size: 22, fill: 1, color: strong ? Colors.white : (dark ? Colors.white : const Color(0xFF2F55B8))),
              const SizedBox(height: Space.xs),
              Text(t.label, style: TypeScale.plex(14).copyWith(color: small, height: 1.25)),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(t.value, maxLines: 1, style: TypeScale.plex(20, weight: FontWeight.w700).copyWith(color: ink, fontFeatures: const [FontFeature.tabularFigures()])),
              ),
              if (t.note != null) Text(t.note!, style: TypeScale.plex(13).copyWith(color: small, height: 1.25)),
            ],
          ),
        ),
      ),
    );
  }
}
