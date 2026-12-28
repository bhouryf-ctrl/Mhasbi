/// Mode hors ligne : dernières réponses gardées sur l'appareil et envois en attente.
///
/// Sans réseau, les écrans affichent les dernières données reçues, et les photos de
/// documents, les charges, les pertes et les commandes des tables sont gardées sur le téléphone puis envoyées
/// dès que le serveur répond de nouveau.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stockage clé → texte de l'appareil.
abstract class OfflineStorage {
  Future<String?> read(String key);

  /// null efface la clé. Renvoie false si l'appareil manque de place.
  Future<bool> write(String key, String? value);

  Future<void> removeWhere(bool Function(String key) test);
}

class PrefsStorage implements OfflineStorage {
  Future<SharedPreferences>? _prefs;

  Future<SharedPreferences> get _p => _prefs ??= SharedPreferences.getInstance();

  @override
  Future<String?> read(String key) async {
    try {
      return (await _p).getString(key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> write(String key, String? value) async {
    try {
      final p = await _p;
      return value == null ? await p.remove(key) : await p.setString(key, value);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> removeWhere(bool Function(String key) test) async {
    try {
      final p = await _p;
      for (final key in p.getKeys().where(test).toList()) {
        await p.remove(key);
      }
    } catch (_) {}
  }
}

/// Stockage en mémoire (tests, navigateur sans stockage).
class MemoryStorage implements OfflineStorage {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<bool> write(String key, String? value) async {
    value == null ? values.remove(key) : values[key] = value;
    return true;
  }

  @override
  Future<void> removeWhere(bool Function(String key) test) async => values.removeWhere((k, _) => test(k));
}

/// Un envoi gardé sur l'appareil en attendant le réseau.
class PendingSend {
  PendingSend({required this.id, required this.method, required this.path, required this.label, this.token, this.body, this.fields = const {}, this.pages = const [], this.group, this.local, DateTime? at}) : at = at ?? DateTime.now();

  PendingSend.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      method = j['method'] as String,
      path = j['path'] as String,
      label = j['label'] as String,
      token = j['token'] as String?,
      body = j['body'],
      group = j['group'] as String?,
      local = (j['local'] as Map?)?.cast<String, dynamic>(),
      at = DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.now(),
      tries = j['tries'] as int? ?? 0,
      fields = (j['fields'] as Map? ?? const {}).cast<String, String>(),
      pages = [for (final p in (j['pages'] as List? ?? const [])) (p['name'] as String, base64Decode(p['data'] as String), p['type'] as String)];

  final String id;

  /// POST (JSON) ou UPLOAD (pages en multipart).
  final String method;
  final String path;

  /// Ce que voit l'utilisateur : « Facture (2 photos) », « Charge : Gaz »…
  final String label;

  /// Jeton du compte qui a fait la saisie : l'envoi part sur ce compte, même après un changement d'utilisateur.
  final String? token;
  final Object? body;
  final Map<String, String> fields;
  final List<(String, Uint8List, String)> pages;

  /// Envois qui se suivent (une table) : un nouveau attend que les précédents soient partis.
  final String? group;

  /// Ce que les écrans montrent en attendant.
  final Map<String, dynamic>? local;
  final DateTime at;

  /// Erreurs du serveur déjà reçues pour cet envoi.
  int tries = 0;

  Map<String, dynamic> toJson() => {
    'id': id,
    'method': method,
    'path': path,
    'label': label,
    'token': token,
    'body': body,
    'fields': fields,
    'group': ?group,
    'local': ?local,
    'at': at.toIso8601String(),
    if (tries > 0) 'tries': tries,
    'pages': [
      for (final (name, bytes, type) in pages) {'name': name, 'data': base64Encode(bytes), 'type': type},
    ],
  };
}

/// État du réseau et des envois en attente, affiché dans le bandeau.
class OfflineStatus extends ChangeNotifier {
  /// Faux quand le serveur n'a pas répondu à la dernière demande.
  bool online = true;

  /// Envois gardés sur l'appareil.
  List<PendingSend> pending = [];

  /// Envois refusés par le serveur au retour du réseau : « libellé : raison ».
  List<String> rejected = [];

  /// Date de la dernière réponse affichée depuis l'appareil.
  DateTime? servedFromCacheAt;

  void setOnline(bool value) {
    if (online == value) return;
    online = value;
    if (value) servedFromCacheAt = null;
    notifyListeners();
  }

  /// Prévenu quand l'utilisateur a lu les refus : ils quittent l'appareil.
  VoidCallback? onDismiss;

  void dismissRejected() {
    rejected = [];
    onDismiss?.call();
    notifyListeners();
  }

  void changed() => notifyListeners();
}
