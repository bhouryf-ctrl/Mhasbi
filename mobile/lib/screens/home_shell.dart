import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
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
import 'suppliers_screen.dart';
import 'tables_screen.dart';
import 'treasury_screen.dart';

/// Navigation principale, avec des mots simples, rangée comme la journée d'un café :
/// les commandes, la journée, la caisse, le stock, la carte, l'argent, l'équipe.
/// Téléphone : cinq onglets en bas (Accueil · Commandes · Scanner · Stock · Plus), le scanner au centre.
/// Ordinateur : menu latéral toujours affiché ; les pages s'ouvrent à côté de lui, dans la zone de contenu.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static void goTo(BuildContext context, int tab, {Object? argument}) => context.findAncestorStateOfType<_HomeShellState>()?.select(tab, argument: argument);

  static const home = 0, stock = 1, scan = 2, documents = 3, management = 4, planning = 5, orders = 6, more = 7;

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

  void select(int tab, {Object? argument}) {
    // Sur ordinateur, un onglet referme la page ouverte par-dessus
    _content.currentState?.popUntil((r) => r.isFirst);
    setState(() => (_tab = tab, _generation++, _argument = argument, _page = null));
  }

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

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    if (!(me?.canManage ?? true)) return PendingOrdersWatcher(child: const EmployeeHome());
    final wide = isWide(context);
    final ordersTab = me?.shows('express_order') ?? false;
    // Onglets réservés à l'ordinateur ou au téléphone : ramenés à l'accueil quand l'écran change
    var tab = _tab;
    if (wide && tab == HomeShell.more) tab = HomeShell.home;
    Widget screen(int tab) => switch (tab) {
      HomeShell.stock => const StockScreen(),
      HomeShell.scan => ScanScreen(initialKind: _argument is DocKind ? _argument as DocKind : DocKind.invoice),
      HomeShell.documents => const DocumentsScreen(),
      HomeShell.management => const ManagementScreen(),
      HomeShell.planning => const PlanningScreen(),
      HomeShell.orders => (me?.locked('express_order') ?? false) ? const SubscriptionScreen(feature: 'express_order') : const OrdersScreen(),
      HomeShell.more => _MoreScreen(onSelected: select),
      _ => const DashboardScreen(),
    };
    final key = ValueKey('$tab-$_generation');

    if (wide) {
      return PendingOrdersWatcher(
        onOpen: () => select(HomeShell.orders),
        child: Scaffold(
          body: Row(
            children: [
              _SideMenu(selected: tab, argument: _argument, current: _page, onSelected: select, onOpen: openPage),
              // Zone à part pour l'accessibilité : sans elle, les pages de la zone masqueraient le menu aux lecteurs d'écran
              Expanded(
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  child: NavigatorPopHandler<Object?>(
                    onPopWithResult: (_) => _content.currentState?.maybePop(),
                    child: Navigator(
                      key: _content,
                      pages: [MaterialPage<void>(key: key, child: screen(tab))],
                      onDidRemovePage: (_) {},
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    // Téléphone : les onglets du bas, dans l'ordre affiché
    final tabs = [HomeShell.home, if (ordersTab) HomeShell.orders else HomeShell.documents, HomeShell.scan, HomeShell.stock, HomeShell.more];
    final index = tabs.indexOf(tab);
    return PendingOrdersWatcher(
      onOpen: () => select(HomeShell.orders),
      child: Scaffold(
        body: KeyedSubtree(key: key, child: screen(tab)),
        bottomNavigationBar: Builder(
          builder: (context) {
            final pending = PendingOrders.of(context)?.count ?? 0;
            return NavigationBar(
              // Page ouverte depuis « Plus » (Bilan du mois, Planning…) : « Plus » reste allumé
              selectedIndex: index < 0 ? tabs.length - 1 : index,
              onDestinationSelected: (i) => select(tabs[i]),
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              destinations: [
                NavigationDestination(icon: const Icon(Symbols.home_rounded), selectedIcon: const Icon(Symbols.home_rounded), label: tr('Accueil')),
                if (ordersTab)
                  NavigationDestination(
                    icon: Badge(isLabelVisible: pending > 0, label: Text('$pending'), child: const Icon(Symbols.room_service_rounded)),
                    selectedIcon: Badge(isLabelVisible: pending > 0, label: Text('$pending'), child: const Icon(Symbols.room_service_rounded)),
                    label: tr('Commandes'),
                  )
                else
                  NavigationDestination(icon: const Icon(Symbols.receipt_long_rounded), selectedIcon: const Icon(Symbols.receipt_long_rounded), label: tr('Documents')),
                NavigationDestination(icon: const Icon(Symbols.document_scanner_rounded), selectedIcon: const Icon(Symbols.document_scanner_rounded), label: tr('Scanner')),
                NavigationDestination(icon: const Icon(Symbols.inventory_2_rounded), selectedIcon: const Icon(Symbols.inventory_2_rounded), label: tr('Stock')),
                NavigationDestination(icon: const Icon(Symbols.menu_rounded), label: tr('Plus')),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Une entrée du menu : un onglet (avec, pour le scanner, le type de document) ou un écran ouvert par-dessus.
typedef _Entry = ({IconData icon, String label, String? sub, int? tab, Object? argument, Widget Function()? screen, bool locked, bool badge});

/// Un domaine du menu : un groupe d'entrées qui s'ouvre et se ferme.
typedef _Group = ({IconData icon, String title, List<_Entry> entries});

/// Le menu, le même sur ordinateur (à gauche) et sur téléphone (« Plus ») : quelques entrées
/// directes, puis les domaines. Ce qu'un compte ne peut pas faire n'y figure pas.
({List<_Entry> top, List<_Group> groups}) _menu(Me? me) {
  bool shows(String feature) => me?.shows(feature) ?? true;
  bool locked(String feature) => me?.locked(feature) ?? false;
  _Entry tab(IconData icon, String label, int tab, {String? sub, Object? argument, bool badge = false}) =>
      (icon: icon, label: label, sub: sub, tab: tab, argument: argument, screen: null, locked: false, badge: badge);
  _Entry page(IconData icon, String label, Widget Function() screen, {String? sub}) => (icon: icon, label: label, sub: sub, tab: null, argument: null, screen: screen, locked: false, badge: false);
  _Entry feature(String feature, IconData icon, String label, Widget Function() screen, {String? sub}) => locked(feature)
      ? (icon: icon, label: label, sub: sub, tab: null, argument: null, screen: () => SubscriptionScreen(feature: feature), locked: true, badge: false)
      : page(icon, label, screen, sub: sub);
  final money = me?.canSeeMoney ?? true;

  final top = <_Entry>[
    tab(Symbols.home_rounded, tr('Accueil'), HomeShell.home),
    if (shows('express_order')) tab(Symbols.room_service_rounded, tr('Commandes des tables'), HomeShell.orders, sub: tr('Valider, servir, encaisser'), badge: true),
    page(Symbols.today_rounded, tr('Ma journée'), () => const DayScreen(), sub: tr('Ventes, dépenses et résumé du jour')),
  ];
  final groups = <_Group>[
    (
      icon: Symbols.point_of_sale_rounded,
      title: tr('Caisse et ventes'),
      entries: [
        if ((me?.canCountSales ?? false) || locked('sales_count'))
          feature('sales_count', Symbols.calculate_rounded, tr('Compter les ventes'), () => const CountScreen(), sub: tr('Sans caisse, service par service')),
        if (shows('handover')) feature('handover', Symbols.swap_horiz_rounded, tr('Fin de service'), () => const HandoverScreen(), sub: tr('Ce qui reste et la casse')),
        tab(Symbols.point_of_sale_rounded, tr('Fermer la caisse'), HomeShell.scan, argument: DocKind.closure, sub: tr('Photo du ticket de fin de journée')),
        if (shows('treasury')) feature('treasury', Symbols.payments_rounded, tr('Sorties d\'argent'), () => const ExpensesScreen(), sub: tr('Dépenses, loyer, frais fixes')),
      ],
    ),
    (
      icon: Symbols.inventory_2_rounded,
      title: tr('Stock'),
      entries: [
        tab(Symbols.inventory_2_rounded, tr('Stock et pertes'), HomeShell.stock, sub: tr('Ce qu\'il reste, casse, inventaire')),
        if (shows('purchase_order')) feature('purchase_order', Symbols.shopping_cart_rounded, tr('Commander aux fournisseurs'), () => const PurchaseOrderScreen(), sub: tr('Ce qu\'il faut racheter')),
        tab(Symbols.local_shipping_rounded, tr('Recevoir une livraison'), HomeShell.scan, argument: DocKind.invoice, sub: tr('Photo de la facture')),
        page(Symbols.contacts_rounded, tr('Fournisseurs'), () => const SuppliersScreen(), sub: tr('Contacts et achats')),
      ],
    ),
    (
      icon: Symbols.restaurant_menu_rounded,
      title: tr('Carte et salle'),
      entries: [
        page(Symbols.restaurant_menu_rounded, tr('Articles et prix'), () => const CatalogScreen(), sub: tr('La carte, les recettes, les marges')),
        if (shows('express_order')) feature('express_order', Symbols.table_restaurant_rounded, tr('Tables et QR codes'), () => const TablesScreen(), sub: tr('Plan de salle, QR codes à imprimer')),
      ],
    ),
    (
      icon: Symbols.account_balance_rounded,
      title: tr('Argent'),
      entries: [
        if (money) tab(Symbols.insights_rounded, tr('Bilan du mois'), HomeShell.management, sub: tr('Gagné ou perdu ce mois-ci')),
        if (money && shows('treasury')) feature('treasury', Symbols.account_balance_wallet_rounded, tr('Banque et caisse'), () => const TreasuryScreen(), sub: tr('Soldes et paiements à venir')),
        tab(Symbols.receipt_long_rounded, tr('Factures et documents'), HomeShell.documents, sub: tr('Factures, tickets de caisse, à vérifier')),
      ],
    ),
    (
      icon: Symbols.groups_rounded,
      title: tr('Équipe'),
      entries: [
        if (locked('planning'))
          feature('planning', Symbols.calendar_month_rounded, tr('Planning'), () => const PlanningScreen())
        else if (shows('planning'))
          tab(Symbols.calendar_month_rounded, tr('Planning'), HomeShell.planning, sub: tr('Qui travaille quand')),
        if (shows('planning')) feature('planning', Symbols.how_to_reg_rounded, tr('Pointage'), () => const AttendanceScreen(), sub: tr('Présents, absents, retards')),
        if (shows('payroll')) feature('payroll', Symbols.badge_rounded, tr('Salaires'), () => const PayrollScreen(), sub: tr('Salaires et avances du mois')),
      ],
    ),
  ].where((g) => g.entries.isNotEmpty).toList();
  return (top: top, groups: groups);
}

/// « Plus » (téléphone) : tout le menu, rangé par domaine, avec une ligne d'explication par entrée.
class _MoreScreen extends StatelessWidget {
  const _MoreScreen({required this.onSelected});

  final void Function(int tab, {Object? argument}) onSelected;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final menu = _menu(session.me);
    final pending = PendingOrders.of(context)?.count ?? 0;
    void go(_Entry e) => e.tab != null ? onSelected(e.tab!, argument: e.argument) : Navigator.push(context, MaterialPageRoute(builder: (_) => e.screen!()));
    Widget tile(_Entry e) => ListTile(
      leading: e.badge && pending > 0 ? Badge(label: Text('$pending'), child: Icon(e.icon)) : Icon(e.icon),
      title: Text(e.label, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: e.sub == null ? null : Text(e.sub!),
      trailing: e.locked ? const LockMark() : const Icon(Symbols.chevron_right_rounded),
      onTap: () => go(e),
    );
    return Scaffold(
      appBar: AppBar(title: Text(session.me?.cafe ?? 'Mhasbi')),
      body: ScreenList(
        children: [
          // L'accueil et les commandes ont leur onglet en bas
          RowsCard(children: [for (final e in menu.top.where((e) => e.tab == null)) tile(e)]),
          for (final g in menu.groups) ...[
            SectionTitle(g.title),
            RowsCard(children: [for (final e in g.entries) tile(e)]),
          ],
          SectionTitle(tr('Compte')),
          RowsCard(
            children: [
              ListTile(
                leading: const Icon(Symbols.settings_rounded),
                title: Text(tr('Réglages'), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(tr('Mon compte, équipe et accès, langue')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
              ),
              ListTile(leading: const Icon(Symbols.logout_rounded), title: Text(tr('Se déconnecter')), onTap: session.logout),
            ],
          ),
        ],
      ),
    );
  }
}

class _SideMenu extends StatefulWidget {
  const _SideMenu({required this.selected, required this.argument, required this.current, required this.onSelected, required this.onOpen});

  final int selected;

  /// Type de document du scanner ouvert : « Fermer la caisse » ou « Recevoir une livraison ».
  final Object? argument;

  /// Page ouverte depuis le menu (son libellé), mise en avant à la place de l'onglet.
  final String? current;
  final void Function(int tab, {Object? argument}) onSelected;
  final Future<void> Function(String label, Widget Function() screen) onOpen;

  @override
  State<_SideMenu> createState() => _SideMenuState();
}

class _SideMenuState extends State<_SideMenu> {
  /// Domaines repliés par l'utilisateur ; les autres restent ouverts, plusieurs à la fois.
  final _closed = <String>{};

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected, current = widget.current;
    final session = SessionScope.of(context);
    final me = session.me;
    final extended = MediaQuery.sizeOf(context).width >= 1100;
    final menu = _menu(me);
    final pending = PendingOrders.of(context)?.count ?? 0;

    bool isSelected(_Entry e) => e.tab != null ? current == null && e.tab == selected && (e.argument == null || e.argument == (widget.argument ?? DocKind.invoice)) : e.label == current;
    final active = menu.groups.where((g) => g.entries.any(isSelected)).firstOrNull?.title;
    void toggle(String title) => setState(() => _closed.contains(title) ? _closed.remove(title) : _closed.add(title));

    void go(_Entry e) => e.tab != null ? widget.onSelected(e.tab!, argument: e.argument) : widget.onOpen(e.label, e.screen!);
    void settings() => widget.onOpen(tr('Réglages'), () => const SettingsScreen());
    Widget item(_Entry e, {bool nested = false}) =>
        _MenuItem(icon: e.icon, label: e.label, locked: e.locked, badge: e.badge ? pending : 0, selected: isSelected(e), extended: extended, nested: nested, onTap: () => go(e));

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
                          Row(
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
                  for (final e in menu.top) item(e),
                  for (final g in menu.groups) ...[
                    // Le domaine de la page en cours reste ouvert, même replié
                    _GroupHeader(icon: g.icon, title: g.title, open: !_closed.contains(g.title) || g.title == active, active: g.title == active, extended: extended, onTap: () => toggle(g.title)),
                    if (!_closed.contains(g.title) || g.title == active)
                      for (final e in g.entries) item(e, nested: true),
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
                            style: TextStyle(color: AppColors.slateDark, fontWeight: FontWeight.w800, fontSize: 13),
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
                          icon: const Icon(Symbols.settings_rounded, color: Color(0xD9FFFFFF), size: 20),
                          onPressed: settings,
                        ),
                        IconButton(
                          tooltip: tr('Se déconnecter'),
                          icon: const Icon(Symbols.logout_rounded, color: Color(0xD9FFFFFF), size: 20),
                          onPressed: session.logout,
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        IconButton(
                          tooltip: tr('Réglages'),
                          icon: const Icon(Symbols.settings_rounded, color: Color(0xD9FFFFFF)),
                          onPressed: settings,
                        ),
                        IconButton(
                          tooltip: tr('Se déconnecter'),
                          icon: const Icon(Symbols.logout_rounded, color: Color(0xD9FFFFFF)),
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
    // « Gérant (Sami) » : les mots entre parenthèses et les signes ne comptent pas
    final parts = name.replaceAll(RegExp(r'\(.*?\)'), ' ').split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return (parts.first[0] + (parts.length > 1 ? parts[1][0] : '')).toUpperCase();
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.icon, required this.label, required this.selected, required this.extended, required this.onTap, this.locked = false, this.nested = false, this.badge = 0});

  /// Nombre à signaler (commandes en attente) ; 0 : rien.
  final int badge;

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
              if (locked) LockMark(color: AppColors.gold),
              if (badge > 0) Badge(label: Text('$badge'), backgroundColor: AppColors.danger),
            ],
          )
        : Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Badge(
                    isLabelVisible: badge > 0,
                    label: Text('$badge'),
                    backgroundColor: AppColors.danger,
                    child: Icon(icon, color: fg, size: 24),
                  ),
                  if (locked) PositionedDirectional(end: -10, top: -4, child: LockMark(color: AppColors.gold)),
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
    final chevron = Icon(open ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, color: const Color(0x99FFFFFF), size: extended ? 20 : 16);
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
                    Icon(icon, color: fg, size: 24),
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
