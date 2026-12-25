import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/appearance.dart';
import '../core/format.dart';

import 'kit.dart';
import 'tokens.dart';

export 'hero.dart';
export 'kit.dart';
export 'tokens.dart';
export 'layout.dart';

/// Couleurs de l'application, lues dans la palette en cours (claire ou sombre, voir tokens.dart).
/// Les anciens noms restent pour les écrans ; ils pointent vers les tokens.
abstract final class AppColors {
  static Palette get _p => Palette.current;

  static Color get bg => _p.background;
  static Color get card => _p.surface;
  static Color get surfaceAlt => _p.surfaceAlt;
  static Color get line => _p.border;
  static Color get lineStrong => _p.borderStrong;
  static Color get text => _p.ink;
  static Color get muted => _p.inkSecondary;
  static Color get faint => _p.inkMuted;

  /// Information, liens : bleu nuit.
  static Color get accent => _p.isDark ? _p.primary : _p.primaryHover;
  static Color get accentSoft => _p.primarySoft;
  static Color get warn => _p.warningInk;
  static Color get warnSoft => _p.warningSoft;
  static Color get danger => _p.dangerInk;
  static Color get dangerSoft => _p.dangerSoft;
  static Color get ok => _p.successInk;
  static Color get okSoft => _p.successSoft;
  static Color get terracotta => _p.terracottaInk;
  static Color get terracottaSoft => _p.terracottaSoft;

  /// Bleu nuit d'identité (titres, boutons principaux) et texte posé dessus.
  static Color get navy => _p.primary;
  static Color get navySoft => _p.primaryHover;
  static Color get onNavy => _p.onPrimary;

  /// Fond bleu nuit des cartes héros et bandeaux à texte blanc (dans les deux modes).
  static Color get hero => _p.hero;
  static Color get slate => _p.sidebar;
  static Color get slateDark => _p.sidebarDeep;

  /// Safran : accent et sa version lisible en texte.
  static Color get gold => _p.accent;
  static Color get goldSoft => _p.accentSoft;
  static Color get goldDark => _p.accentInk;

  /// Couleurs des graphiques.
  static Color get gaugeGreen => _p.success;
  static Color get gaugeBlue => _p.primary;
  static Color get gaugeRed => _p.danger;
  static Color get gaugeOrange => _p.accent;
  static Color get gaugeTrack => _p.border;
}

/// Styles de texte nommés (voir TypeScale dans tokens.dart).
abstract final class AppText {
  static TextStyle get display => TypeScale.display;
  static TextStyle get h1 => TypeScale.h1;
  static TextStyle get h2 => TypeScale.h2;
  static TextStyle get h3 => TypeScale.h3;
  static TextStyle get p => TypeScale.body;
  static TextStyle get small => TypeScale.small;
  static TextStyle get label => TypeScale.label;
  static TextStyle get number => TypeScale.number;
}

TextStyle get _headline => TypeScale.h2;
TextStyle _ui(double size, FontWeight weight) => TypeScale.plex(size, weight: weight).copyWith(color: null);
TextStyle _title(double size) => TypeScale.bricolage(size, weight: 620).copyWith(fontFeatures: const []);

