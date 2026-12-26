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
