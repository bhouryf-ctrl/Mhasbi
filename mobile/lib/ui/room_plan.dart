import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import 'room_art.dart';
import 'charts.dart';
import 'widgets.dart';

/// Couleurs d'une table du plan : son plateau, ses chaises, son texte.
/// La couleur n'est jamais seule : l'état est aussi écrit (légende, lecteur d'écran).
typedef RoomTint = ({Color bg, Color line, Color ink});

/// Un état de table, avec son nom pour la légende.
enum RoomState { free, pending, booked, seated, blocked }

/// Libre : la table en bois et ses chaises claires ; les autres états couvrent le plateau de leur couleur.
RoomTint roomTint(RoomState s) => switch (s) {
  RoomState.free => (bg: RoomInk.wood, line: RoomInk.seat, ink: RoomInk.ink),
  RoomState.pending => _cloth(0xFFE2703A),
  RoomState.booked => _cloth(0xFFFFC93C),
  RoomState.seated => _cloth(0xFF2F55B8),
  RoomState.blocked => _cloth(0xFFAEB7C8),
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
              decoration: BoxDecoration(color: tint.bg, shape: BoxShape.circle),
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

  /// Cotes autour de la salle : nombre de tables et de places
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

  /// Autour des tables : un passage le long du mur, puis le mur et un peu de papier.
  static const _aisle = .36;
  double get _paper => widget.measured ? .44 : .24;
  double get _side => _aisle + _paper;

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
    if (_editing) return Offset(-_side, -_side) & Size(2 * _side + min(widget.size.toDouble(), max(r + 2, 6)), 2 * _side + min(widget.size.toDouble(), max(b + 2, 6)));
    if (l == double.infinity) return Rect.fromLTRB(-_side, -_side, 4 + _side, 2 + _side);
    return Rect.fromLTRB(l - _side, t - _side, r + _side, b + _side);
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
    final area = _held ?? _bounds(placed);
    final outdoor = plan == null ? widget.outdoor : plan['outdoor'] == true;
    final title = plan == null || _plans.length < 2 ? widget.title : planName(plan);
    final seats = placed.fold<int>(0, (n, t) => n + (t['seats'] as int? ?? 0));
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth.isFinite ? box.maxWidth : 360.0;
        // Grand écran : toute la salle d'un coup d'œil, tant que les noms restent lisibles
        final maxHeight = width >= 560 && !_editing ? max(widget.maxHeight, 640.0) : widget.maxHeight;
        final fit = min(width / area.width, max(maxHeight / area.height, 90.0)).clamp(40.0, 124.0);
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
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: RoomPainter(
                        area: area,
                        room: area.deflate(_paper),
                        cell: cell,
                        tables: placed,
                        landmarks: landmarks,
                        dots: _editing,
                        outdoor: outdoor,
                        across: widget.measured ? [?title, if (placed.isNotEmpty) tr(placed.length > 1 ? '{0} tables' : '{0} table', [placed.length])].join(' · ') : null,
                        along: seats > 0 ? tr('{0} places', [seats]) : null,
                        letters: _letters,
                      ),
                    ),
                  ),
                ),
              ),
              for (final l in landmarks)
                Positioned(
                  key: ValueKey('mark-${RoomPlan.keyOf(l) ?? landmarks.indexOf(l)}'),
                  left: (_n(l['x']) - area.left) * cell,
                  top: (_n(l['y']) - area.top) * cell,
                  width: _n(l['w']) * cell,
                  height: _n(l['h']) * cell,
                  child: _movable(l, cell, widget.onTapLandmark, _landmark(l, cell, area.deflate(_paper))),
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
        final zoomable = _editing || _zoom != null || w > width || h > maxHeight + .5;
        final foot = zoomable && !_editing ? 56.0 : 0.0;
        final height = min(maxHeight, h + foot);
        return ClipRRect(
          borderRadius: BorderRadius.circular(Radii.card),
          child: CustomPaint(
            painter: const PaperPainter(),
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
                  for (final t in _here(widget.tables))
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

  /// Le dessin du repère est dans le fond ; ici son nom, et le cadre quand il est choisi.
  Widget _landmark(Json l, double cell, Rect room) {
    final chosen = widget.selected != null && RoomPlan.keyOf(l) == widget.selected;
    final type = l['type'] as String?;
    final mark = markRect(l);
    // Écrit à l'encre sur le sol, avec un halo clair qui le détache du parquet
    Widget name = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Text(
        landmarkName(type).toUpperCase(),
        maxLines: 1,
        style: _letters.copyWith(shadows: [for (final o in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)]) Shadow(color: const Color(0xE6FFFFFF), offset: o, blurRadius: 3)]),
      ),
    );
    // Où écrire le nom, en cases depuis le coin du repère : sur le comptoir, sous le plan de travail, sur la haie…
    final (Offset at, double long) = switch (type) {
      'bar' => (barCounter(mark, room).$1.center - mark.topLeft, max(mark.width, mark.height)),
      'terrace' => (Offset(mark.width / 2, againstWall(mark, room).top - mark.top + .24), mark.width),
      'kitchen' || 'toilets' => (Offset(againstWall(mark, room).center.dx - mark.left, mark.height * .74), mark.width),
      // Loin de tout mur, le nom passe sous la porte pour ne pas la cacher
      'entrance' when wallSide(mark, room) == null => (Offset(mark.width / 2, mark.height + .2), max(mark.width, .9)),
      _ => (Offset(mark.width / 2, mark.height / 2), max(mark.width, .9)),
    };
    if (type == 'bar' && mark.height > mark.width) name = RotatedBox(quarterTurns: 3, child: name);
    final box = Container(
      decoration: chosen
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Charts.blue, width: 3),
            )
          : null,
      child: CustomSingleChildLayout(delegate: _NameAt(at * cell, long * cell), child: FittedBox(fit: BoxFit.scaleDown, child: name)),
    );
    return widget.onTapLandmark == null ? IgnorePointer(child: box) : GestureDetector(onTap: () => widget.onTapLandmark!(l), child: box);
  }

  static TextStyle get _letters => TypeScale.plex(12, weight: FontWeight.w700).copyWith(color: RoomInk.pen, letterSpacing: lang.isArabic ? 0 : .9, height: 1.2);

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
    final small = TypeScale.plex(13, weight: FontWeight.w500).copyWith(color: tint.ink, height: 1.15);
    if (cell < 112 || t['shape'] == 'round') {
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
              if (cell >= 84 && guest?.name != null)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: max(20, w * u - 12)),
                  child: Text(guest!.name!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                ),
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
                        style: small.copyWith(fontWeight: FontWeight.w600),
                      ),
                    if (guest?.name != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Symbols.person_rounded, size: 13, fill: 1, color: tint.ink),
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

