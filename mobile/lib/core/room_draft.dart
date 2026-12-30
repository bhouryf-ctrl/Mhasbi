import 'dart:math';
import 'dart:ui' show Offset, Rect;

import 'models.dart';
import 'room_walls.dart';

/// Plan de salle en cours de dessin : tables et repères, avec retour en arrière. Rien ne part avant [body].
/// Une table est décrite comme au serveur (number, label, x, y, seats, shape, rotated, online, serverId, id si elle existe déjà),
/// plus « key », qui la suit pendant le dessin. x et y : coin de sa case, en cases.
class RoomDraft {
  RoomDraft({required List<Json> tables, required List<Json> landmarks, List<Json> plans = const [], this.plan = firstPlan, this.size = 40}) {
    this.plans = plans.isEmpty
        ? [
            {'id': firstPlan, 'name': 'Intérieur', 'outdoor': false},
          ]
        : [
            for (final p in plans) {...p},
          ];
    if (!this.plans.any((p) => p['id'] == plan)) plan = firstPlan;
    for (final t in tables) {
      // Le nom suit le numéro, sauf nom donné par le gérant
      this.tables.add({...t, 'name': t['label'], 'key': _next++});
    }
    for (final l in landmarks) {
      this.landmarks.add({...l, 'key': _next++});
    }
  }

  /// Deux tables plus proches que cela sont au même endroit (même règle qu'au serveur)
  static const minGap = 0.4;
  static const maxTables = 200;
  static const maxLandmarks = 30;
  static const maxPlans = 8;

  /// Le plan de départ : il existe toujours
  static const firstPlan = 1;

  final int size;
  var tables = <Json>[];
  var landmarks = <Json>[];
  var removed = <int>[];
  var plans = <Json>[];

  /// Plan ouvert : on y ajoute et on y déplace. Les numéros, eux, se suivent sur tous les plans.
  int plan;
  int _next = 1;

  final _undo = <(List<Json>, List<Json>, List<int>, List<Json>)>[];
  final _redo = <(List<Json>, List<Json>, List<int>, List<Json>)>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  bool get changed => _undo.isNotEmpty;

  static int planOf(Json item) => item['plan'] as int? ?? firstPlan;

  /// Tables et repères du plan ouvert
  List<Json> get placed => [
    for (final t in tables)
      if (t['x'] != null && planOf(t) == plan) t,
  ];
  List<Json> get marks => [
    for (final l in landmarks)
      if (planOf(l) == plan) l,
  ];
  List<Json> get unplaced => [
    for (final t in tables)
      if (t['x'] == null) t,
  ];

  Json? table(int? key) => tables.where((t) => t['key'] == key).firstOrNull;
  Json? landmark(int? key) => landmarks.where((l) => l['key'] == key).firstOrNull;

  (List<Json>, List<Json>, List<int>, List<Json>) get _state => (
    [
      for (final t in tables) {...t},
    ],
    [
      for (final l in landmarks) {...l},
    ],
    [...removed],
    [
      for (final p in plans) {...p},
    ],
  );

  void _restore((List<Json>, List<Json>, List<int>, List<Json>) s) {
    tables = s.$1;
    landmarks = s.$2;
    removed = s.$3;
    plans = s.$4;
    if (!plans.any((p) => p['id'] == plan)) plan = firstPlan;
  }

  /// À appeler avant chaque changement que « Annuler » doit défaire d'un coup.
  void remember() {
    _undo.add(_state);
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
  }

  void undo() {
    if (!canUndo) return;
    _redo.add(_state);
    _restore(_undo.removeLast());
  }

  void redo() {
    if (!canRedo) return;
    _undo.add(_state);
    _restore(_redo.removeLast());
  }

  /// Nouveau plan, ouvert aussitôt ; nul s'il y en a déjà trop.
  Json? addPlan(String name, {required bool outdoor, bool facade = false}) {
    if (plans.length >= maxPlans) return null;
    remember();
    final p = <String, dynamic>{'id': plans.fold<int>(0, (m, p) => max(m, p['id'] as int)) + 1, 'name': name, 'outdoor': outdoor, 'facade': facade};
    plans.add(p);
    plan = p['id'] as int;
    return p;
  }

