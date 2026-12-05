import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'dashboard_screen.dart';
import 'documents_screen.dart';
import 'employee_home.dart';
import 'management_screen.dart';
import 'planning_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'stock_screen.dart';

/// Navigation principale.
/// Téléphone : cinq onglets en bas, le scanner au centre, à portée de pouce.
/// Ordinateur : menu latéral avec, en plus, le planning et les réglages.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static void goTo(BuildContext context, int tab, {Object? argument}) =>
      context.findAncestorStateOfType<_HomeShellState>()?.select(tab, argument: argument);

  static const home = 0, stock = 1, scan = 2, documents = 3, management = 4, planning = 5;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  /// Les onglets sont recréés à chaque visite pour afficher des chiffres à jour.
  int _generation = 0;
  Object? _argument;

  void select(int tab, {Object? argument}) => setState(() => (_tab = tab, _generation++, _argument = argument));

  /// Ordre des entrées du menu latéral (indices d'onglets).
  static const _railOrder = [HomeShell.home, HomeShell.scan, HomeShell.documents, HomeShell.stock, HomeShell.planning, HomeShell.management];

  @override
  Widget build(BuildContext context) {
    if (!(SessionScope.of(context).me?.canManage ?? true)) return const EmployeeHome();
    final wide = isWide(context);
    // Le planning n'a pas d'onglet sur téléphone : il reste dans Gestion
    final tab = !wide && _tab == HomeShell.planning ? HomeShell.management : _tab;
    final screens = [
      const DashboardScreen(),
      const StockScreen(),
      ScanScreen(initialKind: _argument is DocKind ? _argument as DocKind : DocKind.invoice),
      const DocumentsScreen(),
      const ManagementScreen(),
      const PlanningScreen(),
    ];
    final body = KeyedSubtree(key: ValueKey('$tab-$_generation'), child: screens[tab]);

    if (wide) {
      return Scaffold(
        body: Row(children: [
          _SideMenu(
            selected: _railOrder.indexOf(tab),
            onSelected: (i) => select(_railOrder[i]),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: select,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: tr('Accueil')),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: tr('Stock')),
          NavigationDestination(icon: Icon(Icons.document_scanner_outlined), selectedIcon: Icon(Icons.document_scanner), label: tr('Scanner')),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: tr('Documents')),
          NavigationDestination(icon: Icon(Icons.account_balance_outlined), selectedIcon: Icon(Icons.account_balance), label: tr('Gestion')),
        ],
      ),
    );
  }
}

class _SideMenu extends StatelessWidget {
  const _SideMenu({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final cafe = SessionScope.of(context).me?.cafe;
    return NavigationRail(
      extended: MediaQuery.sizeOf(context).width >= 1100,
      minExtendedWidth: 220,
      selectedIndex: selected,
      onDestinationSelected: onSelected,
      labelType: MediaQuery.sizeOf(context).width >= 1100 ? NavigationRailLabelType.none : NavigationRailLabelType.all,
      leading: Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 20),
        child: Column(children: [
          Image.asset('assets/logo.png', width: 44, height: 44, semanticLabel: 'Logo Mhasbi'),
          const SizedBox(height: 6),
          const Text('Mhasbi', style: TextStyle(fontFamily: 'Audiowide', fontSize: 18, color: Color(0xFF123C8C))),
          if (cafe != null && MediaQuery.sizeOf(context).width >= 1100)
            SizedBox(
              width: 190,
              child: Text(cafe, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted)),
            ),
        ]),
      ),
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: IconButton(
              tooltip: tr('Réglages'),
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
            ),
          ),
        ),
      ),
      destinations: [
        NavigationRailDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: Text(tr('Accueil'))),
        NavigationRailDestination(icon: Icon(Icons.upload_file_outlined), selectedIcon: Icon(Icons.upload_file), label: Text(tr('Ajouter un document'))),
        NavigationRailDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: Text(tr('Documents'))),
        NavigationRailDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: Text(tr('Stock'))),
        NavigationRailDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: Text(tr('Planning'))),
        NavigationRailDestination(icon: Icon(Icons.account_balance_outlined), selectedIcon: Icon(Icons.account_balance), label: Text(tr('Gestion'))),
      ],
    );
  }
}
