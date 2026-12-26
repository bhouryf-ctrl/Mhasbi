import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import 'widgets.dart';

/// Couleurs d'une table du plan : fond, trait, texte. La couleur n'est jamais seule : l'état est aussi écrit.
typedef RoomTint = ({Color bg, Color line, Color ink});

/// Un état de table, avec son nom pour la légende.
enum RoomState { free, pending, booked, seated, blocked }

RoomTint roomTint(RoomState s) {
  final p = Palette.current;
  return switch (s) {
    RoomState.free => (bg: p.successSoft, line: p.success, ink: p.successInk),
    RoomState.pending => (bg: p.warningSoft, line: p.warning, ink: p.warningInk),
    RoomState.booked => (bg: p.primarySoft, line: p.isDark ? p.primary : p.primaryHover, ink: p.ink),
    RoomState.seated => (bg: p.primary, line: p.primary, ink: p.onPrimary),
    RoomState.blocked => (bg: p.surfaceAlt, line: p.inkMuted, ink: p.inkSecondary),
  };
}

String landmarkName(String? type) => switch (type) {
  'entrance' => tr('Entrée'),
  'bar' => tr('Bar'),
  'kitchen' => tr('Cuisine'),
  'terrace' => tr('Terrasse'),
  'toilets' => tr('WC'),
  'window' => tr('Fenêtre'),
  _ => '',
};

/// Légende du plan : un carré de couleur et le nom de l'état.
class RoomLegend extends StatelessWidget {
  const RoomLegend(this.items, {super.key});

  final List<(RoomTint, String)> items;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: Space.m,
    runSpacing: 6,
    children: [
      for (final (tint, label) in items)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: tint.bg,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: tint.line, width: 2),
              ),
            ),
            const SizedBox(width: 6),
            Text(label, style: TypeScale.small),
          ],
        ),
    ],
  );
}

/// Plan de la salle : tables à leur place avec leurs chaises, et repères (bar, entrée…).
/// Avec [onMove], les tables et les repères se déplacent au doigt ; le reste du plan défile.
class RoomPlan extends StatefulWidget {
  const RoomPlan({
    super.key,
    required this.tables,
    this.landmarks = const [],
    required this.tint,
    this.selected,
    this.note,
    this.badge,
    this.describe,
    this.onTap,
    this.onTapLandmark,
    this.onTapEmpty,
    this.onMoveStart,
    this.onMove,
    this.onMoveEnd,
    this.maxHeight = 460,
    this.size = 40,
  });

  final List<Json> tables;
  final List<Json> landmarks;
  final RoomTint Function(Json table) tint;

  /// Table ou repère choisi (champ « key », sinon « id »)
  final int? selected;

  /// Petite ligne sous le numéro ; sans elle, le nombre de places
  final String? Function(Json table)? note;

  /// Nombre dans une pastille (commandes en attente) ; 0 : rien
  final int Function(Json table)? badge;

  /// État dit par le lecteur d'écran, après le nom
  final String Function(Json table)? describe;
  final ValueChanged<Json>? onTap;
  final ValueChanged<Json>? onTapLandmark;
  final VoidCallback? onTapEmpty;

  /// Déplacement : l'élément, puis sa nouvelle position en cases
  final ValueChanged<Json>? onMoveStart;
  final void Function(Json item, double x, double y)? onMove;
  final VoidCallback? onMoveEnd;
  final double maxHeight;
  final int size;

  static int? keyOf(Json t) => (t['key'] ?? t['id']) as int?;

  @override
  State<RoomPlan> createState() => _RoomPlanState();
}

class _RoomPlanState extends State<RoomPlan> {
  /// Agrandissement choisi ; null : tout le plan dans la largeur, sans descendre sous une taille touchable
  double? _zoom;
  final _across = ScrollController(), _down = ScrollController();

  /// Coin du plan montré : figé pendant un déplacement, pour que rien ne saute sous le doigt
  Rect? _held;
  double _dx = 0, _dy = 0;

  bool get _editing => widget.onMove != null;

  @override
  void dispose() {
    _across.dispose();
    _down.dispose();
    super.dispose();
  }

  static double _n(Object? v) => (v as num? ?? 0).toDouble();

