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
typedef QuickAction = ({HeroShortcut button, Widget Function(BuildContext) screen});

/// Les raccourcis du café, les mêmes sur l'accueil et dans le bandeau bleu des autres écrans.
List<QuickAction> quickActions(Me? me) => [
  (button: (id: 'delivery', icon: Symbols.receipt_long_rounded, label: tr('Recevoir une facture'), short: tr('Facture')), screen: (_) => const ScanScreen()),
  (button: (id: 'finish', icon: Symbols.bedtime_rounded, label: tr('Finir ma journée'), short: tr('Finir')), screen: (_) => const FinishDayScreen()),
  if (me?.canCountSales ?? false) (button: (id: 'count', icon: Symbols.calculate_rounded, label: tr('Compter les ventes'), short: tr('Compter')), screen: (_) => const CountScreen()),
  (button: (id: 'day', icon: Symbols.today_rounded, label: tr('Ma journée'), short: tr('Ma journée')), screen: (_) => const DayScreen()),
  if (me?.has('purchase_order') ?? true)
    (button: (id: 'purchase_order', icon: Symbols.shopping_cart_rounded, label: tr('Commander'), short: tr('Commander')), screen: (_) => const PurchaseOrderScreen()),
  if (me?.shows('handover') ?? false)
    (button: (id: 'handover', icon: Symbols.swap_horiz_rounded, label: tr('Ce qui reste et la casse'), short: tr('Restes')), screen: (c) => gatedScreen(c, 'handover', const HandoverScreen())),
];

/// Ouvre un raccourci par-dessus l'écran en cours : la saisie commencée dessous est gardée.
Future<void> openQuickAction(BuildContext context, QuickAction action) async {
  final next = await Navigator.push<Object?>(
    context,
    MaterialPageRoute(
      settings: RouteSettings(name: action.button.id),
      builder: action.screen,
    ),
  );
  // « Ma journée » peut renvoyer le type de document à scanner
  if (next is DocKind && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
}
