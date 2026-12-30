import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/offline.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/handover_screen.dart';
import 'package:mhasbi/screens/stock_page.dart';
import 'package:mhasbi/screens/stock_screen.dart';

Map<String, dynamic> _product(int id, String name, int quantity, {String unit = 'u', int min = 10, int ordered = 0, bool toOrder = false}) => {
  'id': id, 'name': name, 'unit': unit, 'quantity': quantity, 'display': '$quantity', 'value': 1000, 'minThreshold': min, 'ordered': ordered, 'toOrder': toOrder, //
};

/// Stock et Restants et casse : ce qui est envoyé, et ce qui se voit sur ordinateur et sur téléphone.
Future<List<(String, Map<String, dynamic>)>> _open(WidgetTester tester, Widget screen, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final posted = <(String, Map<String, dynamic>)>[];
  final api = Api(
    baseUrl: 'http://test',
    storage: MemoryStorage(),
    client: MockClient((r) async {
      if (r.method == 'POST') posted.add((r.url.path, jsonDecode(r.body) as Map<String, dynamic>));
      final Object body = switch (r.url.path) {
        '/api/stock' => {
          'products': [_product(1, 'Verre', 4, toOrder: true), _product(2, 'Tasse', 6, ordered: 12), _product(3, 'Charbon', 5000, unit: 'g', min: 1000), _product(4, 'Assiette', 30)],
          'totalValue': 50000,
          'monthLosses': 3000,
          'valuationMethod': 'last',
          'dayLosses': [
            {'id': 9, 'product': 'Assiette', 'unit': 'u', 'quantity': -2, 'reason': 'Cassé'},
          ],
        },
        '/api/handover' when r.method == 'GET' => {
          'services': [
            {'label': 'Midi', 'start': '00:00', 'end': '15:00'},
          ],
          'recorded': const <Object>[],
          'products': [
            for (final (id, name, unit) in [(1, 'Verre', 'u'), (2, 'Tasse', 'u'), (3, 'Charbon', 'g')]) {'id': id, 'name': name, 'unit': unit, 'shiftCheck': true, 'display': ''},
          ],
        },
        '/api/handover' => {'rows': const <Object>[]},
        _ when r.url.path.endsWith('/movements') => {'product': _product(1, 'Verre', 4, toOrder: true), 'movements': const <Object>[]},
        _ => const <Object>[],
      };
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }),
  );
  await tester.pumpWidget(SessionScope(session: Session(api), child: MaterialApp(home: screen)));
  await tester.pumpAndSettle();
  return posted;
}

Finder _in(int id, Finder what) => find.descendant(of: find.byKey(ValueKey('count-$id')), matching: what);

void main() {
  for (final size in [const Size(1440, 1000), const Size(390, 1400), const Size(320, 1400)]) {
    testWidgets('Restants et casse (${size.width}) : une ligne par produit, restant et casse envoyés ensemble', (tester) async {
      final posted = await _open(tester, const HandoverScreen(), size);
      // Chaque produit n'a qu'une ligne à compter
      expect(_in(1, find.text('Verre')), findsOneWidget);
      expect(find.byType(TextField), findsWidgets);
      expect(find.text('Comptés : 0 sur 3'), findsOneWidget);
      await tester.enterText(_in(1, find.byType(TextField)), '42');
      await tester.pumpAndSettle();
      expect(find.text('Comptés : 1 sur 3'), findsOneWidget);
      await tester.tap(_in(1, find.byIcon(Symbols.add_rounded)));
      await tester.pump();
      await tester.tap(_in(1, find.byIcon(Symbols.add_rounded)));
      await tester.pump();
      await tester.tap(_in(1, find.byIcon(Symbols.remove_rounded)));
      await tester.pumpAndSettle();
      // Casse au poids
      if (size.width < 1024) {
        await tester.tap(_in(3, find.byIcon(Symbols.add_rounded)));
        await tester.pumpAndSettle();
      }
      await tester.enterText(_in(3, find.byType(TextField)).last, '1,5');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enregistrer'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 10));
      final body = posted.singleWhere((p) => p.$1 == '/api/handover').$2;
      expect(body['service'], 'Midi');
      expect(body['counts'], [
        {'productId': 1, 'remaining': 42, 'broken': 1, 'clientName': 'Verre'},
        {'productId': 3, 'broken': 1500, 'clientName': 'Charbon'},
      ]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Ordinateur : un nom du ticket mène à sa case', (tester) async {
    await _open(tester, const HandoverScreen(), const Size(1440, 1000));
    await tester.tap(find.text('Tasse').last);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_in(2, find.byType(TextField))).focusNode!.hasFocus, isTrue);
  });

  testWidgets('Stock : les pastilles ne montrent que leur partie', (tester) async {
    await _open(tester, const StockScreen(), const Size(390, 1800));
    expect(find.text('Il manque 6 unités'), findsOneWidget);
    expect(find.text('Charbon'), findsOneWidget);
    await tester.tap(find.text('À commander 1'));
    await tester.pumpAndSettle();
    expect(find.text('Verre'), findsOneWidget);
    expect(find.text('Charbon'), findsNothing);
    await tester.ensureVisible(find.text('Pertes du jour 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pertes du jour 1'));
    await tester.pumpAndSettle();
    expect(find.text('Verre'), findsNothing);
    expect(find.text('Assiette'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Stock, ordinateur : une perte se note depuis la ligne', (tester) async {
    final posted = await _open(tester, const StockScreen(), const Size(1440, 1000));
    await tester.tap(find.byTooltip('Noter une perte : Charbon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Périmé'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 10));
    final (path, body) = posted.single;
    expect(path, '/api/stock/3/losses');
    expect(body['reason'], 'Périmé');
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(1440, 1000), const Size(390, 1400), const Size(320, 1400)]) {
    testWidgets('Une seule page : les onglets passent du stock au comptage sans perdre la saisie, ${size.width.round()} px', (tester) async {
      final tabs = <bool>[];
      await _open(tester, StockPage(onTab: tabs.add), size);
      expect(find.text('Valeur du stock'), findsOneWidget);
      expect(find.text('Ce qui reste'), findsNothing);

      await tester.tap(find.text('Restants et casse'));
      await tester.pumpAndSettle();
      expect(find.text('Valeur du stock'), findsNothing);
      expect(find.text('Stock et pertes'), findsOneWidget);
      await tester.enterText(_in(1, find.byType(TextField)).first, '3');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Stock'));
      await tester.pumpAndSettle();
      expect(find.text('Valeur du stock'), findsOneWidget);
      await tester.tap(find.text('Restants et casse'));
      await tester.pumpAndSettle();
      expect(_in(1, find.text('3')), findsOneWidget);
      expect(tabs, [true, false, true]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('L\'ancienne adresse ouvre directement le comptage ; l\'employé n\'a ni onglets ni valeur du stock', (tester) async {
    await _open(tester, const StockPage(initialCounting: true), const Size(390, 1400));
    expect(find.text('Ce qui reste'), findsOneWidget);
    await _open(tester, const HandoverScreen(), const Size(390, 1400));
    expect(find.text('Stock et pertes'), findsNothing);
    expect(find.text('Stock'), findsNothing);
    expect(find.text('Valeur du stock'), findsNothing);
  });
}
