import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'i18n.dart';
import 'offline.dart';

/// Erreur renvoyée par l'API : messages prêts à afficher au gérant.
class ApiException implements Exception {
  ApiException(this.status, this.raw, {this.offline = false, this.twoFactor = false}) : messages = raw.map(trServer).toList();

  /// Connexion : le mot de passe est juste, le code de la double authentification est demandé.
  final bool twoFactor;

  final int status;

  /// Le serveur n'a pas pu être joint (pas de réseau) : l'envoi peut attendre.
  final bool offline;

  /// Messages tels qu'envoyés par le serveur (en français).
  final List<String> raw;

  /// Messages dans la langue de l'interface.
  final List<String> messages;

  bool get unauthorized => status == 401;

  @override
  String toString() => messages.join('\n');
}

/// Une page de document à envoyer (photo ou PDF).
class UploadPage {
  UploadPage(this.name, this.bytes, this.mimeType);

  final String name;
  final Uint8List bytes;
  final String mimeType;
}

/// Client de l'API Mhasbi : JSON, jeton Bearer, erreurs { errors: [...] }.
class Api {
  Api({required this.baseUrl, http.Client? client, OfflineStorage? storage}) : _client = client ?? http.Client(), storage = storage ?? PrefsStorage();

  /// Adresse du serveur : --dart-define=API_URL=..., sinon le serveur qui sert l'appli web,
  /// sinon l'hôte de l'émulateur Android.
  static String defaultBaseUrl() {
    const configured = String.fromEnvironment('API_URL');
    if (configured.isNotEmpty) return configured;
    if (kIsWeb) return Uri.base.origin;
    return 'http://10.0.2.2:8000';
  }

  final String baseUrl;
  final http.Client _client;
  String? token;

  /// Dernières réponses et envois en attente, gardés sur l'appareil.
  final OfflineStorage storage;

  /// Réseau et envois en attente, pour le bandeau.
  final status = OfflineStatus();

  static const _cachePrefix = 'mhasbi_cache:';
  static const _pendingKey = 'mhasbi_pending';
  static const _rejectedKey = 'mhasbi_rejected';

  /// Réseau trop lent : au-delà, on montre ce qui est gardé, ou on garde l'envoi.
  static const _patience = Duration(seconds: 15);
  static Future<bool> _always() async => true;
  Timer? _retry;
  bool _flushing = false;

  /// Appelé quand le serveur refuse le jeton (expiré ou révoqué).
  VoidCallback? onUnauthorized;

  Uri uri(String path, [Map<String, String>? query]) {
    final u = Uri.parse('$baseUrl$path');
    return query == null ? u : u.replace(queryParameters: {...u.queryParameters, ...query});
  }

  Map<String, String> get authHeaders => {if (token != null) 'Authorization': 'Bearer $token'};

  static const _savedOnly = #mhasbiSavedOnly;

  /// Lit dans [load] les dernières réponses gardées sur l'appareil, sans attendre le réseau : la page s'affiche tout de suite,
  /// puis une lecture normale la met à jour. Une lecture jamais faite échoue comme sans internet.
  static Future<T> saved<T>(Future<T> Function() load) => runZoned(load, zoneValues: {_savedOnly: true});

  /// Lectures en cours : deux blocs qui demandent la même chose au même moment partagent une seule demande.
  final _reading = <String, Future<http.Response>>{};

