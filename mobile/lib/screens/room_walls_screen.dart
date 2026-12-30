import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/room_draft.dart';
import '../core/room_walls.dart';
import '../ui/room_art.dart';
import '../ui/room_plan.dart';
import '../ui/toast.dart';
import '../ui/widgets.dart';

/// Murs d'un plan : un trait au doigt autour de la salle, remis droit aussitôt, puis chaque mur glissé à sa place.
/// Rend les murs choisis (null dedans : pas de murs, la salle suit les tables), ou null si le gérant abandonne.
class RoomWallsScreen extends StatefulWidget {
  const RoomWallsScreen({super.key, required this.tables, required this.landmarks, required this.plan, this.size = 40});

  /// Ce qui est posé sur ce plan
  final List<Json> tables, landmarks;
  final Json plan;
  final int size;

  @override
  State<RoomWallsScreen> createState() => _RoomWallsScreenState();
}

class _RoomWallsScreenState extends State<RoomWallsScreen> {
  late final List<Offset>? _before = RoomWalls.of(widget.plan);
  late List<Offset>? _walls = _before;
  final _undo = <List<Offset>?>[];

  /// On trace au doigt, ou on glisse les murs un par un
  late bool _tracing = _before == null;
  int? _wall;
  var _stroke = <Offset>[];

  /// Mur en train de glisser : le contour de départ, et de combien le doigt a bougé
  List<Offset>? _base;
  double _moved = 0;

  /// Cases ajoutées autour, pour une salle plus grande que ce qui est montré
  int _more = 0;
  Rect? _held;

  bool get _outdoor => widget.plan['outdoor'] == true;

