import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/i18n.dart';
import 'core/session.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'ui/widgets.dart';

void main() {
  final session = Session(Api(baseUrl: Api.defaultBaseUrl()))..restore();
  lang.restore();
  runApp(MhasbiApp(session: session));
}

class MhasbiApp extends StatelessWidget {
  const MhasbiApp({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => SessionScope(
    session: session,
    // Changer de langue reconstruit toute l'application (textes, sens de lecture)
    child: ListenableBuilder(
      listenable: lang,
      builder: (context, _) => MaterialApp(
        key: ValueKey(lang.code),
        title: 'Mhasbi',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        locale: lang.locale,
        supportedLocales: const [Locale('fr'), Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Bandeau hors ligne au-dessus de tous les écrans
        builder: (context, child) => OfflineBanner(api: session.api, child: child ?? const SizedBox()),
        home: const _Gate(),
      ),
    ),
  );
}

/// Écran de connexion ou application, selon la session.
class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    if (session.restoring) {
      return const Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SlowHint()]),
          ),
        ),
      );
    }
    // La clé force un état neuf (onglets, caches) à chaque connexion
    return session.signedIn ? HomeShell(key: ValueKey(session.me!.email)) : const LoginScreen();
  }
}
