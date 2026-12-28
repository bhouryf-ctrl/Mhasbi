import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/catalog_screen.dart';
import 'package:mhasbi/screens/till_screen.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:mhasbi/ui/product_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Articles indisponibles : l'interrupteur de la carte, et la caisse qui prévient sans bloquer.
void main() {
  late List<(String, String, Object?)> sent;
  late Map<String, Object?> states;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    sent = [];
    states = {
      '1': {'unavailable': false, 'by': null, 'today': false, 'missing': <String>[], 'kept': false},
      '2': {'unavailable': true, 'by': 'stock', 'today': false, 'missing': ['Lait'], 'kept': false},
    };
  });

  Map<String, Object?> article(int id, String name) => {
    'id': id, 'name': name, 'category': 'Cafés', 'salePrice': 1500, 'vatRate': 19, 'visibleOnMenu': true, 'recipe': <Object>[], 'options': <Object>[],
    'unavailable': (states['$id'] as Map)['unavailable'], 'availability': states['$id'],
  };

  Future<void> open(WidgetTester tester, Widget screen, {Size size = const Size(360, 900)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        if (r.method != 'GET') sent.add((r.method, r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)));
        final list = [article(1, 'Expresso'), article(2, 'Cappuccino')];
        final Object body = switch (r.url.path) {
          '/api/articles' => list,
          '/api/products' => <Object>[],
          '/api/till' => {'canSell': true, 'articles': list, 'tickets': <Object>[]},
          final p when p.endsWith('/availability') => () {
            final id = p.split('/')[3], state = (jsonDecode(r.body) as Map)['state'];
            states[id] = {'unavailable': state != 'available', 'by': state == 'available' ? null : 'manual', 'today': state == 'today', 'missing': (states[id] as Map)['missing'], 'kept': state == 'available' && id == '2'};
            return article(int.parse(id), id == '1' ? 'Expresso' : 'Cappuccino');
          }(),
          _ => <String, Object?>{},
        };
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );
    final session = Session(api)..me = Me.fromJson({'id': 1, 'email': 'a@b.test', 'displayName': 'Amira', 'role': 'owner', 'cafe': 'Café', 'cafeName': 'Café', 'businessType': 'cafe'});
    await tester.pumpWidget(SessionScope(session: session, child: MaterialApp(home: Scaffold(body: screen))));
    await tester.pumpAndSettle();
  }

  testWidgets('le gérant grise un article pour aujourd\'hui, puis le remet', (tester) async {
    await open(tester, const CatalogScreen());
    expect(find.text('Stock vide : Lait'), findsOneWidget);
    expect(find.text('Indisponibles : 1'), findsOneWidget);

    // Le premier interrupteur est le réglage du propriétaire
    await tester.tap(find.byType(Switch).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aujourd\'hui seulement'));
    await tester.pumpAndSettle();
    expect(sent.single.$2, '/api/articles/1/availability');
    expect(sent.single.$3, {'state': 'today'});
    expect(find.text('Il revient demain'), findsOneWidget);
    expect(find.text('Indisponibles : 2'), findsOneWidget);

    await tester.tap(find.byType(Switch).at(2));
    await tester.pumpAndSettle();
    expect(sent.last.$3, {'state': 'available'});
    expect(find.textContaining('Pensez à corriger le stock : Lait.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('allumer le réglage montre d\'abord ce qui serait grisé', (tester) async {
    states['2'] = {'unavailable': false, 'by': null, 'today': false, 'missing': ['Lait'], 'kept': false};
    await open(tester, const CatalogScreen());
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.text('Il manque : Lait'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.tap(find.text('Revenir'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
  });

  testWidgets('la caisse demande avant de vendre un article grisé', (tester) async {
    await open(tester, const TillScreen());
    expect(find.text('Indisponible'), findsOneWidget);
    final card = find.widgetWithText(ProductCard, 'Cappuccino');
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('Cappuccino est indisponible'), findsOneWidget);
    await tester.tap(find.text('Revenir'));
    await tester.pumpAndSettle();
    expect(tester.widget<ProductCard>(card).count, 0);
    await tester.tap(card);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vendre quand même'));
    await tester.pumpAndSettle();
    expect(tester.widget<ProductCard>(card).count, 1);
  });
}
