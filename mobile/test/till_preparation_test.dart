import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/kitchen_screen.dart';
import 'package:mhasbi/screens/till_screen.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:mhasbi/ui/product_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Caisse : après l'encaissement, le ticket sort et passe au bar ou en cuisine.
void main() {
  late List<String> posts;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    posts = [];
  });

  Future<void> open(WidgetTester tester, Widget screen, {bool tables = true, String station = 'bar'}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        Object body = {};
        if (r.method == 'POST') {
          posts.add('${r.url.path} ${r.body}');
          if (r.url.path.endsWith('/sell')) body = {'id': 7, 'number': '000012', 'total': 1200, 'lines': [{'label': 'Express', 'quantity': 1, 'unitPrice': 1200, 'amount': 1200}]};
        } else if (r.url.path == '/api/till') {
          body = {'canSell': true, 'tickets': [], 'articles': [{'id': 1, 'name': 'Express', 'category': 'Cafés', 'salePrice': 1200, 'station': station}]};
        } else if (r.url.path == '/api/orders/kitchen') {
          body = [
            {'id': 7, 'till': r.url.queryParameters['till'] == '1', 'ticketNumber': '12', 'table': 'Caisse', 'validatedAt': DateTime.now().toIso8601String(), 'paid': true, 'changes': [], 'lines': [{'id': 0, 'label': 'Express', 'quantity': 1, 'detail': '', 'station': 'bar', 'ready': false}]},
          ];
        } else {
          body = [];
        }
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );
    final session = Session(api)..me = Me.fromJson({'id': 1, 'email': 'a@b.test', 'displayName': 'Amira', 'role': 'employee', 'cafe': 'Café', 'cafeName': 'Café', 'businessType': 'cafe', 'features': {'express_order': tables, 'register': true}});
    await tester.pumpWidget(SessionScope(session: session, child: MaterialApp(home: screen)));
    await tester.pumpAndSettle();
  }

  Future<void> pay(WidgetTester tester) async {
    await tester.tap(find.byType(ProductCard));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Encaisser'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Valider l\'encaissement'));
    await tester.tap(find.text('Valider l\'encaissement'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('encaissé, puis passé au comptoir', (tester) async {
    await open(tester, const TillScreen());
    await pay(tester);
    expect(posts.where((p) => p.contains('prepare')), isEmpty);
    await tester.ensureVisible(find.text('Passer au comptoir'));
    await tester.tap(find.text('Passer au comptoir'));
    await tester.pumpAndSettle();
    expect(posts.last, startsWith('/api/till/tickets/7/prepare'));
    expect(find.text('Passer au comptoir'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('rien à préparer, ou pas d\'écran de préparation : pas de bouton', (tester) async {
    await open(tester, const TillScreen(), station: 'none');
    await pay(tester);
    expect(find.textContaining('Passer'), findsNothing);
    expect(find.text('Nouveau ticket'), findsOneWidget);
  });

  testWidgets('sans les tables, la caisse ne propose pas la préparation', (tester) async {
    await open(tester, const TillScreen(), tables: false);
    await pay(tester);
    expect(find.textContaining('Passer'), findsNothing);
  });

  testWidgets('la préparation coche un ticket de caisse, pas la commande du même numéro', (tester) async {
    await open(tester, const KitchenScreen());
    expect(find.text('Caisse'), findsOneWidget);
    await tester.tap(find.text('Express'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(posts.single, startsWith('/api/till/tickets/7/ready'));
    await tester.pumpWidget(const SizedBox());
  });
}
