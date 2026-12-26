import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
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
  Map<String, dynamic> row(String since, String status, {List<num>? values, List<Map<String, Object?>>? brackets, bool custom = false, bool locked = false}) => {
    'since': since,
    'status': status,
    'values': ?values,
    'brackets': ?brackets,
    'custom': custom,
    'locked': locked,
    'label': custom ? 'Taux saisis' : 'Loi de finances 2025',
    'by': null,
  };
  Map<String, dynamic> view() => {
    'firstMonth': '2025-01',
    'lastMonth': '2028-12',
    'closedUntil': '2026-10',
    'workAccident': 0.5,
    'workAccidentCustom': false,
    'tables': [
      {
        'key': 'cnss',
        'label': 'CNSS',
        'columns': [
          {'key': 'cnssEmployee', 'label': 'Taux salarial', 'unit': '%'},
          {'key': 'cnssEmployer', 'label': 'Taux patronal', 'unit': '%'},
        ],
        'rows': [
          row('2026-11', 'current', values: [9.68, 17.07], custom: true),
          row('2025-01', 'past', values: [9.18, 16.57], locked: true),
        ],
      },
      {
        'key': 'irpp',
        'label': 'IRPP, impôt sur le revenu',
        'columns': <Object>[],
        'rows': [
          row(
            '2028-01',
            'future',
            custom: true,
            brackets: [
              {'from': 0, 'to': null, 'rate': 12},
            ],
          ),
          row(
            '2025-01',
            'current',
            locked: true,
            brackets: [
              {'from': 0, 'to': 5000, 'rate': 0},
              {'from': 5000, 'to': null, 'rate': 15.5},
            ],
          ),
        ],
      },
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
        child: MaterialApp(theme: buildTheme(), home: const PayrollRatesScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Le bouton tourne tant que la confirmation est ouverte : pumpAndSettle n'en finirait pas.
  Future<void> check(WidgetTester tester) async {
    await tester.tap(find.text('Enregistrer'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('chaque tableau a ses dates d\'effet ; une ligne clôturée ne se modifie pas', (tester) async {
    await open(tester);
    expect(find.text('9,68\u00A0%'), findsOneWidget);
    expect(find.text('16,57\u00A0%'), findsOneWidget);
    expect(find.text('novembre 2026'), findsOneWidget);
    expect(find.byIcon(Symbols.lock_rounded), findsNWidgets(2));
    // L'impôt : le barème en vigueur est détaillé, un autre s'ouvre en touchant sa ligne
    expect(find.text('Barème de janvier 2025'), findsOneWidget);
    await tester.tap(find.text('janvier 2028'));
    await tester.pumpAndSettle();
    expect(find.text('Barème de janvier 2028'), findsOneWidget);
  });

  testWidgets('ajouter une date : rien n\'est enregistré avant la confirmation', (tester) async {
    await open(tester);
    await tester.tap(find.text('Ajouter').first);
    await tester.pumpAndSettle();
    // La fenêtre et son bouton ont la couleur du tableau
    final button = tester.widget<Material>(find.descendant(of: find.widgetWithText(FilledButton, 'Enregistrer'), matching: find.byType(Material)).first);
    expect(button.color, const Color(0xFF0E4F59));
    await tester.enterText(find.widgetWithText(TextField, '9,68'), '9,9');
    await check(tester);
    expect(sent, hasLength(1));
    expect(sent.first.containsKey('confirmed'), isFalse);
    expect(sent.first.containsKey('replaces'), isFalse);
    expect(sent.first['table'], 'cnss');
    expect(sent.first['rates'], {'cnssEmployee': '9,9', 'cnssEmployer': '17,07'});
    expect(find.text('Après : 9,68 %'), findsOneWidget);
    await tester.tap(find.text('Confirmer'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(2));
    expect(sent.last['confirmed'], isTrue);
  });

  testWidgets('modifier une ligne garde sa date et ses tranches', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Modifier les taux de janvier 2028'));
    await tester.pumpAndSettle();
    await check(tester);
    expect(sent.single['table'], 'irpp');
    expect([sent.single['since'], sent.single['replaces']], ['2028-01', '2028-01']);
    expect(sent.single['brackets'], [
      {'to': null, 'rate': '12'},
    ]);
  });
}
