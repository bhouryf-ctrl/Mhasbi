import 'package:material_ui/material_ui.dart';

import 'band.dart';
import 'layout.dart';
import 'tokens.dart';

/// Raccourcis d'un tableau de bord, sous le titre : le principal ([BandAction.primary], sinon le premier) en jaune, puis les bleus.
/// Assez large : une carte blanche par raccourci ; téléphone : un grand carré de couleur et son nom dessous. Tous restent visibles.
class BandTiles extends StatelessWidget {
  const BandTiles({super.key, required this.actions});

  final List<BandAction> actions;

  /// Fond et icône, dans l'ordre.
  static const _hues = [
    (Palette.yellow, Palette.onYellow),
    (Palette.blue, Color(0xFFFFFFFF)),
    (Color(0xFF1F3A5F), Palette.yellow),
    (Palette.blueMid, Color(0xFFFFFFFF)),
    (Palette.blue, Color(0xFFFFFFFF)),
    (Color(0xFF1F3A5F), Color(0xFFFFFFFF)),
  ];

  static (Color, Color) _hue(int i) => i == 0 ? _hues[0] : _hues[(i - 1) % (_hues.length - 1) + 1];

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final lead = actions.where((a) => a.primary).firstOrNull ?? actions.first;
    final all = [
      lead,
      for (final a in actions)
        if (!identical(a, lead)) a,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final cards = box.maxWidth >= 560;
        // Des lignes de même longueur, ou presque
        final most = cards ? (box.maxWidth ~/ 148).clamp(1, 8) : (box.maxWidth < 300 ? 4 : 5);
        final lines = (all.length / most).ceil(), size = (all.length / lines).ceil();
        final gap = cards ? Space.s : 6.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < all.length; i += size) ...[
              if (i > 0) const SizedBox(height: Space.s),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + size; j++) ...[
                      if (j > i) SizedBox(width: gap),
                      Expanded(child: j < all.length ? (cards ? _card(all[j], _hue(j)) : _square(all[j], _hue(j))) : const SizedBox.shrink()),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  static Widget _tap(BandAction a, {required Color back, required BorderSide side, required double radius, required Widget child}) {
    final tile = Semantics(
      button: true,
      enabled: a.onTap != null,
      child: Material(
        color: back,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: side),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: a.onTap,
          child: Opacity(opacity: a.onTap == null ? 0.6 : 1, child: child),
        ),
      ),
    );
    return a.guideId == null ? tile : GuideTarget(a.guideId!, child: tile);
  }

  static Widget _icon(BandAction a, (Color, Color) hue, double size) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: hue.$1, borderRadius: BorderRadius.circular(size * .28)),
    child: Icon(a.icon, size: size * .54, fill: 1, color: hue.$2),
  );

  static Widget _card(BandAction a, (Color, Color) hue) {
    final p = Palette.current;
    return _tap(
      a,
      back: p.surface,
      side: BorderSide(color: p.border),
      radius: 14,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            _icon(a, hue, 38),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Label(a.label, size: 14, color: p.ink),
                  if (a.sub != null) Text(a.sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.plex(12).copyWith(color: p.inkSecondary, height: 1.25)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _square(BandAction a, (Color, Color) hue) => _tap(
    a,
    back: Colors.transparent,
    side: BorderSide.none,
    radius: 14,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        children: [
          _icon(a, hue, 52),
          const SizedBox(height: 6),
          _Label(a.label, size: 13, color: Palette.current.ink, center: true),
        ],
      ),
    ),
  );
}

/// Nom d'une tuile, sur deux lignes quand il est long ; un mot trop large rapetisse au lieu d'être coupé.
class _Label extends StatelessWidget {
  const _Label(this.text, {required this.size, required this.color, this.center = false});

  final String text;
  final double size;
  final Color color;
  final bool center;

  /// Coupe un nom long à l'espace le plus proche de son milieu.
  static String lines(String text) {
    if (text.length < 13 || !text.contains(' ')) return text;
    var best = -1;
    for (var i = text.indexOf(' '); i >= 0; i = text.indexOf(' ', i + 1)) {
      if (best < 0 || (i - text.length / 2).abs() < (best - text.length / 2).abs()) best = i;
    }
    return text.replaceRange(best, best + 1, '\n');
  }

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: center ? Alignment.center : AlignmentDirectional.centerStart,
    child: Text(
      lines(text),
      semanticsLabel: text,
      textAlign: center ? TextAlign.center : TextAlign.start,
      style: TypeScale.plex(size, weight: FontWeight.w600).copyWith(color: color, height: 1.15),
    ),
  );
}
