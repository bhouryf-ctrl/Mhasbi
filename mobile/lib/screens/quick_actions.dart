import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/widgets.dart';
import 'count_screen.dart';
import 'day_screen.dart';
import 'finish_day_screen.dart';
import 'handover_screen.dart';
import 'home_shell.dart';
import 'purchase_order_screen.dart';
import 'scan_screen.dart';
import 'subscription_screen.dart';

/// Un raccourci du bandeau bleu : page du menu, icône, libellé, un ou deux mots pour le téléphone, écran.
typedef QuickAction = ({String id, IconData icon, String label, String short, Widget Function(BuildContext) screen});

/// Les raccourcis du café, les mêmes sur l'accueil et en haut des autres écrans.
List<QuickAction> quickActions(Me? me) => [
  (id: 'delivery', icon: Symbols.receipt_long_rounded, label: tr('Recevoir une facture'), short: tr('Facture'), screen: (_) => const ScanScreen()),
  (id: 'finish', icon: Symbols.bedtime_rounded, label: tr('Finir ma journée'), short: tr('Finir'), screen: (_) => const FinishDayScreen()),
  if (me?.canCountSales ?? false) (id: 'count', icon: Symbols.calculate_rounded, label: tr('Compter les ventes'), short: tr('Compter'), screen: (_) => const CountScreen()),
  (id: 'day', icon: Symbols.today_rounded, label: tr('Ma journée'), short: tr('Ma journée'), screen: (_) => const DayScreen()),
  if (me?.has('purchase_order') ?? true) (id: 'purchase_order', icon: Symbols.shopping_cart_rounded, label: tr('Commander'), short: tr('Commander'), screen: (_) => const PurchaseOrderScreen()),
  if (me?.shows('handover') ?? false)
    (id: 'handover', icon: Symbols.swap_horiz_rounded, label: tr('Ce qui reste et la casse'), short: tr('Restes'), screen: (c) => gatedScreen(c, 'handover', const HandoverScreen())),
];

/// Ouvre un raccourci par-dessus l'écran en cours : la saisie commencée dessous est gardée.
Future<void> openQuickAction(BuildContext context, QuickAction action) async {
  final next = await Navigator.push<Object?>(
    context,
    MaterialPageRoute(
      settings: RouteSettings(name: action.id),
      builder: action.screen,
    ),
  );
  // « Ma journée » peut renvoyer le type de document à scanner
  if (next is DocKind && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
}

/// Bandeau bleu en haut de tous les écrans sauf l'accueil, qui a déjà son grand bandeau.
/// Sur téléphone, tous les raccourcis tiennent sur une ligne : une icône et un mot.
class QuickStrip extends StatelessWidget {
  const QuickStrip({super.key, required this.actions, required this.current, required this.enabled, required this.onOpen});

  final List<QuickAction> actions;

  /// Page affichée, si c'est l'un des raccourcis
  final String? current;

  /// Faux quand une fenêtre est ouverte sur la page
  final bool enabled;
  final ValueChanged<QuickAction> onOpen;

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        color: Palette.current.hero,
        child: SafeArea(
          bottom: false,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: tr('Raccourcis'),
            child: IgnorePointer(
              ignoring: !enabled,
              child: AnimatedOpacity(
                opacity: enabled ? 1 : 0.5,
                duration: Motion.of(context, Motion.open),
                child: phone
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Space.xxs),
                        child: Row(children: [for (final a in actions) Expanded(child: _tile(a))]),
                      )
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.xs),
                        child: Row(
                          children: [
                            for (final a in actions)
                              Padding(
                                padding: const EdgeInsetsDirectional.only(end: Space.xs),
                                child: QuickPill(icon: a.icon, label: a.label, onTap: () => _open(a), primary: a.id == current),
                              ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _open(QuickAction a) {
    if (a.id != current) onOpen(a);
  }

  Widget _tile(QuickAction a) {
    final color = a.id == current ? Palette.current.accent : Colors.white;
    return Semantics(
      button: true,
      selected: a.id == current,
      label: a.label,
      excludeSemantics: true,
      onTap: () => _open(a),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.field),
        onTap: () => _open(a),
        child: SizedBox(
          height: 54,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(a.icon, size: 22, color: color),
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    a.short,
                    maxLines: 1,
                    style: TypeScale.plex(11, weight: FontWeight.w600).copyWith(color: color),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pastille d'un raccourci sur fond bleu ; safran pour la première ou pour la page en cours.
class QuickPill extends StatelessWidget {
  const QuickPill({super.key, required this.icon, required this.label, required this.onTap, this.primary = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final fg = primary ? const Color(0xFF1F1B16) : const Color(0xFFFFFFFF);
    return Material(
      color: primary ? p.accent : const Color(0x1FFFFFFF),
      shape: StadiumBorder(side: BorderSide(color: primary ? p.accent : const Color(0x40FFFFFF))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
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
    );
  }
}
