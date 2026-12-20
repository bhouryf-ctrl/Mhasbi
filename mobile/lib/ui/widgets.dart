import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';

/// Palette reprise du prototype : bleu sobre, couleurs d'état lisibles au soleil.
abstract final class AppColors {
  static const bg = Color(0xFFEEF1F5);
  static const card = Colors.white;
  static const line = Color(0xFFE4E7EB);
  static const text = Color(0xFF1F2933);
  static const muted = Color(0xFF616E7C);
  static const accent = Color(0xFF1F5FBF);
  static const accentSoft = Color(0xFFE8F0FC);
  static const warn = Color(0xFFB54708);
  static const warnSoft = Color(0xFFFFF4E5);
  static const danger = Color(0xFFB42318);
  static const dangerSoft = Color(0xFFFDECEA);
  static const ok = Color(0xFF067647);
  static const okSoft = Color(0xFFE7F6EE);

  /// Couleurs de marque : bleu ardoise (titres, boutons), ardoise foncée (menu) et doré (logo, rang n° 1).
  static const navy = Color(0xFF1F3A5F);
  static const navySoft = Color(0xFF2F5D8F);
  static const slate = Color(0xFF2B3E50);
  static const slateDark = Color(0xFF223242);
  static const gold = Color(0xFFFFC432);

  /// Jaune foncé, lisible sur fond clair (le محاسبي du logo).
  static const goldDark = Color(0xFFC8901A);

  /// Couleurs des jauges du tableau de bord.
  static const gaugeGreen = Color(0xFF27AE60);
  static const gaugeBlue = Color(0xFF2F80ED);
  static const gaugeRed = Color(0xFFE53935);
  static const gaugeOrange = Color(0xFFF5A623);
  static const gaugeTrack = Color(0xFFE6E9EE);
}

/// Typographie de Mhasbi :
/// - titres H1 / H2 : IBM Plex Sans Condensed, SemiBold 600 ;
/// - titres H3 : IBM Plex Sans, Medium 500 ;
/// - texte courant : IBM Plex Sans, Regular 400.
/// Les lettres arabes viennent d'IBM Plex Sans Arabic (Noto Sans Arabic en secours).
const _fonts = ['IBMPlexSansArabic', 'NotoSansArabic'];
const _body = 'IBMPlexSans';
const _condensed = 'IBMPlexSansCondensed';

class AppText {
  /// Grand titre d'écran (H1).
  static const h1 = TextStyle(fontFamily: _condensed, fontFamilyFallback: _fonts, fontSize: 26, fontWeight: FontWeight.w600, height: 1.15, color: AppColors.navy);

  /// Titre de section ou de fenêtre (H2).
  static const h2 = TextStyle(fontFamily: _condensed, fontFamilyFallback: _fonts, fontSize: 20, fontWeight: FontWeight.w600, height: 1.2, color: AppColors.navy);

  /// Sous-titre (H3).
  static const h3 = TextStyle(fontFamily: _body, fontFamilyFallback: _fonts, fontSize: 16, fontWeight: FontWeight.w500, height: 1.3, color: AppColors.navy);

  /// Texte courant (paragraphe).
  static const p = TextStyle(fontFamily: _body, fontFamilyFallback: _fonts, fontSize: 14, fontWeight: FontWeight.w400, height: 1.4);
}

