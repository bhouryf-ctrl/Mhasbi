import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/fixed_menu_form.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un menu à prix fixe se compose avec les articles de la carte.
void main() {
  Json article(int id, String name, int price, {List<Object> options = const [], bool weight = false}) => {
    'id': id, 'name': name, 'category': 'Carte', 'salePrice': price, 'vatRate': 7, 'soldByWeight': weight, 'recipe': <Object>[], 'options': options, //
  };

  testWidgets('modifier un menu : ajouter un choix, garder les suppléments', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, Object?>? sent;
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        sent = (jsonDecode(r.body) as Map).cast();
        return http.Response(jsonEncode(article(9, 'Menu midi', 20000)), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );
    final menu = article(9, 'Menu midi', 20000, options: [
      {'name': 'Suite', 'required': true, 'multiple': false, 'choices': [{'name': 'Escalope', 'price': 2000, 'articleId': 1}]},
    ]);
    final articles = [article(1, 'Escalope', 14000), article(2, 'Loup', 18000), article(3, 'Fromage au poids', 40000, weight: true), menu].map(Article.fromJson).toList();
    expect(articles.map(isFixedMenu), [false, false, false, true]);
    await tester.pumpWidget(
      SessionScope(
        session: Session(api),
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: FixedMenuForm(menu: articles.last, articles: articles)))),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir des articles'));
    await tester.pumpAndSettle();
    // Ni l'article au poids, ni le menu lui-même
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Loup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garder 2'));
    await tester.pumpAndSettle();
    expect(find.text('Loup'), findsOneWidget);
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(sent?['options'], [
      {'name': 'Suite', 'multiple': false, 'required': true, 'choices': [{'articleId': 1, 'price': 2000}, {'articleId': 2, 'price': 0}]},
    ]);
    expect(sent?.containsKey('category'), isFalse);
  });
}
