import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';

/// Dessin de la salle en relief : sol, murs, fenêtres, meubles et plantes, vus d'en haut et d'un peu devant.
/// Rien ici ne vient du serveur : les murs et les plantes suivent la place des tables et des repères.
abstract final class RoomInk {
  static const ink = Color(0xFF14203F), pen = Color(0xFF2D4A84), navy = Color(0xFF22365C);

  /// Autour de la salle
  static const air = Color(0xFFDCE7FA), airLow = Color(0xFFEDF3FD);
  static const floor = Color(0xFFF0F2F5), joint = Color(0xFFDCE1E9), stone = Color(0xFFE7E9EB);
  static const wallTop = Color(0xFFFBFAF7), wallBack = Color(0xFFD7DCE6), wallLeft = Color(0xFFE6E9EF), wallFront = Color(0xFFEDEEF1), wallRight = Color(0xFFD3D9E4);
  static const glass = Color(0xFFC9DCF8), mat = Color(0xFF9AA8C0), steel = Color(0xFFC3CCDB), tile = Color(0xFFF7F9FB);
  static const shade = Color(0xFF1F2F57), halo = Color(0xFFA9C3F7);

  /// Chaise où personne n'est attendu
  static const seat = Color(0xFFE4EBF7);
}

/// Images des chaises et des plantes, calculées en 3D une fois pour toutes (voir assets/room/LISEZMOI.md).
/// Les chaises sont blanches : le plan les colore. Tant qu'elles ne sont pas chargées, un dessin simple les remplace.
abstract final class RoomSprites {
  static ui.Image? chairs, plants;
  static final ready = ValueNotifier(false);
  static bool _asked = false;

  static Future<void> load() async {
    if (_asked) return;
    _asked = true;
    Future<ui.Image> open(String name) async {
      final data = await rootBundle.load('assets/room/$name');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      return (await codec.getNextFrame()).image;
    }

    try {
      final both = await Future.wait([open('chairs.webp'), open('plants.webp')]);
      chairs = both[0];
      plants = both[1];
      ready.value = true;
    } catch (_) {
      _asked = false; // Coupure : on réessaie au prochain plan
    }
  }
}

/// Où tombe un point de la salle à l'écran. De face, une case reste carrée ; de trois quarts, la salle tourne un peu.
class RoomView {
  RoomView({required this.room, required this.cell, required this.scale, required this.turned, this.margin = .3}) {
    final z = high * kz + .16;
    final c = [
      for (final p in [room.topLeft, room.topRight, room.bottomRight, room.bottomLeft]) _flat(p.dx, p.dy),
    ];
    final l = c.map((p) => p.dx).reduce(min) - margin, r = c.map((p) => p.dx).reduce(max) + margin;
    final t = c.map((p) => p.dy).reduce(min) - z, b = c.map((p) => p.dy).reduce(max) + margin + .12;
    _origin = Offset(l, t);
    size = Size(r - l, b - t) * cell;
  }

  final Rect room;
  final double cell, margin;

  /// Agrandissement des meubles quand les tables sont loin les unes des autres
  final double scale;
  final bool turned;
  late final Offset _origin;
  late final Size size;

  static const _angle = 22 * pi / 180;
  double get _c => turned ? cos(_angle) : 1;
  double get _s => turned ? sin(_angle) : 0;
  double get _ky => turned ? .78 : 1;

  /// Ce que vaut une hauteur à l'écran
  double get kz => turned ? .64 : .57;

  /// Hauteur des murs, en cases
  double get high => .78 * scale;

  /// Taille d'un meuble : une unité des images, en cases
  double get unit => .62 * scale;
  double get tableTop => .58 * unit;

  Offset _flat(double x, double y) => Offset(x * _c - y * _s, (x * _s + y * _c) * _ky);
  Offset at(double x, double y, [double z = 0]) => (_flat(x, y) - _origin - Offset(0, z * kz)) * cell;

  /// Du fond vers l'avant : ce qui est devant se dessine après
  double depth(double x, double y) => x * _s + y * _c;

  /// Un déplacement vu de l'écran (droite, avant), en cases de la salle
  Offset seen(double right, double front) => Offset(right * _c + front * _s, -right * _s + front * _c);

  /// Une forme posée à plat à la hauteur [z]
  Path flat(Path p, [double z = 0]) {
    final o = at(0, 0, z), m = Float64List(16);
    m[0] = _c * cell;
    m[1] = _s * _ky * cell;
    m[4] = -_s * cell;
    m[5] = _c * _ky * cell;
    m[10] = m[15] = 1;
    m[12] = o.dx;
    m[13] = o.dy;
    return p.transform(m);
  }

  /// Angle à l'écran d'une direction de la salle
  double heading(double angle) => angle + (turned ? _angle : 0);

  @override
  bool operator ==(Object other) => other is RoomView && other.room == room && other.cell == cell && other.scale == scale && other.turned == turned && other.margin == margin;
  @override
  int get hashCode => Object.hash(room, cell, scale, turned, margin);
}

double _n(Object? v) => (v as num? ?? 0).toDouble();

Rect markRect(Json m) => Rect.fromLTWH(_n(m['x']), _n(m['y']), _n(m['w']), _n(m['h']));

/// Une pièce ou un comptoir posé près d'un mur le touche : pas de couloir vide derrière la cuisine.
Rect againstWall(Rect r, Rect room) => Rect.fromLTRB(
  r.left - room.left < .5 ? room.left : r.left,
  r.top - room.top < .5 ? room.top : r.top,
  room.right - r.right < .5 ? room.right : r.right,
  room.bottom - r.bottom < .5 ? room.bottom : r.bottom,
);

