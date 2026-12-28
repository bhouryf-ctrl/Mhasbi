import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import 'tokens.dart';

/// Une journée du calendrier des ventes.
typedef HeatDay = ({String key, String label, int value, String amount, String spoken});

/// Des journées en cases : plus la case est foncée, plus la journée a vendu ; la meilleure est en jaune.
/// Avec [heads], les cases se rangent en semaines sous les noms des jours.
class HeatCalendar extends StatelessWidget {
  const HeatCalendar({super.key, required this.days, required this.onTap, this.selected, this.running, this.heads, this.lead = 0, this.columns = 7});

  final List<HeatDay> days;
  final void Function(String key) onTap;
  final String? selected;

  /// Journée pas encore finie : bordée, sans couleur.
  final String? running;
  final List<String>? heads;

  /// Cases vides avant la première journée.
  final int lead;
  final int columns;

  static const _night = Color(0xFF14203F);

  /// Du plus clair au plus foncé ; chaque fond garde un texte bien lisible.
  static const steps = [(Color(0xFFE2EAFC), _night), (Color(0xFFC3D3F8), _night), (Color(0xFF9DB8F2), _night), (Color(0xFF3E68D0), Colors.white), (Color(0xFF24469C), Colors.white)];
  static const best = Color(0xFFFFC93C);

  /// Rang de couleur (0 à 4) d'une journée entre la plus faible et la plus forte.
  static int step(int value, int low, int high) => high <= low ? 2 : ((value - low) * steps.length ~/ (high - low)).clamp(0, steps.length - 1);

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final finished = [
      for (final d in days)
        if (d.value > 0 && d.key != running) d.value,
    ]..sort();
    final top = finished.isEmpty ? 0 : finished.last;
    final low = finished.isEmpty ? 0 : finished.first;
    final high = finished.length > 1 ? finished[finished.length - 2] : top;

    Widget tile(HeatDay d) {
      final (Color back, Color ink) = switch (d) {
        _ when d.value <= 0 => (p.surfaceAlt, p.inkMuted),
        _ when d.key == running => (p.surface, p.ink),
        _ when finished.length > 1 && d.value == top => (best, _night),
        _ => steps[step(d.value, low, high)],
      };
      final on = d.key == selected;
      final edge = on ? (p.isDark ? Colors.white : _night) : (d.key == running && d.value > 0 ? p.primary : null);
      return Semantics(
        button: d.value > 0,
        selected: on,
        label: d.spoken,
        excludeSemantics: true,
        onTap: d.value > 0 ? () => onTap(d.key) : null,
        child: Material(
          color: back,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: edge == null ? BorderSide.none : BorderSide(color: edge, width: on ? 2.5 : 1.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: d.value > 0 ? () => onTap(d.key) : null,
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _fit(d.label, TypeScale.plex(12).copyWith(color: ink, height: 1.2)),
                  if (d.value > 0) _fit(d.amount, TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: ink, height: 1.3, fontFeatures: const [FontFeature.tabularFigures()])),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final cells = <Widget>[for (var i = 0; i < lead; i++) const SizedBox.shrink(), for (final d in days) tile(d)];
    const gap = 5.0;
    Widget row(List<Widget> children) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < columns; i++) ...[if (i > 0) const SizedBox(width: gap), Expanded(child: i < children.length ? children[i] : const SizedBox.shrink())],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (heads != null) ExcludeSemantics(child: IntrinsicHeight(child: row([for (final h in heads!) Center(child: _fit(h, TypeScale.small.copyWith(fontWeight: FontWeight.w600)))]))),
        for (var i = 0; i < cells.length; i += columns)
          Padding(
            padding: EdgeInsets.only(top: i > 0 || heads != null ? gap : 0),
            child: IntrinsicHeight(child: row(cells.sublist(i, i + columns > cells.length ? cells.length : i + columns))),
          ),
        const SizedBox(height: Space.s),
        Wrap(
          spacing: Space.m,
          runSpacing: Space.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('Moins vendu'), style: TypeScale.small),
                const SizedBox(width: Space.xs),
                for (final (color, _) in steps) _dot(color),
                const SizedBox(width: Space.xs - 3),
                Text(tr('Plus vendu'), style: TypeScale.small),
              ],
            ),
            Row(mainAxisSize: MainAxisSize.min, children: [_dot(best), const SizedBox(width: 3), Text(tr('Meilleur jour'), style: TypeScale.small)]),
          ],
        ),
      ],
    );
  }

  static Widget _dot(Color color) => Container(
    width: 13,
    height: 13,
    margin: const EdgeInsetsDirectional.only(end: 3),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
  );

  static Widget _fit(String text, TextStyle style) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, style: style),
  );
}
