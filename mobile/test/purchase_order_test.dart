import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/offline.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/purchase_order_screen.dart';

const _farm = {'id': 1, 'name': 'Laiterie', 'phone': null}, _butcher = {'id': 2, 'name': 'Boucherie', 'phone': null};

Map<String, dynamic> _line(int id, String name, {int? days, bool toOrder = false, int suggested = 2, int price = 10000, int need = 9000}) => {
  'productId': id, 'product': name, 'unit': 'g', 'inStock': 5000, 'minThreshold': 1000, 'designation': name, 'conversion': 5000, //
  'unitPrice': price, 'suggested': suggested, 'need': need, 'belowThreshold': toOrder, 'toOrder': toOrder, 'daysLeft': days,
};

Map<String, dynamic> _product(int id, String name, {int ordered = 0, bool toOrder = false}) => {
  'id': id, 'name': name, 'unit': 'g', 'quantity': 5000, 'display': '5 kg', 'value': 10000, 'minThreshold': 1000, 'ordered': ordered, 'toOrder': toOrder, //
};

/// Le Beurre est sous le minimum ; Lait et Agneau manquent dans la semaine ; Farine suffit, Sel est déjà commandé.
Future<List<Map<String, dynamic>>> _open(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final posted = <Map<String, dynamic>>[];
  final api = Api(
    baseUrl: 'http://test',
    storage: MemoryStorage(),
    client: MockClient((r) async {
      final Object body;
      if (r.method == 'POST') {
        posted.add(jsonDecode(r.body) as Map<String, dynamic>);
        body = {'id': 50 + posted.length};
      } else {
        final short = r.url.queryParameters['days'] == '1';
        body = switch (r.url.path) {
          '/api/purchase-order' => [
            {
              'supplier': _farm,
              'lines': [_line(1, 'Beurre', days: 1, toOrder: true), if (!short) _line(2, 'Lait', days: 4, suggested: 3)],
            },
            if (!short)
              {
                'supplier': _butcher,
                'lines': [_line(3, 'Agneau', days: 3, price: 150000)],
              },
          ],
          '/api/stock' => {
            'products': [_product(1, 'Beurre', toOrder: true), _product(2, 'Lait'), _product(3, 'Agneau'), _product(4, 'Farine'), _product(5, 'Sel', ordered: 2000)],
          },
          '/api/suppliers' => [_farm, _butcher],
          _ => const <Object>[],
        };
      }
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }),
  );
  await tester.pumpWidget(SessionScope(session: Session(api), child: const MaterialApp(home: PurchaseOrderScreen())));
  await tester.pumpAndSettle();
  return posted;
}

void main() {
  testWidgets('Ordinateur : tout ajouter range la commande par fournisseur, avec un envoi chacun', (tester) async {
    await _open(tester, const Size(1440, 1000));
    // Seul le produit sous le minimum est déjà dans la commande
    expect(find.text('1 fournisseur'), findsOneWidget);
    expect(find.text('Envoyer par WhatsApp'), findsOneWidget);
    // Le plus urgent d'abord
    expect(tester.getTopLeft(find.text('Agneau')).dy, lessThan(tester.getTopLeft(find.text('Lait')).dy));
    await tester.tap(find.text('Tout ajouter'));
    await tester.pumpAndSettle();
    expect(find.text('2 fournisseurs'), findsOneWidget);
    expect(find.text('Envoyer par WhatsApp'), findsNWidgets(2));
    // 2 × 10 + 3 × 10 + 2 × 150
    expect(find.textContaining('350,000'), findsOneWidget);
    // Moins de jours à couvrir : ce qui n'est plus demandé s'en va, puis revient
    await tester.tap(find.text('Demain'));
    await tester.pumpAndSettle();
    expect(find.text('1 fournisseur'), findsOneWidget);
    await tester.tap(find.text('7 jours'));
    await tester.pumpAndSettle();
    expect(find.text('2 fournisseurs'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Une quantité changée à la main ne suit plus la prévision', (tester) async {
    await _open(tester, const Size(1440, 1000));
    await tester.tap(find.text('Tout ajouter'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajouter : Quantité à commander : Lait'));
    await tester.pumpAndSettle();
    expect(find.text('soit 20 kg'), findsOneWidget);
    await tester.tap(find.text('Demain'));
    await tester.pumpAndSettle();
    // Le Lait changé reste, l'Agneau ajouté tel quel s'en va
    expect(find.text('Agneau'), findsNothing);
    expect(find.text('Lait'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('La recherche trouve aussi le reste du stock et ce qui est en livraison', (tester) async {
    await _open(tester, const Size(1440, 1000));
    expect(find.text('Farine'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'farine');
    await tester.pumpAndSettle();
    expect(find.text('Farine'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'sel');
    await tester.pumpAndSettle();
    expect(find.text('En attente de livraison'), findsOneWidget);
  });

  testWidgets('Téléphone : choisir, voir la commande, envoyer', (tester) async {
    final posted = await _open(tester, const Size(360, 800));
    expect(find.text('Ma commande'), findsNothing);
    expect(find.text('1 produit, 1 fournisseur'), findsOneWidget);
    await tester.tap(find.text('Voir la commande'));
    await tester.pumpAndSettle();
    expect(find.text('Ma commande'), findsWidgets);
    await tester.tap(find.text('Envoyer par WhatsApp'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copier'));
    await tester.pumpAndSettle();
    expect(posted.single['supplierId'], 1);
    expect(posted.single['lines'], [
      {'productId': 1, 'quantity': 10000, 'packs': 2, 'designation': 'Beurre', 'unitPrice': 10000},
    ]);
    expect(tester.takeException(), isNull);
  });
}
