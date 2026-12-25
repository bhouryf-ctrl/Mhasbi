import 'package:material_ui/material_ui.dart';

/// Design tokens de Mhasbi : « le carnet du gérant de café ».
///
/// Toutes les couleurs, tailles, rayons, ombres et durées de l'application viennent d'ici.
/// Deux palettes : claire (bleu nuit, blanc, gris) et sombre. Le safran est réservé au point à regarder :
/// un seul par carte ou par graphique.
/// La palette en cours est choisie au démarrage et à chaque changement d'apparence
/// (Réglages > Apparence, ou le réglage du téléphone).
@immutable
class Palette {
  const Palette({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.borderStrong,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.data,
    required this.primary,
    required this.primaryHover,
    required this.primarySoft,
    required this.onPrimary,
    required this.accent,
    required this.accentSoft,
    required this.accentInk,
    required this.terracotta,
    required this.terracottaSoft,
    required this.terracottaInk,
    required this.success,
    required this.successSoft,
    required this.successInk,
    required this.warning,
    required this.warningSoft,
    required this.warningInk,
    required this.danger,
    required this.dangerSoft,
    required this.dangerInk,
    required this.hero,
    required this.sidebar,
    required this.sidebarDeep,
    required this.shadow,
  });

  final Brightness brightness;

  /// Fond de page (gris très clair) et surfaces (cartes blanches).
  final Color background;
  final Color surface;
  final Color surfaceAlt;
  final Color border;

  /// Bordure des champs et boutons contour (un cran plus marquée).
  final Color borderStrong;

  /// Texte : principal, secondaire (jamais plus clair pour du texte), discret (légendes ≥ 13 px).
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;

  /// Gris des graphiques : tout ce qui n'est pas le point à regarder.
  final Color data;

  /// Bleu nuit d'identité : barre latérale, boutons principaux, titres.
  final Color primary;
  final Color primaryHover;
  final Color primarySoft;
  final Color onPrimary;

  /// Safran (accent). « Ink » : variante lisible en texte sur fond clair (contraste AA).
  /// « terracotta » garde son nom dans les écrans, mais sa couleur est maintenant l'ambre des points à surveiller.
  final Color accent;
  final Color accentSoft;
  final Color accentInk;
  final Color terracotta;
  final Color terracottaSoft;
  final Color terracottaInk;

  /// États : menthe, ambre, rouge.
  final Color success;
  final Color successSoft;
  final Color successInk;
  final Color warning;
  final Color warningSoft;
  final Color warningInk;
  final Color danger;
  final Color dangerSoft;
  final Color dangerInk;

  /// Fond des cartes héros et bandeaux sur lesquels le texte est blanc (bleu nuit dans les deux modes).
  final Color hero;

  /// Barre latérale (bleu nuit profond) et sa version plus foncée (survol, pied).
  final Color sidebar;
  final Color sidebarDeep;

  /// Teinte des ombres (bleu nuit en clair, noir en sombre).
  final Color shadow;

  bool get isDark => brightness == Brightness.dark;

  static const light = Palette(
    brightness: Brightness.light,
    background: Color(0xFFF5F6F8),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFEEF0F4),
    border: Color(0xFFE3E6EB),
    borderStrong: Color(0xFFC3C9D4),
    ink: Color(0xFF1A1F2B),
    inkSecondary: Color(0xFF555D6B),
    inkMuted: Color(0xFF676E7C),
    data: Color(0xFFAAB2C0),
    primary: Color(0xFF1D2B4F),
    primaryHover: Color(0xFF26386A),
    primarySoft: Color(0xFFE9EDF5),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFFDFA421),
    accentSoft: Color(0xFFFBEFD9),
    accentInk: Color(0xFF7A4E0A),
    terracotta: Color(0xFFB97A17),
    terracottaSoft: Color(0xFFFBEFD9),
    terracottaInk: Color(0xFF7A4E0A),
    success: Color(0xFF2E8B66),
    successSoft: Color(0xFFDFF1E8),
    successInk: Color(0xFF1E6B4C),
    warning: Color(0xFFC98A12),
    warningSoft: Color(0xFFFBEFD9),
    warningInk: Color(0xFF7A4E0A),
    danger: Color(0xFFC23B2E),
    dangerSoft: Color(0xFFF8E0DD),
    dangerInk: Color(0xFFA32F24),
    hero: Color(0xFF1D2B4F),
    sidebar: Color(0xFF17223F),
    sidebarDeep: Color(0xFF111A33),
    shadow: Color(0xFF17223F),
  );

  static const dark = Palette(
    brightness: Brightness.dark,
    background: Color(0xFF12141A),
    surface: Color(0xFF1A1D25),
    surfaceAlt: Color(0xFF20242E),
    border: Color(0xFF2C313D),
    borderStrong: Color(0xFF3A4050),
    ink: Color(0xFFEEF0F4),
    inkSecondary: Color(0xFFB3BAC6),
    inkMuted: Color(0xFF8F97A5),
    data: Color(0xFF5A6375),
    primary: Color(0xFF8FA6E0),
    primaryHover: Color(0xFFA8BAEA),
    primarySoft: Color(0xFF232C45),
    onPrimary: Color(0xFF10131B),
    accent: Color(0xFFF0B455),
    accentSoft: Color(0xFF3A2E1A),
    accentInk: Color(0xFFF0B455),
    terracotta: Color(0xFFE2AE45),
    terracottaSoft: Color(0xFF352A14),
    terracottaInk: Color(0xFFE2AE45),
    success: Color(0xFF4FBF92),
    successSoft: Color(0xFF173328),
    successInk: Color(0xFF4FBF92),
    warning: Color(0xFFE2AE45),
    warningSoft: Color(0xFF352A14),
    warningInk: Color(0xFFE2AE45),
    danger: Color(0xFFE86A5C),
    dangerSoft: Color(0xFF3A1E1B),
    dangerInk: Color(0xFFE86A5C),
    hero: Color(0xFF1E2A4A),
    sidebar: Color(0xFF0F172E),
    sidebarDeep: Color(0xFF0A1124),
    shadow: Color(0xFF000000),
  );

  /// Palette en cours (voir [Appearance]).
  static Palette current = light;
}

