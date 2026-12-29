/// Pièces des écrans du service, des achats et du stock : cartes, lignes, étiquettes, champs, choix, feuilles.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/offline.dart';
import 'kit.dart' show BlockTone, InCard;
import 'pastrami.dart';
import 'tokens.dart';

// ---------------------------------------------------------------------------------------------
// Textes
// ---------------------------------------------------------------------------------------------

/// Tailles des nouveaux écrans : Schibsted Grotesk partout, chiffres à largeur fixe.
abstract final class Txt {
  static const _figures = [FontFeature.tabularFigures()];
  static TextStyle _t(double size, FontWeight weight, double height, [Color? color]) =>
      TypeScale.plex(size, weight: weight).copyWith(fontWeight: weight, height: height, color: color ?? Palette.current.ink, fontFeatures: _figures);

  /// Le chiffre à regarder.
  static TextStyle get big => _t(34, FontWeight.w700, 1.1).copyWith(letterSpacing: -0.34);
  static TextStyle get mid => _t(22, FontWeight.w700, 1.2);
  static TextStyle get h2 => _t(18, FontWeight.w600, 1.3);
  static TextStyle get h3 => _t(15, FontWeight.w600, 1.4);
  static TextStyle get body => _t(16, FontWeight.w400, 1.45);
  static TextStyle get strong => _t(16, FontWeight.w600, 1.4);

  /// Seconde ligne, précision.
  static TextStyle get muted => _t(14, FontWeight.w400, 1.4, Palette.current.inkSecondary);
}

// ---------------------------------------------------------------------------------------------
// Cartes et lignes
// ---------------------------------------------------------------------------------------------

/// Carte : des blocs empilés, 12 px entre eux.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.children, this.title, this.trailing, this.gap = 12, this.padding = const EdgeInsets.all(Space.m), this.tone = BlockTone.plain});

  /// Jaune : l'argent ; rose : ce qui attend, les achats.
  final BlockTone tone;

  final String? title;

  /// Au bout de la ligne du titre
  final Widget? trailing;
  final List<Widget> children;
  final double gap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final blocks = [
      if (title != null)
        Row(
          children: [
            Expanded(
              child: Semantics(header: true, child: Text(title!.replaceAll(' ?', '\u00a0?'), style: Txt.h2)),
            ),
            ?trailing,
          ],
        ),
      ...children,
    ];
    final (back, line) = switch (tone) {
      BlockTone.plain => (p.surface, p.border),
      BlockTone.sun => (p.sun, p.sunLine),
      BlockTone.rose => (p.rose, p.roseLine),
    };
    return Material(
      color: back,
      elevation: p.isDark ? 0 : Shadows.card,
      shadowColor: p.shadow.withValues(alpha: 0.28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: line),
      ),
      clipBehavior: Clip.antiAlias,
      child: DividerTheme(
        data: DividerTheme.of(context).copyWith(color: line),
        child: InCard(
          child: Padding(
            padding: padding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, b) in blocks.indexed) ...[if (i > 0) SizedBox(height: gap), b],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Des lignes séparées par un trait fin.
class Lines extends StatelessWidget {
  const Lines({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, c) in children.indexed) ...[if (i > 0) const Divider(height: 1), c],
    ],
  );
}

/// Une ligne : photo ou icône, titre et précision, valeur, flèche quand elle s'ouvre.
class Line extends StatelessWidget {
  const Line({super.key, required this.title, this.sub, this.subWidget, this.lead, this.value, this.trailing, this.onTap, this.arrow = true});

  final String title;
  final String? sub;
  final Widget? subWidget;
  final Widget? lead;

  /// Montant ou quantité, à droite
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Flèche au bout d'une ligne qui s'ouvre
  final bool arrow;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(
          children: [
            if (lead != null) ...[lead!, const SizedBox(width: Space.s)],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Txt.strong),
                  if (sub != null) Text(sub!, style: Txt.muted),
                  ?subWidget,
                ],
              ),
            ),
            if (value != null) ...[const SizedBox(width: Space.s), Text(value!, style: Txt.strong)],
            if (trailing != null) ...[const SizedBox(width: Space.s), trailing!],
            if (onTap != null && arrow) ...[
              const SizedBox(width: Space.xs),
              Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, size: 22, color: p.inkSecondary),
            ],
          ],
        ),
      ),
    );
    return onTap == null
        ? row
        : Semantics(
            button: true,
            child: InkWell(onTap: onTap, child: row),
          );
  }
}

