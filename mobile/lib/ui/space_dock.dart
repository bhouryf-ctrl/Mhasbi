import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import 'pastrami.dart';
import 'tokens.dart';

/// Un espace du dock : icône, nom, nom court (tablette, téléphone), description (infobulle) et pastille.
typedef DockSpace = ({String id, IconData icon, String label, String short, String description, int badge});

/// Ressort doux : le fond de l'espace actif dépasse un peu sa place, puis s'y pose.
class _Spring extends Curve {
  const _Spring();

  @override
  double transformInternal(double t) => 1 - math.exp(-7 * t) * math.cos(9 * t);
}

/// Dock flottant des espaces, en forme de pilule, posé en bas de la zone de contenu.
/// Le fond de l'espace actif glisse d'un espace à l'autre ; la boule de Pastrami se range à côté.
class SpaceDock extends StatefulWidget {
  const SpaceDock({super.key, required this.spaces, required this.current, required this.onSelect, this.onMenu, this.compact = false, this.fullWidth = false, this.visible = true});

  /// Hauteur du dock, pour la marge du contenu au-dessus.
  static const height = 64.0;

  final List<DockSpace> spaces;
  final String current;
  final ValueChanged<String> onSelect;

  /// Bouton du menu de l'espace (tablette, téléphone : le menu est dans un tiroir)
  final VoidCallback? onMenu;

  /// Noms courts (tablette, téléphone)
  final bool compact;

  /// Toute la largeur (téléphone)
  final bool fullWidth;

  /// Caché pendant une saisie : Pastrami reprend sa place habituelle.
  final bool visible;

  @override
  State<SpaceDock> createState() => _SpaceDockState();
}

class _SpaceDockState extends State<SpaceDock> {
  final _key = GlobalKey();

  void _report() {
    if (!mounted) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    final rect = widget.visible && box != null && box.hasSize && box.attached ? box.localToGlobal(Offset.zero) & box.size : null;
    if (PastramiDock.rect.value != rect) PastramiDock.rect.value = rect;
    PastramiDock.phone.value = widget.fullWidth;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => PastramiDock.rect.value = null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    final p = Palette.current;
    final n = widget.spaces.length;
    final index = math.max(0, widget.spaces.indexWhere((s) => s.id == widget.current));
    const pad = 6.0;
    const menuWidth = 52.0;
    return LayoutBuilder(
      builder: (context, box) {
        final menu = widget.onMenu == null ? 0.0 : menuWidth;
        final item = widget.fullWidth ? (box.maxWidth - 2 * pad - 2 - menu) / n : (widget.compact ? 104.0 : 136.0);
        final dark = p.isDark;
        return Container(
          key: _key,
          height: SpaceDock.height,
          width: widget.fullWidth ? box.maxWidth : null,
          padding: const EdgeInsets.all(pad),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: dark ? p.borderStrong : p.border),
            // Ombre chaude marquée, sur deux niveaux
            boxShadow: [
              BoxShadow(
                color: p.shadow.withValues(alpha: dark ? 0.5 : 0.16),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
              BoxShadow(
                color: p.shadow.withValues(alpha: dark ? 0.35 : 0.08),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.onMenu != null)
                SizedBox(
                  width: menuWidth,
                  child: Semantics(
                    button: true,
                    label: tr('Menu de l\'espace'),
                    excludeSemantics: true,
                    child: Tooltip(
                      message: tr('Menu de l\'espace'),
                      child: InkResponse(
                        onTap: widget.onMenu,
                        radius: 26,
                        child: Icon(Symbols.menu_rounded, color: p.inkSecondary, size: 24),
                      ),
                    ),
                  ),
                ),
              SizedBox(
                width: item * n,
                child: Stack(
                  children: [
                    // Fond de l'espace actif : il glisse, avec un petit ressort
                    AnimatedPositionedDirectional(
                      duration: Motion.of(context, const Duration(milliseconds: 520)),
                      curve: const _Spring(),
                      start: index * item,
                      top: 0,
                      bottom: 0,
                      width: item,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: dark ? p.accent.withValues(alpha: 0.18) : p.accentSoft, borderRadius: BorderRadius.circular(18)),
                      ),
                    ),
                    Row(
                      children: [
                        for (final s in widget.spaces)
                          SizedBox(
                            width: item,
                            child: _DockButton(space: s, on: s.id == widget.current, compact: widget.compact, onTap: () => widget.onSelect(s.id)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DockButton extends StatefulWidget {
  const _DockButton({required this.space, required this.on, required this.compact, required this.onTap});

  final DockSpace space;
  final bool on;
  final bool compact;
  final VoidCallback onTap;

  @override
  State<_DockButton> createState() => _DockButtonState();
}

class _DockButtonState extends State<_DockButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final s = widget.space;
    final on = widget.on;
    final fg = on ? (p.isDark ? p.accent : p.primary) : (_hover ? p.ink : p.inkSecondary);
    final label = widget.compact ? s.short : s.label;
    return Semantics(
      button: true,
      selected: on,
      label: tr('Espace {0}', [s.label]),
      hint: s.description,
      excludeSemantics: true,
      child: Tooltip(
        message: '${s.label} · ${s.description}',
        waitDuration: const Duration(milliseconds: 350),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: widget.onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedScale(
                      scale: on ? 1.14 : 1,
                      duration: Motion.of(context, const Duration(milliseconds: 260)),
                      curve: Curves.easeOutBack,
                      child: Icon(s.icon, size: 23, color: fg, fill: on ? 1 : 0, weight: on ? 600 : 400),
                    ),
                    // Pastille : quelque chose à traiter dans cet espace
                    if (s.badge > 0)
                      PositionedDirectional(
                        top: -5,
                        end: -12,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 18),
                          height: 18,
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: p.terracotta,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: p.surface, width: 2),
                          ),
                          child: Text(
                            s.badge > 99 ? '99+' : '${s.badge}',
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, height: 1, fontFamily: Fonts.body),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: Fonts.body, fontSize: 12, height: 1.1, color: fg, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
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