/// Espacements : grille de 4 / 8 px.
abstract final class Space {
  static const xxs = 4.0;
  static const xs = 8.0;
  static const s = 12.0;
  static const m = 16.0;
  static const l = 24.0;
  static const xl = 32.0;
  static const xxl = 48.0;
  static const xxxl = 64.0;
}

/// Rayons : champs et boutons, cartes, modales et cartes héros, pilules.
abstract final class Radii {
  static const field = 8.0;
  static const card = 14.0;
  static const hero = 20.0;
  static const pill = 999.0;
}

/// Ombres douces (teintées de bleu nuit en clair).
abstract final class Shadows {
  static Color _tint(double opacity) => Palette.current.shadow.withValues(alpha: Palette.current.isDark ? opacity * 3 : opacity);

  static List<BoxShadow> get sm => [BoxShadow(color: _tint(0.06), blurRadius: 2, offset: const Offset(0, 1))];
  static List<BoxShadow> get md => [BoxShadow(color: _tint(0.08), blurRadius: 16, offset: const Offset(0, 4))];
  static List<BoxShadow> get lg => [BoxShadow(color: _tint(0.12), blurRadius: 32, offset: const Offset(0, 12))];
}

/// Mouvement : survol, ouverture, transition de page ; courbe « ease-out » douce.
abstract final class Motion {
  static const hover = Duration(milliseconds: 120);
  static const open = Duration(milliseconds: 200);
  static const page = Duration(milliseconds: 320);
  static const count = Duration(milliseconds: 520);
  static const curve = Cubic(0.2, 0.8, 0.2, 1);

  /// « Réduire les animations » demandé par le système.
  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// Durée réelle : nulle quand les animations sont réduites.
  static Duration of(BuildContext context, Duration d) => reduced(context) ? Duration.zero : d;
}

/// Points de rupture : téléphone < 600, tablette 600–1023, ordinateur ≥ 1024 ; contenu centré sur 1200 px au plus.
abstract final class Breakpoints {
  static const tablet = 600.0;
  static const desktop = 1024.0;
  static const content = 1200.0;
}

/// Polices : IBM Plex Sans partout (titres et gros chiffres en gras),
/// IBM Plex Sans Arabic (arabe, appliquée d'office aux lettres arabes).
abstract final class Fonts {
  static const display = 'IBMPlexSans';
  static const body = 'IBMPlexSans';
  static const fallback = ['IBMPlexSansArabic', 'NotoSansArabic'];
}

/// Échelle typographique. Les chiffres sont tabulaires partout où ils comptent (montants, quantités).
abstract final class TypeScale {
  static const _tabular = [FontFeature.tabularFigures()];

  static TextStyle _bricolage(double size, double weight, double height) => TextStyle(
    fontFamily: Fonts.display,
    fontFamilyFallback: Fonts.fallback,
    fontSize: size,
    fontWeight: weight >= 650 ? FontWeight.w700 : FontWeight.w600,
    height: height,
    color: Palette.current.ink,
  );

  static TextStyle _plex(double size, FontWeight weight, double height) =>
      TextStyle(fontFamily: Fonts.body, fontFamilyFallback: Fonts.fallback, fontSize: size, fontWeight: weight, height: height, color: Palette.current.ink);

  /// Montant principal d'un écran.
  static TextStyle get display => _bricolage(40, 700, 1.1).copyWith(fontFeatures: _tabular, letterSpacing: -0.5);

  /// Titre de page.
  static TextStyle get h1 => _bricolage(28, 650, 1.2).copyWith(color: Palette.current.isDark ? Palette.current.ink : Palette.current.primary, letterSpacing: -0.2);

  /// Titre de section.
  static TextStyle get h2 => _bricolage(20, 600, 1.3).copyWith(color: Palette.current.isDark ? Palette.current.ink : Palette.current.primary);

  /// Titre de carte.
  static TextStyle get h3 => _plex(16, FontWeight.w600, 1.4);

  static TextStyle get body => _plex(15, FontWeight.w400, 1.55);
  static TextStyle get small => _plex(13, FontWeight.w400, 1.45).copyWith(color: Palette.current.inkSecondary);

  /// Étiquettes et en-têtes de tableau : petites capitales espacées.
  static TextStyle get label => _plex(12, FontWeight.w600, 1.3).copyWith(color: Palette.current.inkSecondary, letterSpacing: 0.5);

  /// Chiffres tabulaires (montants, quantités) dans le texte courant.
  static TextStyle get number => _plex(15, FontWeight.w600, 1.3).copyWith(fontFeatures: _tabular);

  /// Gros chiffre de carte (KPI).
  static TextStyle get kpi => _bricolage(30, 700, 1.1).copyWith(fontFeatures: _tabular, letterSpacing: -0.3);

  static TextStyle bricolage(double size, {double weight = 650}) => _bricolage(size, weight, 1.15).copyWith(fontFeatures: _tabular);
  static TextStyle plex(double size, {FontWeight weight = FontWeight.w400}) => _plex(size, weight, 1.45);
}