ThemeData buildTheme() {
  final p = Palette.current;
  final scheme = ColorScheme(
    brightness: p.brightness,
    primary: p.primary,
    onPrimary: p.onPrimary,
    primaryContainer: p.primarySoft,
    onPrimaryContainer: p.ink,
    secondary: p.accent,
    onSecondary: const Color(0xFF1F1B16),
    secondaryContainer: p.accentSoft,
    onSecondaryContainer: p.ink,
    tertiary: p.terracotta,
    onTertiary: Colors.white,
    error: p.danger,
    onError: Colors.white,
    errorContainer: p.dangerSoft,
    onErrorContainer: p.dangerInk,
    surface: p.surface,
    onSurface: p.ink,
    onSurfaceVariant: p.inkSecondary,
    surfaceContainerLowest: p.surface,
    surfaceContainerLow: p.surfaceAlt,
    surfaceContainer: p.surfaceAlt,
    surfaceContainerHigh: p.surfaceAlt,
    surfaceContainerHighest: p.border,
    outline: p.borderStrong,
    outlineVariant: p.border,
    shadow: p.shadow,
    inverseSurface: p.isDark ? p.ink : p.sidebar,
    onInverseSurface: p.isDark ? p.background : Colors.white,
    surfaceTint: Colors.transparent,
  );
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(Radii.field),
    borderSide: BorderSide(color: color, width: width),
  );
  final box = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field));
  final pressed = WidgetStateProperty.resolveWith<double?>((s) => s.contains(WidgetState.pressed) ? 0 : 0);
  return ThemeData(
    brightness: p.brightness,
    colorScheme: scheme,
    // Polices embarquées dans l'application (voir Fonts dans tokens.dart)
    fontFamily: Fonts.body,
    fontFamilyFallback: Fonts.fallback,
    textTheme: TextTheme(
      displayLarge: _title(48),
      displayMedium: _title(40),
      displaySmall: _title(32),
      headlineLarge: _title(28),
      headlineMedium: _title(26),
      headlineSmall: _title(22),
      titleLarge: _title(20),
      titleMedium: _ui(16, FontWeight.w600),
      titleSmall: _ui(14, FontWeight.w600),
      bodyLarge: _ui(16, FontWeight.w400),
      bodyMedium: _ui(16, FontWeight.w400),
      bodySmall: _ui(13, FontWeight.w400),
      labelLarge: _ui(15, FontWeight.w500),
      labelMedium: _ui(13, FontWeight.w600),
      labelSmall: _ui(13, FontWeight.w500),
    ).apply(bodyColor: p.ink, displayColor: p.ink),
    scaffoldBackgroundColor: p.background,
    canvasColor: p.background,
    splashFactory: InkSparkle.splashFactory,
    hoverColor: p.ink.withValues(alpha: 0.04),
    focusColor: p.primary.withValues(alpha: 0.12),
    pageTransitionsTheme: PageTransitionsTheme(builders: {for (final t in TargetPlatform.values) t: SoftPageTransitions()}),
    appBarTheme: AppBarTheme(
      backgroundColor: p.background,
      surfaceTintColor: Colors.transparent,
      foregroundColor: p.isDark ? p.ink : p.primary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 64,
      shape: Border(bottom: BorderSide(color: p.border)),
      titleTextStyle: TypeScale.bricolage(22, weight: 650).copyWith(color: p.isDark ? p.ink : p.primary, fontFeatures: const []),
      iconTheme: IconThemeData(color: p.isDark ? p.ink : p.primary, size: 24, weight: 400, opticalSize: 24),
    ),
    iconTheme: IconThemeData(color: p.inkSecondary, size: 20, weight: 400, fill: 0, opticalSize: 24, grade: 0),
    cardTheme: CardThemeData(
      color: p.surface,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: Space.s),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: p.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      border: border(p.borderStrong),
      enabledBorder: border(p.borderStrong),
      focusedBorder: border(p.primary, 2),
      errorBorder: border(p.danger),
      focusedErrorBorder: border(p.danger, 2),
      labelStyle: _ui(15, FontWeight.w400).copyWith(color: p.inkSecondary),
      floatingLabelStyle: _ui(14, FontWeight.w600).copyWith(color: p.isDark ? p.primary : p.primary),
      helperStyle: _ui(13, FontWeight.w400).copyWith(color: p.inkSecondary),
      hintStyle: _ui(15, FontWeight.w400).copyWith(color: p.inkMuted),
      floatingLabelBehavior: FloatingLabelBehavior.always,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.primary,
        foregroundColor: p.onPrimary,
        disabledBackgroundColor: p.border,
        disabledForegroundColor: p.inkSecondary,
        minimumSize: const Size(64, 44),
        padding: const EdgeInsets.symmetric(horizontal: Space.l),
        textStyle: _ui(15, FontWeight.w500),
        shape: box,
      ).copyWith(elevation: pressed, overlayColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.08))),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(elevation: 0, minimumSize: const Size(64, 44), shape: box, textStyle: _ui(15, FontWeight.w500)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.isDark ? p.ink : p.primary,
        backgroundColor: p.surface,
        minimumSize: const Size(64, 44),
        padding: const EdgeInsets.symmetric(horizontal: Space.m),
        textStyle: _ui(15, FontWeight.w500),
        shape: box,
        side: BorderSide(color: p.borderStrong),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.isDark ? p.primary : p.primaryHover, minimumSize: const Size(44, 44), textStyle: _ui(15, FontWeight.w500), shape: box),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(minimumSize: const Size(44, 44))),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.primary,
      foregroundColor: p.onPrimary,
      elevation: 3,
      highlightElevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card)),
      extendedTextStyle: _ui(15, FontWeight.w600),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(box),
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        textStyle: WidgetStatePropertyAll(_ui(15, FontWeight.w500)),
        side: WidgetStatePropertyAll(BorderSide(color: p.borderStrong)),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.primary : p.surface),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onPrimary : (p.isDark ? p.ink : p.primary)),
        iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onPrimary : (p.isDark ? p.ink : p.primary)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.s, vertical: 10)),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: p.isDark ? p.ink : p.primary,
      unselectedLabelColor: p.inkSecondary,
      labelStyle: _ui(15, FontWeight.w600),
      unselectedLabelStyle: _ui(15, FontWeight.w500),
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: p.border,
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(color: p.accent, width: 3),
        borderRadius: BorderRadius.circular(2),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.pill),
        side: BorderSide(color: p.borderStrong),
      ),
      labelStyle: _ui(14, FontWeight.w600).copyWith(color: p.isDark ? p.ink : p.primary),
      selectedColor: p.primarySoft,
      checkmarkColor: p.isDark ? p.ink : p.primary,
      backgroundColor: p.surface,
      side: BorderSide(color: p.borderStrong),
      padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: 6),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.primarySoft,
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
      elevation: 0,
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(size: 24, color: s.contains(WidgetState.selected) ? (p.isDark ? p.accent : p.primary) : p.inkSecondary)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => _ui(13, s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w400).copyWith(color: s.contains(WidgetState.selected) ? (p.isDark ? p.ink : p.primary) : p.inkSecondary)),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: p.sidebar,
      indicatorColor: p.primarySoft,
      selectedIconTheme: IconThemeData(color: p.primary),
      unselectedIconTheme: const IconThemeData(color: Color(0xCCFFFFFF)),
      selectedLabelTextStyle: _ui(14, FontWeight.w600).copyWith(color: Colors.white),
      unselectedLabelTextStyle: _ui(14, FontWeight.w500).copyWith(color: const Color(0xDDFFFFFF)),
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.pill)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.hero)),
      titleTextStyle: _title(22).copyWith(color: p.isDark ? p.ink : p.primary),
      contentTextStyle: _ui(15, FontWeight.w400).copyWith(color: p.ink),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: p.surface, surfaceTintColor: Colors.transparent, shape: const RoundedRectangleBorder()),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: p.borderStrong,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.hero))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.isDark ? p.surfaceAlt : p.sidebar,
      contentTextStyle: _ui(15, FontWeight.w500).copyWith(color: p.isDark ? p.ink : Colors.white),
      actionTextColor: p.accent,
      behavior: SnackBarBehavior.floating,
      elevation: 4,
      insetPadding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: p.isDark ? p.surfaceAlt : p.sidebar, borderRadius: BorderRadius.circular(Radii.field)),
      textStyle: _ui(13, FontWeight.w500).copyWith(color: p.isDark ? p.ink : Colors.white),
      waitDuration: const Duration(milliseconds: 400),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.isDark ? p.ink : p.primary,
      textColor: p.ink,
      minVerticalPadding: Space.s,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: const Border(),
      collapsedShape: const Border(),
      iconColor: p.inkSecondary,
      collapsedIconColor: p.inkSecondary,
      expansionAnimationStyle: AnimationStyle(duration: Motion.open, curve: Motion.curve),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onPrimary : p.inkSecondary),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.success : p.border),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.success : p.borderStrong),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.primary : null),
      checkColor: WidgetStatePropertyAll(p.onPrimary),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.primary : p.inkSecondary)),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent, linearTrackColor: p.border, circularTrackColor: p.border),
    dividerTheme: DividerThemeData(color: p.border, space: 1, thickness: 1),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: p.border),
      ),
      textStyle: _ui(15, FontWeight.w400).copyWith(color: p.ink),
    ),
    datePickerTheme: DatePickerThemeData(backgroundColor: p.surface, surfaceTintColor: Colors.transparent),
    scrollbarTheme: ScrollbarThemeData(thumbColor: WidgetStatePropertyAll(p.borderStrong), radius: const Radius.circular(Radii.pill)),
  );
}

