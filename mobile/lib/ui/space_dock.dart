import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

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

/// Dit aux pages que Pastrami est déjà à côté du dock : l'en-tête ne le montre pas une seconde fois.
class DockScope extends InheritedWidget {
  const DockScope({super.key, required this.hasHelp, required super.child});

  final bool hasHelp;

  static bool helpShown(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DockScope>()?.hasHelp ?? false;

  @override
  bool updateShouldNotify(DockScope old) => old.hasHelp != hasHelp;
}

/// Dock flottant des espaces : barre bleu nuit, l'espace actif sur un fond safran qui glisse de l'un à l'autre.
/// Sauf sur téléphone, Pastrami attend à côté, dans son bouton rond.
class SpaceDock extends StatelessWidget {
  const SpaceDock({super.key, required this.spaces, required this.current, required this.onSelect, this.compact = false, this.fullWidth = false});

  /// Hauteur du dock, pour la marge du contenu au-dessus.
  static const height = 64.0;

  final List<DockSpace> spaces;
  final String current;
  final ValueChanged<String> onSelect;

  /// Noms courts (tablette, téléphone)
  final bool compact;

  /// Toute la largeur (téléphone)
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final n = spaces.length;
    final index = math.max(0, spaces.indexWhere((s) => s.id == current));
    const pad = 6.0;
    return LayoutBuilder(
      builder: (context, box) {
        final help = fullWidth ? 0.0 : SpaceDock.height + Space.s;
        final room = (box.maxWidth - help - 2 * pad - 2) / n;
        final item = fullWidth ? room : math.min(room, compact ? 104.0 : 146.0);
        final dark = p.isDark;
        final shadow = [
          BoxShadow(
            color: p.shadow.withValues(alpha: dark ? 0.5 : 0.3),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ];
        final bar = Container(
          height: SpaceDock.height,
          width: fullWidth ? box.maxWidth : null,
          padding: const EdgeInsets.all(pad),
          decoration: BoxDecoration(
            color: p.sidebar,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0x26FFFFFF)),
            boxShadow: shadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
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
                        decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(16)),
                      ),
                    ),
                    Row(
                      children: [
                        for (final s in spaces)
                          SizedBox(
                            width: item,
                            child: _DockButton(space: s, on: s.id == current, compact: compact, onTap: () => onSelect(s.id)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        if (fullWidth) return bar;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            bar,
            const SizedBox(width: Space.s),
            PastramiHelp(
              builder: (context, open, news) => Tooltip(
                message: tr('Demander à Pastrami'),
                child: Semantics(
                  button: true,
                  label: tr('Demander à Pastrami'),
                  excludeSemantics: true,
                  child: DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: shadow),
                    child: Material(
                      color: p.sidebar,
                      shape: const CircleBorder(side: BorderSide(color: Color(0x26FFFFFF))),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: open,
                        child: SizedBox.square(
                          dimension: SpaceDock.height,
                          child: Center(child: PastramiFace(size: 46, tip: news)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Fond de l'espace actif et texte posé dessus.
const _gold = Color(0xFFFFC432);
const _onGold = Color(0xFF17223F);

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
    final fg = on ? _onGold : (_hover ? Colors.white : const Color(0xFFC5CFE6));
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
                            color: p.isDark ? p.dangerSoft : p.danger,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: on ? _gold : p.sidebar, width: 2),
                          ),
                          child: Text(
                            s.badge > 99 ? '99+' : '${s.badge}',
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600, height: 1, fontFamily: Fonts.body),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  // Sur un petit écran, le nom rétrécit au lieu d'être coupé
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(fontFamily: Fonts.body, fontFamilyFallback: Fonts.fallback, fontSize: 13, height: 1.1, color: fg, fontWeight: on ? FontWeight.w600 : FontWeight.w500),
                    ),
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