  Rect _bounds(List<Json> placed) {
    var l = double.infinity, t = double.infinity, r = 0.0, b = 0.0;
    void take(double x, double y, double w, double h) => (l, t, r, b) = (min(l, x), min(t, y), max(r, x + w), max(b, y + h));
    for (final x in placed) {
      take(_n(x['x']), _n(x['y']), 1, 1);
    }
    for (final m in widget.landmarks) {
      take(_n(m['x']), _n(m['y']), _n(m['w']), _n(m['h']));
    }
    // En dessin, toujours de la place autour pour écarter les tables
    if (_editing) return Rect.fromLTRB(0, 0, min(widget.size.toDouble(), max(r + 2, 6)), min(widget.size.toDouble(), max(b + 2, 6)));
    if (l == double.infinity) return const Rect.fromLTRB(0, 0, 4, 2);
    return Rect.fromLTRB(l - .2, t - .2, r + .2, b + .2);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final placed = [
      for (final t in widget.tables)
        if (t['x'] != null) t,
    ];
    final area = _held ?? _bounds(placed);
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth.isFinite ? box.maxWidth : 360.0;
        final fit = (width / area.width).clamp(44.0, 84.0);
        final cell = _zoom == null ? fit : (fit * _zoom!).clamp(22.0, 140.0);
        final w = cell * area.width, h = cell * area.height;
        // Repères au fond ; l'élément choisi au-dessus de tout
        final ordered = [...placed]..sort((a, b) => (RoomPlan.keyOf(a) == widget.selected ? 1 : 0) - (RoomPlan.keyOf(b) == widget.selected ? 1 : 0));
        final plan = SizedBox(
          width: w,
          height: h,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTapEmpty,
                  child: _editing ? CustomPaint(painter: _DotsPainter(cell, p.borderStrong)) : null,
                ),
              ),
              for (final l in widget.landmarks)
                Positioned(
                  key: ValueKey('mark-${RoomPlan.keyOf(l) ?? widget.landmarks.indexOf(l)}'),
                  left: (_n(l['x']) - area.left) * cell,
                  top: (_n(l['y']) - area.top) * cell,
                  width: _n(l['w']) * cell,
                  height: _n(l['h']) * cell,
                  child: _movable(l, cell, widget.onTapLandmark, _landmark(l, cell)),
                ),
              for (final t in ordered)
                Positioned(
                  key: ValueKey('table-${RoomPlan.keyOf(t)}'),
                  left: (_n(t['x']) - area.left) * cell,
                  top: (_n(t['y']) - area.top) * cell,
                  width: cell,
                  height: cell,
                  child: _movable(t, cell, widget.onTap, _table(t, cell)),
                ),
            ],
          ),
        );
        // Boutons d'agrandissement si le plan dépasse ; ils ont leur place sous les tables
        final zoomable = _editing || _zoom != null || w > width || h > widget.maxHeight;
        final foot = zoomable && !_editing ? 56.0 : 0.0;
        final height = min(widget.maxHeight, h + foot);
        return ClipRRect(
          borderRadius: BorderRadius.circular(Radii.field),
          child: ColoredBox(
            color: p.isDark ? p.background : p.surface,
            child: Stack(
              children: [
                // Le plan garde le sens de la salle, aussi en arabe
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: SingleChildScrollView(
                      controller: _down,
                      physics: h + foot <= height ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics(),
                      child: SingleChildScrollView(
                        controller: _across,
                        scrollDirection: Axis.horizontal,
                        physics: const ClampingScrollPhysics(),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minWidth: width),
                          child: Padding(
                            padding: EdgeInsets.only(bottom: foot),
                            child: Center(child: plan),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (zoomable)
                  PositionedDirectional(
                    end: 6,
                    bottom: 6,
                    child: Row(
                      children: [
                        _zoomButton(Symbols.remove_rounded, tr('Réduire le plan'), cell > 23 ? () => _setZoom(cell / fit / 1.3) : null),
                        const SizedBox(width: 6),
                        _zoomButton(Symbols.add_rounded, tr('Agrandir le plan'), cell < 139 ? () => _setZoom(cell / fit * 1.3) : null),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _setZoom(double z) => setState(() => _zoom = z);

  Widget _zoomButton(IconData icon, String label, VoidCallback? onTap) => Material(
    color: Palette.current.background,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Radii.field),
      side: BorderSide(color: Palette.current.borderStrong),
    ),
    child: IconButton(onPressed: onTap, icon: Icon(icon, size: 20), tooltip: label, constraints: const BoxConstraints(minWidth: 44, minHeight: 44)),
  );

  /// Un appui choisit ; en dessin, un glissé déplace (il prend la main avant le défilement).
  Widget _movable(Json item, double cell, ValueChanged<Json>? onTap, Widget child) {
    if (!_editing) return child;
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _QuickPan: GestureRecognizerFactoryWithHandlers<_QuickPan>(_QuickPan.new, (g) {
          g
            ..onStart = (d) {
              setState(
                () => _held = _bounds([
                  for (final t in widget.tables)
                    if (t['x'] != null) t,
                ]),
              );
              _dx = _n(item['x']);
              _dy = _n(item['y']);
              widget.onMoveStart?.call(item);
            }
            ..onUpdate = (d) {
              _dx += d.delta.dx / cell;
              _dy += d.delta.dy / cell;
              widget.onMove!(item, _dx, _dy);
            }
            ..onEnd = ((_) => _drop())
            ..onCancel = _drop;
        }),
      },
      child: child,
    );
  }

  void _drop() {
    if (_held == null) return;
    setState(() => _held = null);
    widget.onMoveEnd?.call();
  }

  Widget _landmark(Json l, double cell) {
    final p = Palette.current;
    final chosen = widget.selected != null && RoomPlan.keyOf(l) == widget.selected;
    final terrace = l['type'] == 'terrace';
    final box = Container(
      alignment: terrace ? Alignment.topCenter : Alignment.center,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: terrace ? p.successSoft.withValues(alpha: .6) : p.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: chosen ? p.accent : p.borderStrong, width: chosen ? 3 : 1),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(landmarkName(l['type'] as String?), style: TypeScale.small),
      ),
    );
    return widget.onTapLandmark == null ? IgnorePointer(child: box) : GestureDetector(onTap: () => widget.onTapLandmark!(l), child: box);
  }

  Widget _table(Json t, double cell) {
    final tint = widget.tint(t);
    final chosen = widget.selected != null && RoomPlan.keyOf(t) == widget.selected;
    final seats = t['seats'] as int?;
    final note = widget.note?.call(t) ?? (seats == null || seats == 0 ? null : tr('{0} pl.', [seats]));
    final badge = widget.badge?.call(t) ?? 0;
    final name = t['name'] as String? ?? tr('Table {0}', [t['number']]);
    return Semantics(
      button: widget.onTap != null,
      selected: chosen,
      excludeSemantics: true,
      label: [
        name,
        if (seats != null && seats > 0) tr('{0} places', [seats]),
        ?widget.describe?.call(t),
      ].join(', '),
      onTap: widget.onTap == null ? null : () => widget.onTap!(t),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap == null ? null : () => widget.onTap!(t),
        child: CustomPaint(
          painter: _TablePainter(shape: t['shape'] as String? ?? 'square', rotated: t['rotated'] == true, seats: seats ?? 0, tint: tint, chosen: chosen, ring: Palette.current.accent),
          child: Stack(
            children: [
              Center(
                child: SizedBox(
                  width: cell * .56,
                  height: cell * .48,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${t['number']}',
                          style: TypeScale.plex(16, weight: FontWeight.w600).copyWith(color: tint.ink, height: 1.1),
                        ),
                        if (note != null)
                          Text(
                            note,
                            style: TypeScale.plex(11, weight: FontWeight.w500).copyWith(color: tint.ink, height: 1.1),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (badge > 0)
                PositionedDirectional(
                  end: 0,
                  top: 0,
                  child: CircleAvatar(
                    radius: 9,
                    backgroundColor: AppColors.warn,
                    child: Text(
                      '$badge',
                      style: TypeScale.plex(12, weight: FontWeight.w600).copyWith(color: Colors.white),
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

/// Glissé reconnu après quelques pixels : avant le défilement du plan, qui en attend dix-huit.
class _QuickPan extends PanGestureRecognizer {
  _QuickPan() {
    gestureSettings = const DeviceGestureSettings(touchSlop: 3);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    dragStartBehavior = DragStartBehavior.down;
    super.addAllowedPointer(event);
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.cell, this.color);

  final double cell;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var y = cell / 2; y < size.height; y += cell) {
      for (var x = cell / 2; x < size.width; x += cell) {
        canvas.drawCircle(Offset(x, y), 1.2, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.cell != cell || old.color != color;
}

/// La table et ses chaises, au milieu de sa case (mêmes proportions que la page du client).
class _TablePainter extends CustomPainter {
  _TablePainter({required this.shape, required this.rotated, required this.seats, required this.tint, required this.chosen, required this.ring});

  final String shape;
  final bool rotated, chosen;
  final int seats;
  final RoomTint tint;
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 100, c = size.center(Offset.zero);
    var (w, h) = switch (shape) {
      'round' => (62.0, 62.0),
      'long' => (92.0, 50.0),
      _ => (64.0, 52.0),
    };
    if (rotated && shape != 'round') (w, h) = (h, w);
    final fill = Paint()..color = tint.bg;
    final line = Paint()
      ..color = tint.line
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(1.2, 2.4 * u);
    void chair(double x, double y) {
      canvas.drawCircle(c + Offset(x, y) * u, 6 * u, fill);
      canvas.drawCircle(c + Offset(x, y) * u, 6 * u, line);
    }

    final n = min(seats, 20), first = (n / 2).ceil();
    for (var i = 0; i < n; i++) {
      if (shape == 'round') {
        final a = 2 * pi * i / n - pi / 2;
        chair(cos(a) * (w / 2 + 9), sin(a) * (h / 2 + 9));
      } else {
        final near = i < first, k = near ? first : n - first, along = ((near ? i : i - first) + .5) / k - .5, side = near ? -1 : 1;
        rotated ? chair(side * (w / 2 + 9), along * h) : chair(along * w, side * (h / 2 + 9));
      }
    }
    final body = RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: w * u, height: h * u), Radius.circular(shape == 'round' ? w * u / 2 : 8 * u));
    canvas.drawRRect(body, fill);
    canvas.drawRRect(body, line);
    if (chosen) {
      canvas.drawRRect(
        body.inflate(3.5 * u),
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(2.5, 5 * u),
      );
    }
  }

  @override
  bool shouldRepaint(_TablePainter o) => o.shape != shape || o.rotated != rotated || o.seats != seats || o.tint != tint || o.chosen != chosen;
}
