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
import 'package:mhasbi/screens/checkout_sheet.dart';
import 'package:mhasbi/screens/loyalty_card.dart';
import 'package:mhasbi/screens/loyalty_screen.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fidélité : le numéro du client en encaissant, l'article offert, la règle et la liste des clients.
void main() {
  const type = {'content-type': 'application/json; charset=utf-8'};
  late bool up;
  late Json card, page;
  late List<(String, Json)> sent;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    up = true;
    sent = [];
    card = {'phone': '20123456', 'name': 'Amira', 'known': true, 'progress': 3, 'goal': 10, 'mode': 'visits', 'gifts': 1};
    page = {
      'program': {'active': false, 'mode': 'visits', 'goal': 10, 'maxPrice': null},
      'members': 0,
      'month': {'visits': 0, 'amount': 0, 'gifts': 0, 'giftValue': 0},
      'list': <Object>[],
    };
  });

  Json me({Json? loyalty = const {'mode': 'visits', 'goal': 10, 'maxPrice': 5000}}) =>
      {'id': 1, 'email': 'a@b.test', 'displayName': 'Rim', 'role': 'owner', 'cafe': 'Café', 'cafeName': 'Café', 'businessType': 'restaurant', 'loyalty': loyalty};

  Future<void> show(WidgetTester tester, Widget home, {Json? as}) async {
    tester.view.physicalSize = const Size(400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = Api(
      baseUrl: 'http://test',
      storage: MemoryStorage(),
      client: MockClient((r) async {
        if (!up) throw http.ClientException('Network is unreachable');
        if (r.method != 'GET') sent.add((r.url.path, jsonDecode(r.body) as Json));
        final reply = switch (r.url.path) {
          '/api/loyalty/member' => card,
          '/api/me' => me(),
          _ => page,
        };
        return http.Response(jsonEncode(reply), 200, headers: type);
      }),
    )..token = 'jeton';
    await tester.pumpWidget(SessionScope(session: Session(api)..me = Me.fromJson(as ?? me()), child: MaterialApp(home: home)));
    await tester.pumpAndSettle();
  }

  const offers = <Offer>[
    (label: 'Salade', price: 4000, ref: {'orderId': 1, 'lineId': 2}),
    (label: 'Couscous', price: 18000, ref: {'orderId': 1, 'lineId': 3}),
  ];

  /// Ouvre l'encaissement de 22 DT ; rend les paiements validés.
  Future<List<Payment>> pay(WidgetTester tester, {Json? as, String? phone}) async {
    final paid = <Payment>[];
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => openPay(
            context,
            title: 'Table 3',
            total: 22000,
            done: 'Terminé',
            offers: offers,
            phone: phone,
            pay: (p) async {
              paid.add(p);
              return (label: 'Ticket 1', total: p.total, print: null);
            },
          ),
          child: const Text('ouvrir'),
        ),
      ),
      as: as,
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    return paid;
  }

  Future<void> validate(WidgetTester tester) async {
    await tester.tap(find.text('Valider l\'encaissement'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
  }

  testWidgets('un cadeau se choisit parmi les articles permis et baisse le total', (tester) async {
    final paid = await pay(tester);
    await tester.tap(find.text('Fidélité'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '20 123 456');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Amira · 1 cadeau à offrir'), findsOneWidget);
    await tester.tap(find.text('Offrir un article'));
    await tester.pumpAndSettle();
    expect(find.text('Couscous'), findsNothing);
    await tester.tap(find.text('Salade'));
    await tester.pumpAndSettle();
    await validate(tester);
    expect(paid.single.total, 18000);
    expect(paid.single.loyalty, {'phone': '20 123 456', 'gift': {'orderId': 1, 'lineId': 2}});
    expect(find.textContaining('Fidélité comptée'), findsOneWidget);
  });

  testWidgets('le numéro de la commande est déjà là ; un nouveau client donne son nom', (tester) async {
    card = {'phone': '20123456', 'name': null, 'known': false, 'progress': 0, 'goal': 10, 'mode': 'visits', 'gifts': 0};
    final paid = await pay(tester, phone: '20123456');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField).at(1), 'Sami');
    await tester.pumpAndSettle();
    await validate(tester);
    expect([paid.single.total, paid.single.loyalty], [22000, {'phone': '20123456', 'name': 'Sami'}]);
  });

  testWidgets('sans internet, la visite part avec le paiement ; fidélité fermée, rien ne s\'affiche', (tester) async {
    final paid = await pay(tester);
    up = false;
    await tester.tap(find.text('Fidélité'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '20123456');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.textContaining('la visite sera comptée'), findsOneWidget);
    await validate(tester);
    expect(paid.single.loyalty, {'phone': '20123456'});

    up = true;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 31));
    await pay(tester, as: me(loyalty: null));
    expect(find.text('Fidélité'), findsNothing);
  });

  test('ce qui peut être offert', () {
    Json order(Json more) => {'id': 1, 'lines': [{'id': 2, 'label': 'Salade', 'unitPrice': 4000, 'offerable': true}, {'id': 3, 'label': 'Menu', 'unitPrice': 9000, 'offerable': false}], ...more};
    expect(offersOf([order({})]).map((o) => o.label), ['Salade']);
    expect(offersOf([order({'discount': 500})]), isEmpty);
    expect(offersOf([order({'id': null})]), isEmpty);
  });

  testWidgets('la page : ouvrir la fidélité avec un montant, puis les clients', (tester) async {
    await show(tester, const LoyaltyScreen());
    await tester.tap(find.text('Ouvrir la fidélité').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Un montant dépensé'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '100');
    await tester.enterText(find.byType(TextField).at(1), '5');
    await tester.pumpAndSettle();
    page = {
      ...page,
      'program': {'active': true, 'mode': 'amount', 'goal': 100000, 'maxPrice': 5000},
      'members': 1,
      'list': [{'id': 4, 'name': 'Amira', 'phone': '20123456', 'lastAt': '2026-12-28T12:00:00+01:00', 'progress': 45000, 'goal': 100000, 'mode': 'amount', 'gifts': 1}],
    };
    await tester.tap(find.widgetWithText(FilledButton, 'Ouvrir la fidélité').last);
    await tester.pumpAndSettle();
    expect(sent.single, isA<(String, Json)>().having((s) => s.$2, 'réglage', {'active': true, 'mode': 'amount', 'goal': 100000, 'maxPrice': 5000}));
    expect(find.text('Amira'), findsOneWidget);
    expect(find.textContaining('45,000 DT sur 100,000 DT'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  });
}
