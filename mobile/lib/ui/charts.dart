import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import 'kit.dart';
import 'tokens.dart';

/// Graphiques communs de Mhasbi : mêmes règles partout.
/// - palette fixe (bleu nuit, gris, safran pour le point à regarder, menthe) ;
/// - traits de 2,5 px, barres arrondies de 6 px, période de comparaison en pointillé ;
/// - info-bulle au survol ou au toucher, annotations, ligne « maintenant » ;
/// - mode sombre, droite-à-gauche (l'axe du temps se lit de droite à gauche en arabe),
///   lecteur d'écran (une phrase résume le graphique) et animations réduites.
abstract final class Charts {
  static const line = 2.5;
  static const barRadius = 6.0;
  static const reveal = Duration(milliseconds: 700);

  /// Couleurs des séries, toujours dans cet ordre : bleu de l'application, moutarde, burgundy, vert canard, lavande, terre cuite.
  /// Deux voisines restent distinctes pour un daltonien, et chacune ressort sur le fond des cartes, clair ou sombre.
  static const _light = [Color(0xFF2F5DB0), Color(0xFFD29A12), Color(0xFF9C1F45), Color(0xFF0F9480), Color(0xFF7358B5), Color(0xFFD4663A)];
  static const _dark = [Color(0xFF5B8DE8), Color(0xFFC9930F), Color(0xFFC23A66), Color(0xFF22A690), Color(0xFFD4663A), Color(0xFF9079D6)];
  static List<Color> get series => Palette.current.isDark ? _dark : _light;

  /// Couleur mise en avant : la barre ou la ligne à regarder (moutarde).
  static Color get main => series[1];

  /// Couleur d'une courbe et des barres ordinaires (bleu).
  static Color get curve => series[0];

  /// Couleur de la période de comparaison.
  static Color get compare => Palette.current.inkMuted;

  /// Ce qui monte (vert canard) et ce qui baisse (burgundy).
  static Color get good => series[3];
  static Color get bad => series[2];

  /// Fond des cartes mises en avant, sous un texte blanc.
  static const burgundy = Color(0xFF7A1836);

  /// Carte de chaleur : du bleu très clair au bleu soutenu.
  static (Color, Color) get heat => Palette.current.isDark ? (const Color(0xFF1C2B4D), const Color(0xFF5B8DE8)) : (const Color(0xFFD9E5FB), const Color(0xFF1F4FAE));

  static TextStyle get axis => TypeScale.plex(11).copyWith(color: Palette.current.inkMuted);
}

/// Info-bulle commune : fond bleu nuit, titre discret, valeur en gras.
class ChartTip extends StatelessWidget {
  const ChartTip({super.key, required this.title, required this.lines});