  void changePlan(int id, String name, {required bool outdoor, bool facade = false}) {
    remember();
    plans.firstWhere((p) => p['id'] == id)
      ..['name'] = name
      ..['outdoor'] = outdoor
      ..['facade'] = facade;
  }

  /// Retire un plan. Ses tables ne sont pas perdues : elles sont à placer sur un autre.
  void removePlan(int id) {
    if (id == firstPlan) return;
    remember();
    plans.removeWhere((p) => p['id'] == id);
    landmarks.removeWhere((l) => planOf(l) == id);
    for (final t in tables.where((t) => planOf(t) == id)) {
      t['x'] = t['y'] = null;
      t['plan'] = firstPlan;
    }
    if (plan == id) plan = firstPlan;
  }

  /// Pose une table sur le plan ouvert, à la première place libre.
  void place(Json t) {
    t['plan'] = plan;
    final (x, y) = freeSpot();
    t['x'] = x;
    t['y'] = y;
  }

  Json get openPlan => plans.firstWhere((p) => p['id'] == plan);

  /// Murs du plan ouvert ; null : un rectangle qui suit les tables
  List<Offset>? get walls => RoomWalls.of(openPlan);

  void setWalls(List<Offset>? corners) {
    remember();
    openPlan['walls'] = corners == null ? null : RoomWalls.write(corners);
  }

  /// Tourne tout le plan ouvert d'un quart de tour vers la droite : une photo prise de côté se redresse.
  void turn() {
    remember();
    final w = walls;
    final low = [
      for (final t in placed) at(t['y']) + 1,
      for (final l in marks) at(l['y']) + at(l['h']),
      if (w != null) RoomWalls.bounds(w).bottom,
    ].fold<double>(0, max);
    double neat(double v) => (v * 100).round() / 100;
    for (final t in placed) {
      final (x, y) = (at(t['x']), at(t['y']));
      t['x'] = neat(low - y - 1);
      t['y'] = x;
      if (t['shape'] != 'round') t['rotated'] = t['rotated'] != true;
    }
    for (final l in marks) {
      final (x, y, wide, high) = (at(l['x']), at(l['y']), at(l['w']), at(l['h']));
      l['x'] = neat(low - y - high);
      l['y'] = x;
      l['w'] = high;
      l['h'] = wide;
    }
    if (w != null) openPlan['walls'] = RoomWalls.write([for (final c in w) Offset(low - c.dy, c.dx)]);
  }

  /// Tables du plan ouvert restées hors des murs
  List<Json> get outside {
    final w = walls;
    return w == null ? const [] : [
      for (final t in placed)
        if (!RoomWalls.contains(w, Offset(at(t['x']) + .5, at(t['y']) + .5))) t,
    ];
  }

  static double at(Object? v) => (v as num? ?? 0).toDouble();

  double snap(double v, [double span = 1]) => (v.clamp(0.0, size - span) * 10).round() / 10;

  /// Plus petit numéro libre
  int get nextNumber {
    final used = {for (final t in tables) t['number']};
    var n = 1;
    while (used.contains(n)) {
      n++;
    }
    return n;
  }

  bool _free(double x, double y, {int? except}) => placed.every((t) => t['key'] == except || max((at(t['x']) - x).abs(), (at(t['y']) - y).abs()) >= 0.95);

  /// Première place libre en partant de (x, y), ligne par ligne
  (double, double) freeSpot([double x = 0, double y = 0]) {
    // Entre les murs s'il y en a : la place libre la plus proche
    if (walls case final w?) {
      final b = RoomWalls.bounds(w), spots = <(double, double)>[];
      for (var py = max(0.0, b.top + .3); py + 1 <= b.bottom; py += .5) {
        for (var px = max(0.0, b.left + .3); px + 1 <= b.right; px += .5) {
          final r = Rect.fromLTWH(px, py, 1, 1);
          if (_free(snap(px), snap(py)) && [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight].every((c) => RoomWalls.contains(w, c))) spots.add((snap(px), snap(py)));
        }
      }
      if (spots.isNotEmpty) return spots.reduce((s, t) => (Offset(t.$1 - x, t.$2 - y)).distance < (Offset(s.$1 - x, s.$2 - y)).distance ? t : s);
    }
    for (var dy = 0.0; dy < size; dy += 1.5) {
      for (var dx = 0.0; dx < 9; dx += 1.5) {
        final (px, py) = (snap(x + dx), snap((y + dy) % (size - 1)));
        if (_free(px, py)) return (px, py);
      }
    }
    return (snap(x), snap(y));
  }