  /// Autour des tables, tant que rien n'est tracé
  List<Offset> get _auto {
    var r = Rect.zero;
    for (final x in [
      for (final t in widget.tables) Rect.fromLTWH(RoomDraft.at(t['x']), RoomDraft.at(t['y']), 1, 1),
      for (final m in widget.landmarks) markRect(m),
    ]) {
      r = r == Rect.zero ? x : r.expandToInclude(x);
    }
    r = r == Rect.zero ? const Rect.fromLTRB(0, 0, 8, 5) : r.inflate(.4);
    return [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
  }

  List<Offset> get _shown => _walls ?? _auto;

  Rect get _frame {
    var r = RoomWalls.bounds(_shown);
    for (final t in widget.tables) {
      r = r.expandToInclude(Rect.fromLTWH(RoomDraft.at(t['x']), RoomDraft.at(t['y']), 1, 1));
    }
    final far = widget.size + 1.0, by = 1.2 + _more;
    r = Rect.fromLTRB(max(-1, r.left - by), max(-1, r.top - by), min(far, r.right + by), min(far, r.bottom + by));
    // La place manque à gauche ou en haut : elle est donnée de l'autre côté
    return Rect.fromLTWH(r.left, r.top, max(r.width, min(8.0 + 2 * _more, far - r.left)), max(r.height, min(6.0 + 2 * _more, far - r.top)));
  }

  int get _out => _walls == null ? 0 : widget.tables.where((t) => !RoomWalls.contains(_walls!, Offset(RoomDraft.at(t['x']) + .5, RoomDraft.at(t['y']) + .5))).length;

  void _set(List<Offset>? walls, {int? wall}) => setState(() {
    _undo.add(_walls);
    _walls = walls;
    _wall = wall;
  });

  /// Le mur sous le doigt, à [reach] cases près
  int? _hit(Offset p, double reach) {
    final c = _shown;
    int? best;
    var least = reach;
    for (var i = 0; i < c.length; i++) {
      final r = Rect.fromPoints(c[i], c[(i + 1) % c.length]);
      final d = Offset(max(max(r.left - p.dx, p.dx - r.right), 0), max(max(r.top - p.dy, p.dy - r.bottom), 0)).distance;
      if (d < least) (best, least) = (i, d);
    }
    return best;
  }

  void _start(Offset p, double reach) {
    _held = _frame;
    if (_tracing) {
      setState(() => _stroke = [p]);
      return;
    }
    final i = _hit(p, reach);
    if (i == null) return;
    _base = _shown;
    _moved = 0;
    _undo.add(_walls);
    setState(() => _wall = i);
  }

  void _move(Offset p, Offset by) {
    if (_tracing) {
      if (_stroke.isNotEmpty && (p - _stroke.last).distance > .08) setState(() => _stroke = [..._stroke, p]);
      return;
    }
    final base = _base, i = _wall;
    if (base == null || i == null) return;
    final across = RoomWalls.acrossAt(base, i);
    _moved += across ? by.dy : by.dx;
    final next = RoomWalls.slide(base, i, (across ? base[i].dy : base[i].dx) + _moved, high: widget.size + 1);
    if (next != null) setState(() => _walls = next);
  }

  void _end() {
    if (_tracing) {
      final walls = RoomWalls.fromStroke(_stroke);
      setState(() {
        _stroke = [];
        _held = null;
      });
      if (walls == null) return Toast.show(context, error: true, tr('Faites le tour de la salle d\'un seul trait, sans vous croiser.'));
      _set(walls);
      setState(() => _tracing = false);
      return;
    }
    setState(() {
      _held = null;
      if (_base == null) return;
      // Des murs se sont rejoints : les numéros ont changé
      if (_shown.length != _base!.length) _wall = null;
      if (_moved == 0) _undo.removeLast();
      _base = null;
    });
  }

  Future<void> _close() async {
    if (_undo.isEmpty) return Navigator.pop(context);
    final leave = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Quitter sans garder ces murs ?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Quitter'))),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Continuer'))),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.pop(context);
  }

  void _nook() {
    final next = RoomWalls.nook(_shown, _wall!);
    if (next == null) return Toast.show(context, error: true, tr('Pas assez de place pour un recoin ici.'));
    _set(next.corners, wall: next.wall);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _undo.isEmpty,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _close();
    },
    child: Scaffold(
      appBar: PageBar(
        title: Text(_outdoor ? tr('Contour de la terrasse') : tr('Murs de la salle')),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: Space.xs, start: Space.xxs),
            child: FilledButton(onPressed: _undo.isEmpty ? null : () => Navigator.of(context).pop((walls: _walls)), child: Text(tr('Valider'))),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(Space.xs),
                child: LayoutBuilder(builder: (context, box) => _drawing(box.biggest)),
              ),
            ),
            Padding(padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.s, Space.s), child: _panel()),
          ],
        ),
      ),
    ),
  );

  Widget _drawing(Size box) {
    final frame = _held ?? _frame, one = RoomView(room: frame, cell: 1, scale: 1, turned: false).size;
    final view = RoomView(room: frame, cell: min(min(box.width / one.width, box.height / one.height), 110), scale: 1, turned: false);
    Offset point(Offset at) {
      final p = (at - view.at(0, 0)) / view.cell;
      return Offset(p.dx.clamp(-1, widget.size + 1), p.dy.clamp(-1, widget.size + 1));
    }

    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.card),
              gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [RoomInk.air, RoomInk.airLow]),
            ),
          ),
        ),
        // Le plan garde le sens de la salle, aussi en arabe
        Center(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Semantics(
              label: _tracing ? tr('Tracez le tour de la salle avec le doigt') : tr('Glissez un mur pour le déplacer'),
              child: GestureDetector(
                key: const ValueKey('walls'),
                behavior: HitTestBehavior.opaque,
                onTapUp: _tracing ? null : (d) => setState(() => _wall = _hit(point(d.localPosition), 24 / view.cell)),
                onPanDown: (d) => _down = point(d.localPosition),
                onPanStart: (d) => _start(_down ?? point(d.localPosition), 24 / view.cell),
                onPanUpdate: (d) => _move(point(d.localPosition), d.delta / view.cell),
                onPanEnd: (_) => _end(),
                onPanCancel: () => _down = null,
                child: SizedBox.fromSize(
                  size: view.size,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Opacity(
                          // Pendant le trait, la salle s'efface un peu
                          opacity: _tracing ? .55 : 1,
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: RoomPainter(
                                view: view,
                                tables: [for (final t in widget.tables) _furniture(t)],
                                landmarks: widget.landmarks,
                                dots: true,
                                outdoor: _outdoor,
                                facade: widget.plan['facade'] == true,
                                shape: RoomShape(_shown),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(painter: _Pen(view: view, walls: _tracing ? null : _shown, chosen: _wall, stroke: _stroke)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        PositionedDirectional(
          end: 6,
          bottom: 6,
          child: Row(
            children: [
              _zoom(Symbols.remove_rounded, tr('Montrer plus de place autour'), _more < 16 ? () => setState(() => _more += 2) : null),
              const SizedBox(width: 6),
              _zoom(Symbols.add_rounded, tr('Se rapprocher'), _more > 0 ? () => setState(() => _more -= 2) : null),
            ],
          ),
        ),
      ],
    );
  }

  /// Où le doigt s'est posé, avant de commencer à glisser
  Offset? _down;

  Widget _zoom(IconData icon, String label, VoidCallback? onTap) => Material(
    color: Palette.current.background,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Radii.field),
      side: BorderSide(color: Palette.current.borderStrong),
    ),
    child: IconButton(onPressed: onTap, icon: Icon(icon, size: 20), tooltip: label, constraints: const BoxConstraints(minWidth: 44, minHeight: 44)),
  );

  RoomTable _furniture(Json t) {
    final tint = roomTint(RoomState.free);
    return RoomTable(
      center: Offset(RoomDraft.at(t['x']) + .5, RoomDraft.at(t['y']) + .5),
      shape: t['shape'] as String? ?? 'square',
      rotated: t['rotated'] == true,
      seats: t['seats'] as int? ?? 0,
      people: null,
      top: tint.bg,
      chairs: tint.line,
      chosen: false,
    );
  }

  Widget _panel() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (_out > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.xs),
          child: Notice(tr('Tables hors des murs : {0}. Écartez un mur, ou déplacez-les ensuite.', [_out]), tone: Tone.warn),
        ),
      Row(
        children: [
          Expanded(
            child: Text(
              _tracing
                  ? tr('Faites le tour de la salle avec le doigt, d\'un seul trait. Les murs se redressent tout seuls.')
                  : _wall == null
                  ? tr('Glissez un mur pour le déplacer. Touchez-le pour ajouter un recoin.')
                  : tr('Glissez ce mur jusqu\'à sa place.'),
              style: TypeScale.small,
            ),
          ),
          IconButton(
            tooltip: tr('Annuler le dernier changement'),
            onPressed: _undo.isEmpty
                ? null
                : () => setState(() {
                    _walls = _undo.removeLast();
                    _wall = null;
                    _tracing = _walls == null;
                  }),
            icon: const Icon(Symbols.undo_rounded),
          ),
        ],
      ),
      const SizedBox(height: Space.xxs),
      Wrap(
        spacing: Space.xs,
        runSpacing: Space.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ChoiceChip(
            avatar: const Icon(Symbols.draw_rounded, size: 18),
            showCheckmark: false,
            label: Text(tr('Tracer au doigt')),
            selected: _tracing,
            onSelected: (_) => setState(() {
              _tracing = true;
              _wall = null;
            }),
          ),
          ChoiceChip(
            avatar: const Icon(Symbols.open_with_rounded, size: 18),
            showCheckmark: false,
            label: Text(tr('Déplacer un mur')),
            selected: !_tracing,
            onSelected: (_) => setState(() => _tracing = false),
          ),
          if (!_tracing && _wall != null) OutlinedButton(onPressed: _nook, child: Text(tr('Ajouter un recoin'))),
          if (_walls != null) TextButton(onPressed: () => _set(null), style: TextButton.styleFrom(foregroundColor: AppColors.danger), child: Text(_outdoor ? tr('Retirer le contour') : tr('Retirer les murs'))),
        ],
      ),
    ],
  );
}

