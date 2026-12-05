import 'package:material_ui/material_ui.dart';

import 'dashboard_screen.dart';
import 'documents_screen.dart';
import 'management_screen.dart';
import 'scan_screen.dart';
import 'stock_screen.dart';

/// Les cinq onglets de l'application ; le scanner est au centre, à portée de pouce.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static void goTo(BuildContext context, int tab, {Object? argument}) =>
      context.findAncestorStateOfType<_HomeShellState>()?.select(tab, argument: argument);

  static const home = 0, stock = 1, scan = 2, documents = 3, management = 4;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  /// Les onglets sont recréés à chaque visite pour afficher des chiffres à jour.
  int _generation = 0;
  Object? _argument;

  void select(int tab, {Object? argument}) => setState(() => (_tab = tab, _generation++, _argument = argument));

  @override
  Widget build(BuildContext context) {
    final screens = [
      const DashboardScreen(),
      const StockScreen(),
      ScanScreen(initialKind: _argument is DocKind ? _argument as DocKind : DocKind.invoice),
      const DocumentsScreen(),
      const ManagementScreen(),
    ];
    return Scaffold(
      body: KeyedSubtree(key: ValueKey('$_tab-$_generation'), child: screens[_tab]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: select,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Accueil'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'Stock'),
          NavigationDestination(icon: Icon(Icons.document_scanner_outlined), selectedIcon: Icon(Icons.document_scanner), label: 'Scanner'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Documents'),
          NavigationDestination(icon: Icon(Icons.account_balance_outlined), selectedIcon: Icon(Icons.account_balance), label: 'Gestion'),
        ],
      ),
    );
  }
}
