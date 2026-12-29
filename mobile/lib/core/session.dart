import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';
import 'format.dart' show dayEndsAt;
import 'i18n.dart';
import 'models.dart';
import 'trade.dart';

/// Connexion du gérant : jeton conservé dans le stockage sécurisé du téléphone.
class Session extends ChangeNotifier {
  Session(this.api, {FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage() {
    api.onUnauthorized = () => _clear();
  }

  static const _tokenKey = 'mhasbi_token';

  /// Compte tout juste créé sur cet appareil (son e-mail) : la présentation reste à montrer.
  static const welcomeKey = 'welcome_guide';

  final Api api;
  final FlutterSecureStorage _storage;

  Me? _me;
  Me? get me => _me;
  set me(Me? value) {
    _me = value;
    trade = Trade(value?.words ?? const {});
  }

  bool restoring = true;

  bool get signedIn => me != null;

  /// Au lancement : reprend la session enregistrée si le jeton est encore valable.
  /// Garde le jeton sur l'appareil. Sans stockage disponible (navigateur restreint),
  /// la session dure le temps de la visite.
  Future<void> _remember(String? token) async {
    try {
      token == null ? await _storage.delete(key: _tokenKey) : await _storage.write(key: _tokenKey, value: token);
    } catch (_) {}
  }

  Future<void> restore() async {
    unawaited(api.restorePending());
    try {
      final token = await _storage.read(key: _tokenKey);
      if (token != null) {
        api.token = token;
        // Le compte déjà connu sur cet appareil ouvre l'application tout de suite ; le serveur le vérifie juste après
        try {
          me = Me.fromJson(await Api.saved(() async => await api.get('/api/me') as Map<String, dynamic>));
          dayEndsAt = me!.dayEndsAt;
          restoring = false;
          notifyListeners();
        } catch (_) {
          me = null;
        }
        final known = Me.fromJson(await api.get('/api/me'));
        // Déconnecté ou reconnecté entre-temps : ne pas rouvrir l'ancienne session
        if (api.token != token) return;
        me = known;
        dayEndsAt = known.dayEndsAt;
      }
    } on ApiException catch (e) {
      // Compte connu et serveur en panne : on garde la session, comme sans internet. Jeton refusé : retour à la connexion
      if (me == null || e.status == 401) {
        api.token = null;
        me = null;
      }
    } catch (_) {
      api.token = null;
      me = null;
    }
    restoring = false;
    notifyListeners();
  }

  Future<void> login(String email, String password, {String? code}) async {
    final result = await api.post('/api/login', {'email': email.trim().toLowerCase(), 'password': password, 'code': ?code});
    api.token = result['token'] as String;
    await _remember(api.token);
    me = Me.fromJson(await api.get('/api/me'));
    dayEndsAt = me!.dayEndsAt;
    notifyListeners();
  }

  /// Inscription : crée l'établissement et ouvre directement la session.
  Future<void> register({required String name, required String businessType, required String email, required String password, String? firstName}) async {
    final first = firstName?.trim();
    final result = await api.post('/api/register', {
      'name': name.trim(),
      'businessType': businessType,
      'email': email.trim().toLowerCase(),
      'password': password,
      if (first != null && first.isNotEmpty) 'firstName': first,
    });
    api.token = result['token'] as String;
    await _remember(api.token);
    me = Me.fromJson(await api.get('/api/me'));
    await api.storage.write(welcomeKey, me!.email);
    dayEndsAt = me!.dayEndsAt;
    notifyListeners();
  }

  Future<void> refreshMe() async {
    me = Me.fromJson(await api.get('/api/me'));
    dayEndsAt = me!.dayEndsAt;
    notifyListeners();
  }

  /// Entre dans un autre établissement du même propriétaire ; [path] : /api/establishments (nouveau) ou …/{id}/enter.
  /// Le propriétaire reste dans le premier si le réseau manque en route.
  Future<void> enter(String path, [Object? body]) async {
    // Une vente gardée sur l'appareil appartient à cet établissement : elle part avant qu'on le quitte
    if (api.status.pending.isNotEmpty) throw ApiException(0, [tr('Des ventes attendent encore le réseau. Changez d\'établissement quand elles seront envoyées.')]);
    final result = await api.post(path, body) as Map<String, dynamic>;
    final previous = api.token;
    api.token = result['token'] as String;
    try {
      final next = Me.fromJson(await api.fresh('/api/me') as Map<String, dynamic>);
      await api.clearCache();
      await _remember(api.token);
      me = next;
      dayEndsAt = next.dayEndsAt;
    } catch (_) {
      api.token = previous;
      rethrow;
    }
    if (previous != null) unawaited(api.forget(previous));
    notifyListeners();
  }

  Future<void> logout() async {
    // Le serveur oublie ce jeton (sans réseau, il expirera de lui-même)
    if (api.token != null) {
      try {
        await api.post('/api/logout').timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    await _remember(null);
    _clear();
  }

  void _clear() {
    unawaited(api.clearCache());
    api.token = null;
    me = null;
    notifyListeners();
  }
}

/// Donne accès à la session dans tout l'arbre de widgets.
class SessionScope extends InheritedNotifier<Session> {
  const SessionScope({super.key, required Session session, required super.child}) : super(notifier: session);

  static Session of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SessionScope>()!.notifier!;

  static Api api(BuildContext context) => context.getInheritedWidgetOfExactType<SessionScope>()!.notifier!.api;
}