/// Le comptoir dans la place du bar, sans ses tabourets, et le côté des tabourets (0 haut, 1 droite, 2 bas, 3 gauche).
(Rect, int) barCounter(Rect mark, Rect room) {
  final r = againstWall(mark, room);
  if (r.width >= r.height) {
    final high = mark.center.dy < room.center.dy, d = r.height * .66;
    return (Rect.fromLTWH(r.left, high ? r.top : r.bottom - d, r.width, d), high ? 2 : 0);
  }
  final left = mark.center.dx < room.center.dx, d = r.width * .66;
  return (Rect.fromLTWH(left ? r.left : r.right - d, r.top, d, r.height), left ? 1 : 3);
}

/// Côté du mur le plus proche d'un repère (0 haut, 1 droite, 2 bas, 3 gauche) ; nul s'il est au milieu de la salle.
int? wallSide(Rect r, Rect room) {
  final gaps = [r.top - room.top, room.right - r.right, room.bottom - r.bottom, r.left - room.left];
  var best = 0;
  for (var i = 1; i < 4; i++) {
    if (gaps[i] < gaps[best] - .01) best = i;
  }
  return gaps[best] <= .75 ? best : null;
}

/// Un mur droit : son côté (0 fond, 1 droite, 2 devant, 3 gauche), sa place, d'où à où, et s'il déborde à chaque bout pour fermer l'angle.
typedef RoomWall = ({int side, double at, double from, double to, bool capFrom, bool capTo});

/// Le contour d'une salle à angles droits, dans le sens des aiguilles d'une montre : un rectangle, un L, un décrochement…
class RoomShape {
  RoomShape(this.corners) {
    final n = corners.length;
    // Un angle rentrant : le mur d'à côté le ferme déjà
    bool out(int i) {
      final a = corners[i] - corners[(i - 1 + n) % n], b = corners[(i + 1) % n] - corners[i];
      return a.dx * b.dy - a.dy * b.dx > 0;
    }

    walls = [
      for (var i = 0; i < n; i++)
        () {
          final j = (i + 1) % n, a = corners[i], b = corners[j], d = b - a;
          if (d.dx.abs() > d.dy.abs()) {
            return d.dx > 0
                ? (side: 0, at: a.dy, from: a.dx, to: b.dx, capFrom: out(i), capTo: out(j))
                : (side: 2, at: a.dy, from: b.dx, to: a.dx, capFrom: out(j), capTo: out(i));
          }
          return d.dy > 0
              ? (side: 1, at: a.dx, from: a.dy, to: b.dy, capFrom: out(i), capTo: out(j))
              : (side: 3, at: a.dx, from: b.dy, to: a.dy, capFrom: out(j), capTo: out(i));
        }(),
    ];
    floor = Path()..addPolygon(corners, true);
  }

  RoomShape.box(Rect r) : this([r.topLeft, r.topRight, r.bottomRight, r.bottomLeft]);

  final List<Offset> corners;
  late final List<RoomWall> walls;
  late final Path floor;

  late final Rect bounds = floor.getBounds();

  /// Les murs autour d'un point : le plus proche de chaque côté.
  Rect around(Offset p) {
    final b = bounds;
    var l = b.left, t = b.top, r = b.right, d = b.bottom;
    for (final w in walls) {
      final k = w.side.isEven ? p.dx : p.dy;
      if (k < w.from || k > w.to) continue;
      switch (w.side) {
        case 0 when w.at <= p.dy:
          t = max(t, w.at);
        case 1 when w.at >= p.dx:
          r = min(r, w.at);
        case 2 when w.at >= p.dy:
          d = min(d, w.at);
        case 3 when w.at <= p.dx:
          l = max(l, w.at);
      }
    }
    return Rect.fromLTRB(l, t, r, d);
  }

  /// Le mur posé au sol, épais de [t]
  static Rect thick(RoomWall w, double t) {
    final a = w.from - (w.capFrom ? t : 0), b = w.to + (w.capTo ? t : 0);
    return switch (w.side) {
      0 => Rect.fromLTRB(a, w.at - t, b, w.at),
      1 => Rect.fromLTRB(w.at, a, w.at + t, b),
      2 => Rect.fromLTRB(a, w.at, b, w.at + t),
      _ => Rect.fromLTRB(w.at - t, a, w.at, b),
    };
  }
}

/// Places des plantes, en cases : les coins puis le long des murs, jamais sur une table, un repère, une porte ou une fenêtre.
List<Offset> plantSpots(Rect room, List<Rect> busy, {double inset = .2, double radius = .17}) {
  final spots = <Offset>[
    Offset(room.left + inset, room.top + inset),
    Offset(room.right - inset, room.top + inset),
    Offset(room.right - inset, room.bottom - inset),
    Offset(room.left + inset, room.bottom - inset),
  ];
  for (var x = room.left + 2.5; x < room.right - 1.5; x += 2.5) {
    spots
      ..add(Offset(x, room.top + inset))
      ..add(Offset(x, room.bottom - inset));
  }
  for (var y = room.top + 2.5; y < room.bottom - 1.5; y += 2.5) {
    spots
      ..add(Offset(room.left + inset, y))
      ..add(Offset(room.right - inset, y));
  }
  return [
    for (final s in spots)
      if (!busy.any((b) => b.overlaps(Rect.fromCircle(center: s, radius: radius)))) s,
  ];
}