  Json? add({double? x, double? y, Json? like}) {
    if (tables.length >= maxTables) return null;
    remember();
    return _add(x: x, y: y, like: like);
  }

  Json _add({double? x, double? y, Json? like}) {
    final bottom = placed.fold<double>(0, (m, t) => max(m, at(t['y'])));
    final (px, py) = x == null || y == null ? freeSpot(0, placed.isEmpty ? 0 : bottom) : freeSpot(x, y);
    final t = <String, dynamic>{
      'key': _next++,
      'number': nextNumber,
      'plan': plan,
      'x': px,
      'y': py,
      'seats': like?['seats'] ?? 4,
      'shape': like?['shape'] ?? 'square',
      'rotated': like?['rotated'] ?? false,
      'online': like?['online'] ?? true,
      'serverId': like?['serverId'],
    };
    tables.add(t);
    return t;
  }

  /// Quatre tables pareilles, côte à côte sous les autres
  List<Json> addRow([int count = 4]) {
    if (tables.length + count > maxTables) return const [];
    remember();
    final y = placed.isEmpty ? 0.0 : min(size - 1.0, placed.fold<double>(0, (m, t) => max(m, at(t['y']))) + 1.5);
    return [for (var i = 0; i < count; i++) _add(x: i * 1.5, y: y)];
  }

  /// Retire une table. Son QR code ne prendra plus de commande (il revient si la table revient).
  void removeTable(int key) {
    final t = table(key);
    if (t == null) return;
    remember();
    tables.remove(t);
    if (t['id'] != null) removed.add(t['id'] as int);
  }

  Json? addLandmark(String type) {
    if (marks.length >= maxLandmarks) return null;
    remember();
    final (w, h) = switch (type) {
      'terrace' => (4.0, 3.0),
      'bar' => (3.0, 1.0),
      'kitchen' => (2.0, 1.5),
      'window' => (2.0, 0.4),
      _ => (1.4, 0.6),
    };
    final bottom = [for (final t in placed) at(t['y']) + 1, for (final l in marks) at(l['y']) + at(l['h'])].fold<double>(0, max);
    var (x, y) = (0.0, snap(bottom + 0.3, h));
    // Avec des murs : la porte sur celui de devant, le reste contre celui du fond
    if (walls case final c?) {
      final n = c.length, door = type == 'entrance';
      final sides = [
        for (var i = 0; i < n; i++)
          if (RoomWalls.acrossAt(c, i) && (c[(i + 1) % n].dx > c[i].dx) != door) Rect.fromPoints(c[i], c[(i + 1) % n]),
      ]..sort((a, b) => a.width == b.width ? b.top.compareTo(a.top) : b.width.compareTo(a.width));
      x = snap(sides.first.center.dx - w / 2, w);
      y = snap(door ? sides.first.top - h : sides.first.top, h);
    }
    final l = <String, dynamic>{'key': _next++, 'plan': plan, 'type': type, 'x': x, 'y': y, 'w': w, 'h': h};
    landmarks.add(l);
    return l;
  }

  void removeLandmark(int key) {
    remember();
    landmarks.removeWhere((l) => l['key'] == key);
  }

  /// Numéros portés par deux tables ou plus : à corriger avant d'enregistrer
  Set<int> get duplicates {
    final seen = <int>{}, twice = <int>{};
    for (final t in tables) {
      final n = t['number'] as int? ?? 0;
      if (!seen.add(n)) twice.add(n);
    }
    return twice;
  }