const _headline = TextStyle(fontFamily: _condensed, fontFamilyFallback: _fonts, fontWeight: FontWeight.w600, color: AppColors.navy);
TextStyle _ui(double size, FontWeight weight) => TextStyle(fontFamily: _body, fontFamilyFallback: _fonts, fontSize: size, fontWeight: weight);
TextStyle _title(double size) => TextStyle(fontFamily: _condensed, fontFamilyFallback: _fonts, fontSize: size, fontWeight: FontWeight.w600);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.navy, primary: AppColors.navy, secondary: AppColors.accent, surface: AppColors.bg);
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: color, width: width),
  );
  final box = RoundedRectangleBorder(borderRadius: BorderRadius.circular(6));
  return ThemeData(
    colorScheme: scheme,
    // IBM Plex Sans pour l'interface, IBM Plex Sans Condensed pour les grands titres ;
    // les lettres arabes viennent d'IBM Plex Sans Arabic. Toutes sont embarquées dans l'application.
    fontFamily: _body,
    fontFamilyFallback: _fonts,
    textTheme: TextTheme(
      displayLarge: _title(48),
      displayMedium: _title(40),
      displaySmall: _title(32),
      headlineLarge: _title(28),
      headlineMedium: _title(26),
      headlineSmall: _title(22),
      titleLarge: _title(20),
      titleMedium: _ui(16, FontWeight.w500),
      titleSmall: _ui(14, FontWeight.w500),
      bodyLarge: _ui(16, FontWeight.w400),
      bodyMedium: _ui(14, FontWeight.w400),
      bodySmall: _ui(12, FontWeight.w400),
    ),
    scaffoldBackgroundColor: AppColors.bg,
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.card,
      surfaceTintColor: Colors.transparent,
      foregroundColor: AppColors.navy,
      elevation: 0,
      scrolledUnderElevation: 1,
      shadowColor: const Color(0x22000000),
      centerTitle: false,
      toolbarHeight: 58,
      shape: const Border(bottom: BorderSide(color: AppColors.line)),
      titleTextStyle: _title(21).copyWith(color: AppColors.navy),
    ),
    cardTheme: CardThemeData(
      color: AppColors.card,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.card,
      border: border(const Color(0xFFCFD6DF)),
      enabledBorder: border(const Color(0xFFCFD6DF)),
      focusedBorder: border(AppColors.navySoft, 1.6),
      errorBorder: border(AppColors.danger),
      focusedErrorBorder: border(AppColors.danger, 1.6),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(48),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        textStyle: _ui(15, FontWeight.w700),
        shape: box,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(elevation: 0, shape: box, textStyle: _ui(15, FontWeight.w700)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.navy,
        backgroundColor: AppColors.card,
        minimumSize: const Size.fromHeight(44),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: _ui(14, FontWeight.w600),
        shape: box,
        side: const BorderSide(color: Color(0xFFCFD6DF)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.navySoft, textStyle: _ui(14, FontWeight.w700), shape: box),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: AppColors.navy,
      foregroundColor: Colors.white,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(box),
        textStyle: WidgetStatePropertyAll(_ui(14, FontWeight.w600)),
        side: const WidgetStatePropertyAll(BorderSide(color: Color(0xFFCFD6DF))),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.navy : AppColors.card),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : AppColors.navy),
        iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : AppColors.navy),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: AppColors.navy,
      unselectedLabelColor: AppColors.muted,
      labelStyle: _ui(14, FontWeight.w700),
      unselectedLabelStyle: _ui(14, FontWeight.w600),
      indicatorSize: TabBarIndicatorSize.tab,
      indicatorColor: AppColors.navySoft,
      dividerColor: AppColors.line,
      indicator: const UnderlineTabIndicator(borderSide: BorderSide(color: AppColors.navySoft, width: 3)),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: Color(0xFFCFD6DF)),
      ),
      labelStyle: _ui(13, FontWeight.w600).copyWith(color: AppColors.navy),
      selectedColor: AppColors.accentSoft,
      backgroundColor: AppColors.card,
      side: const BorderSide(color: Color(0xFFCFD6DF)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.card,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.accentSoft,
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      elevation: 0,
      height: 66,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? AppColors.navy : AppColors.muted)),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => _ui(12, s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w600).copyWith(color: s.contains(WidgetState.selected) ? AppColors.navy : AppColors.muted),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: AppColors.slate,
      indicatorColor: AppColors.slateDark,
      selectedIconTheme: const IconThemeData(color: Colors.white),
      unselectedIconTheme: const IconThemeData(color: Color(0xCCFFFFFF)),
      selectedLabelTextStyle: _ui(14, FontWeight.w700).copyWith(color: Colors.white),
      unselectedLabelTextStyle: _ui(14, FontWeight.w500).copyWith(color: const Color(0xDDFFFFFF)),
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      titleTextStyle: _title(20).copyWith(color: AppColors.navy),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.card,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(12))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.slate,
      contentTextStyle: _ui(14, FontWeight.w600).copyWith(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    listTileTheme: const ListTileThemeData(iconColor: AppColors.navy),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.navySoft),
    dividerTheme: const DividerThemeData(color: AppColors.line, space: 1),
  );
}

void showError(BuildContext context, Object error) {
  final message = error is ApiException ? error.toString() : tr('Une erreur est survenue. Réessayez.');
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), backgroundColor: AppColors.danger, behavior: SnackBarBehavior.floating));
}

/// Saisie gardée sur l'appareil faute de réseau.
void showSavedOffline(BuildContext context) => showDone(context, tr('Pas de réseau : enregistré sur le téléphone, envoyé automatiquement au retour du réseau.'));

void showDone(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
}

/// Après une validation qui a fait passer des produits sous zéro : prévient le gérant, sans bloquer.
Future<void> showStockWarnings(BuildContext context, Object? warnings) async {
  final list = (warnings as List?)?.cast<String>() ?? const [];
  if (list.isEmpty || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded, color: AppColors.warn),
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
  const Loader({super.key, required this.load, required this.builder});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;

  @override
  State<Loader<T>> createState() => LoaderState<T>();
}

