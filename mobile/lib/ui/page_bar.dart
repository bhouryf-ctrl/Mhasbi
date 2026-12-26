import 'package:material_ui/material_ui.dart';

import 'band.dart';
import 'tokens.dart';

/// Un raccourci : page du menu, icône, libellé, un ou deux mots pour le téléphone.
typedef Shortcut = ({String id, IconData icon, String label, String short});

/// Faut-il une flèche de retour ? Pas sur ordinateur pour une page du menu : le menu suffit.
bool showsBack(BuildContext context) {
  final route = ModalRoute.of(context);
  if (!Navigator.canPop(context)) return false;
  return route?.settings.name == null || MediaQuery.sizeOf(context).width < Breakpoints.desktop;
}

/// Bandeau d'une page à titre simple : titre sur une ligne, actions à droite, puis Pastrami.
class PageBar extends StatelessWidget implements PreferredSizeWidget {
  const PageBar({super.key, required this.title, this.actions});

  final Widget title;
  final List<Widget>? actions;

  @override
  Size get preferredSize => Size.fromHeight(TypeScale.desktop ? 64 + Space.m + Space.xs : 64);

  @override
  Widget build(BuildContext context) => BandBar(title: title, actions: actions ?? const []);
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
            style: IconButton.styleFrom(backgroundColor: Palette.current.accent, foregroundColor: const Color(0xFF1F1B16)),
            icon: Icon(icon, size: 24, color: const Color(0xFF1F1B16)),
          ),
  );
}
