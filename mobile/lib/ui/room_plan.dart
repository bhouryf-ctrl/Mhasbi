import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import 'widgets.dart';

/// Couleurs d'une table du plan, posée sur la salle bleu nuit : chaises, bord de la table, texte.
/// La couleur n'est jamais seule : l'état est aussi écrit (légende, lecteur d'écran).
typedef RoomTint = ({Color bg, Color line, Color ink});

/// Un état de table, avec son nom pour la légende.
enum RoomState { free, pending, booked, seated, blocked }

RoomTint roomTint(RoomState s) {
  RoomTint of(int color) => (bg: Color(color).withValues(alpha: .62), line: Color(color), ink: Colors.white);
  return switch (s) {
    RoomState.free => of(0xFF45C486),
    RoomState.pending => of(0xFFF08A4B),
    RoomState.booked => of(0xFFF2B632),
    RoomState.seated => of(0xFFEC5F78),
    RoomState.blocked => of(0xFF8593B5),
  };
}

/// Couleur d'un serveur sur le plan, d'après sa place dans la liste ; son nom est toujours écrit avec.
RoomTint serverTint(int index) {
  const colors = [0xFF5BA8FF, 0xFFF2B632, 0xFFEC5F78, 0xFF45C486, 0xFFB08CFF, 0xFFF08A4B, 0xFF4FD1D9, 0xFFE48BD0];
  final color = Color(colors[index % colors.length]);
  return (bg: color.withValues(alpha: .62), line: color, ink: Colors.white);
}

/// Prénom seulement : un nom entier serait illisible dans une petite table.
String shortServer(String name) => name.trim().split(RegExp(r'\s+')).first;

/// À regarder tout de suite : client attendu ou installé, ou erreur dans le dessin.
RoomTint get roomAlert => roomTint(RoomState.seated);