  /// Lecture : la réponse est gardée sur l'appareil ; sans réseau, la dernière gardée est renvoyée.
  Future<dynamic> get(String path, [Map<String, String>? query]) async {
    final key = '$_cachePrefix${uri(path, query)}';
    if (Zone.current[_savedOnly] == true) {
      final saved = await storage.read(key);
      if (saved == null) throw ApiException(0, ['Pas encore lu sur cet appareil.'], offline: true);
      final body = (jsonDecode(saved) as Map<String, dynamic>)['body'] as String;
      return body.isEmpty ? null : jsonDecode(body);
    }
    try {
      // Réponse gardée : inutile d'attendre longtemps un réseau trop faible
      final shared = '$token $key';
      final running = _reading[shared] ?? _request(() => _client.get(uri(path, query), headers: _headers), reading: true, giveUp: () async => await storage.read(key) != null);
      _reading[shared] = running;
      final http.Response response;
      try {
        response = await running;
      } finally {
        if (identical(_reading[shared], running)) _reading.remove(shared)?.ignore();
      }
      final body = utf8.decode(response.bodyBytes);
      if (token != null) unawaited(storage.write(key, jsonEncode({'at': DateTime.now().toIso8601String(), 'body': body})));
      return body.isEmpty ? null : jsonDecode(body);
    } on ApiException catch (e) {
      if (!e.offline) rethrow;
      final saved = await storage.read(key);
      if (saved == null) rethrow;
      final cached = jsonDecode(saved) as Map<String, dynamic>;
      status.servedFromCacheAt = DateTime.tryParse(cached['at'] as String? ?? '');
      status.changed();
      final body = cached['body'] as String;
      return body.isEmpty ? null : jsonDecode(body);
    }
  }

  /// Lecture qui doit être à jour (une addition) : jamais la dernière réponse gardée.
  Future<dynamic> fresh(String path) => _send(() => _client.get(uri(path), headers: _headers), giveUp: _always);