/// Transition entre pages : fondu + léger glissement (8 px), 320 ms ; immédiate si les animations sont réduites.
class SoftPageTransitions extends PageTransitionsBuilder {
  const SoftPageTransitions();

  @override
  Duration get transitionDuration => Motion.page;

  @override
  Duration get reverseTransitionDuration => Motion.open;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    if (Motion.reduced(context)) return child;
    final curved = CurvedAnimation(parent: animation, curve: Motion.curve, reverseCurve: Curves.easeIn);
    final dir = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
    return FadeTransition(
      opacity: curved,
      child: AnimatedBuilder(
        animation: curved,
        builder: (context, child) => Transform.translate(offset: Offset(8 * dir * (1 - curved.value), 0), child: child),
        child: child,
      ),
    );
  }
}

void showError(BuildContext context, Object error) {
  final message = error is ApiException ? error.toString() : tr('Une erreur est survenue. Réessayez.');
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), backgroundColor: Palette.current.danger, behavior: SnackBarBehavior.floating));
}

/// Saisie gardée sur l'appareil faute de réseau.
void showSavedOffline(BuildContext context) => showDone(context, tr('Pas de réseau : enregistré sur le téléphone, envoyé automatiquement au retour du réseau.'));

/// Message de confirmation en bas de l'écran, avec « Annuler » quand c'est possible.
void showDone(BuildContext context, String message, {VoidCallback? onUndo}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        action: onUndo == null ? null : SnackBarAction(label: tr('Annuler'), onPressed: onUndo),
      ),
    );
}

