import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/room_walls.dart';
import 'room_art.dart';
import 'charts.dart';
import 'widgets.dart';

/// Couleurs d'une table du plan : son plateau, ses chaises, son texte.
/// La couleur n'est jamais seule : l'état est aussi écrit (légende, lecteur d'écran).
typedef RoomTint = ({Color bg, Color line, Color ink});

/// Un état de table, avec son nom pour la légende.
enum RoomState { free, pending, booked, seated, blocked }

/// Libre : table blanche et chaises claires ; les autres états colorent la table et les chaises des personnes attendues.
RoomTint roomTint(RoomState s) => switch (s) {
  RoomState.free => (bg: const Color(0xFFFBFBF9), line: const Color(0xFFDCE4F1), ink: RoomInk.ink),
  RoomState.pending => (bg: const Color(0xFFFFF0BC), line: const Color(0xFFFFDC7A), ink: RoomInk.ink),
  RoomState.booked => (bg: const Color(0xFFFFCB3D), line: const Color(0xFFF7BE2A), ink: RoomInk.ink),
  RoomState.seated => (bg: const Color(0xFF2F55B8), line: const Color(0xFF3C66CE), ink: Colors.white),
  RoomState.blocked => (bg: const Color(0xFFA3AFC4), line: const Color(0xFF93A0B8), ink: RoomInk.ink),
};

RoomTint _cloth(int color) => (bg: Color(color), line: Color(color), ink: Color(color).computeLuminance() > .3 ? RoomInk.ink : Colors.white);

/// Couleur d'un serveur sur le plan, d'après sa place dans la liste ; son nom est toujours écrit avec.
RoomTint serverTint(int index) {
  const colors = [0xFF2F55B8, 0xFFFFC93C, 0xFFB8465C, 0xFF5B8C5A, 0xFF7FA6F0, 0xFFE2703A, 0xFF3A8F98, 0xFF8A6BB8];
  return _cloth(colors[index % colors.length]);
}

/// Prénom seulement : un nom entier serait illisible dans une petite table.
String shortServer(String name) => name.trim().split(RegExp(r'\s+')).first;

/// Erreur dans le dessin : numéro en double ou tables l'une sur l'autre.
RoomTint get roomAlert => _cloth(0xFFC63A47);

String landmarkName(String? type) => switch (type) {
  'entrance' => tr('Entrée'),
  'bar' => tr('Bar'),
  'kitchen' => tr('Cuisine'),
  'terrace' => tr('Terrasse'),
  'toilets' => tr('WC'),
  'window' => tr('Fenêtre'),
  _ => '',
};

/// Noms proposés pour un plan ; le gérant peut en écrire un autre.
const planNames = ['Intérieur', 'Extérieur', 'Terrasse', 'Étage'];

String planName(Json plan) => switch (plan['name']) {
  'Intérieur' => tr('Intérieur'),
  'Extérieur' => tr('Extérieur'),
  'Terrasse' => tr('Terrasse'),
  'Étage' => tr('Étage'),
  final name => '$name',
};

/// Plan d'une table ou d'un repère ; le premier pour ceux d'avant les plans multiples.
int planOf(Json item) => item['plan'] as int? ?? 1;

/// Plans d'une réponse du serveur.
List<Json> plansIn(Json? data) => ((data?['plans'] as List?) ?? const []).cast<Json>();

/// Onglets des plans : son nom, et une pastille quand des commandes y attendent.
class PlanTabs extends StatefulWidget {
  const PlanTabs({super.key, required this.plans, required this.current, required this.onPick, this.waiting, this.trailing});

  final List<Json> plans;
  final int current;
  final ValueChanged<int> onPick;
  final int Function(int plan)? waiting;
  final Widget? trailing;

  @override
  State<PlanTabs> createState() => _PlanTabsState();
}

class _PlanTabsState extends State<PlanTabs> {
  final _open = GlobalKey();

