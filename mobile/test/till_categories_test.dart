import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/illustrations.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/till_screen.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:mhasbi/ui/product_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Caisse : la catégorie choisie suit le défilement, et toucher une catégorie amène à ses articles.
void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
  });

  // Les articles arrivent mélangés : la caisse les range par catégorie
  final menu = [
    for (var i = 0; i < 40; i++) ...[
      {'id': 100 + i, 'name': 'Café $i', 'category': 'Cafés', 'salePrice': 1200},
      {'id': 200 + i, 'name': 'Thé $i', 'category': 'Thés', 'salePrice': 1000},
      {'id': 300 + i, 'name': 'Jus $i', 'category': 'Jus', 'salePrice': 4000},
    ],
    {'id': 500, 'name': 'Croissant', 'category': 'Viennoiseries', 'salePrice': 900},
    {'id': 501, 'name': 'Sac', 'category': 'Divers', 'salePrice': 200},
  ];

  Future<void> open(WidgetTester tester, Size size, {Map<int, int> top = const {}, Map<int, List<int>> goal = const {}}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async => http.Response(jsonEncode({'canSell': true, 'articles': [for (final a in menu) {...a, 'top': top[a['id']], if (goal[a['id']] case final g?) 'goal': {'place': g[0], 'target': g[1], 'sold': g[2]}}], 'tickets': []}), 200, headers: {'content-type': 'application/json; charset=utf-8'})),
    );
    await tester.pumpWidget(
      SessionScope(
        session: Session(api),
        child: const MaterialApp(home: TillScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Touche une catégorie ; sur téléphone, la bande glisse d'abord jusqu'à elle.
  Future<void> pick(WidgetTester tester, String label) async {
    final card = find.descendant(of: find.byType(CategoryRail), matching: find.text(label));
    for (var i = 0; i < 6 && card.hitTestable().evaluate().isEmpty; i++) {
      await tester.drag(find.byType(CategoryRail), const Offset(-60, 0));
      await tester.pumpAndSettle();
    }
    await tester.tap(card);
  }

  String? current(WidgetTester tester) => tester.widget<CategoryRail>(find.byType(CategoryRail)).value;
  ScrollController scroll(WidgetTester tester) =>
      tester.widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView)).where((s) => s.child is! Row).map((s) => s.controller).whereType<ScrollController>().last;

  testWidgets('Photos ou compact : le choix reste sur l\'appareil', (tester) async {
    await open(tester, const Size(390, 800));
    expect(tester.widget<ProductCard>(find.byType(ProductCard).first).dense, isTrue);
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
    expect(tester.widget<ProductCard>(find.byType(ProductCard).first).cover, isTrue);
    await tester.tap(find.text('Café 0'));
    await tester.pumpAndSettle();
    expect(tester.widget<ProductCard>(find.byType(ProductCard).first).count, 1);
    await tester.tap(find.bySemanticsLabel('Café 0, enlever 1'));
    await tester.pumpAndSettle();
    expect(tester.widget<ProductCard>(find.byType(ProductCard).first).count, 0);
    await tester.pumpWidget(const SizedBox());
    await open(tester, const Size(1000, 700));
    expect(tester.widget<ProductCard>(find.byType(ProductCard).first).cover, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('Une illustration déjà prise, ou trop générale, laisse la place au dessin', () {
    expect(
      Illustrations.repeated([
        {'id': 2, 'name': 'Thé aux pignons'},
        {'id': 1, 'name': 'Thé menthe'},
        {'id': 3, 'name': 'Couscous'},
        {'id': 4, 'name': 'Couscous royal', 'hasPhoto': true},
        {'id': 5, 'name': 'Croissant'},
      ]),
      {2, 3},
    );
  });

  for (final size in const [Size(1600, 800), Size(1000, 700), Size(390, 780)]) {
    testWidgets('la catégorie suit le défilement (${size.width.round()} px)', (tester) async {
      await open(tester, size);
      final page = size.width < 900 ? tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller! : scroll(tester);
      expect(current(tester), 'Cafés');

      final seen = <String?>{};
      for (var y = 0.0; y < page.position.maxScrollExtent; y += 30) {
        page.jumpTo(y);
        await tester.pump();
        seen.add(current(tester));
      }
      page.jumpTo(page.position.maxScrollExtent);
      await tester.pumpAndSettle();
      seen.add(current(tester));
      expect(seen.toList(), ['Cafés', 'Thés', 'Jus', 'Viennoiseries', 'Divers']);
      // Les catégories restent à l'écran, tout en bas aussi
      expect(find.byType(CategoryRail).hitTestable(), findsOneWidget);

      // On remonte : la catégorie revient en arrière
      page.jumpTo(0);
      await tester.pumpAndSettle();
      expect(current(tester), 'Cafés');
    });

    testWidgets('toucher une catégorie amène à ses articles (${size.width.round()} px)', (tester) async {
      await open(tester, size);
      await pick(tester, 'Thés');
      await tester.pumpAndSettle();
      expect(current(tester), 'Thés');
      final rail = tester.getRect(find.byType(CategoryRail));
      final first = tester.getRect(find.text('Thé 0'));
      expect(first.top, lessThan(size.height / 2));
      if (size.width < 900) expect(first.top, greaterThan(rail.bottom));

      // Une catégorie trop courte pour monter en haut reste choisie
      await pick(tester, 'Jus');
      await tester.pumpAndSettle();
      expect(current(tester), 'Jus');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('la recherche montre les résultats, puis les catégories reviennent', (tester) async {
    await open(tester, const Size(1600, 800));
    await tester.enterText(find.byType(TextField), 'the 33');
    await tester.pumpAndSettle();
    expect(find.byType(ProductCard), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(CategoryRail), matching: find.text('Jus')));
    await tester.pumpAndSettle();
    expect(current(tester), 'Jus');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    expect(find.byType(ProductCard), findsNWidgets(menu.length));
  });

  testWidgets('les plus vendus en première rangée, et toujours à leur place dans la carte', (tester) async {
    await open(tester, const Size(1600, 800), top: {303: 2, 105: 1, 501: 3});
    expect(find.text('Les plus vendus'), findsOneWidget);
    final cards = tester.widgetList<ProductCard>(find.byType(ProductCard)).toList();
    expect(cards.take(3).map((c) => c.article['name']), ['Café 5', 'Jus 3', 'Sac']);
    expect(cards.length, menu.length + 3);
    // Touché en haut, il est compté aux deux endroits
    await tester.tap(find.widgetWithText(ProductCard, 'Jus 3').first);
    await tester.pumpAndSettle();
    expect(tester.widgetList<ProductCard>(find.widgetWithText(ProductCard, 'Jus 3')).map((c) => c.count), [1, 1]);
    expect(current(tester), 'Cafés');
  });

  testWidgets('l\'objectif du jour au-dessus, avec ce qui est vendu, sans doublon avec les plus vendus', (tester) async {
    await open(tester, const Size(390, 780), top: {105: 1, 303: 2, 501: 3, 201: 4}, goal: {303: [1, 40, 10], 500: [2, 10, 12]});
    expect(find.text('Objectif du jour'), findsOneWidget);
    // 10 sur 40, et 10 sur 10 : ce qui dépasse ne compte pas pour les autres
    expect(find.text('40 %'), findsOneWidget);
    expect(find.text('10 / 40'), findsOneWidget);
    expect(find.text('12 / 10'), findsOneWidget);
    final names = tester.widgetList<ProductCard>(find.byType(ProductCard)).take(5).map((c) => c.article['name']);
    expect(names, ['Jus 3', 'Croissant', 'Café 5', 'Sac', 'Thé 1']);
    expect(tester.takeException(), isNull);
  });
}
