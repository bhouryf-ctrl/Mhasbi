import 'package:material_ui/material_ui.dart';

import 'band.dart';
import 'layout.dart';
import 'tokens.dart';

/// Raccourcis d'un tableau de bord, dans le bandeau : une grande tuile safran pour le principal
/// ([BandAction.primary], sinon le premier), les autres en bleus autour. Tous restent visibles.
class BandTiles extends StatelessWidget {
  const BandTiles({super.key, required this.actions});

  final List<BandAction> actions;

  static const _gap = 8.0;
  static const _light = Color(0xFFFFFFFF);
  static const _ink = Color(0xFF1D2A4F);
  static const _onGold = Color(0xFF1F1B16);

  /// Fond et encre des petites tuiles, dans l'ordre ; les bleus sont ceux des blocs de chiffres.
  static const _blues = [(Color(0xFF2F55B8), _light), (Color(0xFF3E68D0), _light), (Color(0xFFDCE6FB), _ink), (Color(0xFF2F55B8), _light)];
  static const _quiet = (Color(0xFF2A3A69), _light);

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final lead = actions.where((a) => a.primary).firstOrNull ?? actions.first;
    final rest = [
      for (final a in actions)
        if (!identical(a, lead)) a,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        // Assez large : toutes les tuiles sur une ligne
        if (box.maxWidth >= 96.0 * (rest.length + 2) && box.maxWidth >= 480) {
          return _row([(2, _lead(lead)), for (final (i, a) in rest.indexed) (1, _small(a, i < 4 ? _blues[i] : _quiet))], height: 84);
        }
        final near = rest.take(4).toList(), far = rest.skip(4).toList();
        // Les suivantes, plus discrètes, en lignes de même longueur ou presque
        final lines = (far.length / 4).ceil(), size = lines == 0 ? 0 : (far.length / lines).ceil();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (near.length < 2)
              _row([(5, _lead(lead)), for (final a in near) (4, _small(a, _blues[0]))], height: 84)
            else
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: near.length == 2 ? 10 : 5, child: _lead(lead)),
                    const SizedBox(width: _gap),
                    Expanded(
                      flex: 8,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < near.length; i += near.length == 2 ? 1 : 2) ...[
                            if (i > 0) const SizedBox(height: _gap),
                            Expanded(
                              child: _row([
                                for (var j = i; j < near.length && j < i + (near.length == 2 ? 1 : 2); j++) (1, _small(near[j], _blues[j])),
                              ], height: 74),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            for (var i = 0; i < far.length; i += size) ...[
              const SizedBox(height: _gap),
              _row([for (final a in far.skip(i).take(size)) (1, _far(a))], height: 60),
            ],
          ],
        );
      },
    );
  }

  static Widget _row(List<(int, Widget)> tiles, {required double height}) => IntrinsicHeight(
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, (flex, tile)) in tiles.indexed) ...[if (i > 0) const SizedBox(width: _gap), Expanded(flex: flex, child: tile)],
        ],
      ),
    ),
  );

  static Widget _tile(BandAction a, Color back, Color ink, {required double radius, required EdgeInsets padding, required Widget child}) {
    final tile = Semantics(
      button: true,
      enabled: a.onTap != null,
      child: Material(
        color: back,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: a.onTap,
          overlayColor: WidgetStatePropertyAll(ink.withValues(alpha: 0.12)),
          child: Opacity(
            opacity: a.onTap == null ? 0.6 : 1,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
    return a.guideId == null ? tile : GuideTarget(a.guideId!, child: tile);
  }

  static Widget _lead(BandAction a) => _tile(
    a,
    Palette.current.accent,
    _onGold,
    radius: 18,
    padding: const EdgeInsets.all(13),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Icon(a.icon, size: 28, color: _onGold),
        const SizedBox(height: 6),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Label(a.label, size: 17, weight: FontWeight.w700, color: _onGold),
            if (a.sub != null) Text(a.sub!, style: TypeScale.plex(13).copyWith(color: _onGold, height: 1.25)),
          ],
        ),
      ],
    ),
  );

  static Widget _small(BandAction a, (Color, Color) colors) => _tile(
    a,
    colors.$1,
    colors.$2,
    radius: 18,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Icon(a.icon, size: 22, color: colors.$2),
        const SizedBox(height: 4),
        _Label(a.label, size: 14, color: colors.$2),
      ],
    ),
  );

  static Widget _far(BandAction a) => _tile(
    a,
    _quiet.$1,
    _quiet.$2,
    radius: 14,
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(a.icon, size: 20, color: const Color(0xFFA9C0F5)),
        const SizedBox(height: 3),
        _Label(a.label, size: 13, color: _light, center: true),
      ],
    ),
  );
}

/// Nom d'une tuile, sur deux lignes quand il est long ; un mot trop large rapetisse au lieu d'être coupé.
class _Label extends StatelessWidget {
  const _Label(this.text, {required this.size, required this.color, this.weight = FontWeight.w600, this.center = false});

  final String text;
  final double size;
  final Color color;
  final FontWeight weight;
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
      style: TypeScale.plex(size, weight: weight).copyWith(color: color, height: 1.15),
    ),
  );
}