/// Un libellé et sa valeur sur la même ligne (relevé, calcul du tiroir).
class Pair extends StatelessWidget {
  const Pair(this.label, this.value, {super.key, this.strong = false, this.color});

  final String label;
  final String value;
  final bool strong;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(child: Text(label, style: strong ? Txt.strong : Txt.body)),
        const SizedBox(width: Space.s),
        Text(value, style: (strong ? Txt.strong : Txt.body).copyWith(color: color)),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------------------------
// Étiquettes et messages
// ---------------------------------------------------------------------------------------------

enum Mood { plain, ok, warn, bad }

(Color back, Color ink) _mood(Mood m) {
  final p = Palette.current;
  return switch (m) {
    Mood.plain => (p.primarySoft, p.isDark ? p.ink : p.primary),
    Mood.ok => (p.successSoft, p.successInk),
    Mood.warn => (p.warningSoft, p.warningInk),
    Mood.bad => (p.dangerSoft, p.dangerInk),
  };
}

class Tag extends StatelessWidget {
  const Tag(this.label, {super.key, this.mood = Mood.plain});

  final String label;
  final Mood mood;

  @override
  Widget build(BuildContext context) {
    final (back, ink) = _mood(mood);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(Radii.tag)),
      child: Text(
        label,
        style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: ink),
      ),
    );
  }
}

/// Message dans la page, avec au plus un bouton.
class Note extends StatelessWidget {
  const Note(this.text, {super.key, this.mood = Mood.plain, this.icon, this.action, this.onAction});

  final String text;
  final Mood mood;
  final IconData? icon;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final (back, ink) = _mood(mood);
    final glyph =
        icon ??
        switch (mood) {
          Mood.plain => Symbols.info_rounded,
          Mood.ok => Symbols.check_circle_rounded,
          Mood.warn => Symbols.warning_rounded,
          Mood.bad => Symbols.error_rounded,
        };
    return Semantics(
      liveRegion: mood == Mood.bad,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(Radii.card)),
        child: LayoutBuilder(
          builder: (context, box) {
            final line = Row(
              children: [
                Icon(glyph, size: 22, color: ink),
                const SizedBox(width: 10),
                Expanded(child: Text(text, style: Txt.body)),
              ],
            );
            final button = action == null ? null : OutlinedButton(onPressed: onAction, child: Text(action!));
            if (button == null) return line;
            return box.maxWidth < 420
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [line, const SizedBox(height: 10), button])
                : Row(
                    children: [
                      Expanded(child: line),
                      const SizedBox(width: 10),
                      button,
                    ],
                  );
          },
        ),
      ),
    );
  }
}

/// Rien à montrer : dit pourquoi, et propose le geste qui remplit la page.
class Blank extends StatelessWidget {
  const Blank({super.key, required this.icon, required this.title, this.text, this.action});

  final IconData icon;
  final String title;
  final String? text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 40, color: Palette.current.inkSecondary),
        const SizedBox(height: 10),
        Text(title, style: Txt.h2, textAlign: TextAlign.center),
        if (text != null) ...[
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(
              text!,
              style: Txt.body.copyWith(color: Palette.current.inkSecondary),
              textAlign: TextAlign.center,
            ),
          ),
        ],
        if (action != null) ...[const SizedBox(height: 14), action!],
      ],
    ),
  );
}

// ---------------------------------------------------------------------------------------------
// Choix
// ---------------------------------------------------------------------------------------------

/// Deux ou trois boutons collés, un seul choisi (Matin / Soir).
class Seg<T> extends StatelessWidget {
  const Seg({super.key, required this.options, required this.value, required this.onPick});

