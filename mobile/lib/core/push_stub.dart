import 'api.dart';

/// Notifications push : seulement dans l'appli web (navigateur). Ailleurs : non disponibles.
enum PushState { unsupported, denied, off, on }

Future<PushState> pushState() async => PushState.unsupported;

Future<bool> enablePush(Api api) async => false;

Future<void> disablePush(Api api) async {}