/// Une table à dessiner : sa forme, ses couleurs, ses chaises.
class RoomTable {
  const RoomTable({required this.center, required this.shape, required this.rotated, required this.seats, required this.people, required this.top, required this.chairs, required this.chosen});

  final Offset center;
  final String shape;
  final bool rotated, chosen;
  final int seats;

  /// Personnes attendues : seules leurs chaises sont en couleur ; null : toutes
  final int? people;
  final Color top, chairs;

  /// Largeur et profondeur du plateau, en cases.
  static Size sizeOf(String shape, bool rotated, int seats) {
    final (w, h) = switch (shape) {
      'round' => (.62, .62),
      'long' => (.92, .52),
      // Plus de monde, plus de place
      _ => (seats <= 2 ? .58 : seats <= 4 ? .68 : seats <= 6 ? .8 : .92, .52),
    };
    return rotated && shape != 'round' ? Size(h, w) : Size(w, h);
  }
}

/// La salle entière. Les numéros, les heures et les noms se posent par-dessus.
class RoomPainter extends CustomPainter {
  RoomPainter({required this.view, required this.tables, required this.landmarks, required this.dots, this.outdoor = false, this.facade = false, RoomShape? shape}) : shape = shape ?? RoomShape.box(view.room), super(repaint: RoomSprites.ready);

  final RoomView view;
  final List<RoomTable> tables;
  final List<Json> landmarks;

  /// Un point au milieu de chaque case, pour aligner les tables en dessinant.
  final bool dots;

  /// Dehors : dalles et haie, au lieu des murs.
  final bool outdoor;

  /// Terrasse contre l'établissement : la façade au fond, la haie devant seulement
  final bool facade;

  /// Le vrai contour de la salle ; un rectangle si on ne l'a pas dessiné
  final RoomShape shape;

  Rect _near(Rect r) => shape.around(r.center);
  bool get _walled => !outdoor || facade;

  Rect get room => shape.bounds;
  double get _thick => .11 * view.scale;

  static Path _rect(Rect r) => Path()..addRect(r);
  static Paint _fill(Color c) => Paint()..color = c;

  void _quad(Canvas canvas, List<Offset> p, Color c) => canvas.drawPath(Path()..addPolygon(p, true), _fill(c));

  /// Une boîte posée au sol : le dessus, le devant et, de trois quarts, le côté droit.
  void _box(Canvas canvas, Rect r, double z0, double z1, {Color top = RoomInk.wallTop, Color front = RoomInk.wallFront, Color right = RoomInk.wallRight}) {
    _quad(canvas, [view.at(r.left, r.bottom, z0), view.at(r.right, r.bottom, z0), view.at(r.right, r.bottom, z1), view.at(r.left, r.bottom, z1)], front);
    if (view.turned) _quad(canvas, [view.at(r.right, r.bottom, z0), view.at(r.right, r.top, z0), view.at(r.right, r.top, z1), view.at(r.right, r.bottom, z1)], right);
    canvas.drawPath(view.flat(_rect(r), z1), _fill(top));
  }

  /// Où tombe l'ombre d'un point haut de [z] : la lumière vient de la gauche et du fond
  Offset _sun(double z) => view.seen(.66 * z, .41 * z);

  @override
  void paint(Canvas canvas, Size size) {
    final t = _thick;
    var slab = shape.floor;
    for (final w in shape.walls) {
      slab = Path.combine(PathOperation.union, slab, _rect(RoomShape.thick(w, t)));
    }
    // Ombre de la salle sur le fond
    canvas.drawPath(
      view.flat(slab.shift(_sun(.35))),
      Paint()
        ..color = RoomInk.shade.withValues(alpha: .22)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, view.cell * .12),
    );
    // L'épaisseur du sol, vue de devant et de droite
    final low = -.14 * view.scale;
    for (final w in shape.walls) {
      final r = RoomShape.thick(w, t);
      if (w.side == 2) _quad(canvas, [view.at(r.left, r.bottom, low), view.at(r.right, r.bottom, low), view.at(r.right, r.bottom), view.at(r.left, r.bottom)], RoomInk.wallFront);
      if (w.side == 1 && view.turned) _quad(canvas, [view.at(r.right, r.bottom, low), view.at(r.right, r.top, low), view.at(r.right, r.top), view.at(r.right, r.bottom)], RoomInk.wallRight);
    }
    canvas.drawPath(view.flat(slab), _fill(RoomInk.wallTop));
    canvas.drawPath(view.flat(shape.floor), _fill(outdoor ? RoomInk.stone : RoomInk.floor));

    final openings = _walled ? _openings() : const <_Opening>[];
    canvas.save();
    canvas.clipPath(view.flat(shape.floor));
    _joints(canvas);
    if (_walled) _wallShade(canvas, openings);
    for (final m in landmarks) {
      if (m['type'] == 'terrace') _terrace(canvas, againstWall(markRect(m), _near(markRect(m))));
    }
    canvas.restore();
    if (dots) {
      // Aussi hors des murs, où l'on peut poser une table avant de les tracer
      final all = view.room, dot = _fill(const Color(0x4D2D4A84));
      for (var y = all.top.ceilToDouble() + .5; y < all.bottom; y++) {
        for (var x = all.left.ceilToDouble() + .5; x < all.right; x++) {
          canvas.drawCircle(view.at(x, y), 1.4, dot);
        }
      }
    }

