import 'package:material_ui/material_ui.dart';

/// Design tokens de Mhasbi : « le carnet du gérant de café ».
///
/// Toutes les couleurs, tailles, rayons, ombres et durées de l'application viennent d'ici.
/// Deux palettes : claire (page bleu très clair, cartes blanches, chiffres sur bleu et jaune pâles) et sombre.
/// Le safran est réservé au bouton principal et au point à regarder.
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
    required this.field,
    required this.sun,
    required this.sunInk,
    required this.sunLine,
    required this.rose,
    required this.roseInk,
    required this.roseLine,
    required this.burgundy,
    required this.pageLine,
    required this.night,
    required this.nightInk,
    required this.nightBar,
  });

  final Brightness brightness;

  /// Fond de page (bleu clair) et cartes (blanches). « surfaceAlt » : survol, zones douces, squelettes.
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

  /// Fond des champs de saisie, un cran plus clair que la carte.
  final Color field;

  /// Blocs « argent » et « achats » : blancs comme les autres en clair (la couleur vient des icônes et des graphiques), teintés en sombre.
  final Color sun;
  final Color sunInk;
  final Color sunLine;
  final Color rose;
  final Color roseInk;
  final Color roseLine;
  final Color burgundy;

  /// Trait posé directement sur la page (« border » ne se voit que dans une carte).
  final Color pageLine;

  /// Carte bleu nuit : son fond, son texte discret, ses barres ordinaires.
  final Color night;
  final Color nightInk;
  final Color nightBar;

  bool get isDark => brightness == Brightness.dark;

  /// Bleu de Mhasbi, le même dans les deux modes : page ouverte, espace choisi, choix en cours.
  static const blue = Color(0xFF2F55B8);
  static const blueMid = Color(0xFF5C84DE);
  static const yellow = Color(0xFFFFC432);
  static const onYellow = Color(0xFF17294A);

  /// Dégradé des blocs bleu nuit (gain, fiche d'un salarié).
  static const nightGradient = LinearGradient(begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd, colors: [Color(0xFF1F3A5F), Color(0xFF24479F)]);

  /// Menu de gauche.
  Color get menu => isDark ? const Color(0xFF171A22) : const Color(0xFFFFFFFF);
  Color get menuIcon => isDark ? const Color(0xFF9AA8C6) : const Color(0xFF7C8FB3);

  /// Barre blanche des espaces.
  Color get dock => isDark ? const Color(0xFF2A2F3B) : const Color(0xFFFFFFFF);
  Color get dockEdge => isDark ? const Color(0xFF3C4353) : const Color(0xFFC9D0DD);
  Color get dockInk => isDark ? const Color(0xFFC9D0DD) : const Color(0xFF46536B);

  static const light = Palette(
    brightness: Brightness.light,
    background: Color(0xFFEDF2FB),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFF1F5FD),
    border: Color(0xFFDCE5F4),
    borderStrong: Color(0xFF7F90B3),
    ink: Color(0xFF17294A),
    inkSecondary: Color(0xFF4A5B79),
    inkMuted: Color(0xFF4F607D),
    data: Color(0xFFB3C1DB),
    primary: Color(0xFF2F55B8),
    primaryHover: Color(0xFF24479F),
    primarySoft: Color(0xFFE1EAFC),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFFFFC432),
    accentSoft: Color(0xFFFFF0C7),
    accentInk: Color(0xFF704700),
    terracotta: Color(0xFF704700),
    terracottaSoft: Color(0xFFFFF0C7),
    terracottaInk: Color(0xFF704700),
    success: Color(0xFF2F55B8),
    successSoft: Color(0xFFE1EAFC),
    successInk: Color(0xFF2A4DA8),
    warning: Color(0xFF704700),
    warningSoft: Color(0xFFFFF0C7),
    warningInk: Color(0xFF704700),
    danger: Color(0xFFA3212F),
    dangerSoft: Color(0xFFF1D3D8),
    dangerInk: Color(0xFFA3212F),
    hero: Color(0xFF1F3A5F),
    sidebar: Color(0xFF1F3A5F),
    sidebarDeep: Color(0xFF182E4D),
    shadow: Color(0xFF17294A),
    field: Color(0xFFFFFFFF),
    sun: Color(0xFFFFFFFF),
    sunInk: Color(0xFF5A4308),
    sunLine: Color(0xFFDCE5F4),
    rose: Color(0xFFFFFFFF),
    roseInk: Color(0xFF632036),
    roseLine: Color(0xFFDCE5F4),
    burgundy: Color(0xFF7A1F3D),
    pageLine: Color(0xFFCDD8EC),
    night: Color(0xFF1F3A5F),
    nightInk: Color(0xFFD3DEF5),
    nightBar: Color(0xFF7FA3EC),
  );

  static const dark = Palette(
    brightness: Brightness.dark,
    background: Color(0xFF12141A),
    surface: Color(0xFF1A1D25),
    surfaceAlt: Color(0xFF20242E),
    border: Color(0xFF2C313D),
    borderStrong: Color(0xFF6F788B),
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
    field: Color(0xFF14171E),
    sun: Color(0xFF3A2E14),
    sunInk: Color(0xFFEBCB82),
    sunLine: Color(0xFF5C4A20),
    rose: Color(0xFF3A1D28),
    roseInk: Color(0xFFEBB4C5),
    roseLine: Color(0xFF5E3242),
    burgundy: Color(0xFF7A1F3D),
    pageLine: Color(0xFF3A4152),
    night: Color(0xFF1E2A4A),
    nightInk: Color(0xFFC5CFE6),
    nightBar: Color(0xFF6F86BE),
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
  static const field = 12.0;
  static const card = 16.0;
  static const hero = 18.0;
  static const pill = 999.0;

  /// Petites étiquettes et créneaux du planning.
  static const tag = 6.0;
}

