import 'dart:async';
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
import 'package:mhasbi/core/waiting_tables.dart';
import 'package:mhasbi/screens/orders_screen.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:mhasbi/ui/product_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tables sans internet : la commande et l'addition se font sur l'appareil, puis partent dans l'ordre, une seule fois.
void main() {
  const type = {'content-type': 'application/json; charset=utf-8'};
  late bool up;
  late List<(String, Json)> sent;
  late MemoryStorage storage;
  late int Function(String path) status;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    up = true;
    sent = [];
    storage = MemoryStorage();
    status = (_) => 200;
  });

  Object reply(String path) => switch (path) {
    '/api/orders/articles' => [
      {'id': 1, 'name': 'Sandwich', 'category': 'Sandwichs', 'salePrice': 7500, 'options': <Object>[], 'hasPhoto': false, 'unavailable': false},
    ],
    '/api/tables' => {
      'tables': [
        {'id': 1, 'name': 'Table 1', 'number': 1, 'pendingOrders': 0},
        {'id': 2, 'name': 'Table 2', 'number': 2, 'pendingOrders': 0},
      ],
    },
    '/api/day/closing' => {'closed': false},
    _ => <Object>[],
  };

  Api client() => Api(
    baseUrl: 'http://test',
    storage: storage,
    client: MockClient((r) async {
      if (!up) throw http.ClientException('Network is unreachable');
      if (r.method == 'POST') {
        final code = status(r.url.path);
        if (code == 200) sent.add((r.url.path, jsonDecode(r.body) as Json));
        return http.Response(jsonEncode(code == 200 ? {'id': 9} : {'error': 'Refusé'}), code, headers: type);
      }
      return http.Response(jsonEncode(reply(r.url.path)), 200, headers: type);
    }),
  )..token = 'jeton';

  Json order(String ref, {int total = 7500}) => {
    'clientRef': ref, 'tableId': 1, 'table': 'Table 1', 'status': 'validated', 'paid': false, 'total': total, 'due': total, 'createdAt': DateTime.now().toIso8601String(),
    'lines': [
      {'id': -1, 'label': 'Sandwich', 'detail': '', 'quantity': 1, 'unitPrice': total, 'amount': total},
    ],
  };

  Future<Object?> send(Api api, String ref) => api.postInOrder('/api/orders', {'clientRef': ref}, late: {'takenAt': 'x'}, label: 'Commande', group: tableGroup(1), local: {'order': order(ref)});

  test('un envoi d\'une table attend les précédents, et l\'heure ne part qu\'avec un envoi retardé', () async {
    final api = client();
    await send(api, 'a');
    expect(sent.single.$2, {'clientRef': 'a'});
    up = false;
    expect(await send(api, 'b'), isNull);
    up = true;
    // Le réseau est revenu, mais « b » n'est pas encore parti : « c » passe derrière
    expect(await send(api, 'c'), isNull);
    await pumpEventQueue();
    expect([for (final s in sent) s.$2['clientRef']], ['a', 'b', 'c']);
    expect(sent[1].$2['takenAt'], 'x');
    expect(api.status.pending, isEmpty);
  });

  test('un serveur qui redémarre ne perd rien ; un refus reste écrit jusqu\'à sa lecture', () async {
    final api = client();
    await api.restorePending();
    up = false;
    await send(api, 'a');
    up = true;
    status = (_) => 503;
    await api.flush();
    expect(api.status.pending, hasLength(1));
    status = (_) => 422;
    await api.flush();
    expect(api.status.pending, isEmpty);
    expect(api.status.rejected.single, contains('Refusé'));
    // L'application est relancée avant d'avoir lu
    final again = client();
    await again.restorePending();
    expect(again.status.rejected, hasLength(1));
    again.status.dismissRejected();
    await pumpEventQueue();
    final last = client();
    await last.restorePending();
    expect(last.status.rejected, isEmpty);
  });

  test('une commande déjà reçue par le serveur ne se montre pas deux fois', () async {
    final api = client();
    up = false;
    await send(api, 'a');
    await send(api, 'b');
    final server = [
      {...order('a'), 'id': 5},
    ];
    final all = withWaiting(server, api.status.pending);
    expect([for (final o in all) o['clientRef']], ['a', 'b']);
    expect(localBill(1, 'Table 1', all)['total'], 15000);
    expect(paidOrders(localBill(1, 'Table 1', all)), {'orders': [5], 'orderRefs': ['b']});
    expect(server.single.containsKey('waiting'), isFalse);
  });

  testWidgets('un réseau trop faible : la commande est gardée après 15 secondes', (tester) async {
    final api = Api(baseUrl: 'http://test', storage: storage, client: MockClient((_) => Completer<http.Response>().future))..token = 'jeton';
    Object? result = 'attend';
    unawaited(send(api, 'a').then((r) => result = r));
    await tester.pump(const Duration(seconds: 14));
    expect(result, 'attend');
    await tester.pump(const Duration(seconds: 2));
    expect(result, isNull);
    expect(api.status.pending, hasLength(1));
    expect(api.status.online, isFalse);
    await tester.pumpWidget(const SizedBox());
    // Envoyé : plus rien à réessayer
    api.status
      ..pending = []
      ..setOnline(true);
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('commander puis encaisser une table, internet coupé, puis tout envoyer', (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = client();
    final session = Session(api)..me = Me.fromJson({'id': 1, 'email': 'a@b.test', 'displayName': 'Amira', 'role': 'employee', 'cafe': 'Café', 'cafeName': 'Café', 'businessType': 'restaurant'});
    await tester.pumpWidget(SessionScope(session: session, child: const MaterialApp(home: OrdersScreen())));
    await tester.pumpAndSettle();
    up = false;

    await tester.tap(find.widgetWithText(OutlinedButton, '1').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ProductCard, 'Sandwich'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Valider').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer la commande').last);
    await tester.pumpAndSettle();
    expect(find.text('À envoyer'), findsOneWidget);
    expect(find.textContaining('Prévenez la préparation'), findsOneWidget);
    expect(api.status.pending, hasLength(1));
    // Le message s'efface
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text('À envoyer'));
    await tester.pumpAndSettle();
    expect(find.text('Marquer servie'), findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Encaisser'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sans internet'), findsOneWidget);
    await tester.tap(find.text('Valider l\'encaissement'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.textContaining('envoyé au retour du réseau'), findsOneWidget);
    await tester.tap(find.text('Terminé'));
    await tester.pumpAndSettle();
    expect(find.text('À envoyer'), findsNothing);
    expect(find.textContaining('à envoyer'), findsOneWidget);

    up = true;
    await api.flush();
    await tester.pumpAndSettle();
    expect([for (final s in sent) s.$1], ['/api/orders', '/api/tables/1/bill']);
    final ref = sent.first.$2['clientRef'];
    expect(sent.first.$2['takenAt'], isNotNull);
    expect(sent.last.$2['orderRefs'], [ref]);
    expect(sent.last.$2['orders'], isEmpty);
    expect(sent.last.$2['payments'], [{'method': 'cash', 'amount': 7500}]);
    expect(sent.last.$2['payRef'], startsWith('pay-'));
    await tester.pumpWidget(const SizedBox());
    // Le minuteur des nouvelles tentatives s'arrête de lui-même
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 31));
  });
}