/// Après une validation qui a fait passer des produits sous zéro : prévient le gérant, sans bloquer.
Future<void> showStockWarnings(BuildContext context, Object? warnings) async {
  final list = (warnings as List?)?.cast<String>() ?? const [];
  if (list.isEmpty || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(Symbols.warning_amber_rounded, color: AppColors.warn),
      title: Text(tr('Stock insuffisant')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final w in list) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(trServer(w)))],
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Compris')))],
    ),
  );
}

/// Charge des données et gère attente, erreur et actualisation par glissement.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder, this.skeleton});

  /// Squelette à la forme de l'écran pendant le premier chargement (sinon le squelette standard).
  final Widget? skeleton;
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;

  @override
  State<Loader<T>> createState() => LoaderState<T>();
}

class LoaderState<T> extends State<Loader<T>> {
  T? _data;
  T? get data => _data;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    setState(() => _loading = _data == null);
    try {
      final data = await widget.load();
      if (mounted) setState(() => (_data = data, _error = null, _loading = false));
    } catch (e) {
      if (mounted) setState(() => (_error = e, _loading = false));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return widget.skeleton ?? const PageSkeleton();
    if (_data == null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(Space.l),
            child: EmptyState(
              art: EmptyArt.cup,
              title: _error is ApiException ? '$_error' : tr('Impossible de charger les données.'),
              message: tr('Vérifiez la connexion, puis réessayez.'),
              action: tr('Réessayer'),
              onAction: reload,
            ),
          ),
        ),
      );
    }
    return RefreshIndicator(onRefresh: reload, child: widget.builder(context, _data as T, reload));
  }
}

