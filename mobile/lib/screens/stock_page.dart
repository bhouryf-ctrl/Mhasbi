import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'handover_screen.dart';
import 'stock_screen.dart';
import 'subscription_screen.dart';

/// « Stock et pertes » en une page : le stock, et le comptage de fin de service dans un deuxième onglet.
/// Réservée au gérant et au propriétaire ; l'employé ouvre directement [HandoverScreen], sans le stock.
class StockPage extends StatefulWidget {
  const StockPage({super.key, this.initialCounting = false, this.onTab});

  /// Argument du menu : ouvrir sur « Restants et casse »
  static const counting = 'counting';

  final bool initialCounting;

  /// Prévient le menu, pour que l'adresse suive l'onglet
  final ValueChanged<bool>? onTab;

  @override
  State<StockPage> createState() => _StockPageState();
}

class _StockPageState extends State<StockPage> {
  late bool _counting = widget.initialCounting;

  /// Un onglet se charge à sa première ouverture, puis garde sa saisie
  late final _opened = {_counting};
  int _refresh = 0;

  void _pick(bool counting) {
    if (counting == _counting) return;
    if (counting && (SessionScope.of(context).me?.locked('handover') ?? false)) {
      openFeature(context, 'handover', const HandoverScreen());
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _counting = counting;
      // Une casse notée change le stock, et une perte change ce qui est attendu : l'onglet déjà ouvert se relit
      if (!_opened.add(counting)) _refresh++;
    });
    widget.onTab?.call(counting);
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    if (!(me?.shows('handover') ?? true)) return const StockScreen();
    final locked = me?.locked('handover') ?? false;
    Widget view(bool counting, Widget screen) => ExcludeFocus(
      excluding: counting != _counting,
      child: _opened.contains(counting)
          ? BandTabs(
              title: tr('Stock et pertes'),
              bar: _TabBar(counting: counting, locked: locked, onPick: _pick),
              child: screen,
            )
          : const SizedBox.shrink(),
    );
    return IndexedStack(
      index: _counting ? 1 : 0,
      sizing: StackFit.expand,
      children: [view(false, StockScreen(refresh: _refresh)), view(true, HandoverScreen(refresh: _refresh))],
    );
  }
}

/// Les deux onglets, soulignés en bleu : sur toute la largeur au téléphone, à gauche sur ordinateur.
class _TabBar extends StatelessWidget {
  const _TabBar({required this.counting, required this.locked, required this.onPick});

  final bool counting;
  final bool locked;
  final ValueChanged<bool> onPick;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    final strong = p.isDark ? p.ink : p.primary;
    Widget tab(bool value, IconData icon, String label) {
      final on = value == counting;
      final color = on ? strong : p.inkSecondary;
      return Semantics(
        button: true,
        selected: on,
        child: InkWell(
          onTap: () => onPick(value),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.field)),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: EdgeInsets.symmetric(horizontal: phone ? 6 : 18, vertical: 6),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: on ? strong : Colors.transparent, width: 3)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(label, textAlign: TextAlign.center, style: Txt.strong.copyWith(color: color, height: 1.2)),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final stock = tab(false, Symbols.inventory_2_rounded, tr('Stock'));
    final second = tab(true, locked ? Symbols.lock_rounded : Symbols.checklist_rounded, tr('Restants et casse'));
    // Le repère du guide n'existe qu'une fois : sur l'onglet du stock, d'où l'on part
    final count = counting ? second : GuideTarget('stock.handover', child: second);
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(children: phone ? [Expanded(flex: 2, child: stock), Expanded(flex: 3, child: count)] : [stock, count]),
    );
  }
}