  @override
  void didUpdateWidget(PlanTabs old) {
    super.didUpdateWidget(old);
    if (old.current == widget.current) return;
    // L'onglet ouvert se montre en entier, même le dernier
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tab = _open.currentContext;
      // La rangée d'onglets seulement : la page, elle, ne bouge pas
      if (tab != null && tab.mounted) Scrollable.of(tab).position.ensureVisible(tab.findRenderObject()!, alignment: .5, duration: const Duration(milliseconds: 200));
    });
  }

  @override
  Widget build(BuildContext context) {
    final tabs = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final p in widget.plans)
            Padding(
              key: p['id'] == widget.current ? _open : null,
              padding: const EdgeInsetsDirectional.only(end: Space.xs),
              child: ChoiceChip(
                showCheckmark: false,
                avatar: Icon(p['outdoor'] == true ? Symbols.deck_rounded : Symbols.home_rounded, size: 18),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(planName(p)),
                    if ((widget.waiting?.call(p['id'] as int) ?? 0) case final int n when n > 0) ...[
                      const SizedBox(width: 6),
                      CircleAvatar(
                        radius: 9,
                        backgroundColor: AppColors.warn,
                        child: Text('$n', style: TypeScale.plex(12, weight: FontWeight.w600).copyWith(color: Colors.white)),
                      ),
                    ],
                  ],
                ),
                selected: p['id'] == widget.current,
                onSelected: (_) => widget.onPick(p['id'] as int),
              ),
            ),
        ],
      ),
    );
    // Les boutons restent visibles quand les onglets défilent
    return widget.trailing == null ? tabs : Row(children: [Flexible(child: tabs), widget.trailing!]);
  }
}

/// Un trait autour des couleurs trop pâles pour se voir seules sur du blanc.
Border? _edge(RoomTint tint) => tint == roomTint(RoomState.free)
    ? Border.all(color: const Color(0xFF7C95C8), width: 1.5)
    : tint == roomTint(RoomState.pending)
    ? Border.all(color: const Color(0xFFB98500), width: 1.5)
    : null;

