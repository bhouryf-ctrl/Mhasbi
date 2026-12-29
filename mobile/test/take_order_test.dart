import 'package:material_symbols_icons/symbols.dart';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/service_kit.dart';
import 'package:mhasbi/screens/table_service.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:mhasbi/ui/product_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le serveur prend une commande sur le même écran que la caisse.
void main() {
  late List<Object?> sent;
  Json? done;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    sent = [];
    done = null;
  });

  Future<void> open(WidgetTester tester, {Size size = const Size(360, 800), int status = 200, List<Map<String, Object?>> again = const []}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, Object?> article(int id, String name, String category, {bool out = false}) => {'id': id, 'name': name, 'category': category, 'salePrice': 7500, 'options': <Object>[], 'station': 'kitchen', 'hasPhoto': false, 'unavailable': out};
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        const type = {'content-type': 'application/json; charset=utf-8'};
        if (r.method == 'POST') {
          sent.add(jsonDecode(r.body));
          return http.Response(jsonEncode(status == 200 ? {'id': 9, 'tableId': 2, 'table': 'Table 2'} : {'error': 'Plus de sandwich'}), status, headers: type);
        }
        return http.Response(jsonEncode([article(1, 'Sandwich', 'Sandwichs'), article(2, 'Salade', 'Entrées', out: true), {...article(3, 'Citronnade', 'Boissons'), 'station': 'bar'}]), 200, headers: type);
      }),
    );
    final session = Session(api)..me = Me.fromJson({'id': 1, 'email': 'a@b.test', 'displayName': 'Amira', 'role': 'employee', 'cafe': 'Café', 'cafeName': 'Café', 'businessType': 'restaurant'});
    const tables = [{'id': 1, 'name': 'Table 1'}, {'id': 2, 'name': 'Table 2'}];
    await tester.pumpWidget(
      SessionScope(
        session: session,
        child: MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async {
                final drafts = await OrderDrafts.load(c);
                if (c.mounted) done = await takeOrder(c, table: tables.first, drafts: drafts, tables: tables, again: again);
              },
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
  }

  int count(WidgetTester tester, String name) => tester.widget<ProductCard>(find.widgetWithText(ProductCard, name)).count;

  testWidgets('deux touches, une remarque pour une seule part, une autre table, puis l\'envoi', (tester) async {
    await open(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.widgetWithText(ProductCard, 'Sandwich'));
      await tester.pumpAndSettle();
    }
    expect(count(tester, 'Sandwich'), 2);

    await tester.tap(find.byType(BarSum));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remarque'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'sans oignon');
    await tester.tap(find.text('Pour un seul'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sans oignon'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Changer de table'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Table 2'));
    await tester.pumpAndSettle();
    expect(count(tester, 'Sandwich'), 2);

    // Le ticket sort, puis il passe à la préparation
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.tap(find.text('Passer en préparation').hitTestable());
    await tester.pumpAndSettle();
    final body = sent.single as Map;
    expect(body['tableId'], 2);
    expect(body['lines'], [{'articleId': 1, 'quantity': 1}, {'articleId': 1, 'quantity': 1, 'note': 'sans oignon'}]);
    expect(done?['id'], 9);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('le nombre s\'affiche sur la carte, et le moins enlève 1', (tester) async {
    await open(tester);
    final card = find.widgetWithText(ProductCard, 'Sandwich');
    await tester.tap(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.descendant(of: card, matching: find.text('2')), findsOneWidget);
    await tester.tap(find.descendant(of: card, matching: find.byIcon(Symbols.remove_rounded)));
    await tester.pumpAndSettle();
    expect(count(tester, 'Sandwich'), 1);
    expect(tester.getSize(card).height, lessThanOrEqualTo(110));
  });

  testWidgets('un article grisé ne s\'ajoute pas ; un refus garde la commande', (tester) async {
    await open(tester, status: 422);
    await tester.tap(find.widgetWithText(ProductCard, 'Salade'));
    await tester.pumpAndSettle();
    expect(count(tester, 'Salade'), 0);
    await tester.tap(find.widgetWithText(ProductCard, 'Sandwich'));
    await tester.pumpAndSettle();
    // Le ticket sort, puis il passe à la préparation
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.tap(find.text('Passer en préparation').hitTestable());
    await tester.pumpAndSettle();
    expect(find.textContaining('Plus de sandwich'), findsOneWidget);
    expect(count(tester, 'Sandwich'), 1);
    expect(done, isNull);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('le ticket range la commande par poste, et le bouton dit où elle va', (tester) async {
    await open(tester);
    await tester.tap(find.widgetWithText(ProductCard, 'Sandwich'));
    await tester.tap(find.widgetWithText(ProductCard, 'Citronnade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(find.text('Comptoir'), findsOneWidget);
    expect(find.text('Préparation'), findsOneWidget);
    expect(find.text('Passer au comptoir et en préparation'), findsOneWidget);
    // La cuisine n'a plus rien : le bouton suit
    await tester.tap(find.byIcon(Symbols.remove_rounded).hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.text('Passer au comptoir'), findsOneWidget);
  });

  testWidgets('remettre la même chose : le ticket s\'ouvre rempli, sans l\'article indisponible', (tester) async {
    await open(tester, again: [
      {'articleId': 1, 'label': 'Sandwich', 'quantity': 2, 'options': <Object>[], 'note': 'sans oignon', 'grams': null},
      {'articleId': 2, 'label': 'Salade', 'quantity': 1, 'options': <Object>[], 'note': null, 'grams': null},
    ]);
    expect(find.textContaining('indisponible : Salade'), findsOneWidget);
    // Rien ne part sans relire
    expect(sent, isEmpty);
    await tester.tap(find.text('Passer en préparation').hitTestable());
    await tester.pumpAndSettle();
    expect((sent.single as Map)['lines'], [{'articleId': 1, 'quantity': 2, 'note': 'sans oignon'}]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('sur ordinateur, la commande reste à droite', (tester) async {
    await open(tester, size: const Size(1280, 800));
    expect(find.text('Touchez un article'), findsOneWidget);
    await tester.tap(find.widgetWithText(ProductCard, 'Sandwich'));
    await tester.pumpAndSettle();
    expect(find.text('Remarque pour toute la commande'), findsOneWidget);
    expect(find.byType(BarSum), findsNothing);
  });
}