  Future<dynamic> post(String path, [Object? body]) => _send(() => _client.post(uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> put(String path, Object body) => _send(() => _client.put(uri(path), headers: _headers, body: jsonEncode(body)));

  Future<dynamic> patch(String path, Object body) => _send(() => _client.patch(uri(path), headers: _headers, body: jsonEncode(body)));

  Future<dynamic> delete(String path, [Object? body]) => _send(() => _client.delete(uri(path), headers: _headers, body: body == null ? null : jsonEncode(body)));

  /// Envoi JSON dont la réponse est un document (HTML, PDF…).
  Future<Uint8List> postBytes(String path, Object body) async {
    final response = await _request(() => _client.post(uri(path), headers: _headers, body: jsonEncode(body)));
    return response.bodyBytes;
  }

  Future<Uint8List> bytes(String path, [Map<String, String>? query]) async {
    final response = await _request(() => _client.get(uri(path, query), headers: authHeaders));
    return response.bodyBytes;
  }

  /// Envoi multipart des pages d'un document (champ pages[]).
  Future<dynamic> upload(String path, List<UploadPage> pages, [Map<String, String> fields = const {}, String field = 'pages[]']) async {
    final request = http.MultipartRequest('POST', uri(path))
      ..headers.addAll({...authHeaders, 'Accept': 'application/json'})
      ..fields.addAll(fields);
    for (final page in pages) {
      final type = page.mimeType.split('/');
      request.files.add(http.MultipartFile.fromBytes(field, page.bytes, filename: page.name, contentType: MediaType(type[0], type.length > 1 ? type[1] : 'octet-stream')));
    }
    return _send(() async => http.Response.fromStream(await _client.send(request)));
  }

  /// Envoi JSON qui attend le réseau s'il le faut : renvoie null quand il est gardé sur l'appareil.
  Future<dynamic> postOrQueue(String path, Object body, {required String label}) async {
    try {
      return await post(path, body);
    } on ApiException catch (e) {
      if (!e.offline) rethrow;
      await _enqueue(PendingSend(id: _newId(), method: 'POST', path: path, body: body, label: label, token: token));
      return null;
    }
  }

  /// Commande ou encaissement d'une table. [body] porte une référence : reçu deux fois, il ne compte qu'une fois ; on peut
  /// donc le garder dès que le serveur tarde à répondre. Les envois d'un même [group] partent dans l'ordre.
  /// [late] complète l'envoi s'il part plus tard ; [local] est ce que les écrans montrent en attendant.
  Future<dynamic> postInOrder(String path, Map<String, dynamic> body, {required String label, required String group, required Map<String, dynamic> local, Map<String, dynamic> late = const {}}) async {
    final item = PendingSend(id: _newId(), method: 'POST', path: path, body: {...body, ...late}, label: label, token: token, group: group, local: local);
    if (status.pending.any((p) => p.group == group)) {
      await _enqueue(item);
      unawaited(flush());
      return null;
    }
    try {
      return await _send(() => _client.post(uri(path), headers: _headers, body: jsonEncode(body)), giveUp: _always);
    } on ApiException catch (e) {
      if (!e.offline) rethrow;
      await _enqueue(item);
      return null;
    }
  }

  /// Envoi de photos qui attend le réseau s'il le faut : renvoie null quand il est gardé sur l'appareil.
  Future<dynamic> uploadOrQueue(String path, List<UploadPage> pages, {Map<String, String> fields = const {}, required String label}) async {
    try {
      return await upload(path, pages, fields);
    } on ApiException catch (e) {
      if (!e.offline) rethrow;
      await _enqueue(PendingSend(id: _newId(), method: 'UPLOAD', path: path, fields: fields, label: label, token: token, pages: [for (final p in pages) (p.name, p.bytes, p.mimeType)]));
      return null;
    }
  }

  /// Au lancement : reprend les envois restés sur l'appareil.
  Future<void> restorePending() async {
    status.onDismiss = () => unawaited(storage.write(_rejectedKey, null));
    final refused = await storage.read(_rejectedKey);
    if (refused != null) status.rejected = (jsonDecode(refused) as List).cast<String>();
    final saved = await storage.read(_pendingKey);
    if (saved == null) return status.changed();
    try {
      status.pending = [for (final j in jsonDecode(saved) as List) PendingSend.fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      status.pending = [];
    }
    status.changed();
    if (status.pending.isNotEmpty) {
      _scheduleRetry();
      await flush();
    }
  }

  /// Envoie dans l'ordre ce qui attendait ; s'arrête dès que le réseau manque encore.
  Future<void> flush() async {
    if (_flushing || status.pending.isEmpty) return;
    _flushing = true;
    try {
      while (status.pending.isNotEmpty) {
        final item = status.pending.first;
        try {
          await _replay(item);
        } on ApiException catch (e) {
          // Pas de réponse, serveur qui redémarre ou trop de demandes : on réessaiera
          if (e.status == 0 || e.status == 429 || (e.status >= 502 && e.status <= 504)) break;
          if (e.status >= 500 && ++item.tries < 10) {
            await _savePending();
            break;
          }
          // Refusé : gardé sur l'appareil jusqu'à ce que l'utilisateur l'ait lu
          status.rejected = [...status.rejected, '${item.label} : ${e.messages.join(' ')}'];
          await storage.write(_rejectedKey, jsonEncode(status.rejected));
        }
        status.pending = [
          for (final p in status.pending)
            if (p.id != item.id) p,
        ];
        await _savePending();
        status.changed();
      }
    } finally {
      _flushing = false;
    }
  }

  /// Bandeau touché : réessaie tout de suite.
  Future<void> retryNow() async {
    if (status.pending.isNotEmpty) return flush();
    try {
      await _request(() => _client.get(uri('/api/me'), headers: _headers));
    } catch (_) {}
  }

  /// Le serveur oublie un jeton qui ne sert plus ; sans réseau, il expirera de lui-même.
  Future<void> forget(String old) async {
    try {
      await _client.post(uri('/api/logout'), headers: {'Authorization': 'Bearer $old', 'Accept': 'application/json'}).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Déconnexion : les données de ce compte quittent l'appareil (les envois en attente restent).
  Future<void> clearCache() => storage.removeWhere((key) => key.startsWith(_cachePrefix));

  Future<void> _enqueue(PendingSend item) async {
    // Ajouté tout de suite : un envoi qui part pendant l'écriture ne revient pas dans la liste
    status.pending = [...status.pending, item];
    if (!await _savePending()) {
      status.pending = [
        for (final p in status.pending)
          if (p.id != item.id) p,
      ];
      throw ApiException(0, ["Pas de réseau, et plus assez de place sur l'appareil pour garder cet envoi."]);
    }
    status.changed();
    _scheduleRetry();
  }

  Future<bool> _savePending() => storage.write(_pendingKey, jsonEncode([for (final p in status.pending) p.toJson()]));

  Future<void> _replay(PendingSend item) async {
    final headers = {if (item.token != null) 'Authorization': 'Bearer ${item.token}', 'Accept': 'application/json'};
    if (item.method == 'UPLOAD') {
      final request = http.MultipartRequest('POST', uri(item.path))
        ..headers.addAll(headers)
        ..fields.addAll(item.fields);
      for (final (name, bytes, mimeType) in item.pages) {
        final type = mimeType.split('/');
        request.files.add(http.MultipartFile.fromBytes('pages[]', bytes, filename: name, contentType: MediaType(type[0], type.length > 1 ? type[1] : 'octet-stream')));
      }
      await _request(() async => http.Response.fromStream(await _client.send(request)), replay: true);
    } else {
      await _request(() => _client.post(uri(item.path), headers: {...headers, 'Content-Type': 'application/json'}, body: jsonEncode(item.body)), replay: true);
    }
  }

  /// Tant que le réseau manque ou que des envois attendent, réessaie toutes les 30 secondes.
  void _scheduleRetry() {
    _retry ??= Timer.periodic(const Duration(seconds: 30), (_) {
      if (status.online && status.pending.isEmpty) {
        _retry?.cancel();
        _retry = null;
        return;
      }
      unawaited(retryNow());
    });
  }

  static int _seq = 0;
  String _newId() => '${DateTime.now().microsecondsSinceEpoch}-${_seq++}';

  Map<String, String> get _headers => {...authHeaders, 'Content-Type': 'application/json', 'Accept': 'application/json'};

  /// [giveUp] : le réseau tarde, faut-il continuer comme sans internet ? Sinon on attend encore.
  Future<http.Response> _guard(Future<http.Response> Function() call, Future<bool> Function()? giveUp) async {
    try {
      final response = call();
      if (giveUp == null) return await response.timeout(const Duration(seconds: 45));
      try {
        return await response.timeout(_patience);
      } on TimeoutException {
        if (!await giveUp()) return await response.timeout(const Duration(seconds: 30));
        status.setOnline(false);
        _scheduleRetry();
        throw ApiException(0, ['Le serveur ne répond pas. Réessayez dans un instant.'], offline: true);
      }
    } on ApiException {
      rethrow;
    } on TimeoutException {
      // Le serveur a peut-être reçu la demande : on ne la rejoue pas automatiquement.
      throw ApiException(0, ['Le serveur ne répond pas. Réessayez dans un instant.']);
    } catch (_) {
      status.setOnline(false);
      _scheduleRetry();
      throw ApiException(0, ['Serveur injoignable. Vérifiez la connexion internet puis réessayez.'], offline: true);
    }
  }

  /// Envoie, vérifie la réponse, et note que le serveur répond (les envois en attente partent alors).
  Future<http.Response> _request(Future<http.Response> Function() call, {bool replay = false, bool reading = false, Future<bool> Function()? giveUp}) async {
    // Après un envoi, une lecture commencée avant ne vaut plus pour les suivantes
    if (!reading) _reading.clear();
    final http.Response response;
    try {
      response = await _guard(call, giveUp);
    } finally {
      if (!reading) _reading.clear();
    }
    status.setOnline(true);
    if (!replay && status.pending.isNotEmpty) unawaited(flush());
    _check(response, replay: replay);
    return response;
  }

  Future<dynamic> _send(Future<http.Response> Function() call, {Future<bool> Function()? giveUp}) async {
    final response = await _request(call, giveUp: giveUp);
    if (response.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  void _check(http.Response response, {bool replay = false}) {
    if (response.statusCode < 400) return;
    var messages = <String>[];
    var twoFactor = false;
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is Map) twoFactor = body['twoFactor'] == true;
      if (body is Map && body['errors'] is List) {
        messages = (body['errors'] as List).map((e) => e is Map ? '${e['message'] ?? e}' : '$e').toList();
      } else if (body is Map && body['error'] != null) {
        messages = ['${body['error']}'];
      }
    } catch (_) {}
    if (messages.isEmpty) {
      messages = [
        switch (response.statusCode) {
          401 => tr('Session expirée : reconnectez-vous.'),
          403 => tr('Accès refusé.'),
          404 => tr('Élément introuvable.'),
          429 => tr('Trop de tentatives : patientez quelques minutes.'),
          _ => tr('Erreur du serveur ({0}). Réessayez dans un instant.', [response.statusCode]),
        },
      ];
    }
    if (response.statusCode == 401 && token != null && !replay) onUnauthorized?.call();
    throw ApiException(response.statusCode, messages, twoFactor: twoFactor);
  }
}