  final String title;
  final List<(Color?, String)> lines;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xs),
        decoration: BoxDecoration(
          color: p.isDark ? p.surfaceAlt : p.ink,
          borderRadius: BorderRadius.circular(Radii.field),
          boxShadow: Shadows.md,
          border: p.isDark ? Border.all(color: p.borderStrong) : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TypeScale.plex(11).copyWith(color: (p.isDark ? p.ink : p.surface).withValues(alpha: 0.75))),
            for (final (c, l) in lines)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (c != null) ...[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(l, style: TypeScale.number.copyWith(fontSize: 14, color: p.isDark ? p.ink : p.surface)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Courbe lissée avec aire dégradée, comparaison en pointillé, ligne « maintenant » et annotations.
/// [values] et [compare] ont la même longueur que [labels] ; une valeur nulle n'est pas tracée.
class TrendChart extends StatefulWidget {
  const TrendChart({
    super.key,
    required this.values,
    required this.labels,
    this.compare,
    this.tips,
    this.format,
    this.compareLabel,
    this.valueLabel,
    this.now,
    this.annotations = const {},
    this.height = 160,
    this.color,
    this.labelEvery,
    this.semantics,
  });

  final List<double?> values;
  final List<double?>? compare;
  final List<String> labels;

  /// Titre de l'info-bulle de chaque point (sinon le libellé de l'axe).
  final List<String>? tips;
  final String Function(double v)? format;
  final String? valueLabel;
  final String? compareLabel;

  /// Position (en index, décimale permise) de la ligne « maintenant ».
  final double? now;

  /// Petites étiquettes posées sur des points (meilleur jour, objectif…).
  final Map<int, String> annotations;
  final double height;
  final Color? color;

  /// N'afficher qu'une étiquette d'axe sur n (calculé si nul).
  final int? labelEvery;
  final String? semantics;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  int? _hover;

  void _pick(Offset pos, double width) {
    final n = widget.values.length;
    if (n == 0) return;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    var i = n == 1 ? 0 : (pos.dx / width * (n - 1)).round().clamp(0, n - 1);
    if (rtl) i = n - 1 - i;
    if (i != _hover) setState(() => _hover = i);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final color = widget.color ?? Charts.curve;
    final fmt = widget.format ?? (v) => dt(v.round());
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final n = widget.labels.length;
    final every = widget.labelEvery ?? math.max(1, (n / 7).ceil());
    final best = widget.values.whereType<double>().fold<double>(0, math.max);
    final summary = widget.semantics ?? tr('Courbe de {0} points, maximum {1}.', [widget.values.whereType<double>().length, fmt(best)]);
    return Semantics(
      label: summary,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final h = widget.height;
          double x(int i) {
            final v = n <= 1 ? w / 2 : i * w / (n - 1);
            return rtl ? w - v : v;
          }

          final hover = _hover;
          return MouseRegion(
            onHover: (e) => _pick(e.localPosition, w),
            onExit: (_) => setState(() => _hover = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _pick(d.localPosition, w),
              onHorizontalDragUpdate: (d) => _pick(d.localPosition, w),
              onHorizontalDragEnd: (_) => setState(() => _hover = null),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: h,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: 1),
                            duration: Motion.of(context, Charts.reveal),
                            curve: Motion.curve,
                            builder: (_, t, _) => CustomPaint(
                              painter: _TrendPainter(
                                values: widget.values,
                                compare: widget.compare,
                                color: color,
                                compareColor: Charts.compare,
                                grid: p.border,
                                track: p.borderStrong,
                                t: t,
                                rtl: rtl,
                                hover: hover,
                                now: widget.now,
                                nowColor: p.terracotta,
                                surface: p.surface,
                              ),
                            ),
                          ),
                        ),
                        for (final e in widget.annotations.entries)
                          if (e.key >= 0 && e.key < n && widget.values[e.key] != null) _Pin(left: x(e.key), top: _y(widget.values[e.key]!, h) - 30, width: w, text: e.value),
                        if (widget.now != null)
                          Positioned(
                            top: -2,
                            left: (x(0) + (x(n - 1) - x(0)) * (n <= 1 ? 0 : widget.now! / (n - 1)) + (rtl ? -64 : 4)).clamp(0, math.max(0, w - 60)),
                            child: Text(
                              tr('maintenant'),
                              style: Charts.axis.copyWith(color: p.terracottaInk, fontWeight: FontWeight.w600),
                            ),
                          ),
                        if (hover != null && widget.values[hover] != null)
                          Positioned(
                            top: 0,
                            left: x(hover) <= w / 2 ? x(hover) + 12 : null,
                            right: x(hover) > w / 2 ? w - x(hover) + 12 : null,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: math.max(120, w / 2 - 16)),
                              child: ChartTip(
                                title: widget.tips?[hover] ?? widget.labels[hover],
                                lines: [
                                  (color, '${widget.valueLabel == null ? '' : '${widget.valueLabel} · '}${fmt(widget.values[hover]!)}'),
                                  if (widget.compare != null && widget.compare![hover] != null) (Charts.compare, '${widget.compareLabel ?? tr('Avant')} · ${fmt(widget.compare![hover]!)}'),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: Space.xxs),
                  SizedBox(
                    height: 16,
                    child: Stack(
                      children: [
                        for (var i = 0; i < n; i++)
                          // Pas d'étiquette juste avant la dernière : elles se chevaucheraient
                          if (i == n - 1 || (i % every == 0 && n - 1 - i >= every * 0.7))
                            Positioned(
                              left: (x(i) - 24).clamp(0, math.max(0, w - 48)),
                              width: 48,
                              child: Text(
                                widget.labels[i],
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                style: Charts.axis.copyWith(color: i == hover ? p.ink : null),
                              ),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  double _max() {
    final all = [...widget.values.whereType<double>(), ...?widget.compare?.whereType<double>()];
    final m = all.isEmpty ? 0.0 : all.reduce(math.max);
    return m <= 0 ? 1 : m * 1.12;
  }

  double _y(double v, double h) => h - 6 - v / _max() * (h - 22);
}

class _Pin extends StatelessWidget {
  const _Pin({required this.left, required this.top, required this.width, required this.text});

  final double left;
  final double top;
  final double width;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Positioned(
      left: (left - 60).clamp(0, math.max(0, width - 120)),
      top: math.max(0, top),
      width: 120,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: p.accentSoft,
              borderRadius: BorderRadius.circular(Radii.pill),
              border: Border.all(color: p.accent.withValues(alpha: 0.5)),
            ),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TypeScale.plex(10, weight: FontWeight.w600).copyWith(color: p.accentInk),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.values,
    required this.compare,
    required this.color,
    required this.compareColor,
    required this.grid,
    required this.track,
    required this.t,
    required this.rtl,
    required this.hover,
    required this.now,
    required this.nowColor,
    required this.surface,
  });

  final List<double?> values;
  final List<double?>? compare;
  final Color color;
  final Color compareColor;
  final Color grid;
  final Color track;
  final double t;
  final bool rtl;
  final int? hover;
  final double? now;
  final Color nowColor;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    if (n == 0) return;
    final all = [...values.whereType<double>(), ...?compare?.whereType<double>()];
    final maxV = all.isEmpty ? 1.0 : math.max(1.0, all.reduce(math.max) * 1.12);
    double x(num i) {
      final v = n <= 1 ? size.width / 2 : i * size.width / (n - 1);
      return rtl ? size.width - v : v;
    }

    double y(double v) => size.height - 6 - v / maxV * (size.height - 22);

    // Grille discrète : trois lignes
    final g = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var k = 1; k <= 3; k++) {
      final gy = size.height - 6 - k / 3 * (size.height - 22);
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), g);
    }
    canvas.drawLine(Offset(0, size.height - 6), Offset(size.width, size.height - 6), g..color = track);

    canvas.save();
    // Dévoilement progressif dans le sens de lecture
    final reveal = size.width * t;
    canvas.clipRect(rtl ? Rect.fromLTWH(size.width - reveal, -40, reveal, size.height + 80) : Rect.fromLTWH(0, -40, reveal, size.height + 80));

    List<List<Offset>> runs(List<double?> vs) {
      final out = <List<Offset>>[];
      var cur = <Offset>[];
      for (var i = 0; i < vs.length; i++) {
        final v = vs[i];
        if (v == null) {
          if (cur.isNotEmpty) out.add(cur);
          cur = <Offset>[];
        } else {
          cur.add(Offset(x(i), y(v)));
        }
      }
      if (cur.isNotEmpty) out.add(cur);
      return out;
    }

    // Comparaison : pointillé gris
    if (compare != null) {
      for (final r in runs(compare!)) {
        if (r.length < 2) continue;
        _dashed(
          canvas,
          smoothPath(r),
          Paint()
            ..color = compareColor.withValues(alpha: 0.8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    for (final r in runs(values)) {
      if (r.length == 1) {
        canvas.drawCircle(r.first, 4, Paint()..color = color);
        continue;
      }
      final line = smoothPath(r);
      final area = Path.from(line)
        ..lineTo(r.last.dx, size.height - 6)
        ..lineTo(r.first.dx, size.height - 6)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.30), color.withValues(alpha: 0.0)]).createShader(Offset.zero & size),
      );
      canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = Charts.line
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.restore();

    if (now != null) {
      final nx = x(now!);
      _dashed(
        canvas,
        Path()
          ..moveTo(nx, 14)
          ..lineTo(nx, size.height - 6),
        Paint()
          ..color = nowColor
          ..strokeWidth = 1.5
          ..style = PaintingStyle.stroke,
        dash: 3,
        gap: 3,
      );
    }

    if (hover != null && values[hover!] != null) {
      final hx = x(hover!);
      canvas.drawLine(Offset(hx, 8), Offset(hx, size.height - 6), Paint()..color = track);
      final c = Offset(hx, y(values[hover!]!));
      canvas.drawCircle(c, 6.5, Paint()..color = surface);
      canvas.drawCircle(c, 4.5, Paint()..color = color);
      if (compare != null && compare![hover!] != null) canvas.drawCircle(Offset(hx, y(compare![hover!]!)), 3.5, Paint()..color = compareColor);
    }
  }

  static void _dashed(Canvas canvas, Path path, Paint paint, {double dash = 6, double gap = 5}) {
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + dash, m.length)), paint);
        d += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_TrendPainter o) => o.t != t || o.hover != hover || o.values != values || o.compare != compare || o.color != color || o.now != now;
}

