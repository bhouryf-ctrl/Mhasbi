import 'dart:math';

import 'models.dart';

/// Plan de salle en cours de dessin : tables et repères, avec retour en arrière. Rien ne part avant [body].
/// Une table est décrite comme au serveur (number, label, x, y, seats, shape, rotated, online, serverId, id si elle existe déjà),
/// plus « key », qui la suit pendant le dessin. x et y : coin de sa case, en cases.
class RoomDraft {
  RoomDraft({required List<Json> tables, required List<Json> landmarks, this.size = 40}) {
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

  final int size;
  var tables = <Json>[];
  var landmarks = <Json>[];
  var removed = <int>[];
  int _next = 1;

  final _undo = <(List<Json>, List<Json>, List<int>)>[];
  final _redo = <(List<Json>, List<Json>, List<int>)>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  bool get changed => _undo.isNotEmpty;

  List<Json> get placed => [
    for (final t in tables)
      if (t['x'] != null) t,
  ];
  List<Json> get unplaced => [
    for (final t in tables)
      if (t['x'] == null) t,
  ];

  Json? table(int? key) => tables.where((t) => t['key'] == key).firstOrNull;
  Json? landmark(int? key) => landmarks.where((l) => l['key'] == key).firstOrNull;

  (List<Json>, List<Json>, List<int>) get _state => (
    [
      for (final t in tables) {...t},
    ],
    [
      for (final l in landmarks) {...l},
    ],
    [...removed],
  );

  void _restore((List<Json>, List<Json>, List<int>) s) {
    tables = s.$1;
    landmarks = s.$2;
    removed = s.$3;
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
    if (landmarks.length >= maxLandmarks) return null;
    remember();
    final (w, h) = switch (type) {
      'terrace' => (4.0, 3.0),
      'bar' => (3.0, 1.0),
      'kitchen' => (2.0, 1.5),
      'window' => (2.0, 0.4),
      _ => (1.4, 0.6),
    };
    final bottom = [for (final t in placed) at(t['y']) + 1, for (final l in landmarks) at(l['y']) + at(l['h'])].fold<double>(0, max);
    final l = <String, dynamic>{'key': _next++, 'type': type, 'x': 0.0, 'y': snap(bottom + 0.3, h), 'w': w, 'h': h};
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
    final out = <int>{}, all = placed;
    for (var i = 0; i < all.length; i++) {
      for (var j = i + 1; j < all.length; j++) {
        if (max((at(all[i]['x']) - at(all[j]['x'])).abs(), (at(all[i]['y']) - at(all[j]['y'])).abs()) < minGap) {
          out.addAll([all[i]['key'] as int, all[j]['key'] as int]);
        }
      }
    }
    return out;
  }

  /// Plan lu sur une photo. Même numéro qu'une table existante : elle prend cette place et garde son QR code et ses places.
  /// Les autres sont ajoutées. Une table absente de la photo n'est jamais retirée : elle est écartée si la place est prise.
  void merge(List<Json> found, List<Json> marks) {
    remember();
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
      t['x'] = at(f['x']);
      t['y'] = at(f['y']);
      t['shape'] = f['shape'] ?? 'square';
      t['rotated'] = f['rotated'] == true;
    }
    final bottom = placed.where((t) => here.contains(t['number'])).fold<double>(0, (m, t) => max(m, at(t['y'])));
    for (final t in before.where((t) => t['x'] != null && !here.contains(t['number']))) {
      if (!_free(at(t['x']), at(t['y']), except: t['key'] as int)) {
        final (x, y) = freeSpot(0, bottom + 1.5);
        t['x'] = x;
        t['y'] = y;
      }
    }
    // Les repères sont ceux de la photo : les anciens ne seraient plus à leur place
    landmarks = [
      for (final l in marks.take(maxLandmarks)) {...l, 'key': _next++},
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

  /// Envoyé tel quel à PUT /api/tables/plan. Les tables pas encore posées ne sont pas envoyées : elles ne changent pas.
  Json get body => {
    'tables': [
      for (final t in placed)
        {
          if (t['id'] != null) 'id': t['id'],
          for (final k in ['number', 'x', 'y', 'seats', 'shape', 'rotated', 'online']) k: t[k],
          // Absent (réponse d'avant l'affectation) : le serveur de la table ne change pas
          if (t.containsKey('serverId')) 'serverId': t['serverId'],
        },
    ],
    'removed': removed,
    'landmarks': [
      for (final l in landmarks)
        {
          for (final k in ['type', 'x', 'y', 'w', 'h']) k: l[k],
        },
    ],
  };
}
