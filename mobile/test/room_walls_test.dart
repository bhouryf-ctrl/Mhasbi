import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/room_draft.dart';
import 'package:mhasbi/core/room_walls.dart';
import 'package:mhasbi/screens/room_walls_screen.dart';

/// Un trait au doigt qui suit [corners] en tremblant, un point tous les quarts de case.
List<Offset> _finger(List<Offset> corners, {double shake = .15}) {
  final r = Random(4);
  return [
    for (var i = 0; i < corners.length; i++)
      if ((corners[i], corners[(i + 1) % corners.length]) case (final a, final b))
        for (var k = 0.0; k < (b - a).distance; k += .25) Offset.lerp(a, b, k / (b - a).distance)! + Offset(r.nextDouble() - .5, r.nextDouble() - .5) * 2 * shake,
  ];
}

void main() {
  const l = [Offset(0, 0), Offset(8, 0), Offset(8, 3), Offset(4, 3), Offset(4, 6), Offset(0, 6)];

  test('un trait tremblé devient des murs droits', () {
    for (final trace in [l, l.reversed.toList(), [...l.sublist(2), ...l.sublist(0, 2)]]) {
      final walls = RoomWalls.fromStroke(_finger(trace))!;
      expect(walls.length, 6);
      expect(RoomWalls.closed(walls), isTrue);
      for (final c in l) {
        expect(walls.map((w) => (w - c).distance).reduce(min), lessThan(.35), reason: '$c');
      }
    }
    // Un aller et retour n'entoure rien, un point non plus
    expect(RoomWalls.fromStroke([for (var x = 0.0; x < 6; x += .2) Offset(x, 1), for (var x = 6.0; x > 0; x -= .2) Offset(x, 1.1)]), isNull);
    expect(RoomWalls.fromStroke(const [Offset(1, 1), Offset(1.1, 1), Offset(1, 1.1), Offset(1, 1)]), isNull);
  });

  test('un mur glisse, s\'aligne et disparaît quand il rejoint son voisin', () {
    expect(RoomWalls.slide(l, 2, 4)![3], const Offset(4, 4));
    // Le mur du bas du L remonte presque au niveau de l'autre : il ne reste qu'un rectangle
    expect(RoomWalls.slide(l, 4, 3.1), hasLength(4));
    // Il ne traverse pas le mur d'en face
    expect(RoomWalls.slide(l, 4, -.5), isNull);
    final nook = RoomWalls.nook(l, 0)!;
    expect(nook.corners, hasLength(10));
    expect(RoomWalls.acrossAt(nook.corners, nook.wall), isTrue);
    expect(nook.corners[nook.wall].dy, -1);
    expect(RoomWalls.nook(const [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)], 0), isNull);
  });

  test('avec des murs, une table ajoutée se pose dedans et tout part au serveur', () {
    final d = RoomDraft(tables: [], landmarks: [])..setWalls(l);
    for (var i = 0; i < 9; i++) {
      d.add();
    }
    expect(d.outside, isEmpty);
    expect(d.overlaps, isEmpty);
    expect((d.body['plans'] as List).single, {
      'id': 1,
      'name': 'Intérieur',
      'outdoor': false,
      'walls': [for (final c in l) [c.dx, c.dy]],
      'facade': false,
    });
    expect(d.addLandmark('entrance')!['y'], closeTo(5.4, .01), reason: 'contre le mur de devant');
    final before = d.body;
    d.turn();
    expect(d.outside, isEmpty);
    expect(RoomWalls.bounds(d.walls!), const Rect.fromLTRB(0, 0, 6, 8));
    for (var i = 0; i < 3; i++) {
      d.turn();
    }
    expect(d.body, before, reason: 'quatre quarts de tour : retour au départ');
    d.merge([], []);
    expect(d.walls, isNull, reason: 'les murs suivent la photo, comme les repères');
    d.undo();
    expect(d.walls, l);
  });

  testWidgets('le gérant trace la salle au doigt, corrige un mur et valide', (tester) async {
    tester.view
      ..physicalSize = const Size(390, 780)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ({List<Offset>? walls})? answer;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(onPressed: () async => answer = await Navigator.push(context, MaterialPageRoute(builder: (_) => const RoomWallsScreen(tables: [], landmarks: [], plan: {'id': 1}))), child: const Text('ouvrir')))));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byKey(const ValueKey('walls')));
    Offset at(double x, double y) => Offset(box.left + box.width * x, box.top + box.height * y);
    final g = await tester.startGesture(at(.1, .2));
    for (final p in [(.9, .22), (.88, .5), (.5, .52), (.52, .9), (.12, .88), (.1, .25)]) {
      final from = at(0, 0);
      await g.moveTo(at(p.$1, p.$2) + from - from);
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('Retirer les murs'), findsOneWidget);
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(answer!.walls, hasLength(6));
    expect(RoomWalls.closed(answer!.walls!), isTrue);
    expect(tester.takeException(), isNull);
  });
}
