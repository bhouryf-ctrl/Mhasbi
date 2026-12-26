import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/attendance_screen.dart';
import 'package:mhasbi/screens/count_screen.dart';
import 'package:mhasbi/ui/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Feuilles du salon de thé : comptage des ventes et feuille de présence.
void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  final sent = <String, Object?>{};
  final today = DateTime.now();
  final day = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';

  MockClient server() => MockClient((request) async {
    http.Response json(Object? body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});
    if (request.method != 'GET') sent[request.url.path] = jsonDecode(request.body);
    switch (request.url.path) {
      case '/api/articles':
        return json([
          {'id': 1, 'name': 'Express', 'category': 'Cafés', 'salePrice': 1500},
          {'id': 2, 'name': 'Thé menthe', 'category': 'Thés', 'salePrice': 2000},
        ]);
      case '/api/planning/rules':
        return json({
          'shifts': [
            {
              'label': 'Matin',
              'start': '07:00',
              'end': '15:00',
              'kind': 'morning',
              'staff': [2, 2, 2, 2, 2, 2, 2],
              'posts': [],
            },
            {
              'label': 'Soir',
              'start': '15:00',
              'end': '23:00',
              'kind': 'evening',
              'staff': [2, 2, 2, 2, 2, 2, 2],
              'posts': [],
            },
          ],
        });
      case '/api/closures/count-sheet':
        return json({
          'articles': [
            {'id': 1, 'name': 'Express', 'category': 'Cafés', 'salePrice': 1500},
            {'id': 2, 'name': 'Thé menthe', 'category': 'Thés', 'salePrice': 2000},
          ],
          'services': [
            {'label': 'Matin', 'start': '07:00', 'end': '15:00'},
            {'label': 'Soir', 'start': '15:00', 'end': '23:00'},
          ],
        });
      case '/api/closures/count':
        return json({'id': 9, 'status': 'validated', 'totalCollected': 9500}, 201);
      case '/api/planning':
        return json({
          'weekStart': day,
          'weekEnd': day,
          'employees': [
            {
              'id': 1,
              'name': 'Saber',
              'active': true,
              'posts': ['Caissier'],
            },
            {
              'id': 2,
              'name': 'Imed',
              'active': true,
              'posts': ['Chicha'],
            },
          ],
          'shifts': [
            {'id': 11, 'employeeId': 1, 'employee': 'Saber', 'date': day, 'start': '07:00', 'end': '15:00', 'post': 'Caissier', 'attendance': null},
            {'id': 12, 'employeeId': 2, 'employee': 'Imed', 'date': day, 'start': '07:00', 'end': '15:00', 'post': 'Chicha', 'attendance': null},
          ],
          'totalMinutes': 960,
          'warnings': [],
        });
      case '/api/shifts/11/attendance':
      case '/api/shifts/12/attendance':
        return json({'id': 11});
    }
    return json({
      'errors': ['Introuvable.'],
    }, 404);
  });

  Future<void> open(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = Session(Api(baseUrl: 'http://api.test', client: server()))..me = Me.fromJson({'email': 'gerant@cafe.tn', 'canSeeMoney': true});
    await tester.pumpWidget(
      SessionScope(
        session: session,
        child: MaterialApp(theme: buildTheme(), home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('comptage : un appui sur la case ajoute 1, +5, −1, puis enregistrement du service', (tester) async {
    sent.clear();
    await open(tester, const CountScreen());
    expect(find.text('Express'), findsOneWidget);

    await tester.tap(find.text('Soir'));
    await tester.pump();
    await tester.tap(find.text('Thé menthe'));
    await tester.pump();
    await tester.tap(find.text('Express'));
    await tester.pump();
    // Le dernier article touché se corrige en bas : +5, puis une erreur de doigt, aussitôt corrigée
    await tester.tap(find.text('+5'));
    await tester.pump();
    await tester.tap(find.text('Express').first);
    await tester.pump();
    await tester.tap(find.text('−1'));
    await tester.pump();
    expect(find.text('6'), findsWidgets);
    expect(find.text('11,000 DT'), findsOneWidget);
    expect(find.textContaining('7 articles'), findsOneWidget);
    // Montant de chaque article compté
    await tester.tap(find.text('11,000 DT'));
    await tester.pumpAndSettle();
    expect(find.text('9,000 DT'), findsOneWidget);
    expect(find.text('2,000 DT'), findsWidgets);
    await tester.tapAt(const Offset(450, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Enregistrer'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Soir enregistré'), findsWidgets);
    await tester.pump(const Duration(seconds: 10));

    final body = sent['/api/closures/count'] as Map;
    expect(body['register'], 'Soir');
    expect(body['lines'], [
      {'articleId': 2, 'quantity': 1},
      {'articleId': 1, 'quantity': 6},
    ]);
    expect(body['cardAmount'], 0);
  });

  testWidgets('présence : chacun est pointé présent ou absent', (tester) async {
    sent.clear();
    await open(tester, const AttendanceScreen());
    expect(find.text('Saber'), findsOneWidget);
    expect(find.text('Caissier · 07:00–15:00'), findsOneWidget);

    await tester.tap(find.byTooltip('Absent').last);
    await tester.pumpAndSettle();
    expect((sent['/api/shifts/12/attendance'] as Map)['status'], 'absent');

    await tester.tap(find.text('Tous les autres sont présents'));
    await tester.pumpAndSettle();
    expect((sent['/api/shifts/11/attendance'] as Map)['status'], 'present');
  });
}
