import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/appearance.dart';
import 'core/fonts.dart';
import 'core/i18n.dart';
import 'core/session.dart';
import 'core/web_address.dart';
import 'screens/admin_screen.dart';
import 'screens/choose_password_screen.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  shrinkUnusedIconFonts();
  WebAddress.install();
  final session = Session(Api(baseUrl: Api.defaultBaseUrl()))..restore();
  appearance.restore();
  await lang.restore();
  if (lang.isArabic) {
    await loadArabicFonts();
  } else {
    WidgetsBinding.instance.addPostFrameCallback((_) => loadArabicFonts());
  }
  runApp(MhasbiApp(session: session));
}

class MhasbiApp extends StatelessWidget {
  const MhasbiApp({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => SessionScope(
    session: session,
    // Changer de langue ou d'apparence reconstruit toute l'application (textes, sens de lecture, couleurs)
    child: ListenableBuilder(
      listenable: Listenable.merge([lang, appearance]),
      builder: (context, _) => MaterialApp(
        key: ValueKey('${lang.code}-${appearance.isDark}'),
        title: 'Mhasbi',
        debugShowCheckedModeBanner: false,
        theme: (appearance..apply()).isDark ? null : buildTheme(),
        darkTheme: appearance.isDark ? buildTheme() : null,
        themeMode: appearance.isDark ? ThemeMode.dark : ThemeMode.light,
        locale: lang.locale,
        supportedLocales: const [Locale('fr'), Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Bandeau hors ligne au-dessus de tous les écrans
        builder: (context, child) {
          final media = MediaQuery.of(context);
          TypeScale.phone = media.size.width < Breakpoints.tablet;
          TypeScale.desktop = media.size.width >= Breakpoints.desktop;
          return MediaQuery(
            data: media.copyWith(textScaler: ScreenTextScaler.forWidth(media.size.width, system: media.textScaler)),
            child: OfflineBanner(api: session.api, child: child ?? const SizedBox()),
          );
        },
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
    if (!session.signedIn) return const LoginScreen();
    final me = session.me!;
    if (me.mustChangePassword) return const ChoosePasswordScreen();
    if (me.isAdmin) return const AdminScreen();
    return HomeShell(key: ValueKey(me.draftKey));
  }
}