/// Liste défilante standard des écrans (marges, place pour la barre du bas).
/// Écran large (ordinateur, tablette en paysage) : menu latéral, colonnes et tableaux.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;

/// Largeur de lecture maximale sur grand écran.
const double maxContentWidth = Breakpoints.content;

/// Marge latérale qui centre le contenu dans [maxContentWidth].
double sideMargin(double width, {double max = maxContentWidth}) => width > max + 2 * Space.l ? (width - max) / 2 : (width >= Breakpoints.tablet ? Space.l : Space.m);

class ScreenList extends StatelessWidget {
  const ScreenList({super.key, required this.children, this.bottom = 24, this.maxWidth = maxContentWidth});

  final List<Widget> children;
  final double bottom;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final side = sideMargin(box.maxWidth, max: maxWidth);
      // Tout est gardé construit : en remontant, rien ne se recharge et la page ne saute plus
      // (une ListView défait ce qui sort de l'écran, puis le reconstruit et recharge ses données).
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(side, Space.l, side, bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
    },
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, Space.l, 2, Space.s),
    child: Row(
      children: [
        Expanded(
          child: Semantics(header: true, child: Text(text, style: _headline)),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Barre de période (jour, semaine, mois) : une pilule centrée, flèches dans des ronds.
class PeriodBar extends StatelessWidget {
  const PeriodBar({super.key, required this.children});

  /// Flèche précédente, libellé (dans un Expanded), flèche suivante.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: AppColors.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.pill),
              side: BorderSide(color: AppColors.line),
            ),
            shadows: Shadows.sm,
          ),
          child: Padding(
            padding: const EdgeInsets.all(Space.xxs),
            child: IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(backgroundColor: AppColors.surfaceAlt, foregroundColor: AppColors.navy, disabledBackgroundColor: Colors.transparent, shape: const CircleBorder()),
              ),
              child: DefaultTextStyle.merge(
                style: TypeScale.h3.copyWith(color: AppColors.navy),
                child: Row(children: children),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Lignes séparées par un filet, sans cadre.
class RowsCard extends StatelessWidget {
  const RowsCard({super.key, required this.children, this.empty});

  final List<Widget> children;
  final String? empty;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: children.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.m),
            child: Text(empty ?? tr('Rien à afficher.'), style: TypeScale.table.copyWith(color: AppColors.muted)),
          )
        : Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[if (i > 0) const Divider(), children[i]],
            ],
          ),
  );
}

/// Ligne libellé / valeur, éventuellement cliquable.
class InfoRow extends StatelessWidget {
  const InfoRow({super.key, required this.label, this.value, this.sub, this.valueSub, this.onTap, this.valueColor, this.leading, this.bold = false});

  final String label;
  final String? value;
  final String? sub;
  final String? valueSub;
  final VoidCallback? onTap;
  final Color? valueColor;
  final Widget? leading;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: Space.s)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TypeScale.table.copyWith(fontWeight: bold ? FontWeight.w600 : FontWeight.w400)),
                  if (sub != null) Text(sub!, style: TypeScale.small),
                ],
              ),
            ),
            if (value != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    value!,
                    style: TypeScale.number.copyWith(fontWeight: bold ? FontWeight.w600 : FontWeight.w500, color: valueColor ?? AppColors.text),
                  ),
                  if (valueSub != null) Text(valueSub!, style: TypeScale.small),
                ],
              ),
            if (onTap != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: Space.xxs),
                child: Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, color: AppColors.muted),
              ),
          ],
        ),
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(Radii.field), child: row);
  }
}