/// La table et ses chaises vues du dessus, au milieu de sa case.
class _TablePainter extends CustomPainter {
  _TablePainter({required this.shape, required this.rotated, required this.seats, required this.people, required this.tint, required this.chosen});

  final String shape;
  final bool rotated, chosen;
  final int seats;

  /// Personnes attendues : seules leurs chaises sont allumées ; null : toutes
  final int? people;
  final RoomTint tint;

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
    final r = min(10.5, along0 * .46);
    void chair(int i, double x, double y, double angle) => drawChair(canvas, c + Offset(x, y) * u, r * u, angle, tint.line, lit: i < lit);

    for (var i = 0; i < n; i++) {
      if (shape == 'round') {
        final a = 2 * pi * i / n - pi / 2;
        chair(i, cos(a) * (w / 2 + 6), sin(a) * (h / 2 + 6), a);
      } else {
        // Une personne d'un côté, la suivante en face
        final near = i.isEven, at = i ~/ 2, k = near ? first : n - first, along = (at + .5) / k - .5, side = near ? -1 : 1;
        rotated ? chair(i, side * (w / 2 + 7), along * h, near ? pi : 0) : chair(i, along * w, side * (h / 2 + 7), side * pi / 2);
      }
    }
    final body = RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: w * u, height: h * u), Radius.circular(shape == 'round' ? w * u / 2 : 6 * u));
    canvas.drawRRect(
      body.shift(Offset(0, 3 * u)),
      Paint()
        ..color = const Color(0x59141F3D)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3.5 * u),
    );
    canvas.drawRRect(body, Paint()..color = tint.bg);
    final wood = tint.bg == RoomInk.wood;
    if (wood) {
      canvas.save();
      canvas.clipRRect(body);
      final grain = Paint()
        ..color = RoomInk.grain
        ..style = PaintingStyle.stroke
        ..strokeWidth = max(.7, .9 * u);
      final lie = rotated ? body.width : body.height;
      for (var k = 1; k < 6; k++) {
        final d = lie * k / 6, sway = (k.isEven ? 2.4 : -2.0) * u;
        final path = rotated
            ? (Path()
                ..moveTo(body.left + d, body.top)
                ..quadraticBezierTo(body.left + d + sway, c.dy, body.left + d, body.bottom))
            : (Path()
                ..moveTo(body.left, body.top + d)
                ..quadraticBezierTo(c.dx, body.top + d + sway, body.right, body.top + d));
        canvas.drawPath(path, grain);
      }
      canvas.restore();
    }
    canvas.drawRRect(
      body.deflate(.6 * u),
      Paint()
        ..color = wood ? RoomInk.woodEdge : Color.lerp(tint.bg, RoomInk.wall, .45)!
        ..style = PaintingStyle.stroke
        ..strokeWidth = max(1, 1.8 * u),
    );
    if (chosen) {
      canvas.drawRRect(
        body.inflate(3.5 * u),
        Paint()
          ..color = RoomInk.wall
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(2.5, 4 * u),
      );
    }
  }

  @override
  bool shouldRepaint(_TablePainter o) => o.shape != shape || o.rotated != rotated || o.seats != seats || o.people != people || o.tint != tint || o.chosen != chosen;
}
