import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Le bandeau bleu en haut des écrans : titre, phrase et raccourcis de l'espace en pastilles.

/// Un raccourci : page du menu, icône, libellé, un ou deux mots pour le téléphone.
typedef HeroShortcut = ({String id, IconData icon, String label, String short});

/// Les raccourcis, posés par la navigation autour des écrans. Sans elle (employés, connexion), le bandeau reste sans pastille.
class HeroShortcuts extends InheritedWidget {
  const HeroShortcuts({super.key, required this.items, required this.onOpen, required super.child});

  final List<HeroShortcut> items;
  final void Function(BuildContext context, String id) onOpen;

  static HeroShortcuts? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<HeroShortcuts>();

  @override
  bool updateShouldNotify(HeroShortcuts old) => true;
}

/// La même teinte, assez claire et vive pour ressortir sur le bandeau.
Color onHeroTint(Color c) {
  final h = HSLColor.fromColor(c);
  return h.withLightness(h.lightness.clamp(0.58, 0.75)).withSaturation(h.saturation.clamp(0.6, 1.0)).toColor();
}

/// Carte bleue arrondie, en haut d'une page.
class HeroCard extends StatelessWidget {
  const HeroCard({super.key, required this.child, this.color});

  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: color ?? Palette.current.hero, borderRadius: BorderRadius.circular(Radii.hero), boxShadow: Shadows.lg),
    child: Padding(padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < Breakpoints.tablet ? Space.m : Space.l + 4), child: child),
  );
}

/// Les raccourcis en pastilles. Téléphone : libellés courts, pour tenir sur deux lignes, ou sur une ligne qui glisse.
class HeroPills extends StatelessWidget {
  const HeroPills({super.key, this.oneLine = false, this.items, this.selected, this.onSelect});

  final bool oneLine;

  /// Les vues de la page, à la place des raccourcis de l'espace (Analyses).
  final List<HeroShortcut>? items;
  final String? selected;
  final ValueChanged<String>? onSelect;

  static bool shown(BuildContext context) => HeroShortcuts.of(context)?.items.isNotEmpty ?? false;

  @override
  Widget build(BuildContext context) {
    final shortcuts = HeroShortcuts.of(context);
    final items = this.items ?? shortcuts?.items ?? const <HeroShortcut>[];
    if (items.isEmpty) return const SizedBox.shrink();
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    // La page en cours est en jaune ; ailleurs, le premier raccourci
    final here = selected ?? ModalRoute.of(context)?.settings.name;
    final current = items.any((s) => s.id == here) ? here : null;
    final pills = [
      for (final (i, s) in items.indexed)
        _Revealed(
          on: oneLine && s.id == current,
          child: QuickPill(
            icon: s.icon,
            label: phone ? s.short : s.label,
            semanticLabel: s.label,
            compact: phone,
            primary: current == null ? i == 0 : s.id == current,
            onTap: () {
              if (s.id == current) return;
              onSelect != null ? onSelect!(s.id) : shortcuts?.onOpen(context, s.id);
            },
          ),
        ),
    ];
    if (!oneLine) return Wrap(spacing: phone ? 6 : Space.xs, runSpacing: phone ? 6 : Space.xs, children: pills);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Space.m),
      child: Row(spacing: phone ? 6 : Space.xs, children: pills),
    );
  }
}

/// Fait glisser la ligne de pastilles jusqu'à celle de la page en cours.
class _Revealed extends StatefulWidget {
  const _Revealed({required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  State<_Revealed> createState() => _RevealedState();
}

class _RevealedState extends State<_Revealed> {
  @override
  void initState() {
    super.initState();
    if (!widget.on) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Barre de titre bleue, avec les raccourcis dessous, pour les pages qui n'ont pas de carte bleue.
class HeroBar extends StatelessWidget implements PreferredSizeWidget {
  const HeroBar({super.key, required this.title, this.actions});

  final Widget title;
  final List<Widget>? actions;

  static const _toolbar = 60.0, _pills = 50.0;

  /// Hauteur la plus grande ; sans raccourcis, la barre est plus courte.
  @override
  Size get preferredSize => const Size.fromHeight(_toolbar + _pills);

  @override
  Widget build(BuildContext context) {
    final white = const Color(0xFFFFFFFF);
    return Theme(
      data: Theme.of(context).copyWith(
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: white,
            side: const BorderSide(color: Color(0x66FFFFFF)),
          ),
        ),
        textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: white)),
      ),
      child: AppBar(
        backgroundColor: Palette.current.hero,
        foregroundColor: white,
        iconTheme: IconThemeData(color: white, size: 24),
        actionsIconTheme: IconThemeData(color: white, size: 24),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        shape: const Border(),
        toolbarHeight: _toolbar,
        toolbarTextStyle: TypeScale.plex(14).copyWith(color: white),
        titleTextStyle: TypeScale.bricolage(21, weight: 700).copyWith(color: white, fontFeatures: const []),
        title: title,
        actions: actions,
        bottom: HeroPills.shown(context)
            ? const PreferredSize(
                preferredSize: Size.fromHeight(_pills),
                child: SizedBox(
                  height: _pills,
                  child: Align(alignment: AlignmentDirectional.topStart, child: HeroPills(oneLine: true)),
                ),
              )
            : null,
      ),
    );
  }
}

/// Pastille d'un raccourci sur fond bleu ; jaune moutarde quand elle est mise en avant.
class QuickPill extends StatelessWidget {
  const QuickPill({super.key, required this.icon, required this.label, required this.onTap, this.semanticLabel, this.primary = false, this.compact = false});

  final IconData icon;
  final String label;
  final String? semanticLabel;
  final VoidCallback onTap;
  final bool primary;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final fg = primary ? const Color(0xFF1F1B16) : const Color(0xFFFFFFFF);
    return Semantics(
      button: true,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: primary ? p.accent : const Color(0x1FFFFFFF),
        shape: StadiumBorder(side: BorderSide(color: primary ? p.accent : const Color(0x40FFFFFF))),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 11 : 14, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: compact ? 17 : 18, color: fg),
                SizedBox(width: compact ? 5 : 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: fg),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
