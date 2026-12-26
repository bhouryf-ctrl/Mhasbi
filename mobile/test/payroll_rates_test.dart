import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/payroll_rates_screen.dart';
import 'package:mhasbi/ui/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Taux de paie : consultation, saisie avec un mois de début, et mois clôturés intouchables.
void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  final sent = <Map<String, dynamic>>[];
  Map<String, dynamic> view() => {
    'month': '2026-12',
    'firstMonth': '2025-01',
    'lastMonth': '2028-12',
    'rates': [
      {'key': 'cnssEmployee', 'label': 'CNSS, part salariale', 'value': 9.18, 'unit': '%', 'customSince': null},
      {'key': 'tfp', 'label': 'TFP, formation professionnelle', 'value': 2, 'unit': '%', 'customSince': '2026-11'},
    ],
    'workAccident': 0.4,
    'workAccidentCustom': false,
    'brackets': [
      {'from': 0, 'to': 5000, 'rate': 0},
      {'from': 5000, 'to': null, 'rate': 15.5},
    ],
    'bracketsCustomSince': null,
    'closedUntil': '2026-10',
    'entries': [
      {
        'since': '2026-11',
        'label': 'Taux saisis',
        'by': 'Sami',
        'locked': false,
        'changes': [
          {'key': 'tfp', 'label': 'TFP, formation professionnelle', 'value': '2 %'},
        ],
      },
      {
        'since': '2026-05',
        'label': 'Décret',
        'by': null,
        'locked': true,
        'changes': [
          {'key': 'tfp', 'label': 'TFP, formation professionnelle', 'value': '1,5 %'},
        ],
      },
    ],
    'history': [
      {'since': '2025-01', 'label': 'Loi de finances 2025'},
    ],
  };

  Future<void> open(WidgetTester tester, {double width = 390}) async {
    sent.clear();
    tester.view.physicalSize = Size(width, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = MockClient((request) async {
      http.Response json(Object? body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
      if (request.method == 'GET') return json(view());
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      sent.add(body);
      return json({
        'saved': body['confirmed'] == true,
        'changes': [
          {'label': 'CNSS, part salariale', 'before': '9,18 %', 'after': '9,68 %'},
        ],
        'example': {'gross': 1000000, 'before': 850000, 'after': 845000},
        'recalculates': true,
      });
    });
    final session = Session(Api(baseUrl: 'http://api.test', client: server))..me = Me.fromJson({'email': 'patron@cafe.tn', 'canSeeMoney': true});
    await tester.pumpWidget(
      SessionScope(
        session: session,
        child: MaterialApp(
          theme: buildTheme(),
          home: const PayrollRatesScreen(month: '2026-12'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Le bouton tourne tant que la confirmation est ouverte : pumpAndSettle n'en finirait pas.
  Future<void> check(WidgetTester tester) async {
    await tester.tap(find.text('Vérifier et enregistrer'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('les taux du mois, leur origine, et une saisie clôturée sans bouton', (tester) async {
    await open(tester);
    expect(find.text('9,18 %'), findsOneWidget);
    expect(find.text('15,5 %'), findsOneWidget);
    expect(find.text('Saisi, depuis novembre 2026'), findsOneWidget);
    // Deux saisies, dont une clôturée : une seule se modifie
    expect(find.text('Modifier'), findsOneWidget);
    expect(find.text('Paie clôturée : ces taux ne changent plus.'), findsOneWidget);
  });

  testWidgets('rien n\'est enregistré avant la confirmation des changements', (tester) async {
    await open(tester);
    await tester.tap(find.text('Nouveaux taux'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '9,18'), '9,68');
    await check(tester);
    expect(sent, hasLength(1));
    expect(sent.first.containsKey('confirmed'), isFalse);
    expect(sent.first['rates'], {'cnssEmployee': '9,68', 'tfp': '2'});
    expect(sent.first['brackets'], [
      {'to': '5000', 'rate': '0'},
      {'to': null, 'rate': '15,5'},
    ]);
    expect(find.text('Après : 9,68 %'), findsOneWidget);
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(2));
    expect(sent.last['confirmed'], isTrue);
    expect(find.text('Taux saisis'), findsWidgets);
  });

  testWidgets('modifier une saisie garde son mois de début', (tester) async {
    await open(tester);
    await tester.tap(find.text('Modifier'));
    await tester.pumpAndSettle();
    expect(find.text('novembre 2026'), findsOneWidget);
    await check(tester);
    expect(sent.single['since'], '2026-11');
    expect(sent.single['replaces'], '2026-11');
  });
}