/// Barres verticales arrondies (6 px), une barre mise en avant, comparaison en trait pointillé.
class BarChart extends StatefulWidget {
  const BarChart({super.key, required this.values, required this.labels, this.compare, this.highlight, this.format, this.tips, this.height = 140, this.color, this.semantics});

  final List<double> values;
  final List<double?>? compare;
  final List<String> labels;
  final List<String>? tips;
  final int? highlight;
  final String Function(double v)? format;
  final double height;
  final Color? color;
  final String? semantics;

  @override
  State<BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<BarChart> {
  int? _hover;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final fmt = widget.format ?? (v) => dt(v.round());
    final n = widget.values.length;
    final maxV = math.max(1.0, [...widget.values, ...?widget.compare?.whereType<double>()].fold<double>(0, math.max) * 1.1);
    final color = widget.color ?? Charts.series.first;
    return Semantics(
      label: widget.semantics ?? tr('Graphique en barres de {0} valeurs.', [n]),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Motion.of(context, Charts.reveal),
        curve: Motion.curve,
        builder: (context, t, _) => SizedBox(
          height: widget.height + 20,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < n; i++)
                Expanded(
                  child: MouseRegion(
                    onEnter: (_) => setState(() => _hover = i),
                    onExit: (_) => setState(() => _hover = null),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (_) => setState(() => _hover = _hover == i ? null : i),
                      child: Tooltip(
                        message: '${widget.tips?[i] ?? widget.labels[i]} : ${fmt(widget.values[i])}${widget.compare?[i] == null ? '' : ' · ${tr('avant')} ${fmt(widget.compare![i]!)}'}',
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, c) {
                                  final h = c.maxHeight * widget.values[i] / maxV * t;
                                  final ch = widget.compare?[i] == null ? null : c.maxHeight * widget.compare![i]! / maxV;
                                  final active = widget.highlight == i || _hover == i;
                                  return Stack(
                                    alignment: Alignment.bottomCenter,
                                    children: [
                                      FractionallySizedBox(
                                        widthFactor: 0.62,
                                        child: AnimatedContainer(
                                          duration: Motion.of(context, Motion.hover),
                                          height: math.max(widget.values[i] > 0 ? 3 : 0, h),
                                          decoration: BoxDecoration(
                                            color: active ? Charts.main : color,
                                            borderRadius: const BorderRadius.vertical(top: Radius.circular(Charts.barRadius), bottom: Radius.circular(2)),
                                          ),
                                        ),
                                      ),
                                      if (ch != null && ch > 0)
                                        Positioned(
                                          bottom: ch,
                                          left: 4,
                                          right: 4,
                                          child: Container(height: 2, color: Charts.compare),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              widget.labels[i],
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: Charts.axis.copyWith(color: widget.highlight == i ? p.ink : null, fontWeight: widget.highlight == i ? FontWeight.w600 : null),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Carte de chaleur : lignes × colonnes, intensité bleu nuit, info-bulle par case.
class HeatGrid extends StatelessWidget {
  const HeatGrid({super.key, required this.rows, required this.columns, required this.values, this.format, this.highlight, this.semantics});

  final List<String> rows;
  final List<String> columns;

  /// values[r][c] ; null = pas de donnée (case hachurée claire).
  final List<List<double?>> values;
  final String Function(double v)? format;
  final (int, int)? highlight;
  final String? semantics;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final fmt = format ?? (v) => dt(v.round());
    final all = values.expand((r) => r).whereType<double>().toList();
    final maxV = all.isEmpty ? 1.0 : math.max(1.0, all.reduce(math.max));
    final minV = all.where((v) => v > 0).fold<double>(maxV, math.min);
    Color cell(double? v) {
      if (v == null) return p.surfaceAlt;
      if (v <= 0) return p.border.withValues(alpha: 0.6);
      final k = maxV == minV ? 1.0 : math.pow((v - minV) / (maxV - minV), 1.6).toDouble();
      return Color.lerp(Charts.heat.$1, Charts.heat.$2, k)!;
    }

    return Semantics(
      label: semantics ?? tr('Carte de chaleur, la case la plus forte vaut {0}.', [fmt(maxV)]),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Motion.of(context, Charts.reveal),
        curve: Motion.curve,
        builder: (context, t, _) => Column(
          children: [
            for (var r = 0; r < rows.length; r++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    SizedBox(width: 44, child: Text(rows[r], style: Charts.axis, maxLines: 1)),
                    for (var c = 0; c < columns.length; c++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Tooltip(
                            message: '${rows[r]} ${columns[c]} : ${values[r][c] == null ? tr('pas de donnée') : fmt(values[r][c]!)}',
                            child: AnimatedOpacity(
                              opacity: ((t * (rows.length + columns.length) - (r + c) * 0.5).clamp(0, 1)).toDouble(),
                              duration: Duration.zero,
                              child: Container(
                                height: 26,
                                decoration: BoxDecoration(
                                  color: cell(values[r][c]),
                                  borderRadius: BorderRadius.circular(6),
                                  border: highlight == (r, c) ? Border.all(color: p.accent, width: 2) : null,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            Row(
              children: [
                const SizedBox(width: 44),
                for (final c in columns)
                  Expanded(
                    child: Text(c, textAlign: TextAlign.center, style: Charts.axis, maxLines: 1),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Anneau d'objectif : progression animée, contenu libre au centre, petite marque quand l'objectif est dépassé.
class GoalRing extends StatelessWidget {
  const GoalRing({super.key, required this.value, required this.center, this.size = 132, this.stroke = 12, this.color, this.track, this.semantics});

  final double value;
  final Widget center;
  final double size;
  final double stroke;
  final Color? color;
  final Color? track;
  final String? semantics;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      label: semantics,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.clamp(0, 1.5).toDouble()),
        duration: Motion.of(context, const Duration(milliseconds: 900)),
        curve: Motion.curve,
        builder: (context, t, _) => SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _GoalPainter(t, color ?? Charts.main, track ?? p.surfaceAlt, stroke, Directionality.of(context) == TextDirection.rtl),
            child: Center(child: center),
          ),
        ),
      ),
    );
  }
}

class _GoalPainter extends CustomPainter {
  _GoalPainter(this.v, this.color, this.track, this.stroke, this.rtl);

  final double v;
  final Color color;
  final Color track;
  final double stroke;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, base..color = track);
    final sweep = math.pi * 2 * math.min(v, 1);
    if (sweep > 0) {
      canvas.drawArc(r, -math.pi / 2, rtl ? -sweep : sweep, false, base..color = color);
    }
    if (v > 1) {
      // Dépassement : un second tour plus fin
      canvas.drawArc(
        r.deflate(stroke * 0.9),
        -math.pi / 2,
        (rtl ? -1 : 1) * math.pi * 2 * (v - 1),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke * 0.35
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.6),
      );
    }
  }

  @override
  bool shouldRepaint(_GoalPainter o) => o.v != v || o.color != color || o.track != track;
}

/// Jauge horizontale : niveau, seuil marqué d'un trait, couleur selon l'état.
class ThresholdGauge extends StatelessWidget {
  const ThresholdGauge({super.key, required this.value, this.threshold, this.height = 8, this.color});

  /// Niveau entre 0 et 1.
  final double value;

  /// Seuil entre 0 et 1.
  final double? threshold;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final v = value.clamp(0, 1).toDouble();
    final c = color ?? (threshold != null && v <= threshold! ? p.terracotta : p.success);
    return LayoutBuilder(
      builder: (context, box) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: v),
        duration: Motion.of(context, Charts.reveal),
        curve: Motion.curve,
        builder: (context, t, _) => SizedBox(
          height: height + 4,
          child: Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [
              Container(
                height: height,
                decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(Radii.pill),
                  border: Border.all(color: p.border),
                ),
              ),
              Container(
                width: box.maxWidth * t,
                height: height,
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(Radii.pill)),
              ),
              if (threshold != null)
                PositionedDirectional(
                  start: (box.maxWidth * threshold!.clamp(0, 1)) - 1,
                  child: Container(width: 2, height: height + 4, color: p.ink.withValues(alpha: 0.55)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Légende commune : pastille + libellé ; un pointillé pour la comparaison.
class ChartLegend extends StatelessWidget {
  const ChartLegend({super.key, required this.items});

  /// (couleur, libellé, pointillé ?)
  final List<(Color, String, bool)> items;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: Space.m,
    runSpacing: 4,
    children: [
      for (final (c, l, dashed) in items)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            dashed
                ? SizedBox(
                    width: 16,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [for (var i = 0; i < 3; i++) Container(width: 4, height: 2, color: c)],
                    ),
                  )
                : Container(
                    width: 16,
                    height: 3,
                    decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)),
                  ),
            const SizedBox(width: 6),
            Text(l, style: Charts.axis.copyWith(fontSize: 12)),
          ],
        ),
    ],
  );
}

/// Abréviation d'un montant pour les axes et les petites tuiles (« 1,2 k DT »).
String dtShort(num millimes) {
  final d = millimes / 1000;
  if (d.abs() >= 1000) return ltr('${decimal(d / 1000)} k DT');
  return ltr('${d.round()} DT');
}
