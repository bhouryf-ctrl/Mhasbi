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
PreferredSizeWidget? backBar(BuildContext context) => showsBack(context) ? AppBar(toolbarHeight: 48) : null;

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