/// Ombres douces (teintées de bleu nuit en clair).
abstract final class Shadows {
  /// Élévation des cartes blanches posées sur la page.
  static const card = 1.5;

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

/// Points de rupture : téléphone < 600, tablette 600–1023, ordinateur ≥ 1024 ; contenu sur toute la largeur, centré au-delà de 2200 px.
abstract final class Breakpoints {
  static const tablet = 600.0;
  static const desktop = 1024.0;
  static const content = 2200.0;
}

/// Police embarquée, la même que le site : Schibsted Grotesk partout, titres et chiffres compris.
abstract final class Fonts {
  static const display = 'SchibstedGrotesk';
  static const body = 'SchibstedGrotesk';
  static const fallback = ['IBMPlexSansArabic', 'NotoSansArabic'];

  /// Logo seulement.
  static const logo = 'Audiowide';
}

/// Échelle typographique : trois graisses (400, 500, 600), rien sous 13 px, chiffres à largeur fixe.
abstract final class TypeScale {
  static const _tabular = [FontFeature.tabularFigures()];

  /// Téléphone : chiffre principal et titre de page plus petits (réglé au-dessus de tous les écrans).
  static bool phone = false;

  /// Ordinateur : le bandeau est un bloc posé dans la page, avec une marge au-dessus.
  static bool desktop = false;

  static TextStyle _style(String family, double size, FontWeight weight, double height, {Color? color}) =>
      TextStyle(fontFamily: family, fontFamilyFallback: Fonts.fallback, fontSize: size, fontWeight: weight, height: height, letterSpacing: 0, color: color ?? Palette.current.ink);

  static TextStyle _title(double size, double line, {FontWeight weight = FontWeight.w600}) => _style(Fonts.display, size, weight, line / size);
  static TextStyle _text(double size, double line, {FontWeight weight = FontWeight.w400}) => _style(Fonts.body, size, weight, line / size);

  /// Chiffre principal : un seul par page.
  static TextStyle get display => (phone ? _title(36, 40) : _title(44, 48)).copyWith(fontFeatures: _tabular, letterSpacing: phone ? -0.9 : -1.1);

  /// Titre de page.
  static TextStyle get h1 => phone ? _title(26, 34) : _title(32, 40);

  /// Titre de section.
  static TextStyle get h2 => _title(22, 30);

  /// Titre d'un bloc dans une section.
  static TextStyle get h3 => _text(16, 24, weight: FontWeight.w600);

  static TextStyle get body => _text(16, 24);

  /// Tableaux et boutons.
  static TextStyle get table => _text(15, 22);

  /// Texte d'aide et étiquettes.
  static TextStyle get small => _text(13, 18).copyWith(color: Palette.current.inkSecondary);
  static TextStyle get label => _text(13, 18, weight: FontWeight.w500).copyWith(color: Palette.current.inkSecondary);

  /// Montants et quantités dans les lignes et tableaux.
  static TextStyle get number => _text(15, 22, weight: FontWeight.w500).copyWith(fontFeatures: _tabular);

  /// Chiffre secondaire.
  static TextStyle get kpi => _title(24, 30).copyWith(fontFeatures: _tabular, letterSpacing: -0.6);

  /// Tailles libres des écrans pas encore repris (étape 4) ; rien sous 13 px.
  static TextStyle bricolage(double size, {double weight = 650}) => _title(size < 13 ? 13 : size, (size < 13 ? 13 : size) * 1.2).copyWith(fontFeatures: _tabular);
  static TextStyle plex(double size, {FontWeight weight = FontWeight.w400}) => _text(size < 13 ? 13 : size, (size < 13 ? 13 : size) * 1.45, weight: weight.value > 600 ? FontWeight.w600 : weight);
}

/// Taille des textes selon la largeur de l'écran.
///
/// Les petits textes (12 px et moins) ne bougent pas, pour rester lisibles ; plus un texte est grand, plus il est
/// resserré. Le réglage de taille choisi dans le téléphone s'ajoute ensuite, jusqu'à [maxSystemScale].
class ScreenTextScaler extends TextScaler {
  const ScreenTextScaler({required this.tightness, this.system = TextScaler.noScaling});

  /// Réglage pour un écran de cette largeur.
  factory ScreenTextScaler.forWidth(double width, {TextScaler system = TextScaler.noScaling}) => ScreenTextScaler(
    tightness: tightnessFor(width),
    system: system.clamp(maxScaleFactor: maxSystemScale),
  );

  static const floor = 12.0;
  static const maxSystemScale = 1.3;

  /// Part gardée au-dessus de [floor] : 1 = taille d'origine.
  final double tightness;
  final TextScaler system;

  static const _steps = [(320.0, 0.45), (390.0, 0.5), (600.0, 0.65), (1440.0, 0.7), (1920.0, 1.0)];

  static double tightnessFor(double width) {
    if (width <= _steps.first.$1) return _steps.first.$2;
    for (var i = 1; i < _steps.length; i++) {
      final (from, low) = _steps[i - 1];
      final (to, high) = _steps[i];
      if (width <= to) return low + (high - low) * (width - from) / (to - from);
    }
    return _steps.last.$2;
  }

  @override
  double scale(double fontSize) => system.scale(fontSize <= floor ? fontSize : floor + (fontSize - floor) * tightness);

  @override
  @Deprecated('Exigé par TextScaler ; utiliser scale.')
  double get textScaleFactor => scale(16) / 16;

  @override
  bool operator ==(Object other) => other is ScreenTextScaler && other.tightness == tightness && other.system == system;

  @override
  int get hashCode => Object.hash(tightness, system);
}