  /// Clés des tables posées l'une sur l'autre
  Set<int> get overlaps {
    final out = <int>{}, all = [
      for (final t in tables)
        if (t['x'] != null) t,
    ];
    for (var i = 0; i < all.length; i++) {
      for (var j = i + 1; j < all.length; j++) {
        if (planOf(all[i]) == planOf(all[j]) && max((at(all[i]['x']) - at(all[j]['x'])).abs(), (at(all[i]['y']) - at(all[j]['y'])).abs()) < minGap) {
          out.addAll([all[i]['key'] as int, all[j]['key'] as int]);
        }
      }
    }
    return out;
  }

  /// Plan lu sur une photo. Même numéro qu'une table existante : elle prend cette place et garde son QR code et ses places.
  /// Les autres sont ajoutées. Une table absente de la photo n'est jamais retirée : elle est écartée si la place est prise.
  void merge(List<Json> found, List<Json> marks, {Object? walls}) {
    remember();
    // Les murs aussi sont ceux de la photo
    openPlan['walls'] = walls;
    final before = [...tables], here = <Object?>{};
    for (final f in found) {
      final n = f['number'] as int?;
      if (n == null || !here.add(n)) continue;
      var t = before.where((t) => t['number'] == n).firstOrNull;
      if (t == null) {
        if (tables.length >= maxTables) continue;
        t = <String, dynamic>{'key': _next++, 'number': n, 'online': true, 'seats': f['seats'] ?? 4};
        tables.add(t);
      }
      t['seats'] ??= f['seats'];
      t['plan'] = plan;
      t['x'] = at(f['x']);
      t['y'] = at(f['y']);
      t['shape'] = f['shape'] ?? 'square';
      t['rotated'] = f['rotated'] == true;
    }
    final bottom = placed.where((t) => here.contains(t['number'])).fold<double>(0, (m, t) => max(m, at(t['y'])));
    for (final t in before.where((t) => t['x'] != null && planOf(t) == plan && !here.contains(t['number']))) {
      if (!_free(at(t['x']), at(t['y']), except: t['key'] as int)) {
        final (x, y) = freeSpot(0, bottom + 1.5);
        t['x'] = x;
        t['y'] = y;
      }
    }
    // Les repères de ce plan sont ceux de la photo : les anciens ne seraient plus à leur place
    landmarks = [
      for (final l in landmarks)
        if (planOf(l) != plan) l,
      for (final l in marks.take(maxLandmarks)) {...l, 'plan': plan, 'key': _next++},
    ];
  }

  /// Tables dont le QR code imprimé porte un autre numéro, et tables nouvelles : leur carte est à réimprimer.
  List<int> toPrint(List<Json> before) {
    final numbers = {for (final t in before) t['id']: t['number']};
    return [
      for (final t in tables)
        if (t['id'] == null || numbers[t['id']] != t['number']) t['number'] as int,
    ]..sort();
  }

  /// Service dont on voit les serveurs (morning, afternoon, evening), voir /api/tables
  String? service;

  /// Envoyé tel quel à PUT /api/tables/plan. Les tables pas encore posées ne sont pas envoyées : elles ne changent pas.
  Json get body => {
    'plans': [
      for (final p in plans)
        {
          for (final k in ['id', 'name', 'outdoor', 'walls']) k: p[k],
          'facade': p['facade'] == true,
        },
    ],
    'tables': [
      for (final t in tables)
        if (t['x'] != null) {
          if (t['id'] != null) 'id': t['id'],
          'plan': planOf(t),
          for (final k in ['number', 'x', 'y', 'seats', 'shape', 'rotated', 'online']) k: t[k],
          // Seulement s'il a été choisi ici : le serveur affiché est celui du service en cours, la table peut en avoir un autre le soir
          if (t['serverPicked'] == true || (t['id'] == null && t['serverId'] != null)) ...{'serverId': t['serverId'], 'service': ?service},
        },
    ],
    'removed': removed,
    'landmarks': [
      for (final l in landmarks)
        {
          'plan': planOf(l),
          for (final k in ['type', 'x', 'y', 'w', 'h']) k: l[k],
        },
    ],
  };
}
