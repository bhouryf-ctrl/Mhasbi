import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../core/web_address.dart';
import '../ui/pastrami.dart';
import '../ui/widgets.dart';
import 'attendance_screen.dart';
import 'hr_daily_screens.dart';
import 'accounts_screen.dart';
import 'catalog_screen.dart';
import 'count_screen.dart';
import 'till_screen.dart';
import 'reservations_screen.dart';
import 'dashboard_screen.dart';
import 'day_screen.dart';
import 'documents_screen.dart';
import 'employee_home.dart';
import 'expenses_screen.dart';
import 'handover_screen.dart';
import 'leak_screen.dart';
import 'partners_screen.dart';
import 'staff_screen.dart';
import 'management_screen.dart';
import 'orders_screen.dart';
import 'payroll_screen.dart';
import 'hr_screen.dart';
import 'planning_screen.dart';
import 'purchase_order_screen.dart';
import 'hr_extra_screens.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'space_dashboards.dart';
import 'stock_screen.dart';
import 'subscription_screen.dart';
import 'suppliers_screen.dart';
import 'tables_screen.dart';
import 'treasury_screen.dart';

/// Navigation principale, avec des mots simples, rangée comme la journée d'un café.
/// Téléphone : barre du bas (Accueil · Ventes · + · Stock · Finances · Plus), le bouton « + » au centre
/// ouvre les gestes rapides (scanner, perte, dépense, comptage).
/// Ordinateur : menu latéral repliable ; les pages s'ouvrent à côté de lui, dans la zone de contenu.
/// Partout : Ctrl+K (⌘K) ouvre la recherche rapide de toutes les pages.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static void goTo(BuildContext context, int tab, {Object? argument}) => context.findAncestorStateOfType<_HomeShellState>()?.select(tab, argument: argument);

  /// Ouvre une page du menu par son identifiant (« payroll », « reservations »…), en changeant d'espace s'il le faut.
  static void open(BuildContext context, String id) => context.findAncestorStateOfType<_HomeShellState>()?.openById(id);

  static const home = 0, stock = 1, scan = 2, documents = 3, management = 4, planning = 5, orders = 6, more = 7, day = 8;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  /// Espace du propriétaire : service (le quotidien), hr, reservations, config
  String _space = 'service';

  /// Propriétaire : la page de choix des espaces s'affiche à la connexion, jusqu'à ce qu'il en choisisse un
  bool _chosen = false;

  void _setSpace(String space) {
    if (space == _space && _chosen) return;
    setState(() => (_space = space, _chosen = true));
    select(HomeShell.home);
  }

  /// Retour à la page de choix des espaces
  void _chooseSpace() => setState(() => _chosen = false);

  /// Passe dans l'espace d'une page (propriétaire), avant de l'ouvrir
  void _followSpace(String id) {
    if (!(SessionScope.of(context).me?.isOwner ?? false) || id == 'home') return;
    // Une page déjà dans le menu de l'espace en cours (les tables, depuis les réservations) n'en fait pas changer
    final here = _menu(SessionScope.of(context).me, _space);
    if ([...here.top, for (final g in here.groups) ...g.entries].any((e) => e.id == id)) return;
    final space = _spaceOf(id);
    if (space != _space) setState(() => _space = space);
  }

  /// Les onglets sont recréés à chaque visite pour afficher des chiffres à jour.
  int _generation = 0;
  Object? _argument;

  /// Navigation de la zone de contenu (ordinateur) : les pages s'y ouvrent, le menu reste à côté.
  final _content = GlobalKey<NavigatorState>();

  /// Libellé de la page ouverte depuis le menu, pour la mettre en avant ; null : un onglet.
  String? _page;
  int _pageId = 0;

  /// Écran affiché, par son identifiant de la carte de Pastrami (le guide).
  final _screen = ValueNotifier<String?>('home');

  @override
  void initState() {
    super.initState();
    // Adresse du navigateur : /app/<page> suit la page ouverte, et l'inverse
    _screen.addListener(_showAddress);
    WebAddress.onOpen = openById;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final id = WebAddress.takeInitial();
      if (!(SessionScope.of(context).me?.canManage ?? false)) return;
      WebAddress.useHistory();
      if (id != null) unawaited(openById(id));
    });
  }

  void _showAddress() {
    if (SessionScope.of(context).me?.canManage ?? false) WebAddress.show(_screen.value);
  }

  @override
  void dispose() {
    _screen.removeListener(_showAddress);
    if (WebAddress.onOpen == openById) WebAddress.onOpen = null;
    _screen.dispose();
    super.dispose();
  }

  String? _tabId(int tab, Object? argument) => switch (tab) {
    HomeShell.stock => 'stock',
    HomeShell.scan => argument == DocKind.closure ? 'closure' : 'delivery',
    HomeShell.documents => 'documents',
    HomeShell.management => 'summary',
    HomeShell.planning => 'planning',
    HomeShell.orders => 'orders',
    HomeShell.day => 'day',
    HomeShell.more => null,
    _ => 'home',
  };

  /// Toutes les entrées qu'on peut ouvrir (menu, réglages, formules).
  List<_Entry> _all() {
    final menu = _menu(SessionScope.of(context).me);
    return [
      ...menu.top,
      for (final g in menu.groups) ...g.entries,
      _settingsEntry(),
      (
        id: 'subscription',
        icon: Symbols.workspace_premium_rounded,
        label: tr('Mon abonnement'),
        sub: null,
        tab: null,
        argument: null,
        screen: () => const SubscriptionScreen(),
        locked: false,
        badge: false,
      ),
    ];
  }

  /// Ouvre un écran par son identifiant (demandé par Pastrami).
  Future<void> openById(String id) async {
    final e = _all().where((e) => e.id == id).firstOrNull;
    if (e == null) return;
    if (!_chosen) setState(() => _chosen = true);
    _followSpace(id);
    if (e.tab != null) {
      select(e.tab!, argument: e.argument);
    } else {
      unawaited(openPage(e.label, e.screen!));
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  void select(int tab, {Object? argument}) {
    // Sur ordinateur, un onglet referme la page ouverte par-dessus
    _content.currentState?.popUntil((r) => r.isFirst);
    setState(() => (_tab = tab, _generation++, _argument = argument, _page = null));
    _screen.value = _tabId(tab, argument);
  }

  /// Ouvre une page du menu dans la zone de contenu, à la place de la page déjà ouverte.
  Future<void> openPage(String label, Widget Function() screen) async {
    final id = ++_pageId;
    setState(() => _page = label);
    _screen.value = _all().where((e) => e.label == label).firstOrNull?.id;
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
    if (id == _pageId) {
      setState(() => _page = null);
      _screen.value = _tabId(_tab, _argument);
    }
    // « Ma journée » peut renvoyer le type de document à scanner
    if (next is DocKind) select(HomeShell.scan, argument: next);
  }

  void _go(_Entry e) {
    _followSpace(e.id);
    e.tab != null ? select(e.tab!, argument: e.argument) : openPage(e.label, e.screen!);
  }

  /// Recherche rapide : toutes les pages du menu, filtrées au fil de la frappe.
  Future<void> _palette() async {
    final me = SessionScope.of(context).me;
    final menu = _menu(me);
    final entries = [...menu.top, for (final g in menu.groups) ...g.entries, _settingsEntry()];
    final chosen = await showDialog<_Entry>(
      context: context,
      builder: (_) => _CommandPalette(entries: entries),
    );
    if (chosen != null && mounted) _go(chosen);
  }

  /// Gestes rapides du bouton « + » (téléphone).
  void _quick() {
    final me = SessionScope.of(context).me;
    bool shows(String f) => me?.shows(f) ?? true;
    bool locked(String f) => me?.locked(f) ?? false;
    void push(Widget Function() screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen()));
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) {
        Widget tile(IconData icon, String label, String sub, VoidCallback onTap, {bool highlight = false}) => Padding(
          padding: const EdgeInsets.only(bottom: Space.xs),
          child: ActionTile(
            icon: icon,
            label: label,
            sub: sub,
            highlight: highlight,
            onTap: () {
              Navigator.pop(sheet);
              onTap();
            },
          ),
        );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Text(tr('Que voulez-vous faire ?'), style: AppText.h2),
                ),
                tile(Symbols.document_scanner_rounded, tr('Photo d\'une facture'), tr('Facture du fournisseur'), () => select(HomeShell.scan, argument: DocKind.invoice), highlight: true),
                if (shows('treasury'))
                  tile(
                    Symbols.payments_rounded,
                    tr('Ajouter une dépense'),
                    tr('Loyer, courses, frais du jour'),
                    () => push(() => locked('treasury') ? const SubscriptionScreen(feature: 'treasury') : const ExpensesScreen()),
                  ),
                if ((me?.canCountSales ?? false) || locked('sales_count'))
                  tile(
                    Symbols.calculate_rounded,
                    tr('Compter les ventes'),
                    tr('Sans caisse, service par service'),
                    () => push(() => locked('sales_count') ? const SubscriptionScreen(feature: 'sales_count') : const CountScreen()),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    if (!(me?.canManage ?? true)) return PendingOrdersWatcher(child: const EmployeeHome());
    if ((me?.isOwner ?? false) && !_chosen) return SpaceChooser(name: me!.displayName, cafe: me.cafe, onPick: _setSpace, onLogout: SessionScope.of(context).logout);
    final wide = isWide(context);
    final ordersTab = me?.shows('express_order') ?? false;
    final money = me?.canSeeMoney ?? true;
    // Onglets réservés à l'ordinateur ou au téléphone : ramenés à l'accueil quand l'écran change
    var tab = _tab;
    if (wide && tab == HomeShell.more) tab = HomeShell.home;
    Widget screen(int tab) => switch (tab) {
      HomeShell.stock => const StockScreen(),
      HomeShell.scan => ScanScreen(initialKind: _argument is DocKind ? _argument as DocKind : DocKind.invoice),
      HomeShell.documents => const DocumentsScreen(),
      HomeShell.management => const ManagementScreen(),
      HomeShell.planning => const PlanningScreen(),
      HomeShell.day => const DayScreen(),
      HomeShell.orders => (me?.locked('express_order') ?? false) ? const SubscriptionScreen(feature: 'express_order') : const OrdersScreen(),
      HomeShell.more => _MoreScreen(onSelected: select, onOpen: openPage, space: _space, onSpace: _setSpace, onChoose: _chooseSpace),
      // Chaque espace du propriétaire a son tableau de bord, sauf la configuration
      _ => switch ((me?.isOwner ?? false) ? _space : 'service') {
        'hr' => const HrDashboardScreen(),
        'reservations' => const ReservationsDashboardScreen(),
        'config' => const SettingsScreen(),
        _ => const DashboardScreen(),
      },
    };
    final key = ValueKey('$tab-$_generation');

    Widget shortcuts(Widget child) => CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.keyK, control: true): _palette, const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _palette},
      child: Focus(autofocus: true, child: child),
    );

    Widget guide(Widget child) => PastramiHost(screen: _screen, openScreen: openById, bottomInset: wide ? 0 : 72, child: child);

    if (wide) {
      return guide(
        PendingOrdersWatcher(
          onOpen: () => select(HomeShell.orders),
          child: shortcuts(
            Scaffold(
              body: Row(
                children: [
                  _SideMenu(selected: tab, argument: _argument, current: _page, onSelected: select, onOpen: openPage, onSearch: _palette, space: _space, onSpace: _setSpace, onChoose: _chooseSpace),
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
          ),
        ),
      );
    }
    // Téléphone : les onglets du bas, dans l'ordre affiché (le « + » entre Ventes et Stock)
    final sales = ordersTab ? HomeShell.orders : HomeShell.day;
    final finances = money ? HomeShell.management : HomeShell.documents;
    return guide(
      PendingOrdersWatcher(
        onOpen: () => select(HomeShell.orders),
        child: shortcuts(
          Scaffold(
            body: KeyedSubtree(key: key, child: screen(tab)),
            bottomNavigationBar: Builder(
              builder: (context) {
                final pending = PendingOrders.of(context)?.count ?? 0;
                // Pages ouvertes par la barre : onglet négatif, -1 pour la première de [pages]
                var pages = <String>[];
                final space = (me?.isOwner ?? false) ? _space : 'service';
                final more = (tab: HomeShell.more, icon: Symbols.menu_rounded, label: tr('Plus'), badge: 0);
                final board = (tab: HomeShell.home, icon: Symbols.dashboard_rounded, label: tr('Tableau'), badge: 0);
                final List<({int tab, IconData icon, String label, int badge})> items;
                switch (space) {
                  case 'hr':
                    pages = ['staff_requests', 'payroll'];
                    items = [
                      board,
                      (tab: HomeShell.planning, icon: Symbols.calendar_month_rounded, label: tr('Planning'), badge: 0),
                      (tab: -1, icon: Symbols.inbox_rounded, label: tr('Demandes'), badge: 0),
                      (tab: -2, icon: Symbols.badge_rounded, label: tr('Paie'), badge: 0),
                      more,
                    ];
                  case 'reservations':
                    pages = ['reservations', 'reservations_all', 'tables'];
                    items = [
                      board,
                      (tab: -1, icon: Symbols.event_seat_rounded, label: tr('Carnet'), badge: 0),
                      (tab: -2, icon: Symbols.list_alt_rounded, label: tr('Toutes'), badge: 0),
                      (tab: -3, icon: Symbols.table_restaurant_rounded, label: tr('Tables'), badge: 0),
                      more,
                    ];
                  case 'config':
                    pages = ['accounts'];
                    items = [
                      (tab: HomeShell.home, icon: Symbols.settings_rounded, label: tr('Réglages'), badge: 0),
                      (tab: -1, icon: Symbols.manage_accounts_rounded, label: tr('Comptes'), badge: 0),
                      more,
                    ];
                  default:
                    items = [
                      (tab: HomeShell.home, icon: Symbols.home_rounded, label: tr('Accueil'), badge: 0),
                      (tab: sales, icon: ordersTab ? Symbols.room_service_rounded : Symbols.today_rounded, label: tr('Ventes'), badge: ordersTab ? pending : 0),
                      (tab: HomeShell.stock, icon: Symbols.inventory_2_rounded, label: tr('Stock'), badge: 0),
                      (tab: finances, icon: money ? Symbols.account_balance_wallet_rounded : Symbols.receipt_long_rounded, label: money ? tr('Finances') : tr('Factures'), badge: 0),
                      more,
                    ];
                }
                final index = items.indexWhere((i) => i.tab == tab);
                // Page ouverte depuis « Plus » (Planning, scanner…) : « Plus » reste allumé
                return _BottomBar(
                  items: items,
                  selected: index < 0 ? items.length - 1 : index,
                  onSelected: (i) => items[i].tab < 0 ? openById(pages[-items[i].tab - 1]) : select(items[i].tab),
                  onPlus: space == 'service' ? _quick : null,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Barre du bas (téléphone) : quatre onglets et « Plus », avec le bouton « + » au centre.
class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.items, required this.selected, required this.onSelected, required this.onPlus});

  final List<({int tab, IconData icon, String label, int badge})> items;
  final int selected;
  final ValueChanged<int> onSelected;

  /// Le bouton « + » au centre ; null : pas de bouton (espaces RH, réservations, config)
  final VoidCallback? onPlus;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    Widget item(int i) {
      final it = items[i];
      final on = i == selected;
      final fg = on ? p.primary : p.inkSecondary;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: it.label,
          excludeSemantics: true,
          child: InkResponse(
            onTap: () => onSelected(i),
            radius: 32,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: Motion.of(context, Motion.open),
                  curve: Motion.curve,
                  width: on ? 52 : 36,
                  height: 30,
                  decoration: BoxDecoration(color: on ? p.primarySoft : Colors.transparent, borderRadius: BorderRadius.circular(Radii.pill)),
                  child: Badge(
                    isLabelVisible: it.badge > 0,
                    label: Text('${it.badge}'),
                    backgroundColor: p.danger,
                    child: Icon(it.icon, size: 24, color: fg, fill: on ? 1 : 0),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  it.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TypeScale.small.copyWith(fontSize: 11.5, height: 1.2, color: on ? p.ink : p.inkSecondary, fontWeight: on ? FontWeight.w600 : FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.border)),
        boxShadow: Shadows.md,
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 66,
          child: Row(
            children: [
              if (onPlus == null)
                for (var i = 0; i < items.length; i++) item(i)
              else ...[
                item(0),
                item(1),
                Expanded(
                  child: Center(
                    child: Tooltip(
                      message: tr('Ajouter'),
                      child: PressScale(
                        child: Material(
                          color: p.primary,
                          shape: const CircleBorder(),
                          elevation: 0,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: onPlus,
                            child: Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: p.accent, width: 2),
                              ),
                              child: Icon(Symbols.add_rounded, size: 28, color: p.onPrimary, weight: 600),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                item(2),
                item(3),
                item(4),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Recherche rapide (Ctrl+K) : un champ, la liste des pages filtrée, Entrée ouvre la première.
class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.entries});

  final List<_Entry> entries;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  String _q = '';
  int _index = 0;

  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[éèêë]'), 'e')
      .replaceAll(RegExp('[àâä]'), 'a')
      .replaceAll(RegExp('[îï]'), 'i')
      .replaceAll(RegExp('[ôö]'), 'o')
      .replaceAll(RegExp('[ùûü]'), 'u')
      .replaceAll('ç', 'c');

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final q = _fold(_q.trim());
    final seen = <String>{};
    final found = [
      for (final e in widget.entries)
        if (seen.add(e.label) && (q.isEmpty || _fold('${e.label} ${e.sub ?? ''}').contains(q))) e,
    ];
    final index = found.isEmpty ? 0 : _index.clamp(0, found.length - 1);
    return Dialog(
      alignment: const Alignment(0, -0.6),
      insetPadding: const EdgeInsets.all(Space.m),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 480),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => setState(() => _index = (index + 1).clamp(0, found.length - 1)),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => setState(() => _index = (index - 1).clamp(0, found.length - 1)),
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(Space.s),
                child: TextField(
                  autofocus: true,
                  decoration: InputDecoration(hintText: tr('Aller à une page…'), prefixIcon: const Icon(Symbols.search_rounded), floatingLabelBehavior: FloatingLabelBehavior.never),
                  onChanged: (v) => setState(() => (_q = v, _index = 0)),
                  onSubmitted: (_) => found.isEmpty ? null : Navigator.pop(context, found[index]),
                ),
              ),
              Divider(height: 1, color: p.border),
              Flexible(
                child: found.isEmpty
                    ? EmptyState(title: tr('Aucune page trouvée'), compact: true)
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: Space.xs),
                        itemCount: found.length,
                        itemBuilder: (_, i) {
                          final e = found[i];
                          return ListTile(
                            selected: i == index,
                            selectedTileColor: p.primarySoft,
                            leading: Icon(e.icon, size: 20),
                            title: Text(e.label, style: AppText.p.copyWith(fontWeight: FontWeight.w600)),
                            subtitle: e.sub == null ? null : Text(e.sub!, style: AppText.small),
                            trailing: e.locked ? const LockMark() : null,
                            onTap: () => Navigator.pop(context, e),
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(Space.xs),
                child: Text(tr('↑ ↓ pour choisir · Entrée pour ouvrir · Échap pour fermer'), style: AppText.small.copyWith(color: p.inkMuted)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Une entrée du menu : un onglet (avec, pour le scanner, le type de document) ou un écran ouvert par-dessus.
typedef _Entry = ({String id, IconData icon, String label, String? sub, int? tab, Object? argument, Widget Function()? screen, bool locked, bool badge});

/// Un domaine du menu : un groupe d'entrées qui s'ouvre et se ferme.
typedef _Group = ({IconData icon, String title, List<_Entry> entries});

_Entry _settingsEntry() => (
  id: 'settings',
  icon: Symbols.settings_rounded,
  label: tr('Réglages'),
  sub: tr('Mon compte, équipe et accès, langue'),
  tab: null,
  argument: null,
  screen: () => const SettingsScreen(),
  locked: false,
  badge: false,
);

/// Le menu, le même sur ordinateur (à gauche) et sur téléphone (« Plus ») : quelques entrées
/// directes, puis les domaines. Ce qu'un compte ne peut pas faire n'y figure pas.
/// Les espaces du propriétaire : le quotidien, les RH, les réservations, la configuration.
List<({String id, IconData icon, String label, String sub})> _spaces() => [
  (id: 'service', icon: Symbols.storefront_rounded, label: tr('Service'), sub: tr('Ventes, caisse, stock, finances, pointage')),
  (id: 'hr', icon: Symbols.diversity_3_rounded, label: tr('RH'), sub: tr('Planning, demandes, contrats, paie')),
  (id: 'reservations', icon: Symbols.event_seat_rounded, label: tr('Réservations'), sub: tr('Carnet, demandes en ligne, tables')),
  (id: 'config', icon: Symbols.tune_rounded, label: tr('Config'), sub: tr('Comptes et accès, réglages, abonnement')),
];

const _hrPages = {'planning', 'staff_requests', 'hr', 'team_hr', 'payroll'};
const _reservationPages = {'reservations', 'reservations_all'};
const _configPages = {'accounts', 'settings', 'subscription'};

String _spaceOf(String id) => _hrPages.contains(id)
    ? 'hr'
    : _reservationPages.contains(id)
    ? 'reservations'
    : _configPages.contains(id)
    ? 'config'
    : 'service';

/// Menu d'un espace du propriétaire ; sans espace (ou pour le gérant) : tout le menu.
({List<_Entry> top, List<_Group> groups}) _menu(Me? me, [String? space]) {
  final all = _fullMenu(me);
  if (space == null || !(me?.isOwner ?? false)) return all;
  final entries = {
    for (final e in [...all.top, for (final g in all.groups) ...g.entries]) e.id: e,
  };
  List<_Entry> pick(Iterable<String> ids) => [for (final id in ids) ?entries[id]];
  _Entry board(String label) => (id: 'home', icon: Symbols.dashboard_rounded, label: label, sub: null, tab: HomeShell.home, argument: null, screen: null, locked: false, badge: false);
  switch (space) {
    case 'hr':
      return (
        top: [board(tr('Tableau de bord RH'))],
        groups: [
          (icon: Symbols.diversity_3_rounded, title: tr('Ressources humaines'), entries: pick(['planning', 'staff_requests', 'hr', 'team_hr', 'payroll'])),
        ],
      );
    case 'reservations':
      return (
        top: [board(tr('Tableau de bord des réservations'))],
        groups: [
          (icon: Symbols.event_seat_rounded, title: tr('Réservations'), entries: pick(['reservations', 'reservations_all', 'tables'])),
        ],
      );
    case 'config':
      return (
        top: <_Entry>[],
        groups: [
          (
            icon: Symbols.tune_rounded,
            title: tr('Configuration'),
            entries: [
              ...pick(['accounts']),
              _settingsEntry(),
              (
                id: 'subscription',
                icon: Symbols.workspace_premium_rounded,
                label: tr('Mon abonnement'),
                sub: null,
                tab: null,
                argument: null,
                screen: () => const SubscriptionScreen(),
                locked: false,
                badge: false,
              ),
            ],
          ),
        ],
      );
    default:
      // Service : tout le quotidien ; de l'équipe, seulement le pointage (fait avec le gérant à l'ouverture et à la fermeture)
      return (
        top: all.top,
        groups: [
          for (final g in all.groups)
            if (g.entries.any((e) => _spaceOf(e.id) == 'service' && !const {'attendance', 'lateness'}.contains(e.id)))
              (
                icon: g.icon,
                title: g.title,
                entries: [
                  for (final e in g.entries)
                    if (_spaceOf(e.id) == 'service' && !const {'attendance', 'lateness'}.contains(e.id)) e,
                ],
              ),
          if (entries.containsKey('attendance')) (icon: Symbols.how_to_reg_rounded, title: tr('Pointage'), entries: pick(['attendance', 'lateness'])),
        ],
      );
  }
}

({List<_Entry> top, List<_Group> groups}) _fullMenu(Me? me) {
  bool shows(String feature) => me?.shows(feature) ?? true;
  bool locked(String feature) => me?.locked(feature) ?? false;
  _Entry tab(String id, IconData icon, String label, int tab, {String? sub, Object? argument, bool badge = false}) =>
      (id: id, icon: icon, label: label, sub: sub, tab: tab, argument: argument, screen: null, locked: false, badge: badge);
  _Entry page(String id, IconData icon, String label, Widget Function() screen, {String? sub}) =>
      (id: id, icon: icon, label: label, sub: sub, tab: null, argument: null, screen: screen, locked: false, badge: false);
  _Entry feature(String id, String feature, IconData icon, String label, Widget Function() screen, {String? sub}) => locked(feature)
      ? (id: id, icon: icon, label: label, sub: sub, tab: null, argument: null, screen: () => SubscriptionScreen(feature: feature), locked: true, badge: false)
      : page(id, icon, label, screen, sub: sub);
  final money = me?.canSeeMoney ?? true;

  final top = <_Entry>[
    tab('home', Symbols.home_rounded, tr('Accueil'), HomeShell.home),
    page('day', Symbols.today_rounded, tr('Ma journée'), () => const DayScreen(), sub: tr('Ventes, dépenses et résumé du jour')),
    if (shows('register')) feature('till', 'register', Symbols.point_of_sale_rounded, tr('Caisse'), () => const TillScreen(), sub: tr('Encaisser une vente, tickets du jour')),
    if (shows('express_order')) tab('orders', Symbols.room_service_rounded, tr('Commandes des tables'), HomeShell.orders, sub: tr('Valider, servir, encaisser'), badge: true),
  ];
  final groups = <_Group>[
    (
      icon: Symbols.storefront_rounded,
      title: tr('Ventes'),
      entries: [
        if ((me?.canCountSales ?? false) || locked('sales_count'))
          feature('count', 'sales_count', Symbols.calculate_rounded, tr('Compter les ventes'), () => const CountScreen(), sub: tr('Sans caisse, service par service')),
        if (shows('handover')) feature('handover', 'handover', Symbols.swap_horiz_rounded, tr('Fin de service'), () => const HandoverScreen(), sub: tr('Ce qui reste et la casse')),
        tab('closure', Symbols.lock_clock_rounded, tr('Fermer la caisse'), HomeShell.scan, argument: DocKind.closure, sub: tr('Photo du ticket de fin de journée')),
        if (shows('reservations'))
          feature('reservations', 'reservations', Symbols.event_seat_rounded, tr('Réservations'), () => const ReservationsScreen(), sub: tr('Carnet, demandes en ligne, tables réservées')),
        if (shows('reservations'))
          feature('reservations_all', 'reservations', Symbols.list_alt_rounded, tr('Toutes les réservations'), () => const AllReservationsScreen(), sub: tr('Toutes les demandes reçues, recherche')),
      ],
    ),
    (
      icon: Symbols.inventory_2_rounded,
      title: tr('Achats et stock'),
      entries: [
        tab('stock', Symbols.inventory_2_rounded, tr('Stock et pertes'), HomeShell.stock, sub: tr('Ce qu\'il reste, casse, inventaire')),
        tab('delivery', Symbols.local_shipping_rounded, tr('Recevoir une facture'), HomeShell.scan, argument: DocKind.invoice, sub: tr('Photo de la facture du fournisseur')),
        if (shows('purchase_order'))
          feature('purchase_order', 'purchase_order', Symbols.shopping_cart_rounded, tr('Commandes fournisseurs'), () => const PurchaseOrderScreen(), sub: tr('Ce qu\'il faut racheter')),
        page('suppliers', Symbols.contacts_rounded, tr('Fournisseurs'), () => const SuppliersScreen(), sub: tr('Contacts et achats')),
        // Hors formule, l'écran montre lui-même un aperçu flouté et la formule qui l'ouvre
        if (shows('leak_control'))
          (
            id: 'leak',
            icon: Symbols.shield_rounded,
            label: tr('Contrôle anti-fuite'),
            sub: tr('Ce qui sort du stock sans être vendu'),
            tab: null,
            argument: null,
            screen: () => const LeakScreen(),
            locked: locked('leak_control'),
            badge: false,
          ),
      ],
    ),
    (
      icon: Symbols.restaurant_menu_rounded,
      title: tr('Carte et salle'),
      entries: [
        page('catalog', Symbols.restaurant_menu_rounded, tr('Articles et prix'), () => const CatalogScreen(), sub: tr('La carte, les prix, les recettes')),
        if (shows('express_order') || (me?.has('reservations') ?? false))
          feature(
            'tables',
            (me?.has('express_order') ?? true) || !(me?.has('reservations') ?? false) ? 'express_order' : 'reservations',
            Symbols.table_restaurant_rounded,
            tr('Tables et QR codes'),
            () => const TablesScreen(),
            sub: tr('Plan de salle, QR codes à imprimer'),
          ),
        // Hors formule, l'écran montre lui-même un aperçu flouté et la formule qui l'ouvre
        if (shows('partners'))
          (
            id: 'partners',
            icon: Symbols.handshake_rounded,
            label: tr('Partenaires et remises'),
            sub: tr('Conventions, cartes membres, remises'),
            tab: null,
            argument: null,
            screen: () => const PartnersScreen(),
            locked: locked('partners'),
            badge: false,
          ),
      ],
    ),
    (
      icon: Symbols.account_balance_rounded,
      title: tr('Finances'),
      entries: [
        if (money) tab('summary', Symbols.insights_rounded, tr('Bilan du mois'), HomeShell.management, sub: tr('Gagné ou perdu ce mois-ci')),
        if (shows('treasury')) feature('expenses', 'treasury', Symbols.payments_rounded, tr('Dépenses'), () => const ExpensesScreen(), sub: tr('Loyer, frais fixes, achats payés')),
        if (money && shows('treasury'))
          feature('treasury', 'treasury', Symbols.account_balance_wallet_rounded, tr('Banque et caisse'), () => const TreasuryScreen(), sub: tr('Soldes et paiements à venir')),
        tab('documents', Symbols.receipt_long_rounded, tr('Factures et papiers'), HomeShell.documents, sub: tr('Factures, tickets de caisse, à vérifier')),
      ],
    ),
    (
      icon: Symbols.groups_rounded,
      title: tr('Équipe'),
      entries: [
        if (locked('planning'))
          feature('planning', 'planning', Symbols.calendar_month_rounded, tr('Planning'), () => const PlanningScreen())
        else if (shows('planning'))
          tab('planning', Symbols.calendar_month_rounded, tr('Planning'), HomeShell.planning, sub: tr('Qui travaille quand')),
        if (shows('planning')) feature('attendance', 'planning', Symbols.how_to_reg_rounded, tr('Pointage'), () => const AttendanceScreen(), sub: tr('Présents, absents, retards')),
        if (shows('planning')) feature('lateness', 'planning', Symbols.more_time_rounded, tr('Retards et heures en plus'), () => const LatenessScreen(), sub: tr('Pointage des employés sur le mois')),
        page('staff_requests', Symbols.inbox_rounded, tr('Demandes'), () => const StaffRequestsScreen(), sub: tr('Congés, arrêts maladie, avances, documents')),
        if (shows('payroll')) feature('hr', 'payroll', Symbols.diversity_3_rounded, tr('Salariés et contrats'), () => const HrScreen(), sub: tr('Contrats, bulletins, congés, départ, attestations')),
        // Le gérant : son équipe sans les salaires
        if (!shows('payroll') && (me?.canManage ?? false)) page('team_hr', Symbols.diversity_3_rounded, tr('Mon équipe'), () => const TeamHrScreen(), sub: tr('Contrats, congés et demandes')),
        if (shows('payroll')) feature('payroll', 'payroll', Symbols.badge_rounded, tr('Paie du mois'), () => const PayrollScreen(), sub: tr('Calcul, avances, versements, clôture')),
        if (me?.canManage ?? true) page('accounts', Symbols.manage_accounts_rounded, tr('Comptes et accès'), () => const AccountsScreen(), sub: tr('Qui peut se connecter et faire quoi')),
      ],
    ),
  ].where((g) => g.entries.isNotEmpty).toList();
  return (top: top, groups: groups);
}

/// « Plus » (téléphone) : tout le menu, rangé par domaine, avec une ligne d'explication par entrée.
class _MoreScreen extends StatelessWidget {
  const _MoreScreen({required this.onSelected, required this.onOpen, required this.space, required this.onSpace, required this.onChoose});

  final VoidCallback onChoose;

  final void Function(int tab, {Object? argument}) onSelected;
  final Future<void> Function(String label, Widget Function() screen) onOpen;
  final String space;
  final ValueChanged<String> onSpace;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final menu = _menu(session.me, space);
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
          if (session.me?.isOwner ?? false) ...[
            SectionTitle(
              tr('Mon espace'),
              trailing: TextButton.icon(onPressed: onChoose, icon: const Icon(Symbols.apps_rounded, size: 18), label: Text(tr('Tous les espaces'))),
            ),
            RowsCard(
              children: [
                for (final s in _spaces())
                  ListTile(
                    leading: Icon(s.icon, fill: s.id == space ? 1 : 0, color: s.id == space ? Palette.current.primary : null),
                    title: Text(s.label, style: TextStyle(fontWeight: s.id == space ? FontWeight.w700 : FontWeight.w600)),
                    subtitle: Text(s.sub),
                    trailing: s.id == space ? Icon(Symbols.check_circle_rounded, fill: 1, color: Palette.current.primary) : const Icon(Symbols.chevron_right_rounded),
                    onTap: () => onSpace(s.id),
                  ),
              ],
            ),
          ],
          // L'accueil et les commandes ont leur onglet en bas ; le tableau de bord de l'espace aussi
          RowsCard(children: [for (final e in menu.top.where((e) => e.tab == null || (space != 'service' && e.id == 'home'))) tile(e)]),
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
  const _SideMenu({
    required this.selected,
    required this.argument,
    required this.current,
    required this.onSelected,
    required this.onOpen,
    required this.onSearch,
    required this.space,
    required this.onSpace,
    required this.onChoose,
  });

  final VoidCallback onChoose;

  /// Espace du propriétaire en cours et son changement
  final String space;
  final ValueChanged<String> onSpace;

  final int selected;

  /// Type de document du scanner ouvert : « Fermer la caisse » ou « Recevoir une facture ».
  final Object? argument;

  /// Page ouverte depuis le menu (son libellé), mise en avant à la place de l'onglet.
  final String? current;
  final void Function(int tab, {Object? argument}) onSelected;
  final Future<void> Function(String label, Widget Function() screen) onOpen;
  final VoidCallback onSearch;

  @override
  State<_SideMenu> createState() => _SideMenuState();
}

/// Couleurs du texte sur le fond bleu nuit du menu.
const _onSide = Color(0xFFFFFFFF), _onSideSoft = Color(0xCCFFFFFF), _onSideFaint = Color(0x8CFFFFFF), _sideHover = Color(0x0DFFFFFF);

/// Titres des domaines : gris chaud clair, discrets.
const _groupTitle = Color(0xB3B8B0A4);

class _SideMenuState extends State<_SideMenu> {
  /// Domaines repliés par l'utilisateur ; les autres restent ouverts, plusieurs à la fois.
  final _closed = <String>{};

  /// Menu réduit aux icônes, choisi par l'utilisateur ; null : selon la largeur de l'écran.
  bool? _compact;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected, current = widget.current;
    final session = SessionScope.of(context);
    final me = session.me;
    final p = Palette.current;
    final extended = !(_compact ?? MediaQuery.sizeOf(context).width < 1100);
    final menu = _menu(me, widget.space);
    final pending = PendingOrders.of(context)?.count ?? 0;

    bool isSelected(_Entry e) => e.tab != null ? current == null && e.tab == selected && (e.argument == null || e.argument == (widget.argument ?? DocKind.invoice)) : e.label == current;
    final active = menu.groups.where((g) => g.entries.any(isSelected)).firstOrNull?.title;
    void toggle(String title) => setState(() => _closed.contains(title) ? _closed.remove(title) : _closed.add(title));

    void go(_Entry e) => e.tab != null ? widget.onSelected(e.tab!, argument: e.argument) : widget.onOpen(e.label, e.screen!);
    void settings() => widget.onOpen(tr('Réglages'), () => const SettingsScreen());
    Widget item(_Entry e, {bool nested = false}) =>
        _MenuItem(icon: e.icon, label: e.label, locked: e.locked, badge: e.badge ? pending : 0, selected: isSelected(e), extended: extended, nested: nested, onTap: () => go(e));
    final collapse = IconButton(
      tooltip: extended ? tr('Réduire le menu') : tr('Agrandir le menu'),
      onPressed: () => setState(() => _compact = extended),
      icon: Icon(extended ? Symbols.left_panel_close_rounded : Symbols.left_panel_open_rounded, color: _onSideFaint, size: 20),
    );

    // Fond uni bleu nuit, léger dégradé vers le bas, lueur safran floue derrière le logo, filet à droite
    final bottom = p.isDark ? const Color(0xFF141E38) : const Color(0xFF1B2848);
    return Container(
      width: extended ? 256 : 84,
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [p.sidebar, bottom]),
        border: const BorderDirectional(end: BorderSide(color: Color(0x0FFFFFFF))),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: AlignmentDirectional.topStart.resolve(Directionality.of(context)),
            radius: extended ? 1.1 : 2.4,
            colors: [p.accent.withValues(alpha: 0.07), p.accent.withValues(alpha: 0)],
          ),
        ),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // En-tête : logo et nom de l'établissement
              Padding(
                padding: EdgeInsets.fromLTRB(extended ? Space.m : Space.xs, Space.m, extended ? Space.xs : Space.xs, Space.xs),
                child: extended
                    ? Row(
                        children: [
                          Image.asset('assets/logo.png', width: 36, height: 36, semanticLabel: 'Logo Mhasbi'),
                          const SizedBox(width: Space.s),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text(
                                      'Mhasbi',
                                      style: TextStyle(fontFamily: 'Audiowide', fontSize: 18, color: _onSide),
                                    ),
                                    const SizedBox(width: Space.xs),
                                    Text(
                                      'محاسبي',
                                      textDirection: TextDirection.rtl,
                                      style: TextStyle(fontFamily: 'IBMPlexSansArabic', fontWeight: FontWeight.w700, fontSize: 15, color: p.accent),
                                    ),
                                  ],
                                ),
                                if (me != null)
                                  Text(
                                    me.cafe,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TypeScale.small.copyWith(color: _onSideSoft, fontSize: 12.5, height: 1.3),
                                  ),
                              ],
                            ),
                          ),
                          collapse,
                        ],
                      )
                    : Column(
                        children: [
                          Image.asset('assets/logo.png', width: 36, height: 36, semanticLabel: 'Logo Mhasbi'),
                          collapse,
                        ],
                      ),
              ),
              // Recherche rapide
              Padding(
                padding: EdgeInsets.symmetric(horizontal: extended ? Space.s : Space.xs, vertical: Space.xs),
                child: Tooltip(
                  message: tr('Rechercher une page (Ctrl+K)'),
                  child: Material(
                    color: const Color(0x14FFFFFF),
                    borderRadius: BorderRadius.circular(Radii.field + 2),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(Radii.field + 2),
                      onTap: widget.onSearch,
                      hoverColor: _sideHover,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 10),
                        child: Row(
                          mainAxisAlignment: extended ? MainAxisAlignment.start : MainAxisAlignment.center,
                          children: [
                            const Icon(Symbols.search_rounded, size: 20, color: _onSideSoft),
                            if (extended) ...[
                              const SizedBox(width: Space.xs),
                              Expanded(
                                child: Text(tr('Rechercher…'), style: TypeScale.small.copyWith(color: _onSideFaint, height: 1.2)),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  border: Border.all(color: const Color(0x33FFFFFF)),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text('Ctrl K', style: TypeScale.label.copyWith(color: _onSideFaint, fontSize: 10.5)),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: Space.xs, top: Space.xxs),
                  children: [
                    if (me?.isOwner ?? false) _SpaceSelect(space: widget.space, onSpace: widget.onSpace, onChoose: widget.onChoose, extended: extended),
                    for (final e in menu.top) item(e),
                    for (final g in menu.groups) ...[
                      // Le domaine de la page en cours reste ouvert, même replié
                      _GroupHeader(icon: g.icon, title: g.title, open: !_closed.contains(g.title) || g.title == active, active: g.title == active, extended: extended, onTap: () => toggle(g.title)),
                      AnimatedSize(
                        duration: Motion.of(context, Motion.open),
                        curve: Motion.curve,
                        alignment: AlignmentDirectional.topStart,
                        child: !_closed.contains(g.title) || g.title == active ? Column(children: [for (final e in g.entries) item(e, nested: true)]) : const SizedBox(width: double.infinity),
                      ),
                    ],
                  ],
                ),
              ),
              // Pied : utilisateur connecté, réglages et déconnexion
              Container(
                margin: const EdgeInsets.all(Space.xs),
                padding: EdgeInsets.symmetric(horizontal: extended ? Space.xs : 0, vertical: Space.xs),
                decoration: BoxDecoration(color: p.sidebarDeep.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(Radii.card)),
                child: extended
                    ? Row(
                        children: [
                          CircleAvatar(
                            radius: 17,
                            backgroundColor: p.accent,
                            child: Text(
                              _initials(me?.displayName ?? ''),
                              style: TextStyle(color: p.sidebarDeep, fontWeight: FontWeight.w700, fontSize: 13, fontFamily: Fonts.body),
                            ),
                          ),
                          const SizedBox(width: Space.xs),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  me?.displayName ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TypeScale.small.copyWith(color: _onSide, fontWeight: FontWeight.w600, height: 1.3),
                                ),
                                Text(
                                  me?.roleLabel ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TypeScale.small.copyWith(color: _onSideFaint, fontSize: 12, height: 1.3),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: tr('Réglages'),
                            icon: const Icon(Symbols.settings_rounded, color: _onSideSoft, size: 20),
                            onPressed: settings,
                          ),
                          IconButton(
                            tooltip: tr('Se déconnecter'),
                            icon: const Icon(Symbols.logout_rounded, color: _onSideSoft, size: 20),
                            onPressed: session.logout,
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          IconButton(
                            tooltip: tr('Réglages'),
                            icon: const Icon(Symbols.settings_rounded, color: _onSideSoft),
                            onPressed: settings,
                          ),
                          IconButton(
                            tooltip: tr('Se déconnecter'),
                            icon: const Icon(Symbols.logout_rounded, color: _onSideSoft),
                            onPressed: session.logout,
                          ),
                        ],
                      ),
              ),
            ],
          ),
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
    final p = Palette.current;
    final fg = selected ? _onSide : _onSideSoft;
    final iconColor = selected ? p.accent : _onSideSoft;
    final content = extended
        ? Row(
            children: [
              Icon(icon, color: iconColor, size: 20, fill: selected ? 1 : 0),
              const SizedBox(width: Space.s),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  style: TypeScale.small.copyWith(color: fg, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, fontSize: 13.5, height: 1.3),
                ),
              ),
              if (locked) LockMark(color: p.accent),
              if (badge > 0) Badge(label: Text('$badge'), backgroundColor: p.danger),
            ],
          )
        : Tooltip(
            message: label,
            preferBelow: false,
            child: Center(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Badge(
                    isLabelVisible: badge > 0,
                    label: Text('$badge'),
                    backgroundColor: p.danger,
                    child: Icon(icon, color: iconColor, size: 24, fill: selected ? 1 : 0),
                  ),
                  if (locked) PositionedDirectional(end: -10, top: -4, child: LockMark(color: p.accent)),
                ],
              ),
            ),
          );
    final radius = BorderRadius.circular(Radii.field + 2);
    return Semantics(
      button: true,
      selected: selected,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: extended ? Space.s : Space.xs, vertical: 1),
        child: Material(
          color: selected ? const Color(0x14FFFFFF) : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            hoverColor: _sideHover,
            child: Stack(
              children: [
                // Barre safran de l'entrée active
                PositionedDirectional(
                  start: 0,
                  top: 8,
                  bottom: 8,
                  child: AnimatedContainer(
                    duration: Motion.of(context, Motion.open),
                    width: selected ? 3 : 0,
                    decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(Radii.pill)),
                  ),
                ),
                Padding(
                  // Écran peu haut (portable 1366×800) : lignes resserrées, tout le menu reste visible
                  padding: EdgeInsetsDirectional.fromSTEB(extended ? (nested ? 24 : Space.s) : Space.xxs, vPad(context, extended), extended ? Space.s : Space.xxs, vPad(context, extended)),
                  child: content,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Hauteur des lignes : resserrée sur un écran peu haut (portable 1366×800), pour que tout reste visible.
double vPad(BuildContext context, bool extended) => extended ? (MediaQuery.sizeOf(context).height < 950 ? 7 : 10) : 10;

/// Titre d'un domaine du menu : l'ouvre ou le ferme. Safran quand la page en cours en fait partie.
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
    final fg = active ? const Color(0xFFB8B0A4) : _groupTitle;
    final chevron = AnimatedRotation(
      turns: open ? 0 : -0.25,
      duration: Motion.of(context, Motion.open),
      curve: Motion.curve,
      child: Icon(Symbols.expand_more_rounded, color: _onSideFaint, size: extended ? 18 : 16),
    );
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        hoverColor: _sideHover,
        child: Padding(
          padding: EdgeInsets.fromLTRB(extended ? Space.l : Space.xxs, Space.l, extended ? Space.m : Space.xxs, Space.xs),
          child: extended
              ? Row(
                  children: [
                    Expanded(
                      child: Text(title.toUpperCase(), maxLines: 2, style: TypeScale.label.copyWith(color: fg, fontSize: 11)),
                    ),
                    chevron,
                  ],
                )
              : Column(
                  children: [
                    Container(
                      height: 1,
                      margin: const EdgeInsets.only(bottom: Space.xxs),
                      color: const Color(0x1FFFFFFF),
                    ),
                    Icon(icon, color: fg, size: 18),
                    chevron,
                  ],
                ),
        ),
      ),
    );
  }
}

/// En tête du menu (ordinateur) : l'espace en cours ; un clic ouvre la liste des espaces et « Tous les espaces ».
class _SpaceSelect extends StatelessWidget {
  const _SpaceSelect({required this.space, required this.onSpace, required this.onChoose, required this.extended});

  final String space;
  final ValueChanged<String> onSpace;
  final VoidCallback onChoose;
  final bool extended;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final spaces = _spaces();
    final current = spaces.firstWhere((s) => s.id == space, orElse: () => spaces.first);
    return Padding(
      padding: EdgeInsets.fromLTRB(extended ? Space.s : Space.xs, Space.xxs, extended ? Space.s : Space.xs, Space.s),
      child: PopupMenuButton<String>(
        tooltip: tr('Changer d\'espace'),
        position: PopupMenuPosition.under,
        onSelected: (v) => v == '*' ? onChoose() : onSpace(v),
        itemBuilder: (_) => [
          for (final s in spaces)
            PopupMenuItem(
              value: s.id,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(s.icon, fill: s.id == space ? 1 : 0, color: s.id == space ? p.primary : null),
                title: Text(_spaceTitle(s), style: TextStyle(fontWeight: s.id == space ? FontWeight.w700 : FontWeight.w500)),
                subtitle: Text(s.sub, style: AppText.small),
                trailing: s.id == space ? Icon(Symbols.check_rounded, color: p.primary) : null,
              ),
            ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: '*',
            child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Symbols.apps_rounded), title: Text(tr('Tous les espaces'))),
          ),
        ],
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: extended ? Space.s : 0, vertical: 10),
          decoration: BoxDecoration(
            color: p.accent.withValues(alpha: 0.14),
            border: Border.all(color: p.accent.withValues(alpha: 0.45)),
            borderRadius: BorderRadius.circular(Radii.field + 2),
          ),
          child: Row(
            mainAxisAlignment: extended ? MainAxisAlignment.start : MainAxisAlignment.center,
            children: [
              Icon(current.icon, size: 22, color: p.accent, fill: 1),
              if (extended) ...[
                const SizedBox(width: Space.xs),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Espace'), style: TypeScale.small.copyWith(fontSize: 11, height: 1.2, color: _onSideFaint)),
                      Text(
                        _spaceTitle(current),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TypeScale.small.copyWith(fontSize: 14.5, height: 1.25, color: _onSide, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                const Icon(Symbols.unfold_more_rounded, size: 20, color: _onSideSoft),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _spaceTitle(({String id, IconData icon, String label, String sub}) s) => switch (s.id) {
  'hr' => tr('Ressources humaines'),
  'config' => tr('Configuration'),
  _ => s.label,
};

/// Page affichée au propriétaire à la connexion : un grand bouton par espace.
class SpaceChooser extends StatelessWidget {
  const SpaceChooser({super.key, required this.name, required this.cafe, required this.onPick, required this.onLogout});

  final String name;
  final String cafe;
  final ValueChanged<String> onPick;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final spaces = _spaces();
    Widget card(({String id, IconData icon, String label, String sub}) s) => Semantics(
      button: true,
      label: tr('Espace {0}', [s.label]),
      excludeSemantics: true,
      child: PressScale(
        child: Material(
          color: p.surface,
          borderRadius: BorderRadius.circular(Radii.card + 4),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onPick(s.id),
            child: Container(
              padding: const EdgeInsets.all(Space.l),
              decoration: BoxDecoration(
                border: Border.all(color: p.border),
                borderRadius: BorderRadius.circular(Radii.card + 4),
              ),
              child: Row(
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(color: p.primarySoft, borderRadius: BorderRadius.circular(Radii.card)),
                    child: Icon(s.icon, size: 32, color: p.primary, fill: 1),
                  ),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_spaceTitle(s), style: AppText.h2),
                        const SizedBox(height: 4),
                        Text(s.sub, style: AppText.small.copyWith(color: p.inkSecondary)),
                      ],
                    ),
                  ),
                  Icon(Symbols.arrow_forward_rounded, color: p.inkSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Space.l),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Image.asset('assets/logo.png', width: 44, height: 44, semanticLabel: 'Logo Mhasbi'),
                      const SizedBox(width: Space.s),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tr('Bonjour {0}', [name]), style: AppText.h1),
                            Text(cafe, style: AppText.small.copyWith(color: p.inkSecondary)),
                          ],
                        ),
                      ),
                      IconButton(tooltip: tr('Se déconnecter'), onPressed: onLogout, icon: const Icon(Symbols.logout_rounded)),
                    ],
                  ),
                  const SizedBox(height: Space.l),
                  Text(tr('Où voulez-vous aller ?'), style: AppText.h2),
                  const SizedBox(height: Space.m),
                  if (wide)
                    for (var r = 0; r < spaces.length; r += 2)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.m),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: card(spaces[r])),
                              const SizedBox(width: Space.m),
                              Expanded(child: card(spaces[r + 1])),
                            ],
                          ),
                        ),
                      )
                  else
                    for (final s in spaces)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.s),
                        child: card(s),
                      ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