    if (outdoor && !facade) _hedge(canvas, back: true);
    if (_walled) {
      // Les murs hauts, du fond vers l'avant ; ceux de devant et de droite restent bas pour voir la salle
      final tall = [
        for (final w in shape.walls)
          if (w.side == 0 || (w.side == 3 && !facade)) w,
      ]..sort((a, b) => _depthOf(a).compareTo(_depthOf(b)));
      for (final w in tall) {
        _wall(canvas, w, openings);
      }
      for (final o in openings) {
        _onGround(canvas, o);
      }
    }

    final busy = [
      for (final x in tables) Rect.fromCenter(center: x.center, width: .94 * view.scale, height: .94 * view.scale),
      for (final m in landmarks)
        if (m['type'] == 'entrance' || m['type'] == 'window') _toWall(markRect(m)) else againstWall(markRect(m), _near(markRect(m))),
    ];
    final r = .22 * view.scale;
    // Une plante cache ce qui est derrière elle : quelques-unes, dans les coins seulement
    final plants = shape.corners.length > 4 ? _corners(busy, r) : plantSpots(room, busy, inset: r + .02, radius: r).where((s) => (s.dx - room.left < 1 || room.right - s.dx < 1) && (s.dy - room.top < 1 || room.bottom - s.dy < 1)).toList();

    // Les ombres d'abord : aucune ne tombe sur un meuble
    canvas.save();
    canvas.clipPath(view.flat(_rect(view.room)));
    for (final x in tables) {
      if (x.chosen) canvas.drawPath(view.flat(Path()..addOval(Rect.fromCircle(center: x.center, radius: .6 * view.scale))), _fill(RoomInk.halo));
    }
    for (final x in tables) {
      _tableShade(canvas, x);
    }
    _chairs(canvas, [for (final x in tables) ..._seats(x)], shade: true);
    canvas.restore();