/// Grand chiffre de synthèse.
class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.label, required this.value, this.note, this.noteColor, this.compact = false});

  final String label;
  final String value;
  final String? note;
  final Color? noteColor;

  /// Chiffre plus petit, pour deux cartes côte à côte.
  final bool compact;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: TypeScale.label),
          const SizedBox(height: Space.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, maxLines: 1, style: TypeScale.bricolage(compact ? 24 : 32, weight: 700).copyWith(color: AppColors.text)),
          ),
          if (note != null) Text(note!, style: TypeScale.small.copyWith(color: noteColor ?? AppColors.muted)),
        ],
      ),
    ),
  );
}

enum Tone { info, ok, warn, danger }

Color _fg(Tone t) => switch (t) {
  Tone.info => AppColors.accent,
  Tone.ok => AppColors.ok,
  Tone.warn => AppColors.warn,
  Tone.danger => AppColors.danger,
};
Color _bg(Tone t) => switch (t) {
  Tone.info => AppColors.accentSoft,
  Tone.ok => AppColors.okSoft,
  Tone.warn => AppColors.warnSoft,
  Tone.danger => AppColors.dangerSoft,
};

class Badge2 extends StatelessWidget {
  const Badge2(this.text, {super.key, this.tone = Tone.info});

  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) => StatusPill(
    text,
    dense: true,
    tone: switch (tone) {
      Tone.info => PillTone.primary,
      Tone.ok => PillTone.success,
      Tone.warn => PillTone.warning,
      Tone.danger => PillTone.danger,
    },
  );
}

/// Encadré d'alerte ou d'information.
class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.tone = Tone.warn, this.icon, this.onTap});

  final String text;
  final Tone tone;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s),
    child: Material(
      color: _bg(tone),
      borderRadius: BorderRadius.circular(Radii.card),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
          child: Row(
            children: [
              Icon(icon ?? (tone == Tone.ok ? Symbols.check_circle_rounded : Symbols.warning_amber_rounded), color: _fg(tone), size: 24),
              const SizedBox(width: Space.s),
              Expanded(
                child: Text(
                  text,
                  style: TypeScale.plex(15, weight: FontWeight.w500).copyWith(color: _fg(tone)),
                ),
              ),
              if (onTap != null)
                Container(
                  width: 30,
                  height: 30,
                  margin: const EdgeInsetsDirectional.only(start: 8),
                  decoration: BoxDecoration(color: AppColors.card, shape: BoxShape.circle),
                  child: Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, size: 20, color: _fg(tone)),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Champ de montant en dinars (saisie « 12,500 »), renvoie des millimes.
class MoneyField extends StatelessWidget {
  const MoneyField({super.key, required this.controller, required this.label, this.required = true, this.onChanged, this.highlight = false});

  final TextEditingController controller;
  final String label;
  final bool required;
  final bool highlight;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    onChanged: onChanged,
    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.\s]'))],
    decoration: InputDecoration(labelText: label, suffixText: currency, fillColor: highlight ? AppColors.warnSoft : null),
    validator: (v) {
      if ((v ?? '').trim().isEmpty) return required ? tr('Obligatoire') : null;
      return parseDt(v!) == null ? tr('Montant illisible') : null;
    },
  );
}

/// Sélecteur de date au format AAAA-MM-JJ.
Future<String?> pickDate(BuildContext context, String? current) async {
  final now = DateTime.now();
  final picked = await showDatePicker(context: context, initialDate: parseDate(current) ?? now, firstDate: DateTime(now.year - 3), lastDate: DateTime(now.year + 2), locale: const Locale('fr'));
  return picked == null ? null : isoDate(picked);
}

class DateField extends StatelessWidget {
  const DateField({super.key, required this.label, required this.value, required this.onChanged, this.highlight = false, this.clearable = false});

  final String label;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool highlight;
  final bool clearable;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () async {
      final picked = await pickDate(context, value);
      if (picked != null) onChanged(picked);
    },
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        fillColor: highlight ? AppColors.warnSoft : null,
        suffixIcon: clearable && value != null ? IconButton(icon: const Icon(Symbols.close_rounded), onPressed: () => onChanged(null)) : const Icon(Symbols.calendar_today_rounded, size: 20),
      ),
      child: Text(value == null ? tr('Choisir') : date(value, long: true)),
    ),
  );
}

