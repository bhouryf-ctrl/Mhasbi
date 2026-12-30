import 'dart:math';
import 'dart:ui';

import 'models.dart';

/// Murs d'un plan : le contour intérieur de la salle, angle par angle, à angles droits et dans le sens des aiguilles
/// d'une montre. Même règle au serveur (RoomWalls.php).
abstract final class RoomWalls {
  static const maxCorners = 40;

  /// Un mur plus court n'est qu'un tremblement du doigt
  static const shortest = .4;

  static List<Offset>? of(Json? plan) => read(plan?['walls']);
  static List<Offset>? read(Object? walls) => walls is! List ? null : [for (final c in walls.cast<List>()) Offset((c[0] as num).toDouble(), (c[1] as num).toDouble())];
  static List<List<double>> write(List<Offset> corners) => [
    for (final c in corners) [_round(c.dx, 100), _round(c.dy, 100)],
  ];

  static double _round(double v, [int by = 10]) => (v * by).round() / by;

  /// Un trait fait au doigt autour de la salle devient des murs droits. Null : le trait n'entoure rien.
  static List<Offset>? fromStroke(List<Offset> stroke) {
    if (stroke.length < 4) return null;
    // Le trait se referme tout seul : on le coupe à son point le plus loin du départ, puis on enlève les tremblements
    var far = 0;
    for (var i = 1; i < stroke.length; i++) {
      if ((stroke[i] - stroke[0]).distance > (stroke[far] - stroke[0]).distance) far = i;
    }
    if (far == 0 || (stroke[far] - stroke[0]).distance < 1) return null;
    final loop = [...stroke, stroke[0]];
    final points = [..._simple(loop.sublist(0, far + 1))..removeLast(), ..._simple(loop.sublist(far))..removeLast()];
    return square(points);
  }

  static List<Offset> _simple(List<Offset> p, [double tolerance = .32]) {
    if (p.length < 3) return [...p];
    final a = p.first, d = p.last - a, long = d.distance;
    var worst = 0, gap = 0.0;
    for (var i = 1; i < p.length - 1; i++) {
      final v = p[i] - a, off = long < .001 ? v.distance : (v.dx * d.dy - v.dy * d.dx).abs() / long;
      if (off > gap) (worst, gap) = (i, off);
    }
    if (gap <= tolerance) return [p.first, p.last];
    return [..._simple(p.sublist(0, worst + 1), tolerance)..removeLast(), ..._simple(p.sublist(worst), tolerance)];
  }

  /// Un contour de travers, remis à angles droits.
  static List<Offset>? square(List<Offset> points) {
    // Chaque côté va plutôt en travers ou plutôt en long ; ceux de même sens qui se suivent n'en font qu'un
    var runs = <_Run>[];
    for (var i = 0; i < points.length; i++) {
      final a = points[i], b = points[(i + 1) % points.length], dx = (b.dx - a.dx).abs(), dy = (b.dy - a.dy).abs();
      if (max(dx, dy) < 1e-6) continue;
      runs.add((across: dx >= dy, at: dx >= dy ? (a.dy + b.dy) / 2 : (a.dx + b.dx) / 2, long: max(dx, dy)));
    }
    runs = _joined(runs);
    while (runs.length >= 4) {
      final n = runs.length;
      int? short;
      var least = shortest;
      for (var i = 0; i < n; i++) {
        final long = (runs[(i + 1) % n].at - runs[(i - 1 + n) % n].at).abs();
        if (long < least) (short, least) = (i, long);
      }
      if (short == null) break;
      runs = _joined([...runs]..removeAt(short));
    }
    final n = runs.length;
    if (n < 4 || n.isOdd || n > maxCorners) return null;
    final corners = [
      for (var i = 0; i < n; i++)
        if ((runs[i], runs[(i + 1) % n]) case (final a, final b)) Offset(_round(a.across ? b.at : a.at), _round(a.across ? a.at : b.at)),
    ];
    return closed(corners) ? clockwise(corners) : null;
  }

  static List<_Run> _joined(List<_Run> runs) {
    _Run mean(_Run a, _Run b) => (across: a.across, at: (a.at * a.long + b.at * b.long) / (a.long + b.long), long: a.long + b.long);
    final out = <_Run>[];
    for (final r in runs) {
      out.isNotEmpty && out.last.across == r.across ? out.last = mean(out.last, r) : out.add(r);
    }
    if (out.length > 1 && out.first.across == out.last.across) out.first = mean(out.first, out.removeLast());
    return out;
  }

