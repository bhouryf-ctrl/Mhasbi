import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/offline.dart';

/// Serveur de test : répond, ou fait comme si le réseau était coupé.
class FakeServer {
  bool up = true;
  final received = <http.Request>[];
  http.Response Function(http.Request request) reply = (_) => http.Response(jsonEncode({'ok': true}), 200);

  late final client = MockClient((request) async {
    if (!up) throw http.ClientException('Network is unreachable');
    received.add(request);
    return reply(request);
  });
}

void main() {
  late FakeServer server;
  late MemoryStorage storage;
  late Api api;

  setUp(() {
    server = FakeServer();
    storage = MemoryStorage();
    api = Api(baseUrl: 'http://test', client: server.client, storage: storage)..token = 'jeton-a';
  });

  test('sans réseau, une lecture renvoie la dernière réponse gardée', () async {
    server.reply = (_) => http.Response(jsonEncode({'products': 3}), 200);
    expect(await api.get('/api/stock'), {'products': 3});
    await Future<void>.delayed(Duration.zero);

    server.up = false;
    expect(await api.get('/api/stock'), {'products': 3});
    expect(api.status.online, isFalse);
    expect(api.status.servedFromCacheAt, isNotNull);

    // Jamais lue : l'erreur de réseau remonte
    expect(() => api.get('/api/payroll'), throwsA(isA<ApiException>().having((e) => e.offline, 'offline', isTrue)));
  });

  test('sans réseau, une charge attend sur l\'appareil puis part au retour du réseau', () async {
    server.up = false;
    final sent = await api.postOrQueue('/api/expenses', {'label': 'Gaz', 'amountExclTax': 12000}, label: 'Charge : Gaz');
    expect(sent, isNull);
    expect(api.status.pending, hasLength(1));
    expect(await storage.read('mhasbi_pending'), contains('Gaz'));

    // Un autre compte se connecte entre-temps : l'envoi garde le jeton de celui qui a saisi
    api.token = 'jeton-b';
    server.up = true;
    await api.retryNow();

    final expense = server.received.singleWhere((r) => r.url.path == '/api/expenses');
    expect(expense.headers['Authorization'], 'Bearer jeton-a');
    expect(jsonDecode(expense.body), {'label': 'Gaz', 'amountExclTax': 12000});
    expect(api.status.pending, isEmpty);
    expect(api.status.online, isTrue);
    expect(jsonDecode((await storage.read('mhasbi_pending'))!), isEmpty);
  });

  test('les photos attendent aussi, et sont reprises au lancement suivant', () async {
    server.up = false;
    final photo = UploadPage('facture.jpg', Uint8List.fromList([1, 2, 3, 4]), 'image/jpeg');
    expect(await api.uploadOrQueue('/api/invoices', [photo], label: 'Facture (1 page(s))'), isNull);

    // L'application est relancée : un nouveau client relit les envois gardés
    server.up = true;
    final restarted = Api(baseUrl: 'http://test', client: server.client, storage: storage);
    await restarted.restorePending();

    final upload = server.received.singleWhere((r) => r.url.path == '/api/invoices');
    expect(upload.headers['content-type'], startsWith('multipart/form-data'));
    expect(upload.headers['Authorization'], 'Bearer jeton-a');
    expect(restarted.status.pending, isEmpty);
  });

  test('un envoi refusé au retour du réseau est signalé, les suivants partent', () async {
    server.up = false;
    await api.postOrQueue('/api/stock/1/losses', {'quantity': -1}, label: 'Perte : Lait');
    await api.postOrQueue('/api/stock/2/losses', {'quantity': 500}, label: 'Perte : Sucre');

    server.up = true;
    server.reply = (r) => r.url.path == '/api/stock/1/losses'
        ? http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'errors': [
                  {'field': 'quantity', 'message': 'La quantité perdue doit être positive.'},
                ],
              }),
            ),
            422,
          )
        : http.Response('{}', 201);
    await api.flush();

    expect(api.status.pending, isEmpty);
    expect(api.status.rejected, ['Perte : Lait : La quantité perdue doit être positive.']);
    expect(server.received.where((r) => r.url.path == '/api/stock/2/losses'), hasLength(1));
  });

  test('une erreur du serveur n\'est pas mise en attente', () async {
    server.reply = (_) => http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'errors': [
            {'message': 'Le montant doit être positif.'},
          ],
        }),
      ),
      422,
    );
    expect(() => api.postOrQueue('/api/expenses', {'amountExclTax': -1}, label: 'Charge'), throwsA(isA<ApiException>()));
    expect(api.status.pending, isEmpty);
  });

  test('la déconnexion efface les données gardées mais pas les envois en attente', () async {
    await api.get('/api/stock');
    await Future<void>.delayed(Duration.zero);
    server.up = false;
    await api.postOrQueue('/api/expenses', {'label': 'Gaz'}, label: 'Charge : Gaz');

    await api.clearCache();
    expect(storage.values.keys, ['mhasbi_pending']);
  });
}