/// Légende du plan : une pastille de couleur et le nom de l'état.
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
              decoration: BoxDecoration(color: tint.bg, shape: BoxShape.circle, border: _edge(tint)),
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
    this.plans = const [],
    this.onPlan,
    this.outdoor = false,
    this.walls,
    this.facade = false,
    this.title,
    this.measured = true,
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

  /// Plans de l'établissement : avec plusieurs, des onglets, et seules les tables du plan ouvert sont montrées
  final List<Json> plans;

  /// Plan ouvert par un onglet
  final ValueChanged<int>? onPlan;

  /// Sans [plans] : dessiner un extérieur, et le nom à écrire en haut
  final bool outdoor;
  final String? title;

  /// Sans [plans] : le contour de la salle, et une terrasse contre le bâtiment
  final List<Offset>? walls;
  final bool facade;

  /// Au-dessus de la salle : nombre de tables et de places
  final bool measured;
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
  void initState() {
    super.initState();
    RoomSprites.load();
  }

  int? _plan;

  /// Plans où quelque chose est posé
  List<Json> get _plans => [
    for (final p in widget.plans)
      if (widget.tables.any((t) => t['x'] != null && planOf(t) == p['id'])) p,
  ];
  int? get _current => widget.plans.isEmpty ? null : (_plans.any((p) => p['id'] == _plan) ? _plan : _plans.firstOrNull?['id'] as int?);
  List<Json> _here(List<Json> all) {
    final plan = _current;
    return plan == null ? all : [
      for (final x in all)
        if (planOf(x) == plan) x,
    ];
  }

  List<Json> get _landmarks => _here(widget.landmarks);

  void _open(int plan) {
    setState(() {
      _plan = plan;
      _zoom = null;
    });
    widget.onPlan?.call(plan);
  }

  @override
  void didUpdateWidget(RoomPlan old) {
    super.didUpdateWidget(old);
    // Une table choisie ailleurs sur l'écran : son plan s'ouvre
    if (widget.selected != null && widget.selected != old.selected) {
      final t = widget.tables.where((t) => t['x'] != null && RoomPlan.keyOf(t) == widget.selected).firstOrNull;
      if (t != null) _plan = planOf(t);
    }
  }

  @override
  void dispose() {
    _across.dispose();
    _down.dispose();
    super.dispose();
  }

  static double _n(Object? v) => (v as num? ?? 0).toDouble();

  /// Autour des tables : un passage le long du mur.
  static const _aisle = .36;

  Rect _bounds(List<Json> placed) {
    var l = double.infinity, t = double.infinity, r = 0.0, b = 0.0;
    void take(double x, double y, double w, double h) => (l, t, r, b) = (min(l, x), min(t, y), max(r, x + w), max(b, y + h));
    for (final x in placed) {
      take(_n(x['x']), _n(x['y']), 1, 1);
    }
    for (final m in _landmarks) {
      take(_n(m['x']), _n(m['y']), _n(m['w']), _n(m['h']));
    }
    // En dessin, toujours de la place autour pour écarter les tables
    if (_editing) return const Offset(-_aisle, -_aisle) & Size(2 * _aisle + min(widget.size.toDouble(), max(r + 2, 6)), 2 * _aisle + min(widget.size.toDouble(), max(b + 2, 6)));
    if (l == double.infinity) return const Rect.fromLTRB(-_aisle, -_aisle, 4 + _aisle, 2 + _aisle);
    return Rect.fromLTRB(l - _aisle, t - _aisle, r + _aisle, b + _aisle);
  }

  /// Le contour dessiné par le gérant
  RoomShape? _shapeOf(Json? plan) {
    final walls = plan == null ? widget.walls : RoomWalls.of(plan);
    return walls == null ? null : RoomShape(walls);
  }

  /// La salle montrée : ses murs, et les tables restées dehors
  Rect _shown(List<Json> placed, RoomShape? shape) {
    if (shape == null) return _bounds(placed);
    final b = shape.bounds;
    if (_editing) return _bounds(placed).expandToInclude(b.inflate(_aisle));
    return [
      for (final t in placed) Rect.fromLTWH(_n(t['x']), _n(t['y']), 1, 1),
    ].fold(b, (r, t) => r.expandToInclude(t));
  }

  static Offset _middle(Json t) => Offset(_n(t['x']) + .5, _n(t['y']) + .5);

  /// Des tables éloignées les unes des autres se dessinent plus grandes, sans jamais se toucher.
  double _scale(List<Json> placed, List<Json> landmarks) {
    if (_editing) return 1;
    var s = 1.55;
    for (var i = 0; i < placed.length; i++) {
      final a = _middle(placed[i]);
      for (var j = i + 1; j < placed.length; j++) {
        final d = _middle(placed[j]) - a;
        s = min(s, max(d.dx.abs(), d.dy.abs()) / 1.02);
      }
      for (final m in landmarks) {
        if (const {'bar', 'kitchen', 'toilets'}.contains(m['type'])) {
          final box = markRect(m);
          s = min(s, max(max(box.left - a.dx, a.dx - box.right), max(box.top - a.dy, a.dy - box.bottom)) / .5);
        }
      }
    }
    return s.clamp(1, 1.55);
  }

  @override
  Widget build(BuildContext context) {
    final placed = [
      for (final t in _here(widget.tables))
        if (t['x'] != null) t,
    ];
    final plans = _plans, landmarks = _landmarks;
    if (plans.length > 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlanTabs(
            plans: plans,
            current: _current!,
            onPick: _open,
            waiting: widget.badge == null ? null : (p) => widget.tables.where((t) => planOf(t) == p).fold(0, (n, t) => n + widget.badge!(t)),
          ),
          const SizedBox(height: Space.xs),
          _sheet(placed, landmarks, plans.firstWhere((p) => p['id'] == _current)),
        ],
      );
    }
    return _sheet(placed, landmarks, plans.firstOrNull);
  }

  Widget _sheet(List<Json> placed, List<Json> landmarks, Json? plan) {
    final shape = _shapeOf(plan);
    final room = _held ?? _shown(placed, shape);
    final facade = plan == null ? widget.facade : plan['facade'] == true;
    final outdoor = plan == null ? widget.outdoor : plan['outdoor'] == true;
    final title = plan == null || _plans.length < 2 ? widget.title : planName(plan);
    final seats = placed.fold<int>(0, (n, t) => n + (t['seats'] as int? ?? 0));
    final scale = _scale(placed, landmarks);
    // Ce que contient le plan, en une ligne ; jamais des mètres, que l'application ne connaît pas
    final count = !widget.measured
        ? ''
        : [?title, if (placed.isNotEmpty) tr(placed.length > 1 ? '{0} tables' : '{0} table', [placed.length]), if (seats > 0) tr('{0} places', [seats])].join(' · ');
    final head = count.isEmpty ? 0.0 : 34.0;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth.isFinite ? box.maxWidth : 360.0;
        // Grand écran : toute la salle d'un coup d'œil, tant que les noms restent lisibles
        final maxHeight = width >= 560 && !_editing ? max(widget.maxHeight, 640.0) : widget.maxHeight;
        // Une table agrandie se touche encore du doigt quand les cases sont plus petites
        RoomView look(bool turned, double cell) => RoomView(room: room, cell: cell, scale: scale, turned: turned);
        double fitOf(Size one) => min(width / one.width, max((maxHeight - head) / one.height, 90 / scale)).clamp(40.0 / scale, 124.0);
        // De trois quarts sur grand écran, quand toute la salle y tient ; sinon de face, plus lisible
        final aside = look(true, 1).size, across = min(min(width / aside.width, (maxHeight - head) / aside.height), 124.0);
        final turned = width >= 560 && !_editing && widget.measured && across * scale >= 56 && across * aside.width <= width + 1 && across * aside.height <= maxHeight - head + 1;
        final fit = turned ? across : fitOf(look(false, 1).size);
        final cell = _zoom == null ? fit : (fit * _zoom!).clamp(22.0, 140.0);
        final view = look(turned, cell);
        final w = view.size.width, h = view.size.height;
        // Repères au fond ; l'élément choisi au-dessus de tout
        final ordered = [...placed]..sort((a, b) => (RoomPlan.keyOf(a) == widget.selected ? 1 : 0) - (RoomPlan.keyOf(b) == widget.selected ? 1 : 0));
        final drawing = SizedBox(
          width: w,
          height: h,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTapEmpty,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: RoomPainter(view: view, tables: [for (final t in placed) _furniture(t)], landmarks: landmarks, dots: _editing, outdoor: outdoor, facade: facade, shape: shape),
                    ),
                  ),
                ),
              ),
              for (final l in landmarks)
                Positioned.fromRect(
                  key: ValueKey('mark-${RoomPlan.keyOf(l) ?? landmarks.indexOf(l)}'),
                  rect: _markBox(l, view),
                  child: _movable(l, cell, widget.onTapLandmark, _landmark(l, view, shape)),
                ),
              for (final t in ordered)
                Positioned.fromRect(
                  key: ValueKey('table-${RoomPlan.keyOf(t)}'),
                  rect: Rect.fromCenter(center: view.at(_middle(t).dx, _middle(t).dy, view.tableTop), width: cell * scale, height: cell * scale),
                  child: _movable(t, cell, widget.onTap, _table(t, view)),
                ),
            ],
          ),
        );
        // Boutons d'agrandissement si le plan dépasse ; ils ont leur place sous les tables
        final zoomable = _editing || _zoom != null || w > width + 1 || h > maxHeight - head + .5;
        final foot = zoomable && !_editing ? 56.0 : 0.0;
        final height = min(maxHeight - head, h + foot);
        return ClipRRect(
          borderRadius: BorderRadius.circular(Radii.card),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [RoomInk.air, RoomInk.airLow]),
            ),
            child: Stack(
              children: [
                if (count.isNotEmpty)
                  PositionedDirectional(
                    start: 14,
                    end: 14,
                    top: 10,
                    child: Text(
                      count,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: RoomInk.pen, height: 1.3),
                    ),
                  ),
                // Le plan garde le sens de la salle, aussi en arabe
                Padding(
                  padding: EdgeInsets.only(top: head),
                  child: Directionality(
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
                            child: Center(child: drawing),
                          ),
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
                () => _held = _shown([
                  for (final t in _here(widget.tables))
                    if (t['x'] != null) t,
                ], _shapeOf(null)),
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

  /// La place d'un repère à l'écran ; de trois quarts, autour de son milieu
  Rect _markBox(Json l, RoomView view) {
    final m = markRect(l), c = view.at(m.center.dx, m.center.dy);
    return Rect.fromCenter(center: c, width: m.width * view.cell, height: m.height * view.cell);
  }

  /// Le dessin du repère est dans le fond ; ici son nom, et le cadre quand il est choisi.
  Widget _landmark(Json l, RoomView view, RoomShape? shape) {
    final chosen = widget.selected != null && RoomPlan.keyOf(l) == widget.selected;
    final type = l['type'] as String?;
    final mark = markRect(l), room = shape?.around(mark.center) ?? view.room;
    // Écrit à l'encre sur le sol, avec un halo clair qui le détache
    Widget name = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Text(
        landmarkName(type).toUpperCase(),
        maxLines: 1,
        style: _letters.copyWith(shadows: [for (final o in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)]) Shadow(color: const Color(0xE6FFFFFF), offset: o, blurRadius: 3)]),
      ),
    );
    final at = againstWall(mark, room), bar = barCounter(mark, room).$1;
    // Où écrire le nom : sur le comptoir, devant le plan de travail, sur la haie, devant la porte…
    final (Offset spot, double long) = switch (type) {
      'bar' => (view.at(bar.center.dx, bar.center.dy, .62 * view.unit), max(mark.width, mark.height)),
      'terrace' => (view.at(at.center.dx, at.top + .36), mark.width),
      'kitchen' || 'toilets' => (view.at(at.center.dx, at.top + at.height * .7), mark.width),
      _ => (view.at(mark.center.dx, mark.center.dy), max(mark.width, .9)),
    };
    if (type == 'bar' && mark.height > mark.width) name = RotatedBox(quarterTurns: 3, child: name);
    final child = Container(
      decoration: chosen
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Charts.blue, width: 3),
            )
          : null,
      child: CustomSingleChildLayout(delegate: _NameAt(spot - _markBox(l, view).topLeft, long * view.cell), child: FittedBox(fit: BoxFit.scaleDown, child: name)),
    );
    return widget.onTapLandmark == null ? IgnorePointer(child: child) : GestureDetector(onTap: () => widget.onTapLandmark!(l), child: child);
  }

  static TextStyle get _letters => TypeScale.plex(12, weight: FontWeight.w700).copyWith(color: RoomInk.pen, letterSpacing: lang.isArabic ? 0 : .9, height: 1.2);

  RoomTable _furniture(Json t) {
    final tint = widget.tint(t);
    return RoomTable(
      center: _middle(t),
      shape: t['shape'] as String? ?? 'square',
      rotated: t['rotated'] == true,
      seats: t['seats'] as int? ?? 0,
      people: widget.guest?.call(t).people,
      top: tint.bg,
      chairs: tint.line,
      chosen: widget.selected != null && RoomPlan.keyOf(t) == widget.selected,
    );
  }

  /// Le numéro sur le plateau, et une étiquette au-dessus quand il y a une heure ou un nom à dire.
  Widget _table(Json t, RoomView view) {
    final tint = widget.tint(t), cell = view.cell, scale = view.scale;
    final chosen = widget.selected != null && RoomPlan.keyOf(t) == widget.selected;
    final seats = t['seats'] as int?;
    final note = widget.note?.call(t) ?? '';
    final guest = widget.guest?.call(t);
    final badge = widget.badge?.call(t) ?? 0;
    final name = t['name'] as String? ?? tr('Table {0}', [t['number']]);
    final top = RoomTable.sizeOf(t['shape'] as String? ?? 'square', t['rotated'] == true, seats ?? 0) * scale * cell;
    final waiting = tint == roomTint(RoomState.pending), blocked = tint == roomTint(RoomState.blocked) && note.isEmpty && scale > 1.2;
    // Le plateau vu de biais est moins profond que large
    final deep = top.height * (view.turned ? .78 : 1);
    final width = cell * scale * (!view.turned ? .98 : scale > 1.3 ? 1.7 : 1.2);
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
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: SizedBox(
                width: top.width - 8,
                height: deep - 4,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${t['number']}',
                        style: TypeScale.plex((cell * scale * .23).clamp(14, 24), weight: FontWeight.w700).copyWith(color: tint.ink, height: 1.05),
                      ),
                      if (deep >= 40 && note.isEmpty && guest?.name == null && seats != null && seats > 0)
                        Text(
                          tr('{0} pl.', [seats]),
                          style: TypeScale.plex(12, weight: FontWeight.w500).copyWith(color: tint.ink, height: 1.15),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (note.isNotEmpty || guest?.name != null || blocked)
              Positioned(
                left: cell * scale / 2 - 120,
                width: 240,
                bottom: cell * scale / 2 + deep / 2 + cell * scale * .1,
                child: Center(
                  child: SizedBox(
                    width: width,
                    child: FittedBox(fit: BoxFit.scaleDown, child: _label(note, width >= 96 ? guest?.name : null, tint, waiting: waiting, blocked: blocked, wide: width * 1.22)),
                  ),
                ),
              ),
            if (badge > 0)
              PositionedDirectional(
                end: cell * scale / 2 - top.width / 2 - 6,
                top: cell * scale / 2 - deep / 2 - 6,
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
    );
  }

  /// Étiquette blanche au-dessus d'une table : une pastille de la couleur de l'état, le nom, l'heure.
  Widget _label(String note, String? name, RoomTint tint, {required bool waiting, required bool blocked, required double wide}) {
    final style = TypeScale.plex(12, weight: FontWeight.w600).copyWith(color: RoomInk.ink, height: 1.2);
    return CustomPaint(
      foregroundPainter: waiting ? const _Dashes() : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: const Color(0xF5FFFFFF),
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x381F2F57), blurRadius: 6, offset: Offset(0, 2))],
        ),
        child: blocked
            ? const Icon(Symbols.lock_rounded, size: 13, fill: 1, color: RoomInk.ink)
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: tint.bg, shape: BoxShape.circle, border: _edge(tint)),
                  ),
                  const SizedBox(width: 4),
                  if (name != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: max(40, wide - (note.isEmpty ? 30 : 68))),
                      child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.copyWith(fontWeight: FontWeight.w700)),
                    ),
                  if (name != null && note.isNotEmpty) const SizedBox(width: 5),
                  if (note.isNotEmpty) Text(note, style: style),
                ],
              ),
      ),
    );
  }
}

/// Un contour en pointillés : la demande attend encore une réponse.
class _Dashes extends CustomPainter {
  const _Dashes();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2)));
    final pen = Paint()
      ..color = const Color(0xFFB98500)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 7) {
        canvas.drawPath(m.extractPath(d, d + 4), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => false;
}

/// Un nom centré sur un point, qui peut dépasser de son repère quand celui-ci est très mince.
class _NameAt extends SingleChildLayoutDelegate {
  const _NameAt(this.at, this.long);

  final Offset at;
  final double long;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) => BoxConstraints(maxWidth: long, maxHeight: max(24, box.maxHeight));

  @override
  Offset getPositionForChild(Size size, Size child) => at - child.center(Offset.zero);

  @override
  bool shouldRelayout(_NameAt old) => old.at != at || old.long != long;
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
