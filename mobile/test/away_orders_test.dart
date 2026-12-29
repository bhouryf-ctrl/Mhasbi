import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/offline.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/away_orders.dart';
import 'package:mhasbi/screens/orders_screen.dart';
import 'package:mhasbi/screens/table_service.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:mhasbi/ui/product_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// À emporter et livraison : prendre la commande, la confier au livreur, encaisser ce qu'il rapporte.
void main() {
  const type = {'content-type': 'application/json; charset=utf-8'};
  late bool up;
  late List<(String, Json)> sent;
  late List<Json> orders;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    up = true;
    sent = [];
    orders = [];
  });

  Json order(int id, {String away = 'delivery', Json more = const {}}) => {
    'id': id, 'away': away, 'customer': 'Amira', 'tableId': null, 'table': 'À livrer · Amira', 'status': 'validated', 'paid': false, 'total': 10000, 'due': 10000, 'ticketNumber': id,
    'createdAt': DateTime.now().toIso8601String(), 'validatedAt': DateTime.now().toIso8601String(),
    'lines': [
      {'id': 1, 'label': 'Sandwich', 'detail': '', 'quantity': 1, 'unitPrice': 7500, 'amount': 7500, 'station': 'kitchen', 'ready': true},
      {'id': 2, 'label': 'Frais de livraison', 'detail': '', 'quantity': 1, 'unitPrice': 2500, 'amount': 2500, 'station': 'none', 'ready': false},
    ],
    ...more,
  };

  Object reply(Uri url) => switch (url.path) {
    '/api/orders/articles' => [
      {'id': 1, 'name': 'Sandwich', 'category': 'Sandwichs', 'salePrice': 7500, 'options': <Object>[], 'hasPhoto': false, 'unavailable': false},
    ],
    '/api/tables' => {'tables': <Object>[]},
    '/api/day/closing' => {'closed': false},
    '/api/orders/away/form' => {'couriers': ['Karim'], 'fee': 2500},
    '/api/orders/away/customer' => {'name': 'Amira', 'address': '12 rue de Marseille', 'orders': 3},
    '/api/orders' => orders,
    _ => <Object>[],
  };

  Future<Api> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = Api(
      baseUrl: 'http://test',
      storage: MemoryStorage(),
      client: MockClient((r) async {
        if (!up) throw http.ClientException('Network is unreachable');
        if (r.method != 'POST') return http.Response(jsonEncode(reply(r.url)), 200, headers: type);
        sent.add((r.url.path, jsonDecode(r.body) as Json));
        return http.Response(jsonEncode(r.url.path.endsWith('/pay') ? {'orders': orders} : order(9)), 200, headers: type);
      }),
    )..token = 'jeton';
    final session = Session(api)..me = Me.fromJson({'id': 1, 'email': 'a@b.test', 'displayName': 'Amira', 'role': 'employee', 'cafe': 'Café', 'cafeName': 'Café', 'businessType': 'restaurant'});
    await tester.pumpWidget(SessionScope(session: session, child: const MaterialApp(home: OrdersScreen())));
    await tester.pumpAndSettle();
    return api;
  }

  /// Le message s'efface, et les minuteurs s'arrêtent.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 31));
  }

  Future<void> compose(WidgetTester tester) async {
    await tester.tap(find.text('À emporter').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ProductCard, 'Sandwich'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Valider').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Continuer').last);
    await tester.pumpAndSettle();
  }

  test('l\'état d\'une commande sans table, et ce que rapporte un livreur', () {
    final gone = {'departedAt': DateTime.now().toIso8601String(), 'courier': 'Karim'};
    expect(awayWords(order(1)).$1, 'Prête à partir');
    expect(awayWords(order(1, away: 'takeaway')).$1, 'Prête à remettre');
    expect(awayWords(order(1, more: gone)).$1, 'En route');
    expect(orderName(order(4, more: {'customer': null})), 'À livrer · n° 4');
    final debts = courierDebts([order(1, more: gone), order(2, more: {...gone, 'servedAt': DateTime.now().toIso8601String()}), order(3, more: {...gone, 'paid': true}), order(4)]);
    expect(debts.keys, ['Karim']);
    expect(dueOf(debts['Karim']!), 20000);
    // Demandée dans trois heures et payée d'avance : elle reste à préparer
    final later = {'status': 'served', 'paid': true, 'validatedAt': DateTime.now().subtract(const Duration(hours: 3)).toIso8601String()};
    expect(orderState(order(1, more: later)), OrderState.done);
    expect(orderState(order(1, more: {...later, 'wantedAt': DateTime.now().add(const Duration(hours: 1)).toIso8601String()})), OrderState.ready);
    expect(BusyTable.of([order(1)]), isEmpty);
  });

  testWidgets('une livraison au téléphone : le client revient avec son numéro, les frais sont proposés', (tester) async {
    await open(tester);
    await compose(tester);
    await tester.tap(find.text('À livrer'));
    await tester.pumpAndSettle();
    final button = find.byType(FilledButton);
    expect(tester.widget<FilledButton>(button.last).onPressed, isNull);
    await tester.enterText(find.bySemanticsLabel('Téléphone').last, '20 123 456');
    await tester.pumpAndSettle();
    expect(find.text('Déjà venu : 3 commandes'), findsOneWidget);
    await tester.tap(button.last);
    await tester.pumpAndSettle();
    final (path, body) = sent.single;
    expect(path, '/api/orders/away');
    expect({for (final k in ['kind', 'name', 'phone', 'address', 'fee']) k: body[k]}, {'kind': 'delivery', 'name': 'Amira', 'phone': '20 123 456', 'address': '12 rue de Marseille', 'fee': 2500});
    expect(body.containsKey('tableId'), isFalse);
    await close(tester);
  });

  testWidgets('le livreur part, puis tout ce qu\'il rapporte s\'encaisse d\'un coup', (tester) async {
    orders = [order(5)];
    await open(tester);
    await tester.tap(find.text('À livrer · Amira'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Donner au livreur'));
    await tester.pumpAndSettle();
    final gone = {'departedAt': DateTime.now().toIso8601String(), 'courier': 'Karim'};
    orders = [order(5, more: gone), order(6, more: gone)];
    await tester.tap(find.text('Karim'));
    await tester.pumpAndSettle();
    expect([sent.single.$1, sent.single.$2], ['/api/orders/5/depart', {'courier': 'Karim'}]);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Karim doit rapporter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Valider l\'encaissement'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final (path, body) = sent.last;
    expect(path, '/api/orders/away/pay');
    expect([body['orders'], body['handed'], body['payments']], [[5, 6], true, [{'method': 'cash', 'amount': 20000}]]);
    await close(tester);
  });

  testWidgets('à emporter sans internet : prise, encaissée, puis envoyée dans l\'ordre', (tester) async {
    final api = await open(tester);
    up = false;
    await compose(tester);
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('À envoyer'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('À envoyer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Encaisser'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Valider l\'encaissement'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.text('Terminé'));
    await tester.pumpAndSettle();
    up = true;
    await api.flush();
    await tester.pumpAndSettle();
    expect([for (final s in sent) s.$1], ['/api/orders/away', '/api/orders/away/pay']);
    expect(sent.first.$2['takenAt'], isNotNull);
    expect(sent.last.$2['orderRefs'], [sent.first.$2['clientRef']]);
    await close(tester);
  });
}
