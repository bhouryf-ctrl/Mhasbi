import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';

/// Dessins du plan de salle vus du dessus : papier d'architecte, murs, parquet, meubles et plantes.
/// Rien ici ne vient du serveur : les murs et les plantes suivent la place des tables et des repères.
abstract final class RoomInk {
  static const paper = Color(0xFFF5F9FC), grid = Color(0xFFDFE8F2), gridStrong = Color(0xFFC5D5E7);
  static const wall = Color(0xFF17223F), ink = Color(0xFF14203F);

  /// Écriture et cotes, à l'encre bleue
  static const pen = Color(0xFF2D4A84);
  static const floor = Color(0xFFE8DDCC), joint = Color(0x267A5A2E);
  static const wood = Color(0xFFE3BF8D), woodEdge = Color(0xFF9C7443), grain = Color(0x2E7A5227);
  static const stone = Color(0xFFF7F6F3), tile = Color(0xFFF1F4F7), tileLine = Color(0xFFCDD6E2), steel = Color(0xFFC3CCDB);
  static const slab = Color(0xFFE3E4E2), slabLine = Color(0xFFC6C9CC), grass = Color(0xFFB9CFA3);
  static const rug = Color(0xFFDDE2EA), rugLine = Color(0xFF8D9AB2);
  static const seat = Color(0xFFF1F4F8);
  static const glass = Color(0xFF8FB4F2);
  static const leaf = Color(0xFF41753A), leafLight = Color(0xFF7FB05E), pot = Color(0xFFEFE9DF), potEdge = Color(0xFFB9AD99);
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

/// Bacs de verdure de chaque côté des fenêtres, quand rien ne gêne.
List<Rect> planters(Rect room, List<Json> landmarks, List<Rect> busy) {
  const long = .8, deep = .24;
  final out = <Rect>[];
  for (final m in landmarks.where((m) => m['type'] == 'window')) {
    final r = markRect(m), side = wallSide(r, room);
    if (side == null) continue;
    final boxes = side.isEven
        ? [for (final x in [r.left - long - .06, r.right + .06]) Rect.fromLTWH(x, side == 0 ? room.top : room.bottom - deep, long, deep)]
        : [for (final y in [r.top - long - .06, r.bottom + .06]) Rect.fromLTWH(side == 3 ? room.left : room.right - deep, y, deep, long)];
    out.addAll([
      for (final b in boxes)
        if (b.left >= room.left && b.top >= room.top && b.right <= room.right && b.bottom <= room.bottom && ![...busy, ...out].any(b.overlaps)) b,
    ]);
  }
  return out;
}

/// Quadrillage bleu pâle, comme un papier de plan.
class PaperPainter extends CustomPainter {
  const PaperPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = RoomInk.paper);
    final fine = Paint()
      ..color = RoomInk.grid
      ..strokeWidth = 1;
    final strong = Paint()
      ..color = RoomInk.gridStrong
      ..strokeWidth = 1;
    for (var i = 0; i * 10 < size.width; i++) {
      canvas.drawLine(Offset(i * 10 + .5, 0), Offset(i * 10 + .5, size.height), i % 5 == 2 ? strong : fine);
    }
    for (var i = 0; i * 10 < size.height; i++) {
      canvas.drawLine(Offset(0, i * 10 + .5), Offset(size.width, i * 10 + .5), i % 5 == 2 ? strong : fine);
    }
  }

  @override
  bool shouldRepaint(PaperPainter old) => false;
}

/// Le sol, les murs, les fenêtres, les repères et les plantes. Les tables se posent par-dessus.
class RoomPainter extends CustomPainter {
  RoomPainter({required this.area, required this.room, required this.cell, required this.tables, required this.landmarks, required this.dots, this.outdoor = false, this.across, this.along, this.letters = const TextStyle()});

  /// Coin et taille du dessin, puis de la salle, en cases.
  final Rect area, room;
  final double cell;
  final List<Json> tables, landmarks;