/// Le sol de la salle, bleu nuit comme le menu.
Color get _floor => Palette.current.isDark ? Palette.current.surfaceAlt : Palette.current.sidebar;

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
              width: 12,
              height: 12,
              decoration: BoxDecoration(color: tint.line, shape: BoxShape.circle),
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
    this.guest,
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

  /// Qui l'a réservée ou l'occupe : son nom, et combien de personnes (autant de chaises allumées)
  final ({String? name, int? people}) Function(Json table)? guest;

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
    final placed = [
      for (final t in widget.tables)
        if (t['x'] != null) t,
    ];
    final area = _held ?? _bounds(placed);
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth.isFinite ? box.maxWidth : 360.0;
        final fit = (width / area.width).clamp(44.0, 124.0);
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
                  child: _editing ? CustomPaint(painter: _DotsPainter(cell, const Color(0x40FFFFFF))) : null,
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
          borderRadius: BorderRadius.circular(Radii.card),
          child: ColoredBox(
            color: _floor,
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
        color: terrace ? const Color(0x2645C486) : const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: chosen ? p.accent : const Color(0x33FFFFFF), width: chosen ? 3 : 1),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(landmarkName(l['type'] as String?), style: TypeScale.small.copyWith(color: const Color(0xFFC5CFE6))),
      ),
    );
    return widget.onTapLandmark == null ? IgnorePointer(child: box) : GestureDetector(onTap: () => widget.onTapLandmark!(l), child: box);
  }

  Widget _table(Json t, double cell) {
    final tint = widget.tint(t);
    final chosen = widget.selected != null && RoomPlan.keyOf(t) == widget.selected;
    final seats = t['seats'] as int?;
    final note = widget.note?.call(t) ?? (seats == null || seats == 0 ? null : tr('{0} pl.', [seats]));
    final guest = widget.guest?.call(t);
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
          painter: _TablePainter(
            shape: t['shape'] as String? ?? 'square',
            rotated: t['rotated'] == true,
            seats: seats ?? 0,
            people: guest?.people,
            tint: tint,
            chosen: chosen,
            ring: Palette.current.accent,
          ),
          child: Stack(
            children: [
              Center(child: _inside(t, cell, tint, note, guest)),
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

  /// Dans la table : le numéro en haut à droite, l'heure, le nombre de personnes et le nom en bas.
  /// Sur une petite table, seulement le numéro et une ligne.
  Widget _inside(Json t, double cell, RoomTint tint, String? note, ({String? name, int? people})? guest) {
    final (w, h) = _TablePainter.sizeOf(t['shape'] as String? ?? 'square', t['rotated'] == true);
    final u = cell / 100;
    final number = Text(
      '${t['number']}',
      style: TypeScale.plex(18, weight: FontWeight.w600).copyWith(color: tint.ink, height: 1.05, fontWeight: FontWeight.w700),
    );
    final small = TypeScale.plex(13).copyWith(color: const Color(0xFFDCE3F2), height: 1.15);
    if (cell < 96 || t['shape'] == 'round') {
      return SizedBox(
        width: (w - (t['shape'] == 'round' ? 16 : 14)) * u,
        height: (h - 12) * u,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              number,
              if (note != null && note.isNotEmpty) Text(note, style: small),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      width: w * u,
      height: h * u,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(9, 5, 6, 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Align(alignment: Alignment.topRight, child: number),
            const Spacer(),
            Flexible(
              flex: 12,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomLeft,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (note != null)
                      Text(
                        note,
                        style: small.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    if (guest?.name != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Symbols.person_rounded, size: 13, fill: 1, color: Color(0xFFDCE3F2)),
                          Text('${guest!.people ?? ''} ', style: small),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: max(20, w * u - 44)),
                            child: Text(guest.name!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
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

/// La table et ses chaises, au milieu de sa case : ronds de couleur glissés sous un plateau clair, bord de couleur à gauche.
class _TablePainter extends CustomPainter {
  _TablePainter({required this.shape, required this.rotated, required this.seats, required this.people, required this.tint, required this.chosen, required this.ring});

  final String shape;
  final bool rotated, chosen;
  final int seats;

  /// Personnes attendues : seules leurs chaises sont allumées ; null : toutes
  final int? people;
  final RoomTint tint;
  final Color ring;

  /// Largeur et hauteur du plateau, en centièmes de case.
  static (double, double) sizeOf(String shape, bool rotated) {
    final (w, h) = switch (shape) {
      'round' => (62.0, 62.0),
      'long' => (92.0, 54.0),
      _ => (74.0, 54.0),
    };
    return rotated && shape != 'round' ? (h, w) : (w, h);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 100, c = size.center(Offset.zero);
    final (w, h) = sizeOf(shape, rotated);
    final n = min(seats, 20), first = (n / 2).ceil();
    final lit = min(n, people ?? n);
    // Des chaises plus petites quand elles sont serrées
    final along0 = shape == 'round' ? pi * (w + 12) / max(1, n) : (rotated ? h : w) / max(1, first);
    final r = min(12.0, along0 * .46);
    final on = Paint()..color = tint.bg, off = Paint()..color = const Color(0x26FFFFFF);
    void chair(int i, double x, double y) => canvas.drawCircle(c + Offset(x, y) * u, r * u, i < lit ? on : off);

    for (var i = 0; i < n; i++) {
      if (shape == 'round') {
        final a = 2 * pi * i / n - pi / 2;
        chair(i, cos(a) * (w / 2 + 4), sin(a) * (h / 2 + 4));
      } else {
        // Une personne d'un côté, la suivante en face
        final near = i.isEven, at = i ~/ 2, k = near ? first : n - first, along = (at + .5) / k - .5, side = near ? -1 : 1;
        rotated ? chair(i, side * (w / 2 + 5), along * h) : chair(i, along * w, side * (h / 2 + 5));
      }
    }
    final body = RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: w * u, height: h * u), Radius.circular(shape == 'round' ? w * u / 2 : 6 * u));
    // Plateau en verre dépoli : le sol, éclairci, avec une trace des chaises dessous
    canvas.drawRRect(body, Paint()..color = const Color(0xE0425070));
    canvas.drawRRect(
      body,
      Paint()
        ..color = shape == 'round' ? tint.line : const Color(0x40FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = shape == 'round' ? max(1.5, 2.6 * u) : 1,
    );
    if (shape != 'round') {
      canvas.save();
      canvas.clipRRect(body);
      canvas.drawRect(Rect.fromLTWH(body.left, body.top, max(3, 3.4 * u), body.height), Paint()..color = tint.line);
      canvas.restore();
    }
    if (chosen) {
      canvas.drawRRect(
        body.inflate(3.5 * u),
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(2.5, 4 * u),
      );
    }
  }

  @override
  bool shouldRepaint(_TablePainter o) => o.shape != shape || o.rotated != rotated || o.seats != seats || o.people != people || o.tint != tint || o.chosen != chosen;
}
