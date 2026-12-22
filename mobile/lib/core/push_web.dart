import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'api.dart';

/// Notifications push du navigateur (Web Push) : demandes de l'équipe reçues…
enum PushState { unsupported, denied, off, on }

bool get _supported => web.window.navigator.has('serviceWorker') && web.window.has('PushManager') && web.window.has('Notification');

extension on JSObject {
  bool has(String name) => hasProperty(name.toJS).toDart;
}

Future<web.ServiceWorkerRegistration?> _registration() async {
  try {
    final container = web.window.navigator.serviceWorker;
    final existing = await container.getRegistration().toDart;
    if (existing == null) await container.register('push-sw.js'.toJS).toDart;
    return await container.ready.toDart;
  } catch (_) {
    return null;
  }
}

Future<PushState> pushState() async {
  if (!_supported) return PushState.unsupported;
  if (web.Notification.permission == 'denied') return PushState.denied;
  final registration = await _registration();
  if (registration == null) return PushState.unsupported;
  final subscription = await registration.pushManager.getSubscription().toDart;
  return subscription != null && web.Notification.permission == 'granted' ? PushState.on : PushState.off;
}

String _b64(JSArrayBuffer? buffer) => buffer == null ? '' : base64Url.encode(buffer.toDart.asUint8List()).replaceAll('=', '');

Uint8List _unb64(String text) => base64Url.decode(text.padRight((text.length + 3) ~/ 4 * 4, '='));

/// Demande l'accord du navigateur, abonne ce navigateur et l'enregistre sur le serveur. Vrai si c'est fait.
Future<bool> enablePush(Api api) async {
  if (!_supported) return false;
  final server = await api.get('/api/push') as Map<String, dynamic>;
  if (server['enabled'] != true) return false;
  final permission = (await web.Notification.requestPermission().toDart).toDart;
  if (permission != 'granted') return false;
  final registration = await _registration();
  if (registration == null) return false;
  var subscription = await registration.pushManager.getSubscription().toDart;
  subscription ??= await registration.pushManager.subscribe(web.PushSubscriptionOptionsInit(userVisibleOnly: true, applicationServerKey: _unb64(server['publicKey'] as String).toJS)).toDart;
  await api.post('/api/push', {
    'endpoint': subscription.endpoint,
    'keys': {'p256dh': _b64(subscription.getKey('p256dh')), 'auth': _b64(subscription.getKey('auth'))},
  });
  return true;
}

/// Ne plus recevoir de notifications sur ce navigateur.
Future<void> disablePush(Api api) async {
  final registration = await _registration();
  final subscription = await registration?.pushManager.getSubscription().toDart;
  if (subscription == null) return;
  await api.delete('/api/push', {'endpoint': subscription.endpoint});
  await subscription.unsubscribe().toDart;
}
