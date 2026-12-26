import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/closure_screen.dart';
import 'package:mhasbi/screens/handover_screen.dart';
import 'package:mhasbi/screens/suppliers_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Chiffres calculés dans l'application : montant qui suit la quantité, casse seule, dette de tous les fournisseurs.
void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  final sent = <String, Object?>{};
  var pages = 0;

  MockClient server() => MockClient((request) async {
    http.Response json(Object? body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
    if (request.method != 'GET') sent[request.url.path] = jsonDecode(request.body);
    final closure = {
      'id': 7,
      'status': 'to_verify',
      'register': 'Soir',
      'businessDate': '2026-12-26',
      'totalCollected': 30000,
      'cashAmount': 20000,
      'cardAmount': 10000,
      'pageCount': pages,
      'lines': [
        {'label': 'Express', 'quantity': 20, 'amount': 30000, 'articleId': null},
      ],
      'issues': <Object>[],
    };
    return switch (request.url.path) {
      '/api/closures/7' => json(closure),
      '/api/articles' => json(<Object>[]),
      '/api/suppliers' => json([
        {'id': 1, 'name': 'Gros montant'},
        {'id': 2, 'name': 'Plus ancien'},
      ]),
      // 81 factures à payer, la plus urgente d'abord : toutes comptent dans la dette
      '/api/invoices' when request.url.queryParameters['unpaid'] == '1' => json([
        {
          'id': 100,
          'status': 'validated',
          'supplier': {'id': 2, 'name': 'Plus ancien'},
          'dueOn': '2026-11-20',
          'overdue': true,
          'remaining': 5000,
          'totalInclTax': 5000,
        },
        for (var i = 0; i < 80; i++)
          {
            'id': i,
            'status': 'validated',
            'supplier': {'id': 1, 'name': 'Gros montant'},
            'dueOn': '2099-01-20',
            'overdue': false,
            'remaining': 11250,
            'totalInclTax': 11250,
          },
      ]),
      '/api/suppliers/balances' => json([
        {'supplierId': 1, 'invoices': 80, 'bought': 900000, 'due': 900000, 'overdue': 0, 'nextDue': '2027-01-20', 'last': '2026-12-20'},
        {'supplierId': 2, 'invoices': 1, 'bought': 5000, 'due': 5000, 'overdue': 5000, 'nextDue': '2026-11-20', 'last': '2026-10-20'},
      ]),
      '/api/handover' when request.method == 'GET' => json({
        'services': [
          {'label': 'Matin', 'start': '07:00', 'end': '15:00'},
        ],
        'products': [
          {'id': 3, 'name': 'Verres', 'unit': 'u', 'shiftCheck': true, 'display': ''},
        ],
      }),
      '/api/handover' => json({
        'service': 'Matin',
        'brokenValue': 2000,
        'gapValue': 0,
        'rows': [
          {'productId': 3, 'product': 'Verres', 'unit': 'u', 'broken': 2, 'remaining': null, 'expected': 10, 'gap': 0, 'gapValue': 0},
        ],
      }),
      _ => json({}),
    };
  });

  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    sent.clear();
    final session = Session(Api(baseUrl: 'http://test', client: server()));
    await tester.pumpWidget(
      SessionScope(
        session: session,
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  String field(WidgetTester tester, String label) =>
      tester.widget<EditableText>(find.descendant(of: find.widgetWithText(TextFormField, label).first, matching: find.byType(EditableText))).controller.text;

  testWidgets('vente comptée : changer la quantité refait le montant, le total et les espèces', (tester) async {
    pages = 0;
    await show(tester, const ClosureScreen(closureId: 7));
    await tester.enterText(find.widgetWithText(TextFormField, 'Qté'), '10');
    await tester.pump();
    expect([field(tester, 'Montant'), field(tester, 'Total encaissé TTC'), field(tester, 'Espèces')], ['15,000', '15,000', '5,000']);
    // La quantité passe par vide pendant la saisie : le prix d'une unité est gardé
    await tester.enterText(find.widgetWithText(TextFormField, 'Qté'), '');
    await tester.enterText(find.widgetWithText(TextFormField, 'Qté'), '30');
    await tester.pump();
    expect(field(tester, 'Montant'), '45,000');
  });

  testWidgets('ticket photographié : le montant imprimé ne change pas avec la quantité', (tester) async {
    pages = 1;
    await show(tester, const ClosureScreen(closureId: 7));
    await tester.enterText(find.widgetWithText(TextFormField, 'Qté').first, '10');
    await tester.pump();
    expect([field(tester, 'Montant'), field(tester, 'Total encaissé TTC')], ['30,000', '30,000']);
  });

  testWidgets('fournisseurs : dette entière, et le plus ancien à payer en premier', (tester) async {
    await show(tester, const Scaffold(body: SuppliersScreen()));
    expect(find.textContaining('905,000', findRichText: true), findsWidgets);
    final first = tester.getTopLeft(find.text('Plus ancien').first).dy;
    expect(first, lessThan(tester.getTopLeft(find.text('Gros montant').first).dy));
  });

  testWidgets('fin de service : la casse seule est envoyée', (tester) async {
    await show(tester, const HandoverScreen());
    await tester.tap(find.byIcon(Symbols.add_rounded).last);
    await tester.pump();
    await tester.tap(find.byIcon(Symbols.add_rounded).last);
    await tester.pump();
    await tester.tap(find.text('Enregistrer'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 10));
    // Ce qui reste n'est pas noté : rien d'inventé à sa place
    final body = sent['/api/handover'] as Map;
    expect(body['service'], 'Matin');
    expect(body['counts'], [
      {'productId': 3, 'broken': 2, 'clientName': 'Verres'},
    ]);
  });
}