/// Bouton principal qui affiche une attente pendant l'action et les erreurs de l'API.
class ActionButton extends StatefulWidget {
  const ActionButton({super.key, required this.label, required this.onPressed, this.icon, this.secondary = false});

  final String label;
  final Future<void> Function()? onPressed;
  final IconData? icon;
  final bool secondary;

  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onPressed!();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = widget.onPressed == null || _busy ? null : _run;
    final child = _busy
        ? SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: widget.secondary ? AppColors.navy : AppColors.onNavy))
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[Icon(widget.icon, size: 20), const SizedBox(width: Space.xs)],
              Flexible(child: Text(widget.label)),
            ],
          );
    final style = ButtonStyle(minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)), backgroundColor: _busy && !widget.secondary ? WidgetStatePropertyAll(AppColors.navy) : null);
    return PressScale(
      child: widget.secondary ? OutlinedButton(onPressed: onPressed, style: style, child: child) : FilledButton(onPressed: onPressed, style: style, child: child),
    );
  }
}

/// Colonne d'un [SortableTable] : libellé, contenu de la case et clé de tri.
class TableCol<T> {
  const TableCol(this.label, {required this.cell, required this.sortKey, this.numeric = false});

  final String label;
  final Widget Function(T row) cell;
  final Comparable<Object?> Function(T row) sortKey;
  final bool numeric;
}

/// Tableau triable pour grand écran : un clic sur un en-tête trie, un clic sur une ligne l'ouvre.
class SortableTable<T> extends StatefulWidget {
  const SortableTable({super.key, required this.columns, required this.rows, required this.empty, this.onTap});

  final List<TableCol<T>> columns;
  final List<T> rows;
  final String empty;
  final ValueChanged<T>? onTap;

  @override
  State<SortableTable<T>> createState() => _SortableTableState<T>();
}

class _SortableTableState<T> extends State<SortableTable<T>> {
  int? _column;
  bool _ascending = true;

  @override
  Widget build(BuildContext context) {
    if (widget.rows.isEmpty) return RowsCard(empty: widget.empty, children: const []);
    final rows = [...widget.rows];
    if (_column != null) {
      final key = widget.columns[_column!].sortKey;
      rows.sort((a, b) => _ascending ? key(a).compareTo(key(b)) : key(b).compareTo(key(a)));
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: double.infinity,
        child: DataTable(
          sortColumnIndex: _column,
          sortAscending: _ascending,
          showCheckboxColumn: false,
          headingTextStyle: TypeScale.label,
          headingRowHeight: 44,
          dataRowMinHeight: 56,
          dataRowMaxHeight: 64,
          dividerThickness: 1,
          columns: [
            for (final (i, c) in widget.columns.indexed)
              DataColumn(label: Text(c.label.toUpperCase()), numeric: c.numeric, onSort: (_, _) => setState(() => (_ascending = _column == i ? !_ascending : true, _column = i))),
          ],
          rows: [
            for (final r in rows) DataRow(onSelectChanged: widget.onTap == null ? null : (_) => widget.onTap!(r), cells: [for (final c in widget.columns) DataCell(c.cell(r))]),
          ],
        ),
      ),
    );
  }
}

