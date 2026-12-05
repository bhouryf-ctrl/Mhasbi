import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/session.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'ui/widgets.dart';

void main() {
  final session = Session(Api(baseUrl: Api.defaultBaseUrl()))..restore();
  runApp(MhasbiApp(session: session));
}

class MhasbiApp extends StatelessWidget {
  const MhasbiApp({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => SessionScope(
        session: session,
        child: MaterialApp(
          title: 'Mhasbi',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          locale: const Locale('fr'),
          supportedLocales: const [Locale('fr'), Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const _Gate(),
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
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    // La clé force un état neuf (onglets, caches) à chaque connexion
    return session.signedIn ? HomeShell(key: ValueKey(session.me!.email)) : const LoginScreen();
  }
}