  final List<(T, String)> options;
  final T? value;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    const r = Radius.circular(Radii.card);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, (v, label)) in options.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: v == value,
                child: Material(
                  color: v == value ? p.primary : p.surface,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: v == value ? p.primary : p.borderStrong),
                    borderRadius: BorderRadiusDirectional.horizontal(start: i == 0 ? r : Radius.zero, end: i == options.length - 1 ? r : Radius.zero),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onPick(v),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 46),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: Txt.strong.copyWith(color: v == value ? p.onPrimary : p.inkSecondary, height: 1.2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Choix en pastilles (catégories, billets, motifs), à la ligne quand la place manque.
class Choices<T> extends StatelessWidget {
  const Choices({super.key, required this.options, required this.value, required this.onPick, this.scroll = false});

  final List<(T, String)> options;
  final T? value;
  final ValueChanged<T> onPick;

  /// Sur une seule ligne qui défile
  final bool scroll;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final strong = p.isDark ? p.ink : p.primary;
    final chips = [
      for (final (v, label) in options)
        Semantics(
          button: true,
          selected: v == value,
          child: Material(
            color: v == value ? p.primarySoft : p.surface,
            shape: StadiumBorder(
              side: BorderSide(color: v == value ? strong : p.borderStrong, width: v == value ? 2 : 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onPick(v),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      label,
                      style: Txt.body.copyWith(fontWeight: v == value ? FontWeight.w600 : FontWeight.w500, color: v == value ? strong : p.ink),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ];
    if (!scroll) return Wrap(spacing: Space.xs, runSpacing: Space.xs, children: chips);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (i, c) in chips.indexed) ...[if (i > 0) const SizedBox(width: Space.xs), c],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Champs
// ---------------------------------------------------------------------------------------------

/// Un champ : libellé visible au-dessus, saisie de 16 px, unité à droite, erreur écrite dessous.
class Field extends StatelessWidget {
  const Field({
    super.key,
    required this.label,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.unit,
    this.hint,
    this.help,
    this.error,
    this.decimal = false,
    this.whole = false,
    this.phone = false,
    this.autofocus = false,
    this.icon,
    this.focusNode,
    this.enabled = true,
    this.lines = 1,
    this.input,
  });

  final String label;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final String? unit;
  final String? hint;
  final String? help;
  final String? error;

  /// Clavier des montants et quantités à virgule
  final bool decimal;

  /// Clavier des nombres entiers
  final bool whole;

  /// Clavier du téléphone
  final bool phone;
  final bool autofocus;
  final IconData? icon;
  final FocusNode? focusNode;
  final bool enabled;
  final int lines;
  final List<TextInputFormatter>? input;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: _FieldLabel(label)),
        const SizedBox(height: 5),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            enabled: enabled,
            autofocus: autofocus,
            maxLines: lines,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            inputFormatters: input,
            keyboardType: decimal
                ? const TextInputType.numberWithOptions(decimal: true)
                : whole
                ? TextInputType.number
                : phone
                ? TextInputType.phone
                : null,
            style: Txt.body,
            decoration: InputDecoration(
              hintText: hint,
              prefixIcon: icon == null ? null : Icon(icon, size: 22),
              suffixText: unit,
              suffixStyle: Txt.body.copyWith(color: p.inkSecondary),
              enabledBorder: error == null ? null : _border(p.danger),
              focusedBorder: error == null ? null : _border(p.danger, 2),
            ),
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Row(
              children: [
                Icon(Symbols.error_rounded, size: 18, color: p.danger),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(error!, style: Txt.muted.copyWith(color: p.dangerInk)),
                ),
              ],
            ),
          )
        else if (help != null)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(help!, style: Txt.muted),
          ),
      ],
    );
  }

  static OutlineInputBorder _border(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(Radii.field),
    borderSide: BorderSide(color: c, width: w),
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: Txt.muted.copyWith(fontWeight: FontWeight.w500, color: Palette.current.ink),
  );
}

/// Une liste de choix avec son libellé au-dessus.
class PickField<T> extends StatelessWidget {
  const PickField({super.key, required this.label, required this.options, required this.value, required this.onPick, this.hint});