/// Le trait du doigt, ou les murs à saisir : un trait bleu et une poignée au milieu de chacun.
class _Pen extends CustomPainter {
  _Pen({required this.view, required this.walls, required this.chosen, required this.stroke});

  final RoomView view;
  final List<Offset>? walls;
  final int? chosen;
  final List<Offset> stroke;

  static const _blue = Color(0xFF2F55B8), _yellow = Color(0xFFFFC432);

  Offset _at(Offset p) => view.at(p.dx, p.dy);

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = _blue
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 5;
    if (stroke.isNotEmpty) {
      canvas.drawPath(Path()..addPolygon([for (final p in stroke) _at(p)], false), pen);
      // Le départ, où il faut revenir
      canvas
        ..drawCircle(_at(stroke.first), 9, Paint()..color = _yellow)
        ..drawCircle(_at(stroke.first), 9, pen..strokeWidth = 2.5);
    }
    final c = walls;
    if (c == null) return;
    for (var i = 0; i < c.length; i++) {
      final a = _at(c[i]), b = _at(c[(i + 1) % c.length]), mine = i == chosen;
      canvas.drawLine(a, b, pen..strokeWidth = mine ? 6 : 2.5);
      final m = (a + b) / 2, across = (a.dy - b.dy).abs() < .5, r = mine ? 13.0 : 10.0;
      if ((b - a).distance < 26 && !mine) continue;
      canvas
        ..drawCircle(m, r, Paint()..color = mine ? _yellow : Colors.white)
        ..drawCircle(m, r, pen..strokeWidth = 2);
      // Deux pointes : dans quel sens il glisse
      for (final d in const [-1.0, 1.0]) {
        Offset q(double along, double off) => across ? m + Offset(off, along * d) : m + Offset(along * d, off);
        canvas.drawPath(Path()..addPolygon([q(2.5, -3.5), q(6, 0), q(2.5, 3.5)], false), pen..strokeWidth = 1.8);
      }
    }
  }

  @override
  bool shouldRepaint(_Pen old) => true;
}
