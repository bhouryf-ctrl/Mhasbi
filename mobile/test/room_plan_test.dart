import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/room_draft.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/room_editor_screen.dart';
import 'package:mhasbi/ui/room_art.dart';
import 'package:mhasbi/ui/room_plan.dart';

Json table(int id, int number, num? x, num? y, {int? seats = 4, bool booked = false}) => {
  'id': id,
  'number': number,
  'label': null,
  'name': 'Table $number',
  'x': x,
  'y': y,
  'seats': seats,
  'shape': 'square',
  'rotated': false,
  'online': true,
  'blocked': false,
  'booked': booked,
};

void main() {
  test('Dessiner : ajouter, numéroter, revenir en arrière, sans doublon ni superposition', () {
    final d = RoomDraft(tables: [table(11, 1, 0, 0), table(12, 3, 2, 0), table(13, 4, null, null)], landmarks: []);
    expect(d.changed, isFalse);
    expect(d.add()!['number'], 2, reason: 'le premier numéro libre');
    expect(d.addRow().map((t) => t['number']), [5, 6, 7, 8]);
    expect(d.overlaps, isEmpty);
    d.undo();
    d.undo();
    expect((d.tables.length, d.canUndo, d.canRedo), (3, false, true));
    d.redo();
    expect(d.tables.length, 4);

    d.removeTable(d.tables.firstWhere((t) => t['id'] == 12)['key'] as int);
    d.tables.firstWhere((t) => t['id'] == 11)['number'] = 9;
    expect(d.toPrint([table(11, 1, 0, 0), table(12, 3, 2, 0), table(13, 4, null, null)]), [2, 9]);
    final body = d.body;
    expect(body['removed'], [12]);
    expect((body['tables'] as List).map((t) => (t as Json)['number']), [9, 2], reason: 'la table pas encore posée n\'est pas envoyée');
    d.tables.last['number'] = 9;
    expect(d.duplicates, {9});
  });

  test('Photo : les tables existantes gardent QR code et places, aucune ne disparaît', () {
    final d = RoomDraft(tables: [table(11, 1, 0, 0, seats: 2), table(12, 2, 5, 5), table(13, 3, null, null, seats: null)], landmarks: []);
    d.merge(
      [
        {'number': 1, 'x': 5.0, 'y': 5.1, 'seats': 6, 'shape': 'round'},
        {'number': 3, 'x': 0.0, 'y': 1.0, 'seats': 8},
        {'number': 7, 'x': 2.0, 'y': 1.0},
        {'number': null, 'x': 3.0, 'y': 1.0},
      ],
      [
        {'type': 'bar', 'x': 0.0, 'y': 0.0, 'w': 1.0, 'h': 1.0},
      ],
    );
    Json n(int number) => d.tables.firstWhere((t) => t['number'] == number);
    expect(d.tables.map((t) => t['number']), [1, 2, 3, 7]);
    expect((n(1)['id'], n(1)['seats'], n(1)['x']), (11, 2, 5.0));
    expect((n(3)['id'], n(3)['seats']), (13, 8));
    expect(n(7)['id'], isNull);
    expect(n(2)['id'], 12);
    expect(d.overlaps, isEmpty, reason: 'la table 2, absente de la photo, est écartée');
    expect(d.removed, isEmpty);
    expect(d.landmarks.single['type'], 'bar');
  });

  test('Deux plans : chacun ses tables, des numéros qui se suivent, rien de perdu quand on en retire un', () {
    final d = RoomDraft(tables: [table(11, 1, 0, 0), table(12, 2, 2, 0)], landmarks: [
      {'type': 'bar', 'x': 0.0, 'y': 3.0, 'w': 2.0, 'h': 1.0},
    ]);
    d.addPlan('Extérieur', outdoor: true);
    expect((d.plan, d.placed.length, d.marks.length), (2, 0, 0));
    final t = d.add()!;
    expect((t['number'], t['plan'], t['x'], t['y']), (3, 2, 0.0, 0.0));
    expect(d.overlaps, isEmpty, reason: 'même place, mais sur un autre plan');
    d.addLandmark('entrance');
    expect([for (final x in d.body['tables'] as List) (x as Json)['plan']], [1, 1, 2]);
    expect([for (final x in d.body['landmarks'] as List) (x as Json)['plan']], [1, 2]);

    d.merge([
      {'number': 2, 'x': 1.0, 'y': 1.0},
    ], const []);
    expect(d.placed.map((t) => t['number']), [2, 3], reason: 'la photo du dehors y amène la table 2');
    expect(d.landmarks.map((l) => l['type']), ['bar'], reason: 'les repères du dedans restent');
    d.undo();

    d.removePlan(2);
    expect((d.plan, d.plans.length, d.placed.length), (1, 1, 2));
    expect(d.unplaced.single['number'], 3);
    d.removePlan(1);
    expect(d.plans.length, 1, reason: 'le premier reste');
    d.undo();
    expect((d.plans.length, d.unplaced.length), (2, 0));
  });

  test('Décor : la porte va au mur le plus proche, aucune plante sur une table', () {
    const room = Rect.fromLTRB(0, 0, 6, 5);
    expect(wallSide(const Rect.fromLTWH(5, 2, .7, .9), room), 1);
    expect(wallSide(const Rect.fromLTWH(2, 4.2, 1, .6), room), 2);
    expect(wallSide(const Rect.fromLTWH(2.5, 2, 1, 1), room), isNull);
    expect(againstWall(const Rect.fromLTWH(.3, .3, 2, 1), room), const Rect.fromLTRB(0, 0, 2.3, 1.3));
    const taken = Rect.fromLTWH(0, 0, 1, 1);
    final plants = plantSpots(room, [taken]);
    expect(plants, isNotEmpty);
    expect(plants.any((p) => taken.contains(p)), isFalse);
  });

  testWidgets('Une table se glisse au doigt, puis le plan part au serveur', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sent = <Json>[];
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        if (r.method == 'PUT') sent.add(jsonDecode(r.body) as Json);
        return http.Response(jsonEncode({'tables': <Object>[]}), 200, headers: {'content-type': 'application/json'});
      }),
    );
    await tester.pumpWidget(
      SessionScope(
        session: Session(api),
        child: MaterialApp(
          home: RoomEditorScreen(
            data: {
              'tables': [table(11, 1, 0, 0), table(12, 2, 2, 0, booked: true)],
              'landmarks': <Object>[],
              'planSize': 40,
              'reservations': true,
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(save().onPressed, isNull, reason: 'rien n\'a changé');

    final cell = tester.getSize(find.byKey(const ValueKey('table-1'))).width;
    await tester.drag(find.byKey(const ValueKey('table-1')), Offset(cell, 2 * cell));
    await tester.pumpAndSettle();
    expect(find.text('Table 1'), findsOneWidget, reason: 'la table glissée est choisie');
    await tester.tap(find.byTooltip('Une place de plus'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    final first = ((sent.single['tables'] as List).first as Json);
    expect((first['id'], first['seats']), (11, 5));
    expect(first['x'], closeTo(1, .15));
    expect(first['y'], closeTo(2, .15));
  });

  testWidgets('Deux plans : un onglet ouvre l\'autre, une table choisie ouvre le sien', (tester) async {
    Widget app(int? selected) => MaterialApp(
      home: Scaffold(
        body: RoomPlan(
          plans: const [
            {'id': 1, 'name': 'Intérieur', 'outdoor': false},
            {'id': 2, 'name': 'Extérieur', 'outdoor': true},
            {'id': 3, 'name': 'Étage', 'outdoor': false},
          ],
          tables: [
            table(1, 1, 0, 0),
            {...table(2, 2, 0, 0), 'plan': 2},
          ],
          selected: selected,
          tint: (_) => roomTint(RoomState.free),
          onTap: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(app(null));
    expect(find.text('Étage'), findsNothing, reason: 'un plan vide n\'a pas d\'onglet');
    expect((find.byKey(const ValueKey('table-1')).evaluate().length, find.byKey(const ValueKey('table-2')).evaluate().length), (1, 0));
    await tester.tap(find.text('Extérieur'));
    await tester.pump();
    expect((find.byKey(const ValueKey('table-1')).evaluate().length, find.byKey(const ValueKey('table-2')).evaluate().length), (0, 1));
    await tester.pumpWidget(app(1));
    expect(find.byKey(const ValueKey('table-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Plan en lecture : positions entières ou décimales, états dits en toutes lettres', (tester) async {
    Json? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomPlan(
            tables: [table(1, 1, 0, 0), table(2, 2, 1.5, 0.4), table(3, 3, null, null)],
            tint: (_) => roomTint(RoomState.free),
            describe: (_) => 'libre',
            onTap: (t) => tapped = t,
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Table 2, 4 places, libre'), findsOneWidget);
    expect(find.text('3'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('table-2')));
    expect(tapped?['id'], 2);
  });
}
