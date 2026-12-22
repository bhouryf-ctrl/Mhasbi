import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

/// Adresse de chaque page dans le navigateur : /app/stock, /app/pourboires…
/// On peut ainsi garder une page en favori, la recharger, l'envoyer par lien,
/// et les boutons « précédent / suivant » du navigateur changent de page.
class WebAddress extends WidgetsBindingObserver {
  WebAddress._();

  static final instance = WebAddress._();

  /// Page demandée dans l'adresse au démarrage (null : l'accueil). Lue une seule fois.
  static String? _initial;

  /// Page affichée, telle qu'elle figure dans l'adresse
  static String? _shown;

  /// Ouvre une page à la demande du navigateur (précédent / suivant)
  static Future<void> Function(String id)? onOpen;

  /// À appeler avant runApp : adresses avec des « / » (sans #) et écoute du navigateur.
  static void install() {
    usePathUrlStrategy();
    WidgetsFlutterBinding.ensureInitialized();
    _initial = _idOf(WidgetsBinding.instance.platformDispatcher.defaultRouteName);
    // Le Navigator remet l'adresse à « / » au démarrage
    _shown = null;
    // Enregistré avant l'application : les changements d'adresse arrivent ici, pas au Navigator
    WidgetsBinding.instance.addObserver(instance);
  }

  static String? _idOf(String path) {
    final p = Uri.parse(path).path.replaceAll(RegExp(r'^/+|/+$'), '');
    if (p.isEmpty || p == 'home') return null;
    return p.replaceAll('-', '_');
  }

  /// Une entrée d'historique par page : « précédent » revient à la page d'avant.
  /// À appeler une fois l'application affichée : le Navigator choisit sinon un historique à une seule entrée.
  static void useHistory() {
    if (kIsWeb) SystemNavigator.selectMultiEntryHistory();
  }

  /// Page à ouvrir au démarrage, une seule fois (ensuite null).
  static String? takeInitial() {
    final id = _initial;
    _initial = null;
    return id;
  }

  /// Met l'adresse à jour quand une page s'ouvre (nouvelle entrée dans l'historique du navigateur).
  static void show(String? id) {
    final next = id == null || id == 'home' ? null : id;
    if (!kIsWeb || next == _shown) return;
    _shown = next;
    final uri = Uri.base;
    SystemNavigator.routeInformationUpdated(
      uri: Uri(path: next == null ? '/' : '/${next.replaceAll('_', '-')}', queryParameters: uri.queryParameters.isEmpty ? null : uri.queryParameters),
    );
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final id = _idOf(routeInformation.uri.path);
    _shown = id;
    final open = onOpen;
    if (open != null) await open(id ?? 'home');
    return true;
  }
}