/// Choix de la langue de l'interface : français ou arabe.
class LanguageSwitch extends StatelessWidget {
  const LanguageSwitch({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: SegmentedButton<String>(
      showSelectedIcon: false,
      segments: [for (final e in Lang.supported.entries) ButtonSegment(value: e.key, label: Text(e.value))],
      selected: {lang.code},
      onSelectionChanged: (s) => lang.set(s.first),
    ),
  );
}

/// Apparence : comme le téléphone, claire ou sombre.
class AppearanceSwitch extends StatelessWidget {
  const AppearanceSwitch({super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Place étroite (téléphone) : sans icônes, pour que les mots tiennent
      final icons = box.maxWidth >= 400;
      Widget? icon(IconData i) => icons ? Icon(i, size: 20) : null;
      return Center(
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: 'system',
              icon: icon(Symbols.brightness_auto_rounded),
              label: Text(tr('Comme le téléphone'), textAlign: TextAlign.center),
            ),
            ButtonSegment(value: 'light', icon: icon(Symbols.light_mode_rounded), label: Text(tr('Clair'))),
            ButtonSegment(value: 'dark', icon: icon(Symbols.dark_mode_rounded), label: Text(tr('Sombre'))),
          ],
          selected: {appearance.mode},
          onSelectionChanged: (s) => appearance.set(s.first),
        ),
      );
    },
  );
}

/// Bandeau en haut de l'application : hors ligne, envois en attente, envois refusés.
/// Le toucher réessaie tout de suite.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key, required this.api, required this.child});

  final Api api;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: api.status,
    builder: (context, _) {
      final s = api.status;
      final n = s.pending.length;
      final String? text;
      if (!s.online) {
        final at = s.servedFromCacheAt;
        text = n > 0
            ? tr('Hors ligne · {0} envoi(s) en attente, envoyés au retour du réseau', [n])
            : at == null
            ? tr('Hors ligne : les données affichées peuvent dater')
            : tr('Hors ligne : données du {0} à {1}', [date(at.toIso8601String().substring(0, 10)), ltr('${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}')]);
      } else if (n > 0) {
        text = tr('Envoi de {0} élément(s) en attente…', [n]);
      } else {
        text = null;
      }
      final rejected = s.rejected;
      if (text == null && rejected.isEmpty) return child;
      final bars = [
        if (text != null) _bar(context, text, s.online ? Symbols.cloud_upload_rounded : Symbols.cloud_off_rounded, s.online ? Tone.info : Tone.warn, api.retryNow),
        if (rejected.isNotEmpty) _bar(context, '${tr('Refusé par le serveur :')}\n${rejected.join('\n')}', Symbols.error_rounded, Tone.danger, s.dismissRejected, close: true),
      ];
      return Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surface,
            child: SafeArea(
              bottom: false,
              child: Column(mainAxisSize: MainAxisSize.min, children: bars),
            ),
          ),
          Expanded(
            child: MediaQuery.removePadding(context: context, removeTop: true, child: child),
          ),
        ],
      );
    },
  );

  Widget _bar(BuildContext context, String text, IconData icon, Tone tone, VoidCallback onTap, {bool close = false}) => Material(
    color: _bg(tone),
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 20, color: _fg(tone)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: _fg(tone), fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
            Icon(close ? Symbols.close_rounded : Symbols.refresh_rounded, size: 20, color: _fg(tone)),
          ],
        ),
      ),
    ),
  );
}

/// Message affiché si une attente se prolonge : le serveur d'essai se met en veille et
/// son premier réveil peut prendre jusqu'à une minute.
class SlowHint extends StatefulWidget {
  const SlowHint({super.key, this.after = const Duration(seconds: 4)});

  final Duration after;

  @override
  State<SlowHint> createState() => _SlowHintState();
}

class _SlowHintState extends State<SlowHint> {
  bool _shown = false;
  late final _timer = Future.delayed(widget.after, () {
    if (mounted) setState(() => _shown = true);
  });

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: _shown ? 1 : 0,
    duration: const Duration(milliseconds: 300),
    child: Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        tr('Démarrage du serveur : cela peut prendre jusqu\'à une minute…'),
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.muted, fontSize: 13),
      ),
    ),
  );
}
