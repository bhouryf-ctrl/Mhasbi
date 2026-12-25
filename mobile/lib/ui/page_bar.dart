import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Un raccourci : page du menu, icône, libellé, un ou deux mots pour le téléphone.
typedef Shortcut = ({String id, IconData icon, String label, String short});

/// Faut-il une flèche de retour ? Pas sur ordinateur pour une page du menu : le menu suffit.
bool showsBack(BuildContext context) {
  final route = ModalRoute.of(context);
  if (!Navigator.canPop(context)) return false;
  return route?.settings.name == null || MediaQuery.sizeOf(context).width < Breakpoints.desktop;
}

/// Flèche de retour seule, au-dessus d'une page qui a son propre titre.
PreferredSizeWidget? backBar(BuildContext context) => showsBack(context) ? AppBar(toolbarHeight: 44) : null;

/// Titre d'une page sans autre en-tête : même taille et même marge que [PageHeader], actions à droite.
class PageBar extends StatelessWidget implements PreferredSizeWidget {
  const PageBar({super.key, required this.title, this.actions});

  final Widget title;
  final List<Widget>? actions;

  static const _height = 72.0;

  @override
  Size get preferredSize => const Size.fromHeight(_height);

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final back = showsBack(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Material(
      color: p.background,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, box) {
            final side = box.maxWidth > Breakpoints.content + 2 * Space.l ? (box.maxWidth - Breakpoints.content) / 2 : (box.maxWidth >= Breakpoints.tablet ? Space.l : Space.m);
            return SizedBox(
              height: _height,
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: back ? side - Space.s : side, end: actions == null ? side : side - Space.xs, top: Space.xs),
                child: Row(
                  children: [
                    if (back) ...[
                      IconButton(
                        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(rtl ? Symbols.arrow_forward_rounded : Symbols.arrow_back_rounded, size: 24, color: p.ink),
                      ),
                      const SizedBox(width: Space.xxs),
                    ],
                    Expanded(
                      child: DefaultTextStyle.merge(
                        style: back ? TypeScale.h1.copyWith(fontSize: TypeScale.phone ? 22 : 26, height: 1.25) : TypeScale.h1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        child: Semantics(header: true, child: title),
                      ),
                    ),
                    ...?actions,
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Action principale d'une page à en-tête simple : libellé complet, ou icône seule quand la place manque.
class PageAction extends StatelessWidget {
  const PageAction({super.key, required this.onPressed, required this.icon, required this.label});

  final VoidCallback? onPressed;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(end: Space.xs),
    child: MediaQuery.sizeOf(context).width >= Breakpoints.tablet
        ? FilledButton.icon(onPressed: onPressed, icon: Icon(icon, size: 20), label: Text(label))
        : IconButton.filled(
            onPressed: onPressed,
            tooltip: label,
            style: IconButton.styleFrom(
              backgroundColor: Palette.current.primary,
              foregroundColor: Palette.current.onPrimary,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
            ),
            icon: Icon(icon, size: 24, color: Palette.current.onPrimary),
          ),
  );
}