  final String label;
  final List<(T, String)> options;
  final T? value;
  final ValueChanged<T?> onPick;
  final String? hint;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      _FieldLabel(label),
      const SizedBox(height: 5),
      Semantics(
        label: label,
        child: DropdownButtonFormField<T>(
          key: ValueKey(value),
          initialValue: value,
          isExpanded: true,
          style: Txt.body,
          hint: hint == null ? null : Text(hint!, style: Txt.body.copyWith(color: Palette.current.inkSecondary)),
          items: [
            for (final (v, l) in options)
              DropdownMenuItem(
                value: v,
                child: Text(l, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: onPick,
        ),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------------------------
// Feuilles et confirmations
// ---------------------------------------------------------------------------------------------

/// Couleur d'une feuille : fond du titre, encre (titre et bouton principal), icône.
typedef SheetTint = ({Color back, Color ink, IconData icon});

/// Une feuille : en bas sur téléphone, au milieu sur un écran plus large.
/// Les bulles de Pastrami se cachent pendant ce temps : elles couvriraient ses boutons.
Future<T?> openSheet<T>(BuildContext context, {required String title, required WidgetBuilder builder, SheetTint? tint}) async {
  final quiet = PastramiDock.quiet.value;
  PastramiDock.quiet.value = true;
  try {
    return await _sheet<T>(context, title, builder, tint);
  } finally {
    PastramiDock.quiet.value = quiet;
  }
}

Future<T?> _sheet<T>(BuildContext context, String title, WidgetBuilder builder, SheetTint? tint) {
  final phone = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
  Widget column(BuildContext c) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        color: tint?.back,
        margin: EdgeInsets.only(bottom: tint == null ? 0 : 8),
        padding: EdgeInsetsDirectional.fromSTEB(16, tint == null ? 12 : 8, 8, tint == null ? 6 : 8),
        child: Row(
          children: [
            if (tint != null) ...[Icon(tint.icon, size: 24, color: tint.ink), const SizedBox(width: 10)],
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: Txt.h2.copyWith(fontSize: 20, color: tint?.ink)),
              ),
            ),
            IconButton(
              tooltip: tr('Fermer'),
              onPressed: () => Navigator.pop(c),
              icon: Icon(Symbols.close_rounded, size: 22, color: tint?.ink),
            ),
          ],
        ),
      ),
      Flexible(
        child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 20), child: builder(c)),
      ),
    ],
  );
  Widget frame(BuildContext c) {
    if (tint == null) return column(c);
    final theme = Theme.of(c);
    final button = FilledButton.styleFrom(backgroundColor: tint.ink, foregroundColor: tint.back);
    return Theme(
      data: theme.copyWith(filledButtonTheme: FilledButtonThemeData(style: button.merge(theme.filledButtonTheme.style))),
      child: column(c),
    );
  }

  if (phone) {
    return showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      clipBehavior: tint == null ? null : Clip.antiAlias,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.88),
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: SafeArea(top: false, child: frame(c)),
      ),
    );
  }
  return showDialog<T>(
    context: context,
    builder: (c) => Dialog(
      insetPadding: const EdgeInsets.all(20),
      clipBehavior: tint == null ? null : Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: frame(c)),
    ),
  );
}

/// Une seule confirmation, qui dit ce qui va être enregistré. true : confirmé.
Future<bool> confirmSheet(BuildContext context, {required String title, String? text, Widget? content, required String ok, String? cancel, bool danger = false, SheetTint? tint}) async =>
    await openSheet<bool>(
      context,
      title: title,
      tint: tint,
      builder: (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (text != null) Text(text, style: Txt.body),
          if (text != null && content != null) const SizedBox(height: 14),
          ?content,
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: Text(cancel ?? tr('Revenir'), textAlign: TextAlign.center),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  style: danger ? FilledButton.styleFrom(backgroundColor: Palette.current.danger, foregroundColor: Colors.white) : null,
                  onPressed: () => Navigator.pop(c, true),
                  child: Text(ok, textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ],
      ),
    ) ??
    false;

// ---------------------------------------------------------------------------------------------
// Brouillons
// ---------------------------------------------------------------------------------------------

/// Saisie gardée toute seule sur l'appareil, jusqu'à l'enregistrement.
/// La clé contient toujours l'établissement ou le compte, l'écran et la journée.
class Draft {
  Draft(this.storage, this.key);

  final OfflineStorage storage;
  final String key;
  Timer? _timer;

  Future<Map<String, dynamic>?> read() async {
    final raw = await storage.read(key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Écrit un instant après la dernière frappe.
  void save(Map<String, dynamic> Function() value) {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 300), () => unawaited(storage.write(key, jsonEncode(value()))));
  }

  /// À appeler en quittant l'écran : la dernière frappe est gardée aussi.
  void flush(Map<String, dynamic> Function() value) {
    if (!(_timer?.isActive ?? false)) return;
    _timer!.cancel();
    unawaited(storage.write(key, jsonEncode(value())));
  }

  Future<void> clear() async {
    _timer?.cancel();
    await storage.write(key, null);
  }
}

/// Au retour sur une saisie commencée : la reprendre est déjà fait, on peut recommencer.
class DraftNote extends StatelessWidget {
  const DraftNote({super.key, required this.text, required this.onRestart});

  final String text;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) => Note(text, icon: Symbols.history_rounded, action: tr('Recommencer'), onAction: onRestart);
}
