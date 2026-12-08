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
    final extended = MediaQuery.sizeOf(context).width >= 1100;
    final items = [
      (Icons.home_outlined, tr('Accueil')),
      (Icons.upload_file_outlined, tr('Ajouter un document')),
      (Icons.receipt_long_outlined, tr('Documents')),
      (Icons.inventory_2_outlined, tr('Stock')),
      (Icons.calendar_month_outlined, tr('Planning')),
      (Icons.account_balance_outlined, tr('Gestion')),
    ];
    return Container(
      width: extended ? 232 : 88,
      color: AppColors.slate,
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // En-tête : logo et nom de l'établissement
          Container(
            color: AppColors.slateDark,
            padding: EdgeInsets.symmetric(horizontal: extended ? 16 : 8, vertical: 14),
            child: Row(mainAxisAlignment: extended ? MainAxisAlignment.start : MainAxisAlignment.center, children: [
              Image.asset('assets/logo.png', width: 36, height: 36, semanticLabel: 'Logo Mhasbi'),
              if (extended) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Mhasbi', style: TextStyle(fontFamily: 'Audiowide', fontSize: 18, color: Colors.white)),
                    if (cafe != null) Text(cafe, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 12.5)),
                  ]),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 8),
          for (final (i, (icon, label)) in items.indexed)
            _MenuItem(icon: icon, label: label, selected: i == selected, extended: extended, onTap: () => onSelected(i)),
          const Spacer(),
          const Divider(color: Color(0x22FFFFFF)),
          _MenuItem(
            icon: Icons.settings_outlined,
            label: tr('Réglages'),
            selected: false,
            extended: extended,
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.icon, required this.label, required this.selected, required this.extended, required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : const Color(0xD9FFFFFF);
    final content = extended
        ? Row(children: [
            Icon(icon, color: fg, size: 21),
            const SizedBox(width: 14),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, fontSize: 14))),
          ])
        : Column(children: [
            Icon(icon, color: fg, size: 22),
            const SizedBox(height: 4),
            Text(label, maxLines: 2, textAlign: TextAlign.center, style: TextStyle(color: fg, fontSize: 11, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
          ]);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppColors.slateDark : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          hoverColor: const Color(0x14FFFFFF),
          child: Container(
            decoration: BoxDecoration(
              border: BorderDirectional(start: BorderSide(color: selected ? AppColors.gold : Colors.transparent, width: 3)),
            ),
            padding: EdgeInsets.symmetric(horizontal: extended ? 16 : 6, vertical: extended ? 12 : 10),
            child: content,
          ),
        ),
      ),
    );
  }
}
