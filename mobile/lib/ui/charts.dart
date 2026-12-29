import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import 'kit.dart';
import 'layout.dart' show Slice;
import 'tokens.dart';

/// Graphiques communs de Mhasbi : mêmes règles partout.
/// - palette fixe (bleu nuit, moutarde pour le point à regarder, bordeaux) ;
/// - traits de 2,5 px, barres arrondies de 6 px, période de comparaison en pointillé ;
/// - info-bulle au survol ou au toucher, annotations, ligne « maintenant » ;
/// - mode sombre, droite-à-gauche (l'axe du temps se lit de droite à gauche en arabe),
///   lecteur d'écran (une phrase résume le graphique) et animations réduites.
abstract final class Charts {
  static const line = 2.5;
  static const barRadius = 6.0;
  static const reveal = Duration(milliseconds: 700);

  /// Couleurs d'une répartition, toujours dans cet ordre : des bleus assortis à Mhasbi et un seul jaune.
  /// Écarts contrôlés pour les daltoniens ; le nom et la valeur sont toujours écrits à côté.
  /// Le rouge ne sert qu'à ce qui baisse ou se perd.
  static const blue = Color(0xFF2F55B8);
  static const gold = Color(0xFFFFC432);
  static const sky = Color(0xFF9DBBF2);
  static const mist = Color(0xFF8A97B1);
  static const cream = Color(0xFFF9DC8A);
  static const red = Color(0xFFC63A47);
  static Color get night => Palette.current.isDark ? const Color(0xFFC5CFE6) : const Color(0xFF1F3A5F);

  static List<Color> get series {
    final p = Palette.current;
    if (p.isDark) return [p.primary, p.accent, p.roseInk, p.success, const Color(0xFFB39DEB), const Color(0xFFE39A63)];
    return [blue, gold, sky, night, cream, mist];
  }

  /// Barres d'un classement (les meilleurs articles, les plus grosses dépenses).
  static Color get rank => blue;

  /// Couleur d'une jauge ou d'une ligne à regarder.
  static Color get main => curve;

  /// Couleur d'une courbe (bleu Mhasbi) ; les barres aussi, la barre à regarder est jaune.
  static Color get curve => Palette.current.isDark ? Palette.current.primary : blue;

  /// La barre à regarder : aujourd'hui, le meilleur jour, le jour faible.
  static Color get highlight => gold;

  /// Couleur de la période de comparaison.
  static Color get compare => Palette.current.inkMuted;

  /// Ce qui monte et ce qui baisse.
  static Color get good => Palette.current.successInk;
  static Color get bad => Palette.current.dangerInk;

  /// Carte de chaleur : du bleu très clair au bleu Mhasbi.
  static (Color, Color) get heat => Palette.current.isDark ? (Palette.current.primarySoft, Palette.current.primary) : (const Color(0xFFE6ECFA), const Color(0xFF24459C));

