import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/closure_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Comptage et ticket final côte à côte, sur un petit téléphone.
void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  final sent = <String, Object?>{};
  var linked = false;
  var kept = false;
  Map<String, Object?>? shown;

  Map<String, Object?> row(int? id, String name, int? counted, int? ticket, String state) => {
    'articleId': id,
    'name': name,
    'labels': ticket == null ? <String>[] : [name],
    'counted': counted == null ? null : {'quantity': counted, 'amount': counted * 1000},
    'ticket': ticket == null ? null : {'quantity': ticket, 'amount': ticket * 1000},
    'state': state,
  };

  Map<String, Object?> closure() => shown ?? {
    'id': 7,
    'status': kept ? 'validated' : 'to_verify',
    'register': 'Journée',
    'businessDate': '2026-12-26',
    'totalCollected': 33000,
    'pageCount': 0,
    'lines': [
      {'label': 'EXPRESS', 'quantity': 33, 'amount': 33000, 'articleId': null},
    ],
    'issues': [
      {'field': 'sameTicket', 'message': 'Ce ticket semble déjà enregistré.'},
    ],
    'check': {
      'services': [
        {'closureId': 5, 'label': 'Soir', 'total': 30000},
      ],
      'countedTotal': 30000,
      'ticketTotal': 33000,
      'gap': 3000,
      'detailed': true,
      'rows': linked ? [row(1, 'Expresso', 30, 33, 'quantity')] : [row(null, 'EXPRESS', null, 33, 'unknown'), row(1, 'Expresso', 30, null, 'onlyCount')],
      'different': linked ? 1 : 2,
      'unknown': linked ? 0 : 1,
      'match': false,
      'kept': kept ? 'ticket' : null,
      'keptBy': null,
    },
  };

  MockClient server() => MockClient((request) async {
    http.Response json(Object? body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
    if (request.method != 'GET') sent[request.url.path] = jsonDecode(request.body);
    if (request.url.path.contains('/pages/')) return http.Response('', 404);
    switch (request.url.path) {
      case '/api/closures/7/link':
        linked = true;
        return json(closure());
      case '/api/closures/7/check':
        kept = true;
        return json(closure());
      case '/api/closures/7':
        return json(closure());
      case '/api/articles':
        return json([
          {'id': 2, 'name': 'Thé', 'salePrice': 1500},
          {'id': 1, 'name': 'Expresso', 'salePrice': 1000},
        ]);
      case '/api/day/finish':
        return json({
          'date': '2026-12-26',
          'steps': [
            {'key': 'count', 'title': 'Comptage des ventes', 'done': true},
          ],
          'closing': {'closed': false},
        });
    }
    return json({});
  });

  testWidgets('relier un nom, puis suivre le ticket après confirmation du doute', (tester) async {
    tester.view.physicalSize = const Size(360, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      SessionScope(
        session: Session(Api(baseUrl: 'http://test', client: server())),
        child: const MaterialApp(home: ClosureScreen(closureId: 7)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Le ticket a 3,000 DT de plus que le comptage.'), findsOneWidget);
    expect(find.text('Ce ticket semble déjà enregistré.'), findsOneWidget);

    await tester.tap(find.text('Relier'));
    await tester.pumpAndSettle();
    // L'article le plus probable est proposé en premier
    expect(tester.getTopLeft(find.text('Expresso').last).dy, lessThan(tester.getTopLeft(find.text('Thé')).dy));
    await tester.tap(find.text('Expresso').last);
    await tester.pumpAndSettle();
    expect(sent['/api/closures/7/link'], {'label': 'EXPRESS', 'articleId': 1});
    expect(find.text('+3'), findsOneWidget);

    await tester.tap(find.text('Suivre le ticket'));
    await tester.pumpAndSettle();
    expect(find.text('Corriger le comptage ?'), findsOneWidget);
    await tester.tap(find.text('Corriger d\'après le ticket').last);
    await tester.pumpAndSettle();
    expect(sent['/api/closures/7/check'], {'keep': 'ticket', 'confirm': true});
    expect(find.text('Suivre le ticket'), findsNothing);
  });

  testWidgets('long ticket : le morceau manquant se photographie, les lignes se cherchent', (tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    linked = kept = false;
    sent.clear();
    addTearDown(() => shown = null);
    shown = closure()
      ..['pageCount'] = 3
      ..['totalCollected'] = 160000
      ..['lines'] = [
        for (var i = 1; i <= 150; i++) {'label': 'ARTICLE $i', 'quantity': 1, 'amount': 1000, 'articleId': 2},
      ]
      ..['issues'] = [
        {'field': 'photoGap', 'message': 'Les photos 2 et 3 ne se touchent pas : il manque peut-être des lignes entre les deux. Ajoutez une photo de ce morceau.'},
        {'field': 'lines.120.line', 'message': '« ARTICLE 121 » : lecture incertaine, à vérifier.'},
      ];
    await tester.pumpWidget(
      SessionScope(
        session: Session(Api(baseUrl: 'http://test', client: server())),
        child: const MaterialApp(home: ClosureScreen(closureId: 7)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ajouter une photo'), findsOneWidget);
    expect(find.textContaining('lignes lues'), findsNothing);
    await tester.tap(find.text('Corriger la lecture'));
    await tester.pumpAndSettle();
    // Une seule ligne à vérifier sur 150 : elle seule est affichée
    expect(find.text('Voir toutes les lignes'), findsOneWidget);
    expect(find.text('ARTICLE 121'), findsOneWidget);
    expect(find.text('ARTICLE 1'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Chercher une ligne'), 'article 77');
    await tester.pumpAndSettle();
    expect(find.text('ARTICLE 77'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un nom presque sûr se relie en un geste', (tester) async {
    tester.view.physicalSize = const Size(360, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    linked = kept = false;
    sent.clear();
    await tester.pumpWidget(
      SessionScope(
        session: Session(Api(baseUrl: 'http://test', client: server())),
        child: const MaterialApp(home: ClosureScreen(closureId: 7)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oui, c\'est Expresso'));
    await tester.pumpAndSettle();
    expect(sent['/api/closures/7/link'], {'label': 'EXPRESS', 'articleId': 1});
    await tester.pump(const Duration(seconds: 2));
  });
}
