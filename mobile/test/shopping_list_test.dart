import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/shopping_list_screen.dart';

void main() {
  test('La liste envoyée range les produits par fournisseur', () {
    final text = shoppingMessage('Chez Test', [
      (supplier: 'Boucherie', lines: ['Poulet : 10 kg']),
      (supplier: null, lines: ['Œufs : 30 unités']),
    ]);
    expect(text, 'Liste de courses pour Chez Test :\n\n*Boucherie*\n- Poulet : 10 kg\n\n*Fournisseur à choisir*\n- Œufs : 30 unités');
  });

  testWidgets('On coche ce qui est pris, le reste est compté', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient(
        (r) async => http.Response(
          jsonEncode([
            {
              'id': 4,
              'supplier': {'id': 1, 'name': 'Boucherie'},
              'lines': [
                {'product': 'Poulet', 'quantity': 10000, 'unit': 'g'},
                {'product': 'Agneau', 'quantity': 5000, 'unit': 'g'},
              ],
            },
          ]),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
    await tester.pumpWidget(SessionScope(session: Session(api), child: const MaterialApp(home: ShoppingListScreen())));
    await tester.pumpAndSettle();
    expect(find.text('2 produits à prendre sur 2'), findsOneWidget);
    await tester.tap(find.text('Poulet'));
    await tester.pumpAndSettle();
    expect(find.text('1 produits à prendre sur 2'), findsOneWidget);
    await tester.tap(find.text('Agneau'));
    await tester.pumpAndSettle();
    expect(find.text('Tout est pris'), findsOneWidget);
    expect(find.text('Envoyer par WhatsApp'), findsNothing);
  });
}