    final things = <(double, VoidCallback)>[
      for (final x in tables) (view.depth(x.center.dx, x.center.dy), () => _table(canvas, x)),
      for (final p in plants) (view.depth(p.dx, p.dy), () => _plant(canvas, p, .42 * view.scale)),
      for (final m in landmarks)
        if (againstWall(markRect(m), _near(markRect(m))) case final Rect at)
          switch (m['type']) {
            'bar' => (view.depth(at.center.dx, at.center.dy), () => _bar(canvas, markRect(m))),
            'kitchen' => (view.depth(at.center.dx, at.center.dy), () => _kitchen(canvas, at)),
            'toilets' => (view.depth(at.center.dx, at.center.dy), () => _toilets(canvas, at)),
            _ => (0, () {}),
          },
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, draw) in things) {
      draw();
    }
    if (outdoor) _hedge(canvas, back: false);
  }

  /// Une plante dans chaque coin libre de la salle.
  List<Offset> _corners(List<Rect> busy, double r) => [
    for (final c in shape.corners)
      for (final d in const [Offset(1, 1), Offset(-1, 1), Offset(-1, -1), Offset(1, -1)])
        if (c + d * (r + .02) case final Offset s)
          if (shape.floor.contains(s) && _near(Rect.fromCircle(center: s, radius: .01)).inflate(.001).contains(s) && _snug(s, r) && !busy.any((b) => b.overlaps(Rect.fromCircle(center: s, radius: r)))) s,
  ];

  /// Deux murs tout proches : c'est bien un coin, pas un passage
  bool _snug(Offset s, double r) {
    final n = shape.around(s), k = r + .03;
    return (s.dx - n.left < k || n.right - s.dx < k) && (s.dy - n.top < k || n.bottom - s.dy < k) && n.width > 1.2 && n.height > 1.2;
  }

  double _depthOf(RoomWall w) => w.side == 0 ? view.depth((w.from + w.to) / 2, w.at) : view.depth(w.at, (w.from + w.to) / 2);

  /// Un mur haut : sa face vers la salle, son dessus et le bout qu'on voit.
  void _wall(Canvas canvas, RoomWall w, List<_Opening> openings) {
    final h = view.high, r = RoomShape.thick(w, _thick);
    _face(canvas, w, openings);
    if (w.side == 0) {
      if (view.turned) _quad(canvas, [view.at(r.right, r.bottom), view.at(r.right, r.top), view.at(r.right, r.top, h), view.at(r.right, r.bottom, h)], RoomInk.wallRight);
    } else {
      _quad(canvas, [view.at(r.left, r.bottom), view.at(r.right, r.bottom), view.at(r.right, r.bottom, h), view.at(r.left, r.bottom, h)], RoomInk.wallFront);
    }
    canvas.drawPath(view.flat(_rect(r), h), _fill(RoomInk.wallTop));
  }

  /// Un repère du mur occupe aussi la place entre lui et ce mur.
  Rect _toWall(Rect r) {
    final near = _near(r);
    return switch (wallSide(r, near)) {
      0 => Rect.fromLTRB(r.left, near.top, r.right, r.bottom),
      1 => Rect.fromLTRB(r.left, r.top, near.right, r.bottom),
      2 => Rect.fromLTRB(r.left, r.top, r.right, near.bottom),
      3 => Rect.fromLTRB(near.left, r.top, r.right, r.bottom),
      _ => r,
    };
  }

  /// De grandes dalles claires, d'une case à une case et demie.
  void _joints(Canvas canvas) {
    final pen = Paint()
      ..color = RoomInk.joint
      ..strokeWidth = max(.8, view.cell * .014);
    final step = outdoor ? .75 : 1.0 * view.scale.clamp(1, 1.3);
    final nx = max(1, (room.width / step).round()), ny = max(1, (room.height / step).round());
    for (var i = 1; i < nx; i++) {
      final x = room.left + room.width * i / nx;
      canvas.drawLine(view.at(x, room.top), view.at(x, room.bottom), pen);
    }
    for (var i = 1; i < ny; i++) {
      final y = room.top + room.height * i / ny;
      canvas.drawLine(view.at(room.left, y), view.at(room.right, y), pen);
    }
  }

  /// Portes et fenêtres posées contre un mur. Sans fenêtre dessinée, le mur du fond et celui de gauche en reçoivent, pour le décor.
  List<_Opening> _openings() {
    final out = <_Opening>[];
    for (final m in landmarks) {
      if (m['type'] != 'window' && m['type'] != 'entrance') continue;
      final r = markRect(m), near = _near(r), side = wallSide(r, near);
      if (side == null) continue;
      final at = switch (side) { 0 => near.top, 1 => near.right, 2 => near.bottom, _ => near.left }, c = side.isEven ? r.center.dx : r.center.dy;
      final wall = shape.walls.where((w) => w.side == side && (w.at - at).abs() < .001 && w.from <= c && c <= w.to).firstOrNull;
      if (wall == null) continue;
      final a = max(side.isEven ? r.left : r.top, wall.from + .05), b = min(side.isEven ? r.right : r.bottom, wall.to - .05);
      if (b - a > .1) out.add((side: side, at: at, from: a, to: b, door: m['type'] == 'entrance'));
    }
    if (dots || outdoor || out.any((o) => !o.door)) return out;
    final rooms = [
      for (final m in landmarks)
        if (m['type'] != 'window' && m['type'] != 'entrance') againstWall(markRect(m), _near(markRect(m))),
    ];
    for (final w in shape.walls) {
      if (w.side != 0 && w.side != 3) continue;
      final long = w.to - w.from, n = (long / 2.3).floor(), step = long / max(1, n);
      for (var i = 0; i < n; i++) {
        final c = w.from + step * (i + .5), o = (side: w.side, at: w.at, from: c - .68, to: c + .68, door: false);
        final spot = w.side == 0 ? Rect.fromLTRB(o.from, w.at, o.to, w.at + .1) : Rect.fromLTRB(w.at, o.from, w.at + .1, o.to);
        if (rooms.any(spot.overlaps) || out.any((d) => d.side == w.side && d.at == w.at && d.from < o.to + .1 && o.from < d.to + .1)) continue;
        out.add(o);
      }
    }
    return out;
  }

  static (double, double) _heights(_Opening o) => o.door ? (0, .88) : (.32, .84);

  /// L'ombre des murs sur le sol, percée par le jour des fenêtres.
  void _wallShade(Canvas canvas, List<_Opening> openings) {
    final h = view.high, d = _sun(h);
    Path cast(Offset a, Offset b, double low, double high) {
      final l = _sun(low), k = _sun(high);
      return Path()..addPolygon([a + l, b + l, b + k, a + k], true);
    }

    var dark = Path();
    for (final w in shape.walls) {
      if (w.side == 0) dark = Path.combine(PathOperation.union, dark, cast(Offset(w.from, w.at), Offset(w.to + (w.capTo ? d.dx.abs() : 0), w.at), 0, h));
      if (w.side == 3 && !facade) dark = Path.combine(PathOperation.union, dark, cast(Offset(w.at, w.from - (w.capFrom ? d.dy.abs() : 0)), Offset(w.at, w.to + (w.capTo ? d.dy.abs() : 0)), 0, h));
    }
    for (final o in openings) {
      if (o.side != 0 && o.side != 3) continue;
      final (low, high) = _heights(o);
      Offset p(double k) => o.side == 0 ? Offset(k, o.at) : Offset(o.at, k);
      dark = Path.combine(PathOperation.difference, dark, cast(p(o.from), p(o.to), low * h, high * h));
    }
    canvas.drawPath(
      view.flat(dark),
      Paint()
        ..color = RoomInk.shade.withValues(alpha: .15)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, max(1, view.cell * .02)),
    );
  }

  /// La face intérieure du mur du fond (0) ou de gauche (3), avec ses ouvertures.
  void _face(Canvas canvas, RoomWall w, List<_Opening> openings) {
    final side = w.side;
    if (side == 3 && !view.turned) return; // De face, on n'en voit que l'épaisseur
    final h = view.high;
    Offset p(double k, double z) => side == 0 ? view.at(k, w.at, z * h) : view.at(w.at, k, z * h);
    final a = w.from, b = w.to + (side == 0 && w.capTo && !view.turned ? _thick : 0);
    _quad(canvas, [p(a, 0), p(b, 0), p(b, 1), p(a, 1)], side == 0 ? RoomInk.wallBack : RoomInk.wallLeft);
    final frame = Paint()
      ..color = RoomInk.navy
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = max(1.4, view.cell * view.scale * .028);
    for (final o in openings) {
      if (o.side != side || o.at != w.at || o.from < w.from || o.to > w.to) continue;
      final (low, high) = _heights(o);
      final shape = Path()..addPolygon([p(o.from, low), p(o.to, low), p(o.to, high), p(o.from, high)], !o.door);
      canvas.drawPath(shape, _fill(o.door ? RoomInk.air : RoomInk.glass));
      if (o.door) {
        // Le montant du haut et des côtés ; en bas on passe
        canvas.drawPath(Path()..addPolygon([p(o.from, 0), p(o.from, high), p(o.to, high), p(o.to, 0)], false), frame);
      } else {
        canvas.drawPath(shape, frame);
        final c = (o.from + o.to) / 2;
        canvas.drawLine(p(c, low), p(c, high), frame);
      }
    }
  }

  /// Le tapis d'une porte, et les ouvertures des murs bas de devant et de droite.
  void _onGround(Canvas canvas, _Opening o) {
    final t = _thick, deep = .34 * view.scale;
    Rect along(double near, double far) => switch (o.side) {
      0 => Rect.fromLTRB(o.from, o.at + near, o.to, o.at + far),
      1 => Rect.fromLTRB(o.at - far, o.from, o.at - near, o.to),
      2 => Rect.fromLTRB(o.from, o.at - far, o.to, o.at - near),
      _ => Rect.fromLTRB(o.at + near, o.from, o.at + far, o.to),
    };
    if (o.side == 1 || o.side == 2) canvas.drawPath(view.flat(_rect(along(-t, 0))), _fill(o.door ? RoomInk.mat : RoomInk.glass));
    if (o.door) canvas.drawPath(view.flat(Path()..addRRect(RRect.fromRectAndRadius(along(.05, deep).deflate(.03), Radius.circular(.04 * view.scale)))), _fill(RoomInk.mat));
  }

  Path _shapeOf(RoomTable t) {
    final s = RoomTable.sizeOf(t.shape, t.rotated, t.seats) * view.scale, r = Rect.fromCenter(center: t.center, width: s.width, height: s.height);
    return t.shape == 'round' ? (Path()..addOval(r)) : (Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(.1 * view.scale))));
  }

  void _tableShade(Canvas canvas, RoomTable t) => canvas.drawPath(
    view.flat(_shapeOf(t).shift(_sun(view.tableTop))),
    Paint()
      ..color = RoomInk.shade.withValues(alpha: .24)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, max(1, view.cell * .025)),
  );

  /// Chaises d'une table : place au sol, côté du dossier, taille, couleur.
  List<_Seat> _seats(RoomTable t) {
    final s = view.scale, box = RoomTable.sizeOf(t.shape, t.rotated, t.seats) * s, w = box.width, h = box.height;
    final n = min(t.seats, 20), first = (n / 2).ceil(), lit = min(n, t.people ?? n);
    final round = t.shape == 'round', gap = .1 * s;
    // Des chaises plus petites quand elles sont serrées
    final room = round ? pi * (w + 2 * gap) / max(1, n) : (t.rotated ? h : w) * 1.04 / max(1, first);
    final size = min(1.0, room / (.4 * view.unit));
    return [
      for (var i = 0; i < n; i++)
        () {
          final color = i < lit ? t.chairs : RoomInk.seat;
          if (round) {
            final a = 2 * pi * i / n - pi / 2;
            return (at: t.center + Offset(cos(a) * (w / 2 + gap), sin(a) * (h / 2 + gap)), back: a, size: size, color: color);
          }
          // Une personne d'un côté, la suivante en face
          final near = i.isEven, k = near ? first : n - first, along = ((i ~/ 2 + .5) / k - .5) * 1.02, side = near ? -1 : 1;
          // Devant la table, la chaise se glisse sous le plateau
          final tuck = t.rotated || near ? gap : gap * (view.turned ? .7 : .35);
          return t.rotated
              ? (at: t.center + Offset(side * (w / 2 + gap), along * h), back: near ? pi : 0.0, size: size, color: color)
              : (at: t.center + Offset(along * w, side * (h / 2 + tuck)), back: side * pi / 2, size: size, color: color);
        }(),
    ];
  }

  void _chairs(Canvas canvas, List<_Seat> seats, {bool shade = false}) {
    if (seats.isEmpty) return;
    final image = RoomSprites.chairs, u = view.unit * view.cell;
    if (image == null) {
      for (final s in seats) {
        final c = view.at(s.at.dx, s.at.dy, shade ? 0 : .34 * view.unit), r = .19 * u * s.size;
        canvas.drawOval(Rect.fromCenter(center: c, width: 2 * r, height: 1.7 * r), _fill(shade ? RoomInk.shade.withValues(alpha: .15) : s.color));
      }
      return;
    }
    // L'image d'une chaise : 160 points de côté pour .8 unité ; son ombre : 1,3 unité
    final wide = shade ? 1.3 : .8;
    final (ax, ay) = shade ? (.331, .437) : (.5, .701);
    canvas.drawAtlas(
      image,
      [for (final s in seats) RSTransform.fromComponents(rotation: 0, scale: wide * u * s.size / 160, anchorX: ax * 160, anchorY: ay * 160, translateX: view.at(s.at.dx, s.at.dy).dx, translateY: view.at(s.at.dx, s.at.dy).dy)],
      [
        for (final s in seats)
          if ((view.heading(s.back) / (pi / 16)).round() % 32 case final int k) Rect.fromLTWH(k % 8 * 160.0, k ~/ 8 * 160.0 + (shade ? 640 : 0), 160, 160),
      ],
      [for (final s in seats) shade ? RoomInk.shade.withValues(alpha: .62) : s.color],
      BlendMode.modulate,
      null,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  void _table(Canvas canvas, RoomTable t) {
    final seats = _seats(t)..sort((a, b) => view.depth(a.at.dx, a.at.dy).compareTo(view.depth(b.at.dx, b.at.dy)));
    final here = view.depth(t.center.dx, t.center.dy);
    _chairs(canvas, [for (final s in seats) if (view.depth(s.at.dx, s.at.dy) < here) s]);
    // Le pied, puis le plateau et son épaisseur
    final z = view.tableTop, thick = .055 * view.unit, r = .05 * view.unit * view.cell;
    final foot = view.at(t.center.dx, t.center.dy), top = view.at(t.center.dx, t.center.dy, z - thick);
    canvas.drawOval(Rect.fromCenter(center: foot, width: r * 7, height: r * 5), _fill(RoomInk.navy));
    canvas.drawRect(Rect.fromLTRB(foot.dx - r, top.dy, foot.dx + r, foot.dy), _fill(RoomInk.navy));
    final shape = _shapeOf(t), edge = Color.lerp(t.top, RoomInk.shade, .28)!;
    for (var i = 0; i < 4; i++) {
      canvas.drawPath(view.flat(shape, z - thick * (1 - i / 4)), _fill(edge));
    }
    final face = view.flat(shape, z), box = face.getBounds();
    canvas.drawPath(
      face,
      Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(t.top, Colors.white, .16)!, t.top]).createShader(box),
    );
    _chairs(canvas, [for (final s in seats) if (view.depth(s.at.dx, s.at.dy) >= here) s]);
  }

  /// Une image de plante posée au sol. [size] : son échelle, en cases pour une unité.
  void _sprite(Canvas canvas, Rect from, Offset spot, double wide, double ax, double ay) {
    final image = RoomSprites.plants, c = view.at(spot.dx, spot.dy), w = wide * view.cell;
    if (image == null) {
      canvas.drawCircle(c, w * .12, _fill(const Color(0xFF8FA9A0)));
      return;
    }
    canvas.drawImageRect(image, from, Rect.fromLTWH(c.dx - ax * w, c.dy - ay * w, w, w), Paint()..filterQuality = FilterQuality.medium);
  }

  void _plant(Canvas canvas, Offset at, double size) => _sprite(canvas, const Rect.fromLTWH(0, 0, 384, 384), at, 3.4 * size, .353, .512);
  void _bush(Canvas canvas, Offset at, double size) => _sprite(canvas, const Rect.fromLTWH(384, 0, 160, 160), at, 1.2 * size, .417, .572);

  /// Une haie taillée autour de la terrasse : le fond et la gauche avant les tables, le reste après.
  void _hedge(Canvas canvas, {required bool back}) {
    const step = .3;
    final out = _thick * .4;
    final doors = [
      for (final m in landmarks)
        if (m['type'] == 'entrance') _toWall(markRect(m)).inflate(.12),
    ];
    final spots = <Offset>[
      for (final w in shape.walls)
        if (back ? w.side == 0 || w.side == 3 : w.side == 2 || (w.side == 1 && !facade))
          for (var k = w.from + (w.side.isEven ? 0 : step); k <= w.to + .01; k += step)
            switch (w.side) {
              0 => Offset(k, w.at - out),
              1 => Offset(w.at + out, k),
              2 => Offset(k, w.at + out),
              _ => Offset(w.at - out, k),
            },
    ]..sort((a, b) => view.depth(a.dx, a.dy).compareTo(view.depth(b.dx, b.dy)));
    for (final s in spots) {
      if (!doors.any((d) => d.contains(s))) _bush(canvas, s, .52);
    }
  }

  void _terrace(Canvas canvas, Rect r) {
    canvas.drawPath(view.flat(_rect(r)), _fill(const Color(0xFFDFE8F6)));
    final pen = Paint()
      ..color = const Color(0xFFC6D4EA)
      ..strokeWidth = max(.8, view.cell * .014);
    for (var x = r.left; x < r.right; x += .2) {
      canvas.drawLine(view.at(x, r.top), view.at(x, r.bottom), pen);
    }
    for (var x = r.left + .12; x < r.right; x += .3) {
      _bush(canvas, Offset(x, r.top + .12), .42);
    }
  }

  void _shadeOf(Canvas canvas, Rect r, double z) => canvas.drawPath(
    view.flat(Path.combine(PathOperation.union, _rect(r), _rect(r.shift(_sun(z))))),
    Paint()
      ..color = RoomInk.shade.withValues(alpha: .16)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, max(1, view.cell * .03)),
  );

  /// Comptoir : façade bleu nuit, plateau clair, tabourets du côté de la salle.
  void _bar(Canvas canvas, Rect mark) {
    final near = _near(mark);
    var (r, side) = barCounter(mark, near);
    // Un bar profond : le comptoir devant, la place du serveur, un meuble contre le mur
    final full = againstWall(mark, near), deep = side.isEven ? full.height : full.width;
    if (deep > 1.2) {
      Rect strip(double from, double to) => switch (side) {
        0 => Rect.fromLTRB(full.left, full.top + from, full.right, full.top + to),
        1 => Rect.fromLTRB(full.right - to, full.top, full.right - from, full.bottom),
        2 => Rect.fromLTRB(full.left, full.bottom - to, full.right, full.bottom - from),
        _ => Rect.fromLTRB(full.left + from, full.top, full.left + to, full.bottom),
      };
      final back = strip(deep - .34, deep);
      _shadeOf(canvas, back, .62 * view.unit);
      _box(canvas, back, 0, .8 * view.unit, top: Colors.white, front: RoomInk.steel, right: RoomInk.mat);
      r = strip(.3 * view.scale, .3 * view.scale + .5);
    }
    final z = .62 * view.unit, seat = .1 * view.scale;
    _shadeOf(canvas, r, z);
    void stools() {
      final long = side.isEven ? r.width : r.height, n = (long / (.36 * view.scale)).floor();
      for (var i = 0; i < n; i++) {
        final k = (i + .5) / n * long, out = seat * 1.5;
        final at = switch (side) {
          0 => Offset(r.left + k, r.top - out),
          1 => Offset(r.right + out, r.top + k),
          2 => Offset(r.left + k, r.bottom + out),
          _ => Offset(r.left - out, r.top + k),
        };
        final foot = view.at(at.dx, at.dy), top = view.at(at.dx, at.dy, .42 * view.unit), w = seat * view.cell;
        canvas.drawOval(Rect.fromCenter(center: foot, width: w * 1.5, height: w * 1.1), _fill(RoomInk.shade.withValues(alpha: .25)));
        canvas.drawRect(Rect.fromLTRB(foot.dx - w * .12, top.dy, foot.dx + w * .12, foot.dy), _fill(RoomInk.navy));
        canvas.drawOval(Rect.fromCenter(center: top.translate(0, w * .22), width: w * 2, height: w * 1.6), _fill(const Color(0xFF9FB2D6)));
        canvas.drawOval(Rect.fromCenter(center: top, width: w * 2, height: w * 1.6), _fill(const Color(0xFFC9D7F0)));
      }
    }

    if (side == 0 || side == 3) stools();
    _box(canvas, r, 0, z, front: const Color(0xFF2B416F), right: RoomInk.navy);
    canvas.drawPath(view.flat(_rect(r.deflate(.05)), z), _fill(Colors.white));
    if (side == 1 || side == 2) stools();
  }

  /// Une pièce fermée par des cloisons basses, son sol carrelé.
  void _closed(Canvas canvas, Rect r, VoidCallback inside) {
    final room = _near(r);
    final t = .07 * view.scale, z = .42 * view.high;
    canvas.drawPath(view.flat(_rect(r)), _fill(RoomInk.tile));
    final pen = Paint()
      ..color = RoomInk.joint
      ..strokeWidth = .8;
    for (var x = r.left + .25; x < r.right; x += .25) {
      canvas.drawLine(view.at(x, r.top), view.at(x, r.bottom), pen);
    }
    for (var y = r.top + .25; y < r.bottom; y += .25) {
      canvas.drawLine(view.at(r.left, y), view.at(r.right, y), pen);
    }
    if (r.top > room.top) _box(canvas, Rect.fromLTRB(r.left, r.top, r.right, r.top + t), 0, z, front: RoomInk.wallBack);
    if (r.left > room.left) _box(canvas, Rect.fromLTRB(r.left, r.top, r.left + t, r.bottom), 0, z);
    inside();
    if (r.right < room.right) _box(canvas, Rect.fromLTRB(r.right - t, r.top, r.right, r.bottom), 0, z);
    if (r.bottom < room.bottom) _box(canvas, Rect.fromLTRB(r.left, r.bottom - t, r.right, r.bottom), 0, z);
  }

  /// Plan de travail, plaque et évier.
  void _kitchen(Canvas canvas, Rect r) => _closed(canvas, r, () {
    final d = min(.36, r.height * .36), z = .5 * view.unit, top = Rect.fromLTWH(r.left + .08, r.top + .08, r.width - .16, d);
    _box(canvas, top, 0, z, top: Colors.white, front: RoomInk.steel, right: RoomInk.mat);
    canvas.drawPath(view.flat(_rect(Rect.fromLTWH(top.left + .1, top.top + d * .18, min(.46, top.width * .4), d * .62)), z), _fill(RoomInk.navy));
    if (top.width > 1.1) canvas.drawPath(view.flat(_rect(Rect.fromLTWH(top.right - .42, top.top + d * .2, .32, d * .58)), z), _fill(RoomInk.glass));
  });

  void _toilets(Canvas canvas, Rect r) => _closed(canvas, r, () {
    final n = max(1, (r.width / .6).floor()), z = .3 * view.unit, k = min(1.0, r.height);
    for (var i = 0; i < n; i++) {
      final x = r.left + r.width * (i + .5) / n;
      _box(canvas, Rect.fromCenter(center: Offset(x, r.top + .14 * k), width: .26 * k, height: .09 * k), 0, z * 1.5, top: Colors.white);
      final bowl = Path()..addOval(Rect.fromCenter(center: Offset(x, r.top + .32 * k), width: .2 * k, height: .26 * k));
      canvas
        ..drawPath(view.flat(bowl), _fill(RoomInk.steel))
        ..drawPath(view.flat(bowl, z), _fill(Colors.white))
        ..drawPath(
          view.flat(bowl, z),
          Paint()
            ..color = RoomInk.steel
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
    }
  });

  // Les tables et les repères bougent sans changer de liste
  @override
  bool shouldRepaint(RoomPainter old) => true;
}

/// Une ouverture dans un mur : son côté (0 haut, 1 droite, 2 bas, 3 gauche), et d'où à où le long de ce mur.
typedef _Opening = ({int side, double at, double from, double to, bool door});

/// Une chaise : sa place, le côté de son dossier, sa taille et sa couleur.
typedef _Seat = ({Offset at, double back, double size, Color color});
