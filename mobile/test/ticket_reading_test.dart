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
import 'package:mhasbi/screens/ticket_screen.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ticket de caisse : quand aucune photo ne sera lue, l'écran le dit au lieu de laisser croire à une panne.
void main() {
  const warning = 'Lecture automatique indisponible : vous écrirez les informations vous-même.';

  Future<void> show(WidgetTester tester, {required bool reading, String role = 'owner'}) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    tester.view.physicalSize = const Size(400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = Api(
      baseUrl: 'http://test',
      storage: MemoryStorage(),
      client: MockClient((r) async {
        final Object reply = switch (r.url.path) {
          '/api/day/finish' => {'date': '2026-12-30', 'steps': <Object>[], 'services': <Object>[]},
          '/api/articles' => <Object>[],
          _ => <String, Object>{},
        };
        return http.Response(jsonEncode(reply), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    )..token = 'jeton';
    final me = Me.fromJson({'id': 1, 'email': 'a@b.test', 'displayName': 'Rim', 'role': role, 'cafe': 'Café', 'cafeName': 'Café', 'businessType': 'cafe', 'ticketReading': reading});
    await tester.pumpWidget(SessionScope(session: Session(api)..me = me, child: const MaterialApp(home: TicketScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Contenu du ticket'), findsOneWidget);
  }

  testWidgets('sans lecture, le gérant est prévenu avant la photo', (tester) async {
    await show(tester, reading: false);
    expect(find.text(warning), findsOneWidget);
  });

  testWidgets('avec la lecture, aucun avertissement', (tester) async {
    await show(tester, reading: true);
    expect(find.text(warning), findsNothing);
  });

  testWidgets('un employé envoie seulement la photo : rien ne lui est dit', (tester) async {
    await show(tester, reading: false, role: 'employee');
    expect(find.text(warning), findsNothing);
  });
}
