import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'attendance_screen.dart';
import 'catalog_screen.dart';
import 'count_screen.dart';
import 'dashboard_screen.dart';
import 'day_screen.dart';
import 'documents_screen.dart';
import 'employee_home.dart';
import 'expenses_screen.dart';
import 'handover_screen.dart';
import 'management_screen.dart';
import 'orders_screen.dart';
import 'payroll_screen.dart';
import 'planning_screen.dart';
import 'purchase_order_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'stock_screen.dart';
import 'subscription_screen.dart';
import 'summary_screen.dart';
import 'suppliers_screen.dart';
import 'treasury_screen.dart';

/// Navigation principale.
/// Téléphone : cinq onglets en bas, le scanner au centre, à portée de pouce.
/// Ordinateur : menu latéral avec, en plus, le planning et les réglages. Le menu reste affiché sur
/// toutes les pages : elles s'ouvrent à côté de lui, dans la zone de contenu.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static void goTo(BuildContext context, int tab, {Object? argument}) => context.findAncestorStateOfType<_HomeShellState>()?.select(tab, argument: argument);

  static const home = 0, stock = 1, scan = 2, documents = 3, management = 4, planning = 5;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  /// Les onglets sont recréés à chaque visite pour afficher des chiffres à jour.
  int _generation = 0;
  Object? _argument;

  /// Navigation de la zone de contenu (ordinateur) : les pages s'y ouvrent, le menu reste à côté.
  final _content = GlobalKey<NavigatorState>();

  /// Libellé de la page ouverte depuis le menu, pour la mettre en avant ; null : un onglet.
  String? _page;
  int _pageId = 0;

  void select(int tab, {Object? argument}) => setState(() => (_tab = tab, _generation++, _argument = argument, _page = null));

  /// Ouvre une page du menu dans la zone de contenu, à la place de la page déjà ouverte.
  Future<void> openPage(String label, Widget Function() screen) async {
    final id = ++_pageId;
    setState(() => _page = label);
    final content = _content.currentState;
    final route = MaterialPageRoute<Object>(builder: (_) => screen());
    final Future<Object?> closed;
    if (content == null) {
      closed = Navigator.push(context, route);
    } else {
      content.popUntil((r) => r.isFirst);
      closed = content.push(route);
    }
    final next = await closed;
    if (!mounted) return;
    if (id == _pageId) setState(() => _page = null);
    // « Ma journée » peut renvoyer le type de document à scanner
    if (next is DocKind) select(HomeShell.scan, argument: next);
  }

  /// Ordre des entrées du menu latéral (indices d'onglets).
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
    final key = ValueKey('$tab-$_generation');

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            _SideMenu(selected: tab, current: _page, onSelected: select, onOpen: openPage),
            // Les pages ouvertes depuis un écran (Réglages, Commandes…) restent dans cette zone ;
            // un nouvel onglet referme les pages ouvertes par-dessus
            // Zone à part pour l'accessibilité : sans elle, les pages de la zone masqueraient le menu aux lecteurs d'écran
            Expanded(
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                child: NavigatorPopHandler<Object?>(
                  onPopWithResult: (_) => _content.currentState?.maybePop(),
                  child: Navigator(
                    key: _content,
                    pages: [MaterialPage<void>(key: key, child: screens[tab])],
                    onDidRemovePage: (_) {},
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final body = KeyedSubtree(key: key, child: screens[tab]);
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

/// Une entrée du menu latéral : un onglet ou un écran ouvert par-dessus.
typedef _Entry = ({IconData icon, String label, int? tab, Widget Function()? screen, bool locked});

/// Un domaine du menu : un groupe d'entrées qui s'ouvre et se ferme.
typedef _Group = ({IconData icon, String title, List<_Entry> entries});

class _SideMenu extends StatefulWidget {
  const _SideMenu({required this.selected, required this.current, required this.onSelected, required this.onOpen});

  final int selected;

  /// Page ouverte depuis le menu (son libellé), mise en avant à la place de l'onglet.
  final String? current;
  final ValueChanged<int> onSelected;
  final Future<void> Function(String label, Widget Function() screen) onOpen;

  @override
  State<_SideMenu> createState() => _SideMenuState();
}

class _SideMenuState extends State<_SideMenu> {
  /// Domaine ouvert (un seul à la fois) ; null : celui de la page en cours.
  String? _open;
  bool _closedByUser = false;

  @override
  void didUpdateWidget(_SideMenu old) {
    super.didUpdateWidget(old);
    // Nouvelle page : son domaine s'ouvre
    if (old.selected != widget.selected || old.current != widget.current) {
      _open = null;
      _closedByUser = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected, current = widget.current;
    final session = SessionScope.of(context);
    final me = session.me;
    final extended = MediaQuery.sizeOf(context).width >= 1100;
    // Fonctionnalités fermées par l'éditeur : absentes du menu ; hors formule : un cadenas mène aux formules (propriétaire)
    bool shows(String feature) => me?.shows(feature) ?? true;
    bool locked(String feature) => me?.locked(feature) ?? false;
    _Entry tab(IconData icon, String label, int tab) => (icon: icon, label: label, tab: tab, screen: null, locked: false);
    _Entry page(IconData icon, String label, Widget Function() screen) => (icon: icon, label: label, tab: null, screen: screen, locked: false);
    _Entry feature(String feature, IconData icon, String label, Widget Function() screen) =>
        locked(feature) ? (icon: icon, label: label, tab: null, screen: () => SubscriptionScreen(feature: feature), locked: true) : page(icon, label, screen);
    final home = tab(Icons.home_outlined, tr('Accueil'), HomeShell.home);
    final groups = <_Group>[
      (
        icon: Icons.today_outlined,
        title: tr('Ma journée'),
        entries: [page(Icons.today_outlined, tr('Ma journée'), () => const DayScreen()), page(Icons.summarize_outlined, tr('Résumé du jour'), () => const SummaryScreen())],
      ),
      (
        icon: Icons.room_service_outlined,
        title: tr('Salle et ventes'),
        entries: [
          if (shows('express_order')) feature('express_order', Icons.room_service_outlined, tr('Commandes'), () => const OrdersScreen()),
          if ((me?.canCountSales ?? false) || locked('sales_count')) feature('sales_count', Icons.calculate_outlined, tr('Comptage des ventes'), () => const CountScreen()),
          if (shows('handover')) feature('handover', Icons.swap_horiz, tr('Passation de service'), () => const HandoverScreen()),
          page(Icons.restaurant_menu, tr('Carte et prix'), () => const CatalogScreen()),
        ],
      ),
      (
        icon: Icons.inventory_2_outlined,
        title: tr('Stock et achats'),
        entries: [
          tab(Icons.inventory_2_outlined, tr('Stock'), HomeShell.stock),
          if (shows('purchase_order')) feature('purchase_order', Icons.shopping_cart_outlined, tr('Bon de commande'), () => const PurchaseOrderScreen()),
          page(Icons.local_shipping_outlined, tr('Fournisseurs'), () => const SuppliersScreen()),
        ],
      ),
      (
        icon: Icons.receipt_long_outlined,
        title: tr('Documents'),
        entries: [tab(Icons.upload_file_outlined, tr('Ajouter un document'), HomeShell.scan), tab(Icons.receipt_long_outlined, tr('Factures et clôtures'), HomeShell.documents)],
      ),
      (
        icon: Icons.account_balance_outlined,
        title: tr('Finances'),
        entries: [
          tab(Icons.account_balance_outlined, tr('Gestion'), HomeShell.management),
          if (shows('treasury')) feature('treasury', Icons.account_balance_wallet_outlined, tr('Trésorerie'), () => const TreasuryScreen()),
          if (shows('treasury')) feature('treasury', Icons.request_quote_outlined, tr('Charges'), () => const ExpensesScreen()),
        ],
      ),
      (
        icon: Icons.groups_outlined,
        title: tr('Équipe'),
        entries: [
          if (locked('planning'))
            feature('planning', Icons.calendar_month_outlined, tr('Planning'), () => const PlanningScreen())
          else if (shows('planning'))
            tab(Icons.calendar_month_outlined, tr('Planning'), HomeShell.planning),
          if (shows('planning')) feature('planning', Icons.how_to_reg_outlined, tr('Présence'), () => const AttendanceScreen()),
          if (shows('payroll')) feature('payroll', Icons.badge_outlined, tr('Paie'), () => const PayrollScreen()),
        ],
      ),
    ].where((g) => g.entries.isNotEmpty).toList();

    bool isSelected(_Entry e) => e.tab != null ? current == null && e.tab == selected : e.label == current;
    // Domaine de la page en cours, ouvert d'office ; un clic sur un autre domaine l'ouvre à sa place
    final active = groups.where((g) => g.entries.any(isSelected)).firstOrNull?.title;
    final open = _closedByUser ? _open : (_open ?? active);
    void toggle(String title) => setState(() {
      _open = open == title ? null : title;
      _closedByUser = true;
    });

    void go(_Entry e) => e.tab != null ? widget.onSelected(e.tab!) : widget.onOpen(e.label, e.screen!);
    void settings() => widget.onOpen(tr('Réglages'), () => const SettingsScreen());

    return Container(
      width: extended ? 248 : 88,
      color: AppColors.slate,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // En-tête : logo et nom de l'établissement
            Container(
              color: AppColors.slateDark,
              padding: EdgeInsets.symmetric(horizontal: extended ? 16 : 8, vertical: 14),
              child: Row(
                mainAxisAlignment: extended ? MainAxisAlignment.start : MainAxisAlignment.center,
                children: [
                  Image.asset('assets/logo.png', width: 36, height: 36, semanticLabel: 'Logo Mhasbi'),
                  if (extended) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Text(
                                'Mhasbi',
                                style: TextStyle(fontFamily: 'Audiowide', fontSize: 18, color: Colors.white),
                              ),
                              SizedBox(width: 8),
                              Text(
                                'محاسبي',
                                textDirection: TextDirection.rtl,
                                style: TextStyle(fontFamily: 'NotoSansArabic', fontWeight: FontWeight.w700, fontSize: 15, color: AppColors.gold),
                              ),
                            ],
                          ),
                          if (me != null)
                            Text(
                              me.cafe,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 12.5),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 8),
                children: [
                  _MenuItem(icon: home.icon, label: home.label, selected: isSelected(home), extended: extended, onTap: () => go(home)),
                  for (final g in groups) ...[
                    _GroupHeader(icon: g.icon, title: g.title, open: open == g.title, active: g.title == active, extended: extended, onTap: () => toggle(g.title)),
                    if (open == g.title)
                      for (final e in g.entries) _MenuItem(icon: e.icon, label: e.label, locked: e.locked, selected: isSelected(e), extended: extended, nested: true, onTap: () => go(e)),
                  ],
                ],
              ),
            ),
            // Pied : utilisateur connecté, réglages et déconnexion
            Container(
              color: AppColors.slateDark,
              padding: EdgeInsets.symmetric(horizontal: extended ? 12 : 6, vertical: 10),
              child: extended
                  ? Row(
                      children: [
                        CircleAvatar(
                          radius: 17,
                          backgroundColor: AppColors.gold,
                          child: Text(
                            _initials(me?.displayName ?? ''),
                            style: const TextStyle(color: AppColors.slateDark, fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                me?.displayName ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              Text(
                                me?.roleLabel ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: tr('Réglages'),
                          icon: const Icon(Icons.settings_outlined, color: Color(0xD9FFFFFF), size: 20),
                          onPressed: settings,
                        ),
                        IconButton(
                          tooltip: tr('Se déconnecter'),
                          icon: const Icon(Icons.logout, color: Color(0xD9FFFFFF), size: 20),
                          onPressed: session.logout,
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        IconButton(
                          tooltip: tr('Réglages'),
                          icon: const Icon(Icons.settings_outlined, color: Color(0xD9FFFFFF)),
                          onPressed: settings,
                        ),
                        IconButton(
                          tooltip: tr('Se déconnecter'),
                          icon: const Icon(Icons.logout, color: Color(0xD9FFFFFF)),
                          onPressed: session.logout,
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return (parts.first[0] + (parts.length > 1 ? parts[1][0] : '')).toUpperCase();
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.icon, required this.label, required this.selected, required this.extended, required this.onTap, this.locked = false, this.nested = false});

  /// Entrée d'un domaine : décalée sous son titre.
  final bool nested;

  final IconData icon;
  final bool locked;
  final String label;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : const Color(0xD9FFFFFF);
    final color = !extended && nested && !selected ? const Color(0x14FFFFFF) : null;
    final content = extended
        ? Row(
            children: [
              Icon(icon, color: fg, size: 20),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, fontSize: 13.5),
                ),
              ),
              if (locked) const LockMark(color: AppColors.gold),
            ],
          )
        : Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, color: fg, size: 22),
                  if (locked) const PositionedDirectional(end: -10, top: -4, child: LockMark(color: AppColors.gold)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: TextStyle(color: fg, fontSize: 11, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
              ),
            ],
          );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppColors.slateDark : (color ?? Colors.transparent),
        child: InkWell(
          onTap: onTap,
          hoverColor: const Color(0x14FFFFFF),
          child: Container(
            decoration: BoxDecoration(
              border: BorderDirectional(start: BorderSide(color: selected ? AppColors.gold : Colors.transparent, width: 3)),
            ),
            // Écran peu haut (portable 1366×800) : lignes resserrées, tout le menu reste visible
            padding: EdgeInsetsDirectional.fromSTEB(extended ? (nested ? 30 : 16) : 6, vPad(context, extended), extended ? 16 : 6, vPad(context, extended)),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Hauteur des lignes : resserrée sur un écran peu haut (portable 1366×800), pour que tout reste visible.
double vPad(BuildContext context, bool extended) => extended ? (MediaQuery.sizeOf(context).height < 950 ? 6 : 9) : 8;

/// Titre d'un domaine du menu : l'ouvre ou le ferme. Doré quand la page en cours en fait partie.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.icon, required this.title, required this.open, required this.active, required this.extended, required this.onTap});

  final IconData icon;
  final String title;
  final bool open;
  final bool active;
  final bool extended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = active ? AppColors.gold : const Color(0xD9FFFFFF);
    final chevron = Icon(open ? Icons.expand_less : Icons.expand_more, color: const Color(0x99FFFFFF), size: extended ? 20 : 16);
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        hoverColor: const Color(0x14FFFFFF),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: extended ? 16 : 6, vertical: vPad(context, extended) + 1),
          child: extended
              ? Row(
                  children: [
                    Icon(icon, color: fg, size: 20),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    ),
                    chevron,
                  ],
                )
              : Column(
                  children: [
                    Icon(icon, color: fg, size: 22),
                    const SizedBox(height: 4),
                    Text(
                      title,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                    chevron,
                  ],
                ),
        ),
      ),
    );
  }
}
