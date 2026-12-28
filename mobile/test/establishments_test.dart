import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/offline.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/establishments_screen.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Plusieurs établissements : ventes réunies, entrer dans un autre, en ajouter un.
void main() {
  const type = {'content-type': 'application/json; charset=utf-8'};
  late bool up;
  late List<(String, String?, String)> sent;
  late Session session;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    up = true;
    sent = [];
  });

  Json me(int id) => {
    'email': 'a@b.test',
    'role': 'owner',
    'cafe': id == 1 ? 'Café A' : 'Café B',
    'cafeId': id,
    'draftKey': id == 1 ? 'a@b.test' : 'a@b.test#$id',
    'businessType': 'cafe',
    'establishments': [
      {'id': 1, 'name': 'Café A', 'businessType': 'cafe'},
      {'id': 2, 'name': 'Café B', 'businessType': 'cafe'},
    ],
  };

  Json row(int id, int today) => {'id': id, 'name': id == 1 ? 'Café A' : 'Café B', 'businessType': 'cafe', 'businessTypeLabel': 'Café', 'current': id == 1, 'today': today, 'yesterday': 0, 'month': today, 'readOnly': false, 'trial': id == 2, 'planEndsOn': '2027-01-26'};

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = Api(
      baseUrl: 'http://test',
      storage: MemoryStorage(),
      client: MockClient((r) async {
        if (!up) throw http.ClientException('Network is unreachable');
        final token = r.headers['Authorization'];
        if (r.method != 'GET') sent.add((r.url.path, token, r.body));
        final reply = switch (r.url.path) {
          '/api/me' => me(token == 'Bearer deux' ? 2 : 1),
          '/api/business-types' => [
            {'value': 'cafe', 'label': 'Café'},
            {'value': 'shop', 'label': 'Boutique'},
          ],
          '/api/establishments' when r.method == 'GET' => {
            'list': [row(1, 12000), row(2, 30500)],
            'total': {'today': 42500, 'yesterday': 0, 'month': 42500},
          },
          _ => {'id': 2, 'token': 'deux'},
        };
        return http.Response(jsonEncode(reply), 200, headers: type);
      }),
    )..token = 'un';
    session = Session(api)..me = Me.fromJson(me(1));
    await tester.pumpWidget(SessionScope(session: session, child: const MaterialApp(home: EstablishmentsScreen())));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 31));
  }

  testWidgets('les ventes de tous sont réunies ; on entre dans un autre avec son propre jeton', (tester) async {
    await show(tester);
    expect(find.text('42,500 DT'), findsWidgets);
    await tester.tap(find.text('Ouvrir cet établissement'));
    await tester.pumpAndSettle();
    expect(session.me!.cafe, 'Café B');
    expect(session.api.token, 'deux');
    expect(session.me!.draftKey, 'a@b.test#2');
    expect([for (final s in sent) (s.$1, s.$2)], [('/api/establishments/2/enter', 'Bearer un'), ('/api/logout', 'Bearer un')]);
    await close(tester);
  });

  testWidgets('une vente qui attend le réseau retient dans l\'établissement', (tester) async {
    await show(tester);
    up = false;
    await session.api.postOrQueue('/api/till/sell', {'lines': []}, label: 'Vente');
    await tester.tap(find.text('Ouvrir cet établissement'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Des ventes attendent encore le réseau'), findsOneWidget);
    expect(session.me!.cafe, 'Café A');
    expect(session.api.token, 'un');
    up = true;
    await session.api.flush();
    await close(tester);
  });

  testWidgets('en ajouter un : les articles du premier, sauf pour une autre activité', (tester) async {
    await show(tester);
    await tester.tap(find.text('Ajouter un établissement').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Café C');
    await tester.pumpAndSettle();
    expect(find.text('Reprendre ceux de Café A'), findsOneWidget);
    await tester.tap(find.text('Ajouter et ouvrir'));
    await tester.pumpAndSettle();
    expect(jsonDecode(sent.first.$3), {'name': 'Café C', 'businessType': 'cafe', 'copyFrom': 1});
    expect(session.api.token, 'deux');
    await close(tester);
  });
}