  static TextStyle get axis => TypeScale.small;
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
    this.onNight = false,
    this.unfinished = false,
  });

  /// Posée sur le bleu nuit d'un bandeau : courbe jaune, repères clairs.
  final bool onNight;

  /// La dernière période n'est pas finie : son trait est en pointillé.
  final bool unfinished;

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
    final color = widget.color ?? (widget.onNight ? Charts.gold : Charts.curve);
    final fmt = widget.format ?? (v) => dt(v.round());
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final n = widget.labels.length;
    final longest = widget.labels.fold<int>(0, (a, l) => math.max(a, l.length)) * 7.0 + 10;
    final best = widget.values.whereType<double>().fold<double>(0, math.max);
    final summary = widget.semantics ?? tr('Courbe de {0} points, maximum {1}.', [widget.values.whereType<double>().length, fmt(best)]);
    return Semantics(
      label: summary,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          // Sur un écran étroit, moins de libellés : ils ne se touchent jamais
          final every = widget.labelEvery ?? math.max((n / 7).ceil(), (n * longest / math.max(1, w)).ceil());
          final h = widget.height;
          double x(int i) {
            final v = n <= 1 ? w / 2 : i * w / (n - 1);
            return rtl ? w - v : v;
          }

          // Une étiquette de bord est ramenée dans le cadre : on retire celles qu'elle toucherait
          double place(int i) => (x(i) - 24).clamp(0, math.max(0, w - 48)).toDouble();
          final apart = math.min(longest - 4, 48.0);
          final shown = <int>[];
          for (var i = 0; i < n; i++) {
            if (i != n - 1 && i % every != 0) continue;
            if (shown.isNotEmpty && (place(i) - place(shown.last)).abs() < apart) {
              if (i != n - 1) continue;
              if (shown.length > 1) shown.removeLast();
            }
            shown.add(i);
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
                                compareColor: widget.onNight ? const Color(0xFF9FB0D6) : Charts.compare,
                                grid: widget.onNight ? const Color(0x14FFFFFF) : p.border,
                                track: widget.onNight ? const Color(0x33FFFFFF) : p.borderStrong,
                                t: t,
                                rtl: rtl,
                                hover: hover,
                                now: widget.now,
                                nowColor: p.terracotta,
                                surface: widget.onNight ? p.hero : p.surface,
                                unfinished: widget.unfinished,
                                fill: widget.onNight ? const Color(0xFF2E3D6C) : null,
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
                        for (final i in shown)
                            Positioned(
                              left: place(i),
                              width: 48,
                              child: Text(
                                widget.labels[i],
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                style: Charts.axis.copyWith(color: widget.onNight ? (i == hover ? Colors.white : const Color(0xFFC5CFE6)) : (i == hover ? p.ink : null)),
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
    this.unfinished = false,
    this.fill,
  });

  final bool unfinished;

  /// Couleur pleine sous la courbe ; nulle : la couleur de la courbe, en dégradé.
  final Color? fill;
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
    // Six pixels de marge : les points du premier et du dernier jour restent entiers
    canvas.clipRect(rtl ? Rect.fromLTWH(size.width - reveal - 6, -40, reveal + 12, size.height + 80) : Rect.fromLTWH(-6, -40, reveal + 12, size.height + 80));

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
    void before() {
      if (compare == null) return;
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

    // Sous une aire pleine, le pointillé disparaîtrait : il passe devant
    if (fill == null) before();
    final lines = runs(values);
    for (final r in lines) {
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
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: fill == null ? [color.withValues(alpha: 0.26), color.withValues(alpha: 0.05)] : [fill!, fill!]).createShader(Offset.zero & size),
      );
      final stroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = Charts.line
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      if (unfinished && identical(r, lines.last) && r.length > 2) {
        canvas.drawPath(smoothPath(r.sublist(0, r.length - 1)), stroke);
        _dashed(canvas, Path()..moveTo(r[r.length - 2].dx, r[r.length - 2].dy)..lineTo(r.last.dx, r.last.dy), stroke);
      } else {
        canvas.drawPath(line, stroke);
      }
      // Un point par valeur tant qu'ils restent lisibles
      if (r.length <= 14) {
        for (final o in r) {
          canvas.drawCircle(o, 5, Paint()..color = surface);
          canvas.drawCircle(o, 3.6, Paint()..color = color);
        }
      }
    }
    if (fill != null) before();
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
  const BarChart({super.key, required this.values, required this.labels, this.compare, this.highlight, this.format, this.tips, this.short, this.height = 140, this.color, this.semantics});

  final List<double> values;
  final List<double?>? compare;
  final List<String> labels;
  final List<String>? tips;
  final int? highlight;
  final String Function(double v)? format;

  /// Valeur écrite au-dessus des barres quand la place suffit (sinon le montant abrégé, sans l'unité).
  final String Function(double v)? short;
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
    final color = widget.color ?? Charts.curve;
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
                                  // La valeur se lit au-dessus de la barre dès que les colonnes sont assez larges
                                  final written = c.maxWidth >= 38 && widget.compare == null;
                                  final room = written ? c.maxHeight - 18 : c.maxHeight;
                                  final h = room * widget.values[i] / maxV * t;
                                  final ch = widget.compare?[i] == null ? null : room * widget.compare![i]! / maxV;
                                  final active = widget.highlight == i || _hover == i;
                                  return Stack(
                                    clipBehavior: Clip.none,
                                    alignment: Alignment.bottomCenter,
                                    children: [
                                      FractionallySizedBox(
                                        widthFactor: 0.62,
                                        child: AnimatedContainer(
                                          duration: Motion.of(context, Motion.hover),
                                          height: math.max(widget.values[i] > 0 ? 3 : 0, h),
                                          decoration: BoxDecoration(
                                            color: active ? Charts.highlight : color,
                                            borderRadius: const BorderRadius.vertical(top: Radius.circular(Charts.barRadius), bottom: Radius.circular(2)),
                                          ),
                                        ),
                                      ),
                                      if (written && widget.values[i] > 0)
                                        Positioned(
                                          bottom: h + 3,
                                          left: -4,
                                          right: -4,
                                          child: Text(
                                            widget.short?.call(widget.values[i]) ?? amountShort(widget.values[i]),
                                            maxLines: 1,
                                            softWrap: false,
                                            overflow: TextOverflow.visible,
                                            textAlign: TextAlign.center,
                                            style: Charts.axis.copyWith(color: active ? p.ink : null, fontWeight: active ? FontWeight.w600 : null),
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

/// Répartition en anneau : le total au centre, et à côté chaque part avec son montant et son pourcentage.
class DonutChart extends StatelessWidget {
  const DonutChart({super.key, required this.slices, required this.center, required this.centerLabel, this.format, this.semantics});

  final List<Slice> slices;
  final String center;
  final String centerLabel;
  final String Function(num value)? format;
  final String? semantics;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final total = slices.fold<num>(0, (a, s) => a + s.value);
    String share(Slice s) => ltr('${total == 0 ? 0 : (s.value * 100 / total).round()} %');
    return Semantics(
      label: semantics,
      child: Row(
        children: [
          SizedBox.square(
            dimension: 132,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: Motion.of(context, Charts.reveal),
              curve: Motion.curve,
              builder: (context, t, child) => CustomPaint(painter: _DonutPainter([for (final s in slices) (s.value.toDouble(), s.color)], t, p.surface), child: child),
              child: Center(
                child: SizedBox(
                  width: 78,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Espace insécable : l'unité (k, M) reste avec le nombre, aussi en arabe
                        Text(center.replaceAll(' ', '\u00a0'), maxLines: 1, softWrap: false, style: TypeScale.kpi.copyWith(height: 1.15)),
                        Text(centerLabel, style: TypeScale.small),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final s in slices)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: s.color),
                        ),
                        const SizedBox(width: Space.xs),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TypeScale.table.copyWith(height: 1.25)),
                              if (format != null) Text(format!(s.value), maxLines: 1, style: TypeScale.small.copyWith(height: 1.25)),
                            ],
                          ),
                        ),
                        Text(share(s), style: TypeScale.number),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.parts, this.t, this.gap);

  final List<(double, Color)> parts;
  final double t;
  final Color gap;

  @override
  void paint(Canvas canvas, Size size) {
    final total = parts.fold<double>(0, (a, s) => a + s.$1);
    if (total <= 0) return;
    const thick = 24.0;
    final r = size.shortestSide / 2 - thick / 2;
    final box = Rect.fromCircle(center: size.center(Offset.zero), radius: r);
    // Un filet de fond de 2 px entre deux parts
    final space = parts.length > 1 ? 2.5 / r : 0.0;
    var a = -math.pi / 2;
    for (final (v, color) in parts) {
      final sweep = v / total * 2 * math.pi * t;
      if (sweep > space) {
        canvas.drawArc(
          box,
          a + space / 2,
          sweep - space,
          false,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = thick,
        );
      }
      a += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter o) => o.t != t || o.parts != parts || o.gap != gap;
}

/// Barres couchées d'une seule couleur : le nom, la barre, la valeur écrite au bout.
class RankBars extends StatelessWidget {
  const RankBars({super.key, required this.rows, required this.color, this.format, this.semantics, this.label = 112});

  /// Le nom, la valeur, et sa propre couleur si elle ne suit pas les autres.
  final List<(String, num, Color?)> rows;
  final Color color;
  final String Function(num value)? format;
  final String? semantics;

  /// Largeur réservée aux noms.
  final double label;

  @override
  Widget build(BuildContext context) {
    final top = rows.fold<num>(1, (a, r) => math.max(a, r.$2.abs()));
    return Semantics(
      label: semantics,
      child: LayoutBuilder(
        builder: (context, box) {
          final name = math.min(label, box.maxWidth * (label > 112 ? .4 : .34));
          return Column(
            children: [
              for (final (text, value, own) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      SizedBox(
                        width: name,
                        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.small),
                      ),
                      const SizedBox(width: Space.xs),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, bar) => TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: value.abs() / top),
                            duration: Motion.of(context, Charts.reveal),
                            curve: Motion.curve,
                            builder: (context, v, _) => Row(
                              children: [
                                Container(
                                  // Le reste de la ligne garde la place de la valeur
                                  width: math.max(3, math.max(0, bar.maxWidth - (TypeScale.phone ? 94 : 112)) * v),
                                  height: 14,
                                  decoration: BoxDecoration(
                                    color: own ?? color,
                                    borderRadius: const BorderRadiusDirectional.horizontal(end: Radius.circular(4)).resolve(Directionality.of(context)),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(format?.call(value) ?? dt(value.round()), maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.small.copyWith(color: Palette.current.ink)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Carte de chaleur : lignes × colonnes, intensité de bleu, info-bulle par case.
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
                                  borderRadius: BorderRadius.circular(Radii.tag),
                                  border: highlight == (r, c) ? Border.all(color: Charts.highlight, width: 2) : null,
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
            Text(l, style: Charts.axis.copyWith(fontSize: 13)),
          ],
        ),
    ],
  );
}

/// Montant abrégé sans l'unité, au-dessus d'une barre ou au centre d'un anneau.
String amountShort(num millimes) => dtShort(millimes).replaceFirst(' DT', '').replaceFirst(' د.ت', '');

/// Montant abrégé avec son signe, le signe toujours à gauche du nombre.
String dtSigned(num millimes) => '\u200E${millimes >= 0 ? '+' : '−'}${dtShort(millimes.abs())}';

/// Abréviation d'un montant pour les axes et les petites tuiles (« 1,2 k DT », « 1,8 M DT »).
String dtShort(num millimes) {
  final d = millimes / 1000;
  if (lang.isStandard) {
    if (d.abs() >= 1e6) return '${ltr(decimal(d / 1e6))} مليون د.ت';
    if (d.abs() >= 1000) return '${ltr(decimal(d / 1000))} ألف د.ت';
    return '${ltr('${d.round()}')} د.ت';
  }
  if (d.abs() >= 1e6) return ltr('${decimal(d / 1e6)} M DT');
  if (d.abs() >= 1000) return ltr('${decimal(d / 1000)} k DT');
  return ltr('${d.round()} DT');
}
