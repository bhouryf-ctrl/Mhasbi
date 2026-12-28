import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/screens/table_service.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// L'addition d'une table se partage par article : chacun paie ce qu'il a pris, l'un après l'autre.
void main() {
  late List<Json> sent;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PastramiFace.animations = false;
    sent = [];
  });

  Json line(int id, String label, int quantity, int price) => {'id': id, 'label': label, 'quantity': quantity, 'unitPrice': price, 'amount': quantity * price, 'detail': ''};

  Json bill(List<Json> lines, {int discount = 0, int? guests}) {
    final total = lines.fold(0, (s, l) => s + (l['quantity'] as int) * (l['unitPrice'] as int));
    return {
      'orders': [
        {'id': 9, 'ticketNumber': 1, 'clock': '12:30', 'lines': lines},
      ],
      'lines': [
        for (final l in lines) {'quantity': l['quantity'], 'label': l['label'], 'amount': l['amount'], 'unitPrice': l['unitPrice'], 'detail': ''},
      ],
      'subtotal': total,
      'discount': discount,
      'partnerBilled': 0,
      'total': total - discount,
      'guests': guests,
    };
  }

  Future<void> open(WidgetTester tester, Json start, {Json? after}) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var now = start;
    final api = Api(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        const type = {'content-type': 'application/json; charset=utf-8'};
        if (r.method == 'POST') {
          sent.add(jsonDecode(r.body) as Json);
          now = after ?? now;
          return http.Response(jsonEncode({...now, 'paidTotal': 9000, 'paidOrders': [{'id': 12, 'ticketNumber': 2}]}), 200, headers: type);
        }
        return http.Response(jsonEncode(r.url.path.endsWith('/bill') ? now : <Object>[]), 200, headers: type);
      }),
    );
    final session = Session(api)..me = Me.fromJson({'id': 1, 'email': 'a@b.test', 'displayName': 'Amira', 'role': 'employee', 'cafe': 'Café', 'cafeName': 'Café', 'businessType': 'restaurant'});
    await tester.pumpWidget(SessionScope(session: session, child: const MaterialApp(home: TableBillScreen(table: {'id': 4, 'name': 'Table 4'}))));
    await tester.pumpAndSettle();
  }

  testWidgets('le premier client paie son plat, le reste demeure sur l\'addition', (tester) async {
    await open(tester, bill([line(1, 'Ojja', 2, 9000), line(2, 'Thé', 1, 2000)]), after: bill([line(1, 'Ojja', 1, 9000), line(2, 'Thé', 1, 2000)]));
    await tester.tap(find.text('Par article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ojja'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Encaisser'));
    await tester.pumpAndSettle();
    expect(find.text('Part du client'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Encaisser').last);
    await tester.pumpAndSettle();
    expect(sent.single['lines'], [{'id': 1, 'quantity': 1}]);
    expect(sent.single['billTotal'], 20000);
    expect((sent.single['payments'] as List).single['amount'], 9000);

    // Le bouton s'ouvre après un court délai, contre la double touche
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Client suivant'));
    await tester.pumpAndSettle();
    expect(find.text('Touchez ce que prend le client suivant.'), findsOneWidget);
    // Rien n'est choisi d'avance pour le suivant
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Encaisser')).onPressed, isNull);
    await tester.tap(find.text('Choisir tout le reste'));
    await tester.pumpAndSettle();
    expect(find.textContaining('11'), findsWidgets);
  });

  testWidgets('une table de 8 peut se partager en 8 parts ; un seul paiement au départ', (tester) async {
    await open(tester, bill([line(1, 'Ojja', 8, 9000)], guests: 8));
    expect(find.text('Montant'), findsOneWidget);
    await tester.tap(find.text('8 personnes'));
    await tester.pumpAndSettle();
    expect(find.text('Part 8'), findsOneWidget);
  });

  testWidgets('une remise partenaire ne se coupe pas par article', (tester) async {
    await open(tester, bill([line(1, 'Ojja', 2, 9000)], discount: 1800));
    await tester.tap(find.text('Par article'));
    await tester.pumpAndSettle();
    expect(find.textContaining('partagez-la en parts égales'), findsOneWidget);
    expect(find.text('Choisir tout le reste'), findsNothing);
  });
}