  /// Un point au milieu de chaque case, pour aligner les tables en dessinant.
  final bool dots;

  /// Dehors : dalles et haie, au lieu du parquet et des murs.
  final bool outdoor;

  /// Ce qui est écrit sur les cotes du haut et de gauche ; nul : pas de cotes.
  final String? across, along;
  final TextStyle letters;

  Offset _at(double x, double y) => Offset((x - area.left) * cell, (y - area.top) * cell);
  Rect _px(Rect r) => Rect.fromPoints(_at(r.left, r.top), _at(r.right, r.bottom));

  @override
  void paint(Canvas canvas, Size size) {
    final inside = _px(room);
    final thick = max(6.0, cell * .12);
    if (across != null) _dimensions(canvas, inside, thick);
    // Ombre douce de la salle sur le papier
    canvas.drawRect(
      inside.inflate(thick).shift(Offset(0, thick * .5)),
      Paint()
        ..color = const Color(0x401D2A4F)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, thick),
    );
    if (outdoor) canvas.drawRect(inside.inflate(thick), Paint()..color = RoomInk.grass);
    canvas.save();
    canvas.clipRect(inside);
    outdoor ? _slabs(canvas, inside) : _parquet(canvas, inside);
    for (final m in landmarks) {
      if (m['type'] == 'terrace') _terrace(canvas, _px(againstWall(markRect(m), room)));
    }
    _rugs(canvas);
    for (final m in landmarks) {
      if (m['type'] == 'window' && !outdoor) _light(canvas, markRect(m), inside);
      if (m['type'] == 'entrance' && !outdoor) _glow(canvas, markRect(m), inside);
    }
    if (dots) {
      final dot = Paint()..color = const Color(0x597A5A2E);
      for (var y = room.top.ceilToDouble() + .5; y < room.bottom; y++) {
        for (var x = room.left.ceilToDouble() + .5; x < room.right; x++) {
          canvas.drawCircle(_at(x, y), 1.4, dot);
        }
      }
    }
    // Le mur fait un peu d'ombre sur le sol
    canvas.drawRect(
      inside,
      Paint()
        ..color = outdoor ? const Color(0x24141F3D) : const Color(0x59141F3D)
        ..style = PaintingStyle.stroke
        ..strokeWidth = thick * 1.2
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, thick * .7),
    );
    canvas.restore();
    if (outdoor) {
      _hedge(canvas, inside.inflate(thick / 2), thick);
    } else {
      canvas.drawRect(
        inside.inflate(thick / 2),
        Paint()
          ..color = RoomInk.wall
          ..style = PaintingStyle.stroke
          ..strokeWidth = thick,
      );
    }
    for (final m in landmarks) {
      final r = _px(againstWall(markRect(m), room));
      switch (m['type']) {
        case 'bar':
          _bar(canvas, barCounter(markRect(m), room));
        case 'kitchen':
          _kitchen(canvas, r);
        case 'toilets':
          _toilets(canvas, r);
        case 'window':
          _window(canvas, markRect(m), inside, thick);
        case 'entrance':
          _door(canvas, markRect(m), inside, thick);
      }
    }
    final busy = [
      // Le rectangle vraiment pris par une table et ses chaises, au milieu de sa case
      for (final t in tables) Rect.fromLTWH(_n(t['x']) + .04, _n(t['y']) + .04, .92, .92),
      for (final m in landmarks)
        if (m['type'] == 'entrance' || m['type'] == 'window') _toWall(markRect(m)) else againstWall(markRect(m), room),
    ];
    if (!outdoor) {
      for (final box in planters(room, landmarks, busy)) {
        _planter(canvas, _px(box));
        busy.add(box);
      }
    }
    for (final (i, s) in plantSpots(room, busy, inset: .24, radius: .2).indexed) {
      drawPlant(canvas, _at(s.dx, s.dy), cell * (outdoor && i < 4 ? .3 : (i < 4 ? .25 : .19)), turn: i * .7);
    }
  }

  /// Un repère du mur occupe aussi la place entre lui et ce mur.
  Rect _toWall(Rect r) => switch (wallSide(r, room)) {
    0 => Rect.fromLTRB(r.left, room.top, r.right, r.bottom),
    1 => Rect.fromLTRB(r.left, r.top, room.right, r.bottom),
    2 => Rect.fromLTRB(r.left, r.top, r.right, room.bottom),
    3 => Rect.fromLTRB(room.left, r.top, r.right, r.bottom),
    _ => r,
  };

  /// Les cotes d'un plan d'architecte : une ligne en haut et une à gauche, un trait à chaque pièce posée contre le mur.
  /// Elles disent ce que contient le plan ; jamais des mètres, que l'application ne connaît pas.
  void _dimensions(Canvas canvas, Rect inside, double thick) {
    final pen = Paint()
      ..color = RoomInk.pen
      ..strokeWidth = 1;
    final heavy = Paint()
      ..color = RoomInk.pen
      ..strokeWidth = 2;
    final y = (inside.top - thick) / 2, x = (inside.left - thick) / 2;
    final tops = {inside.left - thick, inside.right + thick}, lefts = {inside.top - thick, inside.bottom + thick};
    for (final m in landmarks) {
      final r = againstWall(markRect(m), room), p = _px(r);
      if (wallSide(markRect(m), room) == 0 || r.top == room.top) tops.addAll([p.left, p.right]);
      if (wallSide(markRect(m), room) == 3 || r.left == room.left) lefts.addAll([p.top, p.bottom]);
    }
    // Un repère au coin tombe sur le bout de la ligne : un seul trait
    tops.removeWhere((t) => t != inside.left - thick && t != inside.right + thick && (t < inside.left + 6 || t > inside.right - 6));
    lefts.removeWhere((t) => t != inside.top - thick && t != inside.bottom + thick && (t < inside.top + 6 || t > inside.bottom - 6));
    canvas.drawLine(Offset(inside.left - thick - 4, y), Offset(inside.right + thick + 4, y), pen);
    canvas.drawLine(Offset(x, inside.top - thick - 4), Offset(x, inside.bottom + thick + 4), pen);
    for (final t in tops) {
      canvas.drawLine(Offset(t, y - 5), Offset(t, inside.top - thick), pen);
      canvas.drawLine(Offset(t - 3.5, y + 3.5), Offset(t + 3.5, y - 3.5), heavy);
    }
    for (final t in lefts) {
      canvas.drawLine(Offset(x - 5, t), Offset(inside.left - thick, t), pen);
      canvas.drawLine(Offset(x - 3.5, t + 3.5), Offset(x + 3.5, t - 3.5), heavy);
    }
    void write(String? text, Offset c, double turn, double long) {
      if (text == null || text.isEmpty) return;
      final p = TextPainter(
        text: TextSpan(text: text.toUpperCase(), style: letters),
        textDirection: RegExp('[\u0600-\u06FF]').hasMatch(text) ? TextDirection.rtl : TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: max(20, long - 16));
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(turn);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: p.width + 12, height: p.height), Paint()..color = RoomInk.paper);
      p.paint(canvas, Offset(-p.width / 2, -p.height / 2));
      canvas.restore();
      p.dispose();
    }

    write(across, Offset(inside.center.dx, y), 0, inside.width);
    write(along, Offset(x, inside.center.dy), -pi / 2, inside.height);
  }

  /// Parquet en chevrons, bois pâle.
  void _parquet(Canvas canvas, Rect r) {
    canvas.drawRect(r, Paint()..color = RoomInk.floor);
    final wide = max(20.0, cell * .46), plank = wide * .36;
    final joints = Path(), light = Path(), dark = Path();
    var col = 0;
    for (var x = r.left; x < r.right; x += wide, col++) {
      final lean = col.isEven ? wide * .8 : -wide * .8;
      joints
        ..moveTo(x, r.top)
        ..lineTo(x, r.bottom);
      var row = 0;
      for (var y = r.top - wide; y < r.bottom + wide; y += plank, row++) {
        final from = col.isEven ? y : y + wide * .8;
        joints
          ..moveTo(x, from)
          ..lineTo(x + wide, from + lean);
        final shade = (row * 7 + col * 5) % 9;
        if (shade == 0 || shade == 4) {
          (shade == 0 ? light : dark).addPolygon([Offset(x, from), Offset(x + wide, from + lean), Offset(x + wide, from + lean + plank), Offset(x, from + plank)], true);
        }
      }
    }
    canvas.drawPath(light, Paint()..color = const Color(0x47FFFFFF));
    canvas.drawPath(dark, Paint()..color = const Color(0x127A5A2E));
    canvas.drawPath(
      joints,
      Paint()
        ..color = RoomInk.joint
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8,
    );
  }

  /// Dalles de pierre, décalées d'une rangée à l'autre.
  void _slabs(Canvas canvas, Rect r) {
    canvas.drawRect(r, Paint()..color = RoomInk.slab);
    final h = max(16.0, cell * .5), w = h * 1.6;
    final line = Paint()
      ..color = RoomInk.slabLine
      ..strokeWidth = 1.2;
    final light = Paint()..color = const Color(0x59FFFFFF), dark = Paint()..color = const Color(0x0F141F3D);
    var row = 0;
    for (var y = r.top; y < r.bottom; y += h, row++) {
      canvas.drawLine(Offset(r.left, y), Offset(r.right, y), line);
      var k = 0;
      for (var x = r.left - (row.isOdd ? w / 2 : 0); x < r.right; x += w, k++) {
        final shade = (row * 5 + k * 3) % 7;
        if (shade == 0 || shade == 3) canvas.drawRect(Rect.fromLTWH(x, y, w, h), shade == 0 ? light : dark);
        canvas.drawLine(Offset(x, y), Offset(x, y + h), line);
      }
    }
  }

  /// Une haie taillée autour de la terrasse.
  void _hedge(Canvas canvas, Rect r, double thick) {
    final step = thick * .8, paint = Paint();
    var i = 0;
    void bush(double x, double y) {
      paint.color = const [RoomInk.leaf, RoomInk.leafLight, Color(0xFF5E9450)][i++ % 3];
      canvas.drawCircle(Offset(x, y), thick * .62, paint);
    }

    for (var x = r.left; x <= r.right + .5; x += step) {
      bush(x, r.top);
      bush(x, r.bottom);
    }
    for (var y = r.top + step; y < r.bottom; y += step) {
      bush(r.left, y);
      bush(r.right, y);
    }
  }

  /// Un tapis sous les grandes tables, quand il a la place.
  void _rugs(Canvas canvas) {
    if (outdoor) return;
    for (final t in tables) {
      if (_n(t['seats']) < 6) continue;
      final own = Rect.fromLTWH(_n(t['x']) + .04, _n(t['y']) + .04, .92, .92), r = own.inflate(.16);
      if (r.left < room.left || r.top < room.top || r.right > room.right || r.bottom > room.bottom) continue;
      if (tables.any((o) => !identical(o, t) && r.overlaps(Rect.fromLTWH(_n(o['x']) + .04, _n(o['y']) + .04, .92, .92)))) continue;
      if (landmarks.any((m) => m['type'] != 'window' && r.overlaps(againstWall(markRect(m), room)))) continue;
      final p = _px(r), edge = Paint()
        ..color = RoomInk.rugLine
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      if (t['shape'] == 'round') {
        canvas
          ..drawOval(p, Paint()..color = RoomInk.rug)
          ..drawOval(p.deflate(1), edge)
          ..drawOval(p.deflate(cell * .06), edge);
        continue;
      }
      canvas
        ..drawRect(p, Paint()..color = RoomInk.rug)
        ..drawRect(p.deflate(1), edge)
        ..drawRect(p.deflate(cell * .07), edge);
      // Une frise de petits losanges entre les deux filets
      final d = cell * .018, motif = Paint()..color = RoomInk.rugLine;
      void lozenge(double x, double y) => canvas.drawPath(Path()..addPolygon([Offset(x - d, y), Offset(x, y - d), Offset(x + d, y), Offset(x, y + d)], true), motif);
      for (var x = p.left + cell * .1; x < p.right - cell * .06; x += cell * .08) {
        lozenge(x, p.top + cell * .038);
        lozenge(x, p.bottom - cell * .038);
      }
      for (var y = p.top + cell * .1; y < p.bottom - cell * .06; y += cell * .08) {
        lozenge(p.left + cell * .038, y);
        lozenge(p.right - cell * .038, y);
      }
    }
  }

  /// Lumière chaude à l'entrée, comme une lampe au-dessus de la porte.
  void _glow(Canvas canvas, Rect m, Rect inside) {
    final side = wallSide(m, room);
    if (side == null) return;
    final c = _px(m).center;
    _warm(canvas, [Offset(c.dx, inside.top), Offset(inside.right, c.dy), Offset(c.dx, inside.bottom), Offset(inside.left, c.dy)][side], cell * 1.5);
  }

  void _warm(Canvas canvas, Offset c, double r) => canvas.drawCircle(
    c,
    r,
    Paint()..shader = const RadialGradient(colors: [Color(0xB3FFE9B0), Color(0x4DFFE3A0), Color(0x00FFE3A0)], stops: [0, .45, 1]).createShader(Rect.fromCircle(center: c, radius: r)),
  );

  /// Un bac de verdure le long du mur.
  void _planter(Canvas canvas, Rect r) {
    canvas.drawRect(r, Paint()..color = RoomInk.pot);
    canvas.drawRect(
      r,
      Paint()
        ..color = RoomInk.wall
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final across = r.width >= r.height, long = across ? r.width : r.height, d = across ? r.height : r.width;
    final n = max(1, (long / (d * .95)).round());
    for (var i = 0; i < n; i++) {
      final k = (i + .5) / n * long;
      drawPlant(canvas, across ? Offset(r.left + k, r.center.dy) : Offset(r.center.dx, r.top + k), d * .72, turn: i * 1.1, pot: false);
    }
  }

  void _terrace(Canvas canvas, Rect r) {
    canvas.drawRect(r, Paint()..color = const Color(0xFFDDE6D3));
    final line = Paint()
      ..color = const Color(0x334F7F45)
      ..strokeWidth = 1;
    for (var x = r.left; x < r.right; x += max(8, cell * .16)) {
      canvas.drawLine(Offset(x, r.top), Offset(x, r.bottom), line);
    }
    // Une haie basse tout autour
    final step = max(7.0, cell * .13), leaf = Paint();
    void bush(double x, double y, int i) {
      leaf.color = i.isEven ? RoomInk.leaf : RoomInk.leafLight;
      canvas.drawCircle(Offset(x, y), step * .55, leaf);
    }

    var i = 0;
    for (var x = r.left + step / 2; x < r.right; x += step) {
      bush(x, r.top + step * .5, i);
      bush(x, r.bottom - step * .5, ++i);
    }
    for (var y = r.top + step * 1.5; y < r.bottom - step; y += step) {
      bush(r.left + step * .5, y, i);
      bush(r.right - step * .5, y, ++i);
    }
  }

  /// Le jour qui entre par une fenêtre, posé sur le parquet.
  void _light(Canvas canvas, Rect m, Rect inside) {
    final side = wallSide(m, room);
    if (side == null) return;
    final r = _px(m), depth = cell * 1.9, lean = cell * .6;
    final path = switch (side) {
      0 => Path()..addPolygon([Offset(r.left, inside.top), Offset(r.right, inside.top), Offset(r.right + lean, inside.top + depth), Offset(r.left + lean, inside.top + depth)], true),
      2 => Path()..addPolygon([Offset(r.left, inside.bottom), Offset(r.right, inside.bottom), Offset(r.right + lean, inside.bottom - depth), Offset(r.left + lean, inside.bottom - depth)], true),
      1 => Path()..addPolygon([Offset(inside.right, r.top), Offset(inside.right, r.bottom), Offset(inside.right - depth, r.bottom + lean), Offset(inside.right - depth, r.top + lean)], true),
      _ => Path()..addPolygon([Offset(inside.left, r.top), Offset(inside.left, r.bottom), Offset(inside.left + depth, r.bottom + lean), Offset(inside.left + depth, r.top + lean)], true),
    };
    _warm(canvas, [Offset(r.center.dx, inside.top), Offset(inside.right, r.center.dy), Offset(r.center.dx, inside.bottom), Offset(inside.left, r.center.dy)][side], cell * 1.7);
    final (from, to) = switch (side) {
      0 => (Alignment.topCenter, Alignment.bottomCenter),
      1 => (Alignment.centerRight, Alignment.centerLeft),
      2 => (Alignment.bottomCenter, Alignment.topCenter),
      _ => (Alignment.centerLeft, Alignment.centerRight),
    };
    canvas.drawPath(path, Paint()..shader = LinearGradient(begin: from, end: to, colors: const [Color(0xCCFFFBEB), Color(0x00FFFBEB)]).createShader(path.getBounds()));
  }

  /// Le morceau de mur face à un repère.
  Rect _segment(Rect m, int side, Rect inside, double thick) {
    final r = _px(m);
    return switch (side) {
      0 => Rect.fromLTRB(r.left, inside.top - thick, r.right, inside.top),
      1 => Rect.fromLTRB(inside.right, r.top, inside.right + thick, r.bottom),
      2 => Rect.fromLTRB(r.left, inside.bottom, r.right, inside.bottom + thick),
      _ => Rect.fromLTRB(inside.left - thick, r.top, inside.left, r.bottom),
    };
  }

  void _window(Canvas canvas, Rect m, Rect inside, double thick) {
    final side = wallSide(m, room);
    final across = m.width >= m.height;
    final r = side == null ? Rect.fromCenter(center: _px(m).center, width: across ? _px(m).width : thick, height: across ? thick : _px(m).height) : _segment(m, side, inside, thick);
    canvas.drawRect(r, Paint()..color = Colors.white);
    final line = Paint()
      ..color = RoomInk.glass
      ..strokeWidth = max(1.5, thick * .3);
    r.width >= r.height ? canvas.drawLine(r.centerLeft, r.centerRight, line) : canvas.drawLine(r.topCenter, r.bottomCenter, line);
    canvas.drawRect(
      r,
      Paint()
        ..color = RoomInk.wall
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  /// Une ouverture dans le mur et l'arc de la porte, comme sur un plan d'architecte.
  void _door(Canvas canvas, Rect m, Rect inside, double thick) {
    final r = _px(m);
    final side = wallSide(m, room);
    final leaf = Paint()
      ..color = RoomInk.wall
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(1.5, cell * .025);
    // Dessiné comme si la porte était en bas, puis tourné vers son mur
    final along = side == null || side.isEven ? r.width : r.height;
    final half = min(along / 2, cell * .55);
    final middle = switch (side) {
      0 => Offset(r.center.dx, inside.top),
      1 => Offset(inside.right, r.center.dy),
      3 => Offset(inside.left, r.center.dy),
      2 => Offset(r.center.dx, inside.bottom),
      _ => Offset(r.center.dx, r.bottom),
    };
    canvas.save();
    canvas.translate(middle.dx, middle.dy);
    canvas.rotate(switch (side) {
      0 => pi,
      1 => -pi / 2,
      3 => pi / 2,
      _ => 0,
    });
    if (side != null) {
      canvas.drawRect(Rect.fromLTRB(-half, -.5, half, thick + 1), Paint()..color = RoomInk.paper);
    } else {
      canvas.drawLine(Offset(-half, 0), Offset(half, 0), leaf);
    }
    for (final s in [-1.0, 1.0]) {
      canvas.drawLine(Offset(s * half, 0), Offset(s * half, -half), leaf);
      final box = Rect.fromCircle(center: Offset(s * half, 0), radius: half);
      final arc = Path()
        ..moveTo(s * half, 0)
        ..arcTo(box, -pi / 2, s < 0 ? pi / 2 : -pi / 2, false)
        ..close();
      canvas.drawPath(arc, Paint()..color = const Color(0x66FFFFFF));
      canvas.drawArc(box, -pi / 2, s < 0 ? pi / 2 : -pi / 2, false, leaf..strokeWidth = 1);
      leaf.strokeWidth = max(1.5, cell * .025);
    }
    canvas.restore();
  }

  /// Comptoir : plateau de pierre, façade en bois, tabourets du côté de la salle.
  void _bar(Canvas canvas, (Rect, int) counter) {
    final body = _px(counter.$1), side = counter.$2, across = side.isEven;
    final room = [body.top, body.right, body.bottom, body.left][side];
    final out = side == 1 || side == 2 ? 1.0 : -1.0;
    final gap = cell * .34, seat = cell * .085, long = across ? body.width : body.height;
    for (var d = gap / 2 + (long % gap) / 2; d < long; d += gap) {
      final c = across ? Offset(body.left + d, room + out * seat * 1.2) : Offset(room + out * seat * 1.2, body.top + d);
      canvas.drawCircle(c.translate(0, 1.5), seat, Paint()..color = const Color(0x40141F3D));
      canvas.drawCircle(c, seat, Paint()..color = RoomInk.wood);
      canvas.drawCircle(
        c,
        seat,
        Paint()
          ..color = RoomInk.woodEdge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    final shape = RRect.fromRectAndRadius(body, Radius.circular(cell * .06));
    _shadow(canvas, shape);
    canvas.drawRRect(shape, Paint()..color = RoomInk.woodEdge);
    canvas.drawRRect(RRect.fromRectAndRadius(body.deflate(max(2, cell * .045)), Radius.circular(cell * .04)), Paint()..color = RoomInk.stone);
  }

  void _tiles(Canvas canvas, Rect r) {
    canvas.drawRect(r, Paint()..color = RoomInk.tile);
    final line = Paint()
      ..color = RoomInk.tileLine
      ..strokeWidth = 1;
    final step = max(8.0, cell * .2);
    for (var x = r.left + step; x < r.right; x += step) {
      canvas.drawLine(Offset(x, r.top), Offset(x, r.bottom), line);
    }
    for (var y = r.top + step; y < r.bottom; y += step) {
      canvas.drawLine(Offset(r.left, y), Offset(r.right, y), line);
    }
  }

  void _walls(Canvas canvas, Rect r) => canvas.drawRect(
    r,
    Paint()
      ..color = RoomInk.wall
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(3.5, cell * .07),
  );

  /// Carrelage, plan de travail, plaque et évier.
  void _kitchen(Canvas canvas, Rect r) {
    _tiles(canvas, r);
    final d = min(cell * .3, r.height * .34);
    final top = Rect.fromLTWH(r.left, r.top, r.width, d);
    canvas.drawRect(top, Paint()..color = RoomInk.steel);
    canvas.drawRect(top.deflate(1.5), Paint()..color = RoomInk.stone);
    final hob = Rect.fromLTWH(r.left + d * .4, r.top + d * .16, d * 1.3, d * .68);
    canvas.drawRRect(RRect.fromRectAndRadius(hob, const Radius.circular(2)), Paint()..color = RoomInk.wall);
    for (final x in [.28, .72]) {
      canvas.drawCircle(
        Offset(hob.left + hob.width * x, hob.center.dy),
        d * .19,
        Paint()
          ..color = RoomInk.steel
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }
    if (r.width > d * 3.6) {
      final sink = Rect.fromLTWH(r.right - d * 1.4, r.top + d * .2, d, d * .6);
      canvas.drawRRect(RRect.fromRectAndRadius(sink, Radius.circular(d * .15)), Paint()..color = RoomInk.glass.withValues(alpha: .45));
      canvas.drawRRect(
        RRect.fromRectAndRadius(sink, Radius.circular(d * .15)),
        Paint()
          ..color = RoomInk.wall
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    _walls(canvas, r);
  }

  void _toilets(Canvas canvas, Rect r) {
    _tiles(canvas, r);
    final u = min(cell, min(r.width, r.height)) / 100;
    final white = Paint()..color = Colors.white;
    final line = Paint()
      ..color = RoomInk.wall
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final n = max(1, (r.width / (cell * .6)).floor());
    for (var i = 0; i < n; i++) {
      final x = r.left + r.width * (i + .5) / n;
      final tank = Rect.fromCenter(center: Offset(x, r.top + 13 * u), width: 26 * u, height: 9 * u);
      final bowl = Rect.fromCenter(center: Offset(x, r.top + 30 * u), width: 20 * u, height: 26 * u);
      canvas
        ..drawRect(tank, white)
        ..drawRect(tank, line)
        ..drawOval(bowl, white)
        ..drawOval(bowl, line);
      if (i > 0) canvas.drawLine(Offset(r.left + r.width * i / n, r.top), Offset(r.left + r.width * i / n, r.top + 48 * u), line);
    }
    _walls(canvas, r);
  }

  static void _shadow(Canvas canvas, RRect shape) => canvas.drawRRect(
    shape.shift(const Offset(0, 2.5)),
    Paint()
      ..color = const Color(0x4D141F3D)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
  );

  // Les tables et les repères bougent sans changer de liste
  @override
  bool shouldRepaint(RoomPainter old) => true;
}

/// Une plante en pot vue du dessus.
void drawPlant(Canvas canvas, Offset c, double r, {double turn = 0, bool pot = true}) {
  canvas.drawCircle(
    c.translate(0, r * .14),
    r * .95,
    Paint()
      ..color = const Color(0x38141F3D)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * .22),
  );
  if (pot) {
    canvas.drawCircle(c, r * .5, Paint()..color = RoomInk.potEdge);
    canvas.drawCircle(c, r * .42, Paint()..color = RoomInk.pot);
  }
  void ring(int n, double length, double width, Color color, double shift) {
    final paint = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(turn + shift + 2 * pi * i / n);
      canvas.drawPath(
        Path()
          ..moveTo(0, 0)
          ..quadraticBezierTo(length * .5, -width, length, 0)
          ..quadraticBezierTo(length * .5, width, 0, 0),
        paint,
      );
      canvas.restore();
    }
  }

  ring(13, r, r * .2, RoomInk.leaf, 0);
  ring(11, r * .8, r * .17, const Color(0xFF5E9450), .25);
  ring(8, r * .55, r * .15, RoomInk.leafLight, .1);
}

/// Une chaise vue du dessus, tournée vers la table : l'assise, puis le dossier arrondi. [angle] : du côté du dossier.
void drawChair(Canvas canvas, Offset c, double r, double angle, Color color, {required bool lit}) {
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(angle);
  // Un fauteuil au trait : l'assise, deux accoudoirs et le dossier
  final shell = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(r * .12, 0), width: r * 1.9, height: r * 2.1), Radius.circular(r * .6));
  canvas.drawRRect(shell.shift(Offset(0, r * .16)), Paint()..color = const Color(0x40141F3D));
  final fill = lit ? color : Colors.white;
  final edge = lit ? Color.lerp(color, RoomInk.wall, .62)! : const Color(0xFF9AA5B8);
  final pen = Paint()
    ..color = edge
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = max(.8, r * .11);
  canvas.drawRRect(shell, Paint()..color = Color.lerp(fill, RoomInk.wall, .14)!);
  canvas.drawRRect(shell, pen);
  final seat = RRect.fromRectAndRadius(Rect.fromLTRB(-r * .85, -r * .72, r * .62, r * .72), Radius.circular(r * .35));
  canvas.drawRRect(seat, Paint()..color = fill);
  canvas.drawRRect(seat, pen);
  canvas.restore();
}
