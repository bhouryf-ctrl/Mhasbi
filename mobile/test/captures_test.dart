import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/main.dart';
import 'package:mhasbi/screens/count_screen.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:mhasbi/ui/widgets.dart';

String iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

MockClient server() => MockClient((request) async {
  http.Response json(Object? body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});
  final now = DateTime.now();
  switch (request.url.path) {
    case '/api/me':
      return json({'email': 'gerant@cafe.tn', 'cafe': 'Café Test', 'menuUrl': null, 'valuationMethod': 'fifo', 'valuationMethodLabel': 'PEPS', 'valuationWarning': null});
    case '/api/dashboard':
      return json({
        'revenue': 1144300,
        'previousRevenue': 1000000,
        'revenueChange': 14.4,
        'revenueByDay': [
          for (var k = 6; k >= 0; k--) {'date': iso(now.subtract(Duration(days: k))), 'revenue': 150000 + k * 21000},
        ],
        'salesByArticle': [
          {'article': 'Expresso', 'quantity': 252, 'amount': 378000},
          {'article': 'Cappuccino', 'quantity': 90, 'amount': 315000},
        ],
        'consumption': [],
      });
    case '/api/alerts':
      return json({
        'lowStock': [
          {'id': 1, 'name': 'Lait', 'unit': 'ml', 'quantity': 4000, 'display': '4 l', 'value': 6000, 'minThreshold': 6000, 'belowThreshold': true, 'containerSize': null},
        ],
        'invoicesToVerify': 1,
        'closuresToVerify': 0,
        'paymentsDue': [],
      });
    case '/api/closures/count-sheet':
      return json({
        'articles': [
          for (final (i, n) in ['Expresso', 'Noisette', 'Cappuccino', 'Café latte', 'Direct', 'Capucin', 'Chocolat chaud viennois maison'].indexed) {'id': i + 1, 'name': n, 'category': 'Cafés', 'salePrice': 1500 + i * 300},
          {'id': 20, 'name': 'Thé menthe', 'category': 'Thés', 'salePrice': 2000},
        ],
        'services': [
          {'label': 'Matin', 'start': '07:00', 'end': '15:00'},
          {'label': 'Soir', 'start': '15:00', 'end': '23:00'},
        ],
      });
  }
  return json({
    'errors': ['Introuvable.'],
  }, 404);
});

void main() {
  PastramiFace.animations = false;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final f in manifest.cast<Map<String, dynamic>>()) {
      final loader = FontLoader(f['family'] as String);
      for (final a in (f['fonts'] as List).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(a['asset'] as String));
      }
      await loader.load();
    }
  });

  for (final (name, size) in [('telephone', const Size(390, 844)), ('tablette_portrait', const Size(820, 1180)), ('tablette', const Size(1180, 820))]) {
    for (final what in ['accueil', 'comptage']) {
      testWidgets('capture $what $name', (tester) async {
        FlutterSecureStorage.setMockInitialValues({'mhasbi_token': 'jeton'});
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final seen = <String>{};
        final old = FlutterError.onError;
        FlutterError.onError = (d) => seen.add(d.exceptionAsString().split('\n').first);
        final session = Session(Api(baseUrl: 'http://api.test', client: server()));
        if (what == 'accueil') {
          await session.restore();
          await tester.pumpWidget(MhasbiApp(session: session));
        } else {
          await tester.pumpWidget(
            SessionScope(
              session: session,
              child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: const CountScreen()),
            ),
          );
        }
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        if (what == 'comptage') {
          await tester.tap(find.text('Expresso').first);
          await tester.tap(find.text('Expresso').first);
          await tester.tap(find.text('Cappuccino').first);
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 200));
          }
        }
        await expectLater(find.byType(MaterialApp).first, matchesGoldenFile('captures/${what}_$name.png'));
        FlutterError.onError = old;
        for (final s in seen) {
          debugPrint('ALERTE $what $name : $s');
        }
      });
    }
  }
}
