import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/dish_options.dart';
import 'package:mhasbi/screens/pastry_screen.dart';

void main() {
  test('Article au poids : prix de la part, poids envoyé, deux pesées font deux lignes', () {
    final baklawa = {'id': 7, 'name': 'Baklawa', 'salePrice': 45000, 'soldByWeight': true};
    final line = DishLine(baklawa, grams: 350, quantity: 2);
    expect(line.unitPrice, 15750);
    expect(line.amount, 31500);
    expect(line.detail, '350 g');
    expect(line.body, {'articleId': 7, 'quantity': 2, 'grams': 350});
    final cart = [line];
    addDish(cart, DishLine(baklawa, grams: 1245));
    addDish(cart, DishLine(baklawa, grams: 1244));
    addDish(cart, DishLine(baklawa, grams: 350));
    expect([for (final l in cart) l.quantity], [3, 1, 1]);
  });

  testWidgets('Production : changer de jour ne recopie pas les quantités du jour quitté', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    String iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final today = iso(now), yesterday = iso(DateTime(now.year, now.month, now.day - 1));
    Map<String, dynamic>? sent;
    Object? body(http.Request r) {
      if (r.method == 'PUT') sent = jsonDecode(r.body) as Map<String, dynamic>;
      if (r.url.path == '/api/production/articles') return [];
      Map<String, dynamic> item(int id, String name, int made) => {'articleId': id, 'name': name, 'made': made, 'unsold': null, 'sold': null, 'suggested': null, 'why': null};
      return {
        'unsoldValue': 0,
        'items': (sent?['date'] ?? r.url.queryParameters['date']) == today ? [item(1, 'Millefeuille', 20)] : [item(2, 'Éclair', 5)],
      };
    }

    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async => http.Response(jsonEncode(body(r)), 200, headers: {'content-type': 'application/json; charset=utf-8'})),
    );
    await tester.pumpWidget(SessionScope(session: Session(api), child: const MaterialApp(home: ProductionScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Millefeuille'), findsOneWidget);
    await tester.tap(find.byTooltip('Jour précédent'));
    await tester.pumpAndSettle();
    expect(find.text('Millefeuille'), findsNothing);
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent!['date'], yesterday);
    expect(sent!['lines'], [
      {'articleId': 2, 'made': 5, 'unsold': null},
    ]);
    await tester.pump(const Duration(seconds: 10));
  });
}
