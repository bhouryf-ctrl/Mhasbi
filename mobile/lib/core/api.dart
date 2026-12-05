import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'i18n.dart';

/// Erreur renvoyée par l'API : messages prêts à afficher au gérant.
class ApiException implements Exception {
  ApiException(this.status, this.raw) : messages = raw.map(trServer).toList();

  final int status;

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
  Api({required this.baseUrl, http.Client? client}) : _client = client ?? http.Client();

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

  /// Appelé quand le serveur refuse le jeton (expiré ou révoqué).
  VoidCallback? onUnauthorized;

  Uri uri(String path, [Map<String, String>? query]) {
    final u = Uri.parse('$baseUrl$path');
    return query == null ? u : u.replace(queryParameters: {...u.queryParameters, ...query});
  }

  Map<String, String> get authHeaders => {if (token != null) 'Authorization': 'Bearer $token'};

  Future<dynamic> get(String path, [Map<String, String>? query]) =>
      _send(() => _client.get(uri(path, query), headers: _headers));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(() => _client.post(uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> put(String path, Object body) =>
      _send(() => _client.put(uri(path), headers: _headers, body: jsonEncode(body)));

  Future<dynamic> patch(String path, Object body) =>
      _send(() => _client.patch(uri(path), headers: _headers, body: jsonEncode(body)));

  Future<dynamic> delete(String path) => _send(() => _client.delete(uri(path), headers: _headers));

  Future<Uint8List> bytes(String path, [Map<String, String>? query]) async {
    final response = await _guard(() => _client.get(uri(path, query), headers: authHeaders));
    _check(response);
    return response.bodyBytes;
  }

  /// Envoi multipart des pages d'un document (champ pages[]).
  Future<dynamic> upload(String path, List<UploadPage> pages, [Map<String, String> fields = const {}]) async {
    final request = http.MultipartRequest('POST', uri(path))
      ..headers.addAll({...authHeaders, 'Accept': 'application/json'})
      ..fields.addAll(fields);
    for (final page in pages) {
      final type = page.mimeType.split('/');
      request.files.add(http.MultipartFile.fromBytes('pages[]', page.bytes,
          filename: page.name, contentType: MediaType(type[0], type.length > 1 ? type[1] : 'octet-stream')));
    }
    return _send(() async => http.Response.fromStream(await _client.send(request)));
  }

  Map<String, String> get _headers =>
      {...authHeaders, 'Content-Type': 'application/json', 'Accept': 'application/json'};

  Future<http.Response> _guard(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(const Duration(seconds: 45));
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, ['Serveur injoignable. Vérifiez la connexion internet puis réessayez.']);
    }
  }

  Future<dynamic> _send(Future<http.Response> Function() call) async {
    final response = await _guard(call);
    _check(response);
    if (response.bodyBytes.isEmpty) return null;
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  void _check(http.Response response) {
    if (response.statusCode < 400) return;
    var messages = <String>[];
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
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
        }
      ];
    }
    if (response.statusCode == 401 && token != null) onUnauthorized?.call();
    throw ApiException(response.statusCode, messages);
  }
}