  /// Murs qui alternent, se ferment et ne se touchent qu'aux angles.
  static bool closed(List<Offset> c) {
    final n = c.length;
    if (n < 4 || n.isOdd) return false;
    bool across(int i) => (c[i].dy - c[(i + 1) % n].dy).abs() < .001;
    for (var i = 0; i < n; i++) {
      if (across(i) == ((c[i].dx - c[(i + 1) % n].dx).abs() < .001) || across(i) == across((i + 1) % n)) return false;
      final a = Rect.fromPoints(c[i], c[(i + 1) % n]);
      for (var j = i + 2; j < n; j++) {
        if (i == 0 && j == n - 1) continue;
        final b = Rect.fromPoints(c[j], c[(j + 1) % n]);
        if (a.left <= b.right && b.left <= a.right && a.top <= b.bottom && b.top <= a.bottom) return false;
      }
    }
    return true;
  }

  static List<Offset> clockwise(List<Offset> c) {
    var area = 0.0;
    for (var i = 0; i < c.length; i++) {
      final a = c[i], b = c[(i + 1) % c.length];
      area += a.dx * b.dy - b.dx * a.dy;
    }
    return area > 0 ? c : c.reversed.toList();
  }

  /// Sans les murs de longueur nulle ni les angles plats.
  static List<Offset> tidy(List<Offset> corners) {
    final c = [...corners];
    for (var i = 0; i < c.length && c.length > 3;) {
      final n = c.length, a = c[(i - 1 + n) % n], b = c[i], d = c[(i + 1) % n];
      final flat = ((a.dx - b.dx).abs() < .001 && (b.dx - d.dx).abs() < .001) || ((a.dy - b.dy).abs() < .001 && (b.dy - d.dy).abs() < .001);
      if (flat || (b - d).distance < .001) {
        c.removeAt(i);
        i = 0;
      } else {
        i++;
      }
    }
    return c;
  }

  static bool acrossAt(List<Offset> c, int i) => (c[i].dy - c[(i + 1) % c.length].dy).abs() < .001;

  /// Le mur [i] glissé jusqu'à [to] ; il s'aligne sur les murs voisins quand il en est tout près. Null : impossible.
  static List<Offset>? slide(List<Offset> c, int i, double to, {double low = -1, double high = 41}) {
    final n = c.length, across = acrossAt(c, i);
    double along(Offset p) => across ? p.dy : p.dx;
    var at = _round(to.clamp(low, high));
    for (final p in [c[(i - 1 + n) % n], c[(i + 2) % n]]) {
      if ((along(p) - to).abs() < .22) at = along(p);
    }
    final out = [...c];
    for (final k in [i, (i + 1) % n]) {
      out[k] = across ? Offset(c[k].dx, at) : Offset(at, c[k].dy);
    }
    final neat = tidy(out);
    return closed(neat) ? neat : null;
  }

  /// Un recoin d'une case au milieu du mur [i], vers l'extérieur s'il y a la place. Null : mur trop court.
  static ({List<Offset> corners, int wall})? nook(List<Offset> c, int i) {
    final a = c[i], b = c[(i + 1) % c.length], d = b - a, long = d.distance;
    if (long < 1.5 || c.length + 4 > maxCorners) return null;
    final u = d / long, half = min(long / 3, 2.0) / 2, middle = (a + b) / 2;
    for (final out in [Offset(u.dy, -u.dx), Offset(-u.dy, u.dx)]) {
      Offset at(Offset p) => Offset(_round(p.dx, 100), _round(p.dy, 100));
      final l = at(middle - u * half), r = at(middle + u * half);
      final next = [...c.sublist(0, i + 1), l, at(l + out), at(r + out), r, ...c.sublist(i + 1)];
      if (closed(next) && next.every((p) => min(p.dx, p.dy) >= -1)) return (corners: next, wall: i + 2);
    }
    return null;
  }

  static bool contains(List<Offset> c, Offset p) {
    var inside = false;
    for (var i = 0; i < c.length; i++) {
      final a = c[i], b = c[(i + 1) % c.length];
      if ((a.dy > p.dy) != (b.dy > p.dy) && p.dx < a.dx) inside = !inside;
    }
    return inside;
  }

  static Rect bounds(List<Offset> c) => (Path()..addPolygon(c, true)).getBounds();
}

/// Un côté du contour : en travers ou en long, sa place, sa longueur
typedef _Run = ({bool across, double at, double long});
