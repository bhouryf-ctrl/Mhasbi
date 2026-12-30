import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/room_draft.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/server_sales_view.dart';
import 'package:mhasbi/screens/table_servers_screen.dart';

Json table(int id, {num? x, int? server}) => {
  'id': id,
  'number': id,
  'name': 'Table $id',
  'x': x,
  'y': x == null ? null : 0,
  'seats': 4,
  'shape': 'square',
  'rotated': false,
  'online': true,
  'serverId': server,
};

void main() {
  Future<List<Json>> show(WidgetTester tester, Widget screen, Object answer) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sent = <Json>[];
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        if (r.method == 'PUT') sent.add(jsonDecode(r.body) as Json);
        return http.Response(jsonEncode(answer), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );
    await tester.pumpWidget(
      SessionScope(
        session: Session(api),
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pumpAndSettle();
    return sent;
  }

  testWidgets('On choisit un serveur, on touche ses tables, seuls les changements partent', (tester) async {
    final sent = await show(
      tester,
      TableServersScreen(
        data: {
          'tables': [table(1, x: 0, server: 7), table(2, x: 2), table(3)],
          'servers': [
            {'id': 7, 'name': 'Sami Ben Ali', 'role': 'Serveur', 'waits': true},
            {'id': 8, 'name': 'Nour', 'role': 'Serveuse', 'waits': true},
            {'id': 9, 'name': 'Lotfi', 'role': 'Plongeur', 'waits': false},
          ],
        },
      ),
      {'tables': <Object>[]},
    );
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull, reason: 'rien n\'a changé');
    expect(find.text('Lotfi · 0'), findsNothing, reason: 'la plonge n\'est pas proposée d\'emblée');
    await tester.tap(find.text('Nour · 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('table-1')));
    await tester.tap(find.byKey(const ValueKey('table-2')));
    // Touchée deux fois : elle redevient sans serveur
    await tester.tap(find.byKey(const ValueKey('table-2')));
    await tester.tap(find.text('Table 3'));
    await tester.pumpAndSettle();
    expect(find.text('Nour · 2'), findsOneWidget);
    expect(find.text('Sami Ben Ali · 0'), findsOneWidget);
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent.single['assignments'], [
      {'tableId': 1, 'serverId': 8},
      {'tableId': 3, 'serverId': 8},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ventes par serveur : classement, et ventes de personne à part', (tester) async {
    await show(tester, const Scaffold(body: SingleChildScrollView(child: ServerSalesView())), {
      'current': true,
      'served': 300000,
      'unassigned': {'revenue': 40000, 'orders': 2},
      'withoutTable': 15000,
      'servers': [
        {
          'name': 'Sami',
          'revenue': 200000,
          'share': 66.7,
          'orders': 8,
          'average': 25000,
          'days': 1,
          'previous': 100000,
          'tables': ['Table 1'],
        },
        {'name': 'Nour', 'revenue': 100000, 'share': 33.3, 'orders': 5, 'average': 20000, 'days': 1, 'previous': 0, 'tables': <String>[]},
        {
          'name': 'Ali',
          'revenue': 0,
          'share': 0,
          'orders': 0,
          'average': null,
          'days': 0,
          'previous': 0,
          'tables': ['Table 9'],
        },
      ],
    });
    expect(find.textContaining('67 % · 8 commande(s)'), findsOneWidget);
    expect(find.text('Tables sans serveur'), findsOneWidget);
    expect(find.text('Rien vendu sur la période'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Json person(int id, String name, String state, {bool waits = true, String? hours, bool leave = false}) => {'id': id, 'name': name, 'waits': waits, 'state': state, 'hours': hours, 'leave': leave};

  Json service(String key, String start, String end, bool current, List<Json> people, {Object assigned = const [], Object usual = const [], bool planned = true}) => {
    'key': key,
    'start': start,
    'end': end,
    'current': current,
    'planned': planned,
    'people': people,
    'assigned': assigned,
    'usual': usual,
  };

  testWidgets('Le matin et le soir ont chacun leurs serveurs, ceux qui travaillent', (tester) async {
    final sent = await show(
      tester,
      TableServersScreen(
        data: {
          'tables': [table(1, x: 0), table(2)],
          'services': [
            service('morning', '07:00', '15:00', true, [
              person(7, 'Nour', 'busy', hours: '15:00 – 23:00'),
              person(8, 'Rim', 'away', leave: true),
              person(9, 'Sami', 'planned', hours: '07:00 – 15:00'),
              person(10, 'Walid', 'free'),
            ], usual: {'2': 'Rim'}),
            service('evening', '15:00', '23:00', false, [
              person(7, 'Nour', 'planned', hours: '15:00 – 23:00'),
              person(8, 'Rim', 'away', leave: true),
              person(9, 'Sami', 'busy', hours: '07:00 – 15:00'),
              person(10, 'Walid', 'free'),
            ]),
          ],
        },
      ),
      {'tables': <Object>[]},
    );
    expect(find.text('Sami · 0 · 07:00 – 15:00'), findsOneWidget);
    expect(find.textContaining('Nour'), findsNothing, reason: 'elle travaille le soir');
    expect(find.text('Rim ne travaille pas à ce service : à redonner, Table 2.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('table-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quelqu\'un d\'autre ?'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Nour · 15:00 – 23:00')).onSelected, isNull);
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Rim · en congé')).onSelected, isNull);
    await tester.tap(find.text('Walid · 0'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Table 2'), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Table 2'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Soir'), -200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Soir'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sami'), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('table-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('table-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent.single['assignments'], [
      {'tableId': 1, 'serverId': 9, 'service': 'morning'},
      {'tableId': 2, 'serverId': 10, 'service': 'morning'},
      {'tableId': 1, 'serverId': 7, 'service': 'evening'},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sans planning, ou sans personne à ce service, le gérant peut toujours choisir', (tester) async {
    Json data(bool planned, String state) => {
      'tables': [table(1, x: 0)],
      'services': [
        service('evening', '15:00', '23:00', true, [person(7, 'Nour', state)], planned: planned),
      ],
    };
    await show(tester, TableServersScreen(key: const ValueKey(1), data: data(false, 'open')), {});
    expect(find.text('Nour · 0'), findsOneWidget);
    expect(find.textContaining('Aucun serveur au planning'), findsOneWidget);
    await show(tester, TableServersScreen(key: const ValueKey(2), data: data(true, 'free')), {});
    expect(find.text('Personne n\'est au planning pour ce service.'), findsOneWidget);
    await tester.tap(find.text('Quelqu\'un d\'autre ?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nour · 0'));
    await tester.tap(find.byKey(const ValueKey('table-1')));
    await tester.pumpAndSettle();
    expect(find.text('Nour · 1'), findsOneWidget);
  });

  test('Le plan envoie le serveur seulement s\'il a été choisi en dessinant', () {
    final draft = RoomDraft(tables: [table(1, x: 0, server: 7), table(2, x: 2, server: 7)], landmarks: [])..service = 'evening';
    draft.tables[1]
      ..['serverId'] = null
      ..['serverPicked'] = true;
    final body = draft.body['tables'] as List;
    expect((body[0] as Json).containsKey('serverId'), isFalse);
    expect((body[1] as Json)['service'], 'evening');
    expect((body[1] as Json).containsKey('serverId'), isTrue);
  });
}