class LoaderState<T> extends State<Loader<T>> {
  T? _data;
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
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_data == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 40, color: AppColors.muted),
              const SizedBox(height: 12),
              Text(_error is ApiException ? '$_error' : tr('Impossible de charger les données.'), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: reload, child: Text(tr('Réessayer'))),
            ],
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
const double maxContentWidth = 1100;

/// Marge latérale qui centre le contenu dans [maxContentWidth].
double sideMargin(double width, {double max = maxContentWidth}) => width > max + 32 ? (width - max) / 2 : 16;

class ScreenList extends StatelessWidget {
  const ScreenList({super.key, required this.children, this.bottom = 24, this.maxWidth = maxContentWidth});

  final List<Widget> children;
  final double bottom;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final side = sideMargin(box.maxWidth, max: maxWidth);
      return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: EdgeInsets.fromLTRB(side, 16, side, bottom), children: children);
    },
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
    child: Row(
      children: [
        Expanded(
          child: Semantics(header: true, child: Text(text, style: _headline.copyWith(fontSize: 18))),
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
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: AppColors.line),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.bg,
                  foregroundColor: AppColors.navy,
                  disabledBackgroundColor: Colors.transparent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
              ),
              child: DefaultTextStyle.merge(
                style: const TextStyle(color: AppColors.navy),
                child: Row(children: children),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Carte à lignes séparées par un filet.
class RowsCard extends StatelessWidget {
  const RowsCard({super.key, required this.children, this.empty});

  final List<Widget> children;
  final String? empty;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: children.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(empty ?? tr('Rien à afficher.'), style: const TextStyle(color: AppColors.muted)),
            )
          : Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[if (i > 0) const Divider(), children[i]],
              ],
            ),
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
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: AppColors.text),
                ),
                if (sub != null) Text(sub!, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
              ],
            ),
          ),
          if (value != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  value!,
                  style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w700, color: valueColor ?? AppColors.navy, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
                if (valueSub != null) Text(valueSub!, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
              ],
            ),
          if (onTap != null)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(Icons.chevron_right, color: AppColors.muted),
            ),
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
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
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: _headline.copyWith(fontSize: compact ? 22 : 28, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
          if (note != null) Text(note!, style: TextStyle(color: noteColor ?? AppColors.muted)),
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
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: _bg(tone), borderRadius: BorderRadius.circular(4)),
    child: Text(
      text,
      style: TextStyle(color: _fg(tone), fontSize: 12, fontWeight: FontWeight.w700),
    ),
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
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: _bg(tone),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Icon(icon ?? (tone == Tone.ok ? Icons.check_circle_outline : Icons.warning_amber_rounded), color: _fg(tone), size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(color: _fg(tone), fontWeight: FontWeight.w600),
                ),
              ),
              if (onTap != null)
                Container(
                  width: 30,
                  height: 30,
                  margin: const EdgeInsetsDirectional.only(start: 8),
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left : Icons.chevron_right, size: 20, color: _fg(tone)),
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
        suffixIcon: clearable && value != null ? IconButton(icon: const Icon(Icons.close), onPressed: () => onChanged(null)) : const Icon(Icons.calendar_today_outlined, size: 20),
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
        ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[Icon(widget.icon), const SizedBox(width: 8)],
              Flexible(child: Text(widget.label)),
            ],
          );
    return widget.secondary ? OutlinedButton(onPressed: onPressed, child: child) : FilledButton(onPressed: onPressed, child: child);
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
          headingTextStyle: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.muted),
          columns: [
            for (final (i, c) in widget.columns.indexed)
              DataColumn(label: Text(c.label), numeric: c.numeric, onSort: (_, _) => setState(() => (_ascending = _column == i ? !_ascending : true, _column = i))),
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
        if (text != null) _bar(context, text, s.online ? Icons.cloud_upload_outlined : Icons.cloud_off_outlined, s.online ? Tone.info : Tone.warn, api.retryNow),
        if (rejected.isNotEmpty) _bar(context, '${tr('Refusé par le serveur :')}\n${rejected.join('\n')}', Icons.error_outline, Tone.danger, s.dismissRejected, close: true),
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
            Icon(icon, size: 18, color: _fg(tone)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: _fg(tone), fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
            Icon(close ? Icons.close : Icons.refresh, size: 18, color: _fg(tone)),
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
        style: const TextStyle(color: AppColors.muted, fontSize: 13),
      ),
    ),
  );
}
