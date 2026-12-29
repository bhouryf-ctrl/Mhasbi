import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../core/web_address.dart';
import '../core/trade.dart';
import '../ui/band.dart';
import '../ui/pastrami.dart';
import '../ui/pieces.dart';
import '../ui/space_dock.dart';
import '../ui/widgets.dart';
import 'accounting_screen.dart';
import 'accounts_screen.dart';
import 'analytics_screen.dart';
import 'attendance_screen.dart';
import 'bank_statement_screen.dart';
import 'catalog_screen.dart';
import 'count_screen.dart';
import 'dashboard_screen.dart';
import 'day_screen.dart';
import 'documents_screen.dart';
import 'employee_home.dart';
import 'expenses_screen.dart';
import 'finish_day_screen.dart';
import 'fiscal_screen.dart';
import 'hr_daily_screens.dart';
import 'hr_extra_screens.dart';
import 'hr_screen.dart';
import 'kitchen_screen.dart';
import 'leak_screen.dart';
import 'management_screen.dart';
import 'orders_screen.dart';
import 'establishments_screen.dart';
import 'loyalty_screen.dart';
import 'partners_screen.dart';
import 'pastry_screen.dart';
import 'payroll_rates_screen.dart';
import 'payroll_screen.dart';
import 'planning_screen.dart';
import 'purchase_order_screen.dart';
import 'reservations_screen.dart';
import 'scan_screen.dart';
import 'ticket_screen.dart';
import 'settings_screen.dart';
import 'space_dashboards.dart';
import 'staff_screen.dart';
import 'stock_page.dart';
import 'subscription_screen.dart';
import 'suppliers_screen.dart';
import 'tables_screen.dart';
import 'tax_calendar_screen.dart';
import 'till_screen.dart';
import 'treasury_screen.dart';
import 'user_guide.dart';
import 'vat_return_screen.dart';
import '../ui/trend.dart';

/// Navigation principale, avec des mots simples, rangée comme la journée d'un café.
/// Ordinateur : un seul menu latéral, avec les six sections (Service, Ressources humaines, Comptabilité,
/// Analyses, Réservations, Configuration) et leurs pages.
/// Tablette et téléphone : une barre du bas fixe, les cinq espaces ; le menu s'ouvre par le bandeau ou l'espace en cours.
/// Partout : Ctrl+K (⌘K) cherche dans tous les espaces ; Alt+1 à Alt+6 change d'espace.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static void goTo(BuildContext context, int tab, {Object? argument}) => context.findAncestorStateOfType<_HomeShellState>()?.select(tab, argument: argument);

  /// Ouvre une page du menu par son identifiant (« payroll », « reservations »…), en changeant d'espace s'il le faut.
  static void open(BuildContext context, String id) => context.findAncestorStateOfType<_HomeShellState>()?.openById(id);

  /// Une page que ce compte peut ouvrir (icône, nom du menu, hors formule ou non) ; null : elle n'est pas dans son menu.
  static ({IconData icon, String label, bool locked})? pageInfo(BuildContext context, String id) {
    final e = context.findAncestorStateOfType<_HomeShellState>()?._all().where((e) => e.id == id).firstOrNull;
    return e == null ? null : (icon: e.icon, label: e.label, locked: e.locked);
  }

  static const home = 0, stock = 1, scan = 2, documents = 3, management = 4, planning = 5, orders = 6, more = 7, day = 8;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  /// Espace en cours : service (le quotidien), hr, reservations, config
  String _space = 'service';

  /// Dernier écran ouvert dans chaque espace (identifiant de la carte de Pastrami)
  final _lastBySpace = <String, String>{};

  /// Ce qui attend dans chaque section du menu
  final _badges = ValueNotifier<Map<String, int>>(const {});
  Timer? _badgeTimer;

  String get _storeKey => 'space:${SessionScope.of(context).me?.draftKey ?? ''}';

  /// Les espaces de ce compte : ceux dont le menu a au moins une page
  List<_Space> _available(Me? me) => [
    for (final s in _spaces())
      if (_hasPages(me, s.id)) s,
  ];

  bool _hasPages(Me? me, String space) {
    final m = _menu(me, space);
    return m.groups.any((g) => g.entries.isNotEmpty);
  }

  /// Plusieurs espaces : le menu les montre en sections ; sinon tout le menu d'un seul tenant
  bool _spaced(Me? me) => (me?.canManage ?? false) && _available(me).length > 1;

  String _spaceFor(Me? me) {
    if (!_spaced(me)) return 'all';
    final all = _available(me);
    return all.any((s) => s.id == _space) ? _space : all.first.id;
  }

  void _setSpace(String space) {
    final me = SessionScope.of(context).me;
    if (!_spaced(me) || !_available(me).any((s) => s.id == space)) return;
    if (space == _spaceFor(me)) return;
    HapticFeedback.selectionClick();
    setState(() => _space = space);
    unawaited(SessionScope.api(context).storage.write(_storeKey, space));
    final last = _lastBySpace[space] ?? _homeOf(me, space);
    if (last == 'home') {
      select(HomeShell.home);
    } else {
      unawaited(openById(last));
    }
  }

  /// Première page d'un espace : son tableau de bord, ou sa première page s'il n'en a pas
  String _homeOf(Me? me, String space) {
    final m = _menu(me, space);
    return m.top.isNotEmpty ? m.top.first.id : m.groups.first.entries.first.id;
  }

  /// Passe dans l'espace d'une page, avant de l'ouvrir (lien direct, recherche, Pastrami)
  void _followSpace(String id) {
    final me = SessionScope.of(context).me;
    if (!_spaced(me) || id == 'home') return;
    // Une page déjà dans le menu de l'espace en cours (les tables, depuis les réservations) n'en fait pas changer
    final here = _menu(me, _spaceFor(me));
    if ([...here.top, for (final g in here.groups) ...g.entries].any((e) => e.id == id)) return;
    final space = _spaceOf(id);
    if (space != _space && _available(me).any((s) => s.id == space)) {
      setState(() => _space = space);
      unawaited(SessionScope.api(context).storage.write(_storeKey, space));
    }
  }

  /// Les onglets sont recréés à chaque visite pour afficher des chiffres à jour.
  int _generation = 0;
  Object? _argument;

  /// Navigation de la zone de contenu : les pages s'y ouvrent, le menu et le dock restent autour.
  final _content = GlobalKey<NavigatorState>();

  /// Une fenêtre ou un volet est ouvert dans la zone de contenu : le dock se cache.
  final _popup = ValueNotifier(false);
  late final _popups = _PopupObserver(_popup);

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
    _screen.addListener(_remember);
    HardwareKeyboard.instance.addHandler(_onKey);
    WebAddress.onOpen = openById;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(showWelcomeGuideOnce(context));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final me = SessionScope.of(context).me;
      if (!(me?.canManage ?? false)) return;
      final id = WebAddress.takeInitial();
      WebAddress.useHistory();
      _refreshBadges();
      _badgeTimer = Timer.periodic(const Duration(seconds: 90), (_) => _refreshBadges());
      // Lien direct : il choisit l'espace ; sinon le dernier espace utilisé (Service la première fois)
      if (id != null && id != 'espaces') {
        unawaited(openById(id));
        return;
      }
      final saved = await SessionScope.api(context).storage.read(_storeKey);
      if (!mounted || saved == null || saved == _space) return;
      if (_available(SessionScope.of(context).me).any((s) => s.id == saved)) {
        setState(() => _space = saved);
        select(HomeShell.home);
      }
    });
  }

  void _showAddress() {
    if (SessionScope.of(context).me?.canManage ?? false) WebAddress.show(_screen.value);
  }

  void _remember() {
    final id = _screen.value;
    if (id != null) _lastBySpace[_space] = id;
  }

  /// Ce qui attend dans chaque espace : demandes des salariés à décider, réservations à confirmer, commandes des tables
  Future<void> _refreshBadges() async {
    final me = SessionScope.of(context).me;
    if (!_spaced(me)) return;
    final api = SessionScope.api(context);
    final next = <String, int>{};
    if (_available(me).any((s) => s.id == 'hr')) {
      try {
        next['hr'] = (((await api.get('/api/staff-requests', {'status': 'pending'})) as Json)['requests'] as List?)?.length ?? 0;
      } catch (_) {}
    }
    if (_available(me).any((s) => s.id == 'reservations') && (me?.has('reservations') ?? false)) {
      try {
        next['reservations'] = (((await api.get('/api/reservations')) as Json)['pending'] as List?)?.length ?? 0;
      } catch (_) {}
    }
    if (mounted) _badges.value = next;
  }

  bool _paletteOpen = false;

  /// Ctrl/⌘+K : recherche ; Alt+1 à Alt+6 : changer d'espace.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final keys = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.keyK && (keys.isControlPressed || keys.isMetaPressed)) {
      if (!_paletteOpen) _palette();
      return true;
    }
    const digits = [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6];
    final i = digits.indexOf(event.logicalKey);
    if (i >= 0 && keys.isAltPressed && !_paletteOpen) {
      final me = SessionScope.of(context).me;
      final spaces = _spaced(me) ? _available(me) : const <_Space>[];
      if (i < spaces.length) {
        _setSpace(spaces[i].id);
        return true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _badgeTimer?.cancel();
    _screen.removeListener(_showAddress);
    _screen.removeListener(_remember);
    if (WebAddress.onOpen == openById) WebAddress.onOpen = null;
    _screen.dispose();
    _badges.dispose();
    _popup.dispose();
    super.dispose();
  }

  String? _tabId(int tab, Object? argument) => switch (tab) {
    HomeShell.stock => argument == StockPage.counting ? 'handover' : 'stock',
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
    return [...menu.top, for (final g in menu.groups) ...g.entries, ?_countingEntry(SessionScope.of(context).me), _settingsEntry(), _subscriptionEntry(), _guideEntry()];
  }

  /// Ouvre un écran par son identifiant (demandé par Pastrami, un lien, une notification).
  Future<void> openById(String id) async {
    // Ancienne page de choix des espaces : on reste sur l'espace en cours
    if (id == 'espaces') id = 'home';
    final e = _all().where((e) => e.id == id).firstOrNull;
    if (e == null) return;
    _followSpace(id);
    if (e.tab != null) {
      select(e.tab!, argument: e.argument);
    } else {
      unawaited(openPage(e.label, e.screen!));
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  void select(int tab, {Object? argument}) {
    if (tab == HomeShell.more) {
      unawaited(_openMenu());
      return;
    }
    // Un onglet referme la page ouverte par-dessus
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
    final route = MaterialPageRoute<Object>(
      settings: RouteSettings(name: _screen.value),
      builder: (_) => screen(),
    );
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

  /// Recherche rapide : les pages de tous les espaces, filtrées au fil de la frappe, avec leur espace.
  Future<void> _palette() async {
    final me = SessionScope.of(context).me;
    final spaced = _spaced(me);
    final names = {for (final s in _spaces()) s.id: _spaceTitle(s)};
    // Le tableau de bord de chaque section : « board_hr », « board_compta »…
    String spaceOf(_Entry e) => e.id.startsWith(_boardPrefix) ? e.id.substring(_boardPrefix.length) : _spaceOf(e.id);
    final boards = [
      if (spaced)
        for (final s in _available(me))
          if (s.id != 'service')
            for (final e in _menu(me, s.id).top)
              if (e.id == 'home')
                (id: '$_boardPrefix${s.id}', icon: e.icon, label: e.label, sub: tr('Tableau de bord : {0}', [names[s.id]]), tab: e.tab, argument: null, screen: null, locked: false, badge: false),
    ];
    _paletteOpen = true;
    final chosen = await showDialog<_Entry>(
      context: context,
      builder: (_) => _CommandPalette(entries: [...boards, ..._all()], spaceOf: spaced ? (e) => names[spaceOf(e)] : null),
    );
    _paletteOpen = false;
    if (chosen == null || !mounted) return;
    chosen.id.startsWith(_boardPrefix) ? _openFrom(spaceOf(chosen), chosen) : _go(chosen);
  }

  /// Ouvre une page du menu, dans sa section (une même page peut figurer dans deux sections).
  void _openFrom(String space, _Entry e) {
    if (space != 'all' && space != _space) {
      setState(() => _space = space);
      unawaited(SessionScope.api(context).storage.write(_storeKey, space));
    }
    e.tab != null ? select(e.tab!, argument: e.argument) : unawaited(openPage(e.label, e.screen!));
  }

  /// La page affichée est-elle celle de cette entrée ?
  bool _isCurrent(_Entry e) => e.tab != null ? _page == null && e.tab == _tab && (e.argument == null || e.argument == (_argument ?? DocKind.invoice)) : e.label == _page;

  /// Menu latéral (ordinateur)
  Widget _side(Me? me) => _SideMenu(spaces: _spaced(me) ? _available(me) : const [], space: _spaceFor(me), isCurrent: _isCurrent, onEntry: _openFrom, onSearch: _palette);

  /// Menu du téléphone et de la tablette : les pages de l'espace en cours, puis les autres espaces.
  Future<void> _openMenu() async {
    final me = SessionScope.of(context).me;
    final space = _spaceFor(me);
    await openSheet<void>(
      context,
      title: me?.cafe ?? 'Mhasbi',
      builder: (sheet) {
        void then(VoidCallback go) {
          Navigator.pop(sheet);
          go();
        }

        return _MenuSheet(
          spaces: _spaced(me) ? _available(me) : const [],
          space: space,
          badges: _badges,
          pending: PendingOrders.of(context)?.count ?? 0,
          isCurrent: _isCurrent,
          onEntry: (space, e) => then(() => _openFrom(space, e)),
          onSpace: (id) => then(() => _setSpace(id)),
          onSearch: () => then(_palette),
        );
      },
    );
  }

  /// Bout de la ligne du titre : la cloche, puis le compte sur ordinateur (il ouvre les réglages, comme au bas du menu).
  List<Widget> _tools(BuildContext context, Me? me, bool desktop) => [
    _Bell(badges: _badges, onOpen: (id) => unawaited(openById(id))),
    if (desktop)
      Tooltip(
        message: tr('Réglages'),
        child: Material(
          color: const Color(0xFF1F3A5F),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => unawaited(openById('settings')),
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: Text(InitialsAvatar.initials(me?.displayName ?? ''), style: TypeScale.plex(15, weight: FontWeight.w700).copyWith(color: Palette.yellow, height: 1)),
              ),
            ),
          ),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    if (!(me?.canManage ?? true)) return PendingOrdersWatcher(child: const EmployeeHome());
    final width = MediaQuery.sizeOf(context).width;
    final desktop = width >= Breakpoints.desktop;
    final space = _spaceFor(me);
    final tab = _tab == HomeShell.more ? HomeShell.home : _tab;
    Widget screen(int tab) => switch (tab) {
      HomeShell.stock => StockPage(
        initialCounting: _argument == StockPage.counting,
        onTab: (counting) {
          // L'adresse suit l'onglet, sans recharger la page
          _argument = counting ? StockPage.counting : null;
          _screen.value = _tabId(HomeShell.stock, _argument);
        },
      ),
      HomeShell.scan when _argument == DocKind.closure => const TicketScreen(),
      HomeShell.scan => ScanScreen(initialKind: _argument is DocKind ? _argument as DocKind : DocKind.invoice),
      HomeShell.documents => const DocumentsScreen(),
      HomeShell.management => const ManagementScreen(),
      HomeShell.planning => const PlanningScreen(),
      HomeShell.day => const DayScreen(),
      HomeShell.orders => (me?.locked('express_order') ?? false) ? const SubscriptionScreen(feature: 'express_order') : const OrdersScreen(),
      // Chaque espace a son tableau de bord
      _ => switch (space) {
        'hr' => const HrDashboardScreen(),
        'reservations' => const ReservationsDashboardScreen(),
        'compta' => const ComptaDashboardScreen(),
        'analytics' => (me?.locked('analytics') ?? false) ? const SubscriptionScreen(feature: 'analytics') : const AnalyticsScreen(),
        'config' => const ConfigDashboardScreen(),
        _ => const DashboardScreen(),
      },
    };
    final key = ValueKey('$tab-$_generation');

    // Raccourcis lus au niveau du clavier : ils marchent où que soit le curseur
    Widget shortcuts(Widget child) => Focus(autofocus: true, child: child);

    // Zone à part pour l'accessibilité : sans elle, les pages de la zone masqueraient le menu aux lecteurs d'écran
    final content = Semantics(
      container: true,
      explicitChildNodes: true,
      child: NavigatorPopHandler<Object?>(
        onPopWithResult: (_) => _content.currentState?.maybePop(),
        child: Navigator(
          key: _content,
          observers: [_popups],
          pages: [MaterialPage<void>(key: key, name: _tabId(tab, _argument), child: screen(tab))],
          onDidRemovePage: (_) {},
        ),
      ),
    );

    final spaces = _spaced(me) ? _available(me) : const <_Space>[];
    final body = spaces.isEmpty
        ? content
        : _DockedArea(screen: _screen, popup: _popup, badges: _badges, spaces: spaces, space: space, phone: width < Breakpoints.tablet, onSpace: _setSpace, child: content);

    return PastramiHost(
      screen: _screen,
      openScreen: openById,
      child: PendingOrdersWatcher(
        onOpen: () => select(HomeShell.orders),
        child: ShellScope(
          shortcuts: _spaceShortcuts(me, space, openById),
          openMenu: desktop ? null : () => unawaited(_openMenu()),
          tools: (context) => _tools(context, me, desktop),
          titleOf: (id) => _all().where((e) => e.id == id).firstOrNull?.label,
          child: shortcuts(
            Scaffold(
              body: desktop
                  ? Row(
                      children: [
                        _side(me),
                        Expanded(child: body),
                      ],
                    )
                  : body,
            ),
          ),
        ),
      ),
    );
  }
}

/// Cloche en haut des pages : ce qui attend une réponse (les mêmes nombres que la barre des espaces), avec la page où la donner.
class _Bell extends StatelessWidget {
  const _Bell({required this.badges, required this.onOpen});

  final ValueNotifier<Map<String, int>> badges;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final orders = PendingOrders.of(context)?.count ?? 0;
    return ValueListenableBuilder(
      valueListenable: badges,
      builder: (context, waiting, _) {
        final p = Palette.current;
        final lines = [
          if (orders > 0) ('orders', Symbols.room_service_rounded, tr('Commandes des tables à valider'), orders),
          if ((waiting['hr'] ?? 0) > 0) ('staff_requests', Symbols.inbox_rounded, tr('Demandes du personnel'), waiting['hr']!),
          if ((waiting['reservations'] ?? 0) > 0) ('reservations', Symbols.event_seat_rounded, tr('Réservations à confirmer'), waiting['reservations']!),
        ];
        final total = lines.fold(0, (sum, l) => sum + l.$4);
        return Badge(
          isLabelVisible: total > 0,
          label: Text(total > 99 ? '99+' : '$total', textDirection: TextDirection.ltr),
          backgroundColor: Palette.yellow,
          textColor: Palette.onYellow,
          child: PopupMenuButton<String>(
            tooltip: tr('À traiter'),
            style: PageBand.square(),
            icon: const Icon(Symbols.notifications_rounded, size: 22, fill: 1),
            position: PopupMenuPosition.under,
            onSelected: onOpen,
            itemBuilder: (_) => [
              if (lines.isEmpty) PopupMenuItem(enabled: false, child: Text(tr('Rien à signaler.'), style: TypeScale.table)),
              for (final (id, icon, label, count) in lines)
                PopupMenuItem(
                  value: id,
                  child: Row(
                    children: [
                      Icon(icon, size: 20, color: p.menuIcon),
                      const SizedBox(width: Space.s),
                      Expanded(child: Text(label, style: TypeScale.table)),
                      const SizedBox(width: Space.s),
                      Badge(label: Text('$count'), backgroundColor: Palette.yellow, textColor: Palette.onYellow),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Début de l'identifiant d'un tableau de bord dans la recherche.
const _boardPrefix = 'board_';

/// Suit les fenêtres et volets ouverts dans la zone de contenu, pour y cacher le dock.
class _PopupObserver extends NavigatorObserver {
  _PopupObserver(this.open);

  final ValueNotifier<bool> open;
  final _stack = <Route<dynamic>>[];

  void _update() => open.value = _stack.isNotEmpty && _stack.last is PopupRoute;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    _update();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _update();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _update();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (i >= 0 && newRoute != null) {
      _stack[i] = newRoute;
    } else if (newRoute != null) {
      _stack.add(newRoute);
    }
    _update();
  }
}

/// La zone de contenu avec le dock des espaces posé en bas, et une marge pour qu'il ne cache rien.
/// Le dock se cache pendant une saisie (clavier, barre de validation collante, fenêtre ouverte).
class _DockedArea extends StatelessWidget {
  const _DockedArea({required this.child, required this.screen, required this.popup, required this.badges, required this.spaces, required this.space, required this.phone, required this.onSpace});

  final Widget child;

  /// Page ouverte : celle qui a son propre fond le garde jusque sous le dock.
  final ValueNotifier<String?> screen;
  final ValueNotifier<bool> popup;
  final ValueNotifier<Map<String, int>> badges;
  final List<_Space> spaces;
  final String space;
  final bool phone;
  final ValueChanged<String> onSpace;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context).bottom;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final pending = PendingOrders.of(context)?.count ?? 0;
    return ListenableBuilder(
      listenable: Listenable.merge([screen, popup, badges, BottomBarPresence.count]),
      builder: (context, _) {
        // À la caisse, les espaces restent sous le total quand le téléphone est assez haut
        final under = phone && screen.value == 'till' && MediaQuery.sizeOf(context).height >= 760;
        final on = !keyboard && !popup.value && (BottomBarPresence.count.value == 0 || under);
        final band = SpaceDock.height + Space.m + (phone ? Space.xs : Space.m) + safe;
        final dock = SpaceDock(
          fullWidth: phone,
          compact: MediaQuery.sizeOf(context).width < Breakpoints.desktop,
          current: space,
          onSelect: onSpace,
          spaces: [
            for (final s in spaces)
              (
                id: s.id,
                icon: s.icon,
                label: _spaceTitle(s),
                short: phone && s.id == 'reservations' ? tr('Résas') : (phone && s.id == 'compta' ? tr('Compta') : s.label),
                description: s.sub,
                badge: s.id == 'service' ? pending : (badges.value[s.id] ?? 0),
              ),
          ],
        );
        return Stack(
          children: [
            if (screen.value == 'payroll_rates') Positioned.fill(child: ColoredBox(color: PayrollRatesScreen.background)),
            Positioned.fill(
              child: AnimatedPadding(
                duration: Motion.of(context, Motion.page),
                curve: Motion.curve,
                padding: EdgeInsets.only(bottom: on ? band : 0),
                child: DockScope(hasHelp: !phone && BottomBarPresence.count.value == 0, child: child),
              ),
            ),
            Positioned(
              left: phone ? Space.s : 0,
              right: phone ? Space.s : 0,
              bottom: (phone ? Space.xs : Space.m) + safe,
              child: Center(
                child: IgnorePointer(
                  ignoring: !on,
                  child: AnimatedSlide(
                    offset: on ? Offset.zero : const Offset(0, 1.6),
                    duration: Motion.of(context, Motion.page),
                    curve: Motion.curve,
                    child: AnimatedOpacity(opacity: on ? 1 : 0, duration: Motion.of(context, Motion.open), child: dock),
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

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.entries, this.spaceOf});

  final List<_Entry> entries;

  /// Nom de l'espace de chaque page, montré à côté du résultat
  final String? Function(_Entry e)? spaceOf;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  String _q = '';
  int _index = 0;

  /// Ligne choisie au clavier : la liste défile pour la garder visible.
  final _selected = GlobalKey();

  void _move(int index) {
    setState(() => _index = index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final line = _selected.currentContext;
      if (line == null) return;
      for (final policy in const [ScrollPositionAlignmentPolicy.keepVisibleAtEnd, ScrollPositionAlignmentPolicy.keepVisibleAtStart]) {
        Scrollable.ensureVisible(line, alignmentPolicy: policy);
      }
    });
  }

  /// Mots qu'on tape pour trouver une page sans connaître son nom
  static const _keywords = {
    'accounting': 'comptable comptabilite grand livre balance bilan tva compte ecritures expert',
    'summary': 'resultat benefice perte marge tva chiffre',
    'payroll_rates': 'taux bareme cnss tfp foprolos css irpp smig cotisations patronales salariales parametrage tranches',
    'declarations': 'cnss irpp impot impots retenue source declaration trimestre fisc',
    'payroll': 'paie paye salaire salaires payer cloturer virement lancer',
    'payslips': 'bulletin bulletins fiche paie paye salaire',
    'hr': 'salarie employe contrat cnss dossier rh personnel attestation conge embauche embaucher ajouter nouveau recruter',
    'team_hr': 'salarie employe contrat conge embauche embaucher ajouter nouveau recruter',
    'staff_requests': 'demande conge avance arret maladie absence document demandes equipe',
    'expenses': 'depense frais loyer charges facture achat',
    'treasury': 'banque caisse tresorerie solde virement argent prevision',
    'bank_statement': 'releve bancaire rapprochement pointer commission carte tpe',
    'fiscal': 'nacef caisse fiscale cloture z journal ticket annulation homologation',
    'analytics_team': 'reporting personnel masse salariale productivite prevision ventes heure marge prime cost',
    'analytics_forecast': 'prevision previsions prochains jours demain objectif plats preparer seuil commander reveillon',
    'analytics_servers': 'serveur serveurs chiffre affaires vendeur table tables classement equipe',
    'lateness': 'retard heures supplementaires pointage',
    'attendance': 'pointage presence absent retard badge',
    'planning': 'horaires emploi du temps semaine service ramadan',
    'documents': 'facture ticket papier scan fournisseur',
    'delivery': 'recevoir livraison achat photo',
    'finish': 'finir journee soir fermer',
    'count': 'compter saisie vente',
    'closure': 'cloture photo z caisse fermer',
    'handover': 'passation reste casse perte service',
    'day': 'journee resume',
    'purchase_order': 'racheter acheter manque',
    'establishments': 'plusieurs magasins succursale filiale changer cafe',
    'accounts': 'acces mot de passe utilisateur role compte',
  };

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
    // Le titre d'abord, puis les mots-clés, puis la description
    int? rank(_Entry e) {
      if (q.isEmpty) return 0;
      final label = _fold(e.label);
      if (label.startsWith(q)) return 0;
      if (label.split(RegExp(r'[\s,]+')).any((w) => w.startsWith(q))) return 1;
      if (label.contains(q)) return 2;
      if (_fold(_keywords[e.id] ?? '').split(' ').any((w) => w.startsWith(q))) return 3;
      if (_fold(e.sub ?? '').contains(q)) return 4;
      // Le nom d'une section montre toutes ses pages
      if (_fold(widget.spaceOf?.call(e) ?? '').contains(q)) return 5;
      return null;
    }

    final ranked = [
      for (final e in widget.entries)
        if (seen.add(e.label))
          if (rank(e) case final r?) (r, e),
    ];
    // Tri stable : à rang égal, l'ordre du menu
    final order = {for (var i = 0; i < ranked.length; i++) ranked[i].$2.id: i};
    ranked.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : order[a.$2.id]!.compareTo(order[b.$2.id]!));
    final found = [for (final r in ranked) r.$2];
    final index = found.isEmpty ? 0 : _index.clamp(0, found.length - 1);
    return Dialog(
      alignment: const Alignment(0, -0.6),
      insetPadding: const EdgeInsets.all(Space.m),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 480),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => found.isEmpty ? null : _move((index + 1).clamp(0, found.length - 1)),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => found.isEmpty ? null : _move((index - 1).clamp(0, found.length - 1)),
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
                            key: i == index ? _selected : null,
                            selected: i == index,
                            selectedTileColor: p.primarySoft,
                            leading: Icon(e.icon, size: 20),
                            title: Text(e.label, style: AppText.p.copyWith(fontWeight: FontWeight.w600)),
                            subtitle: e.sub == null ? null : Text(e.sub!, style: AppText.small),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (widget.spaceOf?.call(e) case final space?)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: p.surfaceAlt,
                                      borderRadius: BorderRadius.circular(Radii.pill),
                                      border: Border.all(color: p.border),
                                    ),
                                    child: Text(space, style: AppText.small.copyWith(fontSize: 13, color: p.inkSecondary)),
                                  ),
                                if (e.locked) ...[const SizedBox(width: Space.xs), const LockMark()],
                              ],
                            ),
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

_Entry _subscriptionEntry() => (
  id: 'subscription',
  icon: Symbols.workspace_premium_rounded,
  label: tr('Mon abonnement'),
  sub: null,
  tab: null,
  argument: null,
  screen: () => const SubscriptionScreen(),
  locked: false,
  badge: false,
);

_Entry _guideEntry() => (
  id: 'guide',
  icon: Symbols.menu_book_rounded,
  label: tr('Guide d\'utilisation'),
  sub: tr('À quoi sert chaque page et comment s\'en servir'),
  tab: null,
  argument: null,
  screen: () => const UserGuideScreen(),
  locked: false,
  badge: false,
);

/// Le menu, le même sur ordinateur (à gauche) et dans le tiroir (tablette, téléphone) : quelques entrées
/// directes, puis les domaines. Ce qu'un compte ne peut pas faire n'y figure pas.
/// Les espaces du propriétaire : le quotidien, les RH, les réservations, la configuration.
typedef _Space = ({String id, IconData icon, String label, String sub});

List<_Space> _spaces() => [
  (id: 'service', icon: Symbols.storefront_rounded, label: tr('Service'), sub: tr('Ventes, caisse, stock, finances, pointage')),
  (id: 'hr', icon: Symbols.diversity_3_rounded, label: tr('RH'), sub: tr('Planning, demandes, contrats, paie')),
  (id: 'compta', icon: Symbols.account_balance_rounded, label: tr('Comptabilité'), sub: tr('Bilan, comptabilité, banque, dépenses, déclarations')),
  (id: 'analytics', icon: Trend.board, label: tr('Analyses'), sub: tr('Ventes par produit, tendances, objectifs du jour')),
  (id: 'reservations', icon: Symbols.event_seat_rounded, label: tr('Réservations'), sub: tr('Carnet, demandes en ligne, tables')),
  (id: 'config', icon: Symbols.tune_rounded, label: tr('Config'), sub: tr('Comptes et accès, réglages, abonnement')),
];

const _hrPages = {'planning', 'staff_requests', 'hr', 'contracts', 'team_hr', 'payroll', 'payslips', 'declarations', 'payroll_rates'};
const _reservationPages = {'reservations', 'reservations_all'};
const _comptaPages = {'summary', 'accounting', 'vat', 'taxes', 'treasury', 'bank_statement', 'expenses'};
const _configPages = {'accounts', 'establishments', 'settings', 'subscription', 'guide'};
const _analyticsPages = {
  'analytics_products',
  'analytics_goals',
  'analytics_report',
  'analytics_types',
  'analytics_table',
  'analytics_forecast',
  'analytics_team',
  'analytics_servers',
  'analytics_decisions',
  'analytics_profit',
  'analytics_matrix',
  'analytics_calendar',
};

String _spaceOf(String id) => _hrPages.contains(id)
    ? 'hr'
    : _analyticsPages.contains(id)
    ? 'analytics'
    : _comptaPages.contains(id)
    ? 'compta'
    : _reservationPages.contains(id)
    ? 'reservations'
    : _configPages.contains(id)
    ? 'config'
    : 'service';

/// Raccourcis d'un espace, dans le bandeau de son tableau de bord ; le Service a ceux de l'accueil.
List<BandAction> _spaceShortcuts(Me? me, String space, ValueChanged<String> open) {
  final names = switch (space) {
    'hr' => {
      'hr': tr('Salariés'),
      'team_hr': tr('Équipe'),
      'contracts': tr('Contrats'),
      'payroll': tr('Paie'),
      'payslips': tr('Bulletins'),
      'planning': tr('Planning'),
      'staff_requests': tr('Demandes'),
    },
    'compta' => {
      'summary': tr('Bilan'),
      'accounting': tr('Grand livre'),
      'treasury': tr('Banque'),
      'expenses': tr('Dépenses'),
      'vat': tr('TVA'),
      'leak': tr('Anti-fuite'),
      'declarations': tr('Déclarations'),
    },
    'analytics' => {
      'analytics_forecast': tr('Prévisions'),
      'analytics_report': tr('Comparer'),
      'analytics_servers': tr('Serveurs'),
      'analytics_team': tr('Équipe'),
      'analytics_types': tr('Saisons'),
      'analytics_products': tr('Produits'),
      'analytics_goals': tr('Objectifs'),
      'analytics_table': tr('Tableaux'),
    },
    'reservations' => {'reservations': tr('Carnet'), 'reservations_all': tr('Toutes'), 'tables': tr('Tables')},
    'config' => {'accounts': tr('Comptes'), 'establishments': tr('Établissements'), 'settings': tr('Réglages'), 'subscription': tr('Abonnement'), 'guide': tr('Guide')},
    _ => const <String, String>{},
  };
  if (names.isEmpty) return const [];
  final pages = {
    for (final g in _menu(me, space).groups)
      for (final e in g.entries) e.id: e,
  };
  return [
    for (final MapEntry(key: id, value: short) in names.entries)
      if (pages[id] case final e?) BandAction(icon: e.icon, label: short, sub: _leadNotes(id), onTap: () => open(id)),
  ];
}

/// Précision sous le premier raccourci d'un espace, sur sa grande tuile.
String? _leadNotes(String id) => switch (id) {
  'analytics_forecast' => tr('Vos 7 prochains jours'),
  'summary' => tr('Ce que vous gagnez'),
  'reservations' => tr('Qui vient aujourd\'hui'),
  'accounts' => tr('Qui peut entrer'),
  'establishments' => tr('Tous vos lieux'),
  _ => null,
};

/// Menu d'un espace du propriétaire ; sans espace (ou pour le gérant) : tout le menu.
({List<_Entry> top, List<_Group> groups}) _menu(Me? me, [String? space]) {
  final all = _fullMenu(me);
  if (space == null || space == 'all' || !(me?.canManage ?? false)) return all;
  final entries = {
    for (final e in [...all.top, for (final g in all.groups) ...g.entries]) e.id: e,
  };
  List<_Entry> pick(Iterable<String> ids) => [for (final id in ids) ?entries[id]];
  _Entry board(String label) => (id: 'home', icon: Symbols.dashboard_rounded, label: label, sub: null, tab: HomeShell.home, argument: null, screen: null, locked: false, badge: false);
  switch (space) {
    case 'hr':
      return (
        // Le tableau de bord RH montre la paie : le propriétaire seulement
        top: [if (me?.isOwner ?? false) board(tr('Tableau de bord RH'))],
        groups: [
          (icon: Symbols.diversity_3_rounded, title: tr('Gestion du personnel'), entries: pick(['hr', 'contracts', 'team_hr', 'staff_requests', 'planning'])),
          (icon: Symbols.payments_rounded, title: tr('Paie'), entries: pick(['payroll', 'payslips', 'declarations', 'payroll_rates'])),
        ],
      );
    case 'compta':
      // Les chiffres d'argent : le propriétaire (ou qui voit l'argent) seulement
      if (!(me?.canSeeMoney ?? false)) return (top: const <_Entry>[], groups: const <_Group>[]);
      return (
        top: [board(tr('Tableau de bord comptable'))],
        groups: [
          (icon: Symbols.insights_rounded, title: tr('Résultats'), entries: pick(['summary', 'accounting', 'vat'])),
          (icon: Symbols.account_balance_wallet_rounded, title: tr('Argent'), entries: pick(['treasury', 'bank_statement', 'expenses', 'documents'])),
          (icon: Symbols.shield_rounded, title: tr('Contrôles'), entries: pick(['leak'])),
          (icon: Symbols.badge_rounded, title: tr('Paie et déclarations'), entries: pick(['payslips', 'declarations', 'taxes'])),
        ],
      );
    case 'analytics':
      // Les ventes sur de longues périodes : comme l'argent, cachées au gérant si le propriétaire le veut
      if (!(me?.canSeeMoney ?? false)) return (top: const <_Entry>[], groups: const <_Group>[]);
      return (
        top: [board(tr('Vue d\'ensemble des ventes'))],
        groups: [
          (icon: Trend.board, title: tr('Produits et marges'), entries: pick(['analytics_products', 'analytics_profit', 'analytics_matrix', 'analytics_types'])),
          (icon: Symbols.compare_arrows_rounded, title: tr('Ventes'), entries: pick(['analytics_report', 'analytics_table', 'analytics_servers', 'analytics_team', 'analytics_calendar'])),
          (icon: Symbols.flag_rounded, title: tr('Agir'), entries: pick(['analytics_forecast', 'analytics_goals', 'analytics_decisions'])),
        ],
      );
    case 'reservations':
      // La page des tables est aussi dans le Service : seule, elle ne fait pas un espace Réservations
      if (!entries.containsKey('reservations')) return (top: const <_Entry>[], groups: const <_Group>[]);
      return (
        top: [board(tr('Tableau de bord des réservations'))],
        groups: [
          (icon: Symbols.event_seat_rounded, title: tr('Réservations'), entries: pick(['reservations', 'reservations_all', 'tables'])),
        ],
      );
    case 'config':
      return (
        top: [board(tr('Vue d\'ensemble'))],
        groups: [
          (
            icon: Symbols.tune_rounded,
            title: tr('Configuration'),
            entries: [
              ...pick(['accounts', 'establishments']),
              _settingsEntry(),
              _subscriptionEntry(),
              _guideEntry(),
            ],
          ),
        ],
      );
    default:
      // Sans espace Comptabilité (le gérant), les dépenses restent dans le Service
      final compta = me?.canSeeMoney ?? false;
      bool inService(String id) => (_spaceOf(id) == 'service' || (!compta && _comptaPages.contains(id))) && !const {'attendance', 'lateness'}.contains(id);
      // Service : tout le quotidien ; de l'équipe, seulement le pointage (fait avec le gérant à l'ouverture et à la fermeture)
      return (
        top: all.top,
        groups: [
          for (final g in all.groups)
            if (g.entries.any((e) => inService(e.id)))
              (
                icon: g.icon,
                title: g.title,
                entries: [
                  for (final e in g.entries)
                    if (inService(e.id)) e,
                ],
              ),
          if (entries.containsKey('attendance')) (icon: Symbols.how_to_reg_rounded, title: tr('Pointage'), entries: pick(['attendance', 'lateness'])),
        ],
      );
  }
}

/// « Restants et casse » : un onglet de « Stock et pertes ». Hors du menu, mais la recherche, le guide et les liens l'ouvrent.
_Entry? _countingEntry(Me? me) {
  if (!(me?.shows('handover') ?? true)) return null;
  final locked = me?.locked('handover') ?? false;
  return (
    id: 'handover',
    icon: Symbols.swap_horiz_rounded,
    label: tr('Restants et casse'),
    sub: trade['breakage'],
    tab: locked ? null : HomeShell.stock,
    argument: StockPage.counting,
    screen: locked ? () => const SubscriptionScreen(feature: 'handover') : null,
    locked: locked,
    badge: false,
  );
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
  // Pâtisseries et salons de thé : production du jour et commandes de gâteaux
  final pastries = me?.makesPastries ?? false;

  final top = <_Entry>[
    tab('home', Symbols.home_rounded, tr('Accueil'), HomeShell.home),
    page('finish', Symbols.bedtime_rounded, tr('Clôture de la journée'), () => const FinishDayScreen(), sub: tr('Ventes, reste et casse, argent de la caisse, résumé')),
    page('day', Symbols.today_rounded, tr('Suivi de la journée'), () => const DayScreen(), sub: tr('Ventes, dépenses et résumé du jour')),
    if (shows('register')) feature('till', 'register', Symbols.point_of_sale_rounded, tr('Caisse'), () => const TillScreen(), sub: tr('Encaisser une vente, tickets du jour')),
    if (shows('express_order')) tab('orders', Symbols.room_service_rounded, tr('Commandes des tables'), HomeShell.orders, sub: tr('Valider, servir, encaisser'), badge: true),
    if (shows('express_order')) feature('kitchen', 'express_order', Symbols.skillet_rounded, trade['stations'], () => const KitchenScreen(), sub: trade['stationsSub']),
  ];
  final groups = <_Group>[
    (
      icon: Symbols.storefront_rounded,
      title: tr('Ventes'),
      entries: [
        if ((me?.canCountSales ?? false) || locked('sales_count'))
          feature('count', 'sales_count', Symbols.calculate_rounded, tr('Comptage des ventes'), () => const CountScreen(), sub: tr('Sans caisse, service par service')),
        tab('closure', Symbols.lock_clock_rounded, tr('Ticket de caisse'), HomeShell.scan, argument: DocKind.closure, sub: tr('Le ticket de fin de journée')),
        if (money && (shows('register') || shows('express_order')))
          feature(
            'fiscal',
            shows('register') && !locked('register') ? 'register' : 'express_order',
            Symbols.lock_rounded,
            tr('Journal de caisse'),
            () => const FiscalScreen(),
            sub: tr('Clôturer la journée, chaque vente et annulation'),
          ),
        if (pastries) page('production', Symbols.bakery_dining_rounded, tr('Production du jour'), () => const ProductionScreen(), sub: tr('Préparé, invendu, quantité conseillée pour demain')),
        if (pastries) page('cakes', Symbols.cake_rounded, tr('Commandes de gâteaux'), () => const CakeOrdersScreen(), sub: tr('Retrait, acompte, rappel la veille')),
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
        tab('stock', Symbols.inventory_2_rounded, tr('Stock et pertes'), HomeShell.stock, sub: tr('Stock restant, casse, inventaire')),
        tab('delivery', Symbols.local_shipping_rounded, tr('Facture fournisseur'), HomeShell.scan, argument: DocKind.invoice, sub: tr('Photo de la facture du fournisseur')),
        if (shows('purchase_order'))
          feature('purchase_order', 'purchase_order', Symbols.shopping_cart_rounded, tr('Produits à commander'), () => const PurchaseOrderScreen(), sub: tr('Commandes fournisseurs')),
        page('suppliers', Symbols.contacts_rounded, tr('Fournisseurs'), () => const SuppliersScreen(), sub: tr('Contacts et achats')),
        if (money && shows('analytics'))
          feature('analytics_products', 'analytics', Trend.up, tr('Produits et tendances'), () => const AnalyticsScreen(initialView: 'products'), sub: tr('Chaque produit mois par mois')),
        if (money && shows('analytics'))
          feature('analytics_goals', 'analytics', Symbols.flag_rounded, tr('Objectifs du jour'), () => const AnalyticsScreen(initialView: 'goals'), sub: tr('Ventes attendues par personne')),
        if (money && shows('analytics'))
          feature(
            'analytics_report',
            'analytics',
            Symbols.compare_arrows_rounded,
            tr('Comparaisons et conseils'),
            () => const AnalyticsScreen(initialView: 'report'),
            sub: tr('Comparer les jours, semaines, mois, années ; pistes pour vendre plus'),
          ),
        if (money && shows('analytics'))
          feature(
            'analytics_types',
            'analytics',
            Symbols.sunny_rounded,
            tr('Types et saisons'),
            () => const AnalyticsScreen(initialView: 'types'),
            sub: tr('Ventes par type d\'article, été et hiver'),
          ),
        if (money && shows('analytics'))
          feature(
            'analytics_table',
            'analytics',
            Symbols.table_chart_rounded,
            tr('Tableaux des ventes'),
            () => const AnalyticsScreen(initialView: 'table'),
            sub: tr('Jour par jour, mois par mois, par jour de la semaine'),
          ),
        if (money && shows('analytics'))
          feature(
            'analytics_forecast',
            'analytics',
            Symbols.event_upcoming_rounded,
            tr('Prochains jours'),
            () => const AnalyticsScreen(initialView: 'forecast'),
            sub: tr('Objectif, quantités à préparer et stock à commander'),
          ),
        if (money && shows('analytics'))
          feature(
            'analytics_team',
            'analytics',
            Symbols.groups_rounded,
            tr('Équipe et prévision'),
            () => const AnalyticsScreen(initialView: 'team'),
            sub: tr('Marge, ventes par heure, ventes attendues'),
          ),
        // Seulement avec des tables ouvertes : la vente suit le serveur de la table
        if (money && shows('analytics') && (me?.managesTables ?? false))
          feature(
            'analytics_servers',
            'analytics',
            Symbols.room_service_rounded,
            tr('Ventes par serveur'),
            () => const AnalyticsScreen(initialView: 'servers'),
            sub: tr('Chiffre d\'affaires de chaque serveur'),
          ),
        if (money && shows('analytics'))
          feature('analytics_profit', 'analytics', Symbols.savings_rounded, tr('Marges'), () => const AnalyticsScreen(initialView: 'profit'), sub: tr('Marge réelle par article')),
        if (money && shows('analytics'))
          feature(
            'analytics_matrix',
            'analytics',
            Symbols.grid_view_rounded,
            tr('Classement des articles'),
            () => const AnalyticsScreen(initialView: 'matrix'),
            sub: tr('Les articles à garder, à pousser ou à revoir'),
          ),
        if (money && shows('analytics'))
          feature(
            'analytics_calendar',
            'analytics',
            Symbols.calendar_month_rounded,
            tr('Calendrier tunisien'),
            () => const AnalyticsScreen(initialView: 'calendar'),
            sub: tr('Les fêtes et saisons qui changent vos ventes'),
          ),
        if (money && shows('analytics'))
          feature('analytics_decisions', 'analytics', Symbols.task_alt_rounded, tr('Décisions à confirmer'), () => const AnalyticsScreen(initialView: 'decisions'), sub: tr('Propositions de Mhasbi')),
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
      title: trade['menuGroup'],
      entries: [
        page('catalog', Symbols.restaurant_menu_rounded, trade['listTitle'], () => const CatalogScreen(), sub: trade['listSub']),
        if (shows('express_order') || (me?.managesTables ?? false))
          feature('tables', 'express_order', Symbols.table_restaurant_rounded, tr('Tables et QR codes'), () => const TablesScreen(), sub: tr('Plan de salle, QR codes à imprimer')),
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
        // Au moment d'encaisser : il faut la caisse ou les commandes des tables
        if (shows('loyalty') && (shows('register') || shows('express_order')))
          feature('loyalty', 'loyalty', Symbols.loyalty_rounded, tr('Fidélité des clients'), () => const LoyaltyScreen(), sub: tr('Un article offert à vos clients réguliers')),
      ],
    ),
    (
      icon: Symbols.account_balance_rounded,
      title: tr('Finances'),
      entries: [
        if (money) tab('summary', Symbols.insights_rounded, tr('Bilan du mois'), HomeShell.management, sub: tr('Résultat du mois')),
        if (money && shows('accounting'))
          feature('accounting', 'accounting', Symbols.menu_book_rounded, tr('Comptabilité'), () => const AccountingScreen(), sub: tr('Grand livre, balance des comptes, bilan, envoi au comptable')),
        if (money && shows('accounting'))
          feature('vat', 'accounting', Symbols.percent_rounded, tr('Déclaration de TVA'), () => const VatReturnScreen(), sub: tr('Par taux, crédit reporté, à payer chaque mois')),
        if (money && shows('accounting') && (me?.isOwner ?? false))
          feature('taxes', 'accounting', Symbols.event_upcoming_rounded, tr('Impôts et échéances'), () => const TaxCalendarScreen(), sub: tr('Retenues à la source, TCL, acomptes, calendrier')),
        if (shows('treasury')) feature('expenses', 'treasury', Symbols.payments_rounded, tr('Dépenses'), () => const ExpensesScreen(), sub: tr('Loyer, frais fixes, achats payés')),
        if (money && shows('treasury'))
          feature('treasury', 'treasury', Symbols.account_balance_wallet_rounded, tr('Banque et caisse'), () => const TreasuryScreen(), sub: tr('Soldes et paiements à venir')),
        if (money && shows('treasury'))
          feature('bank_statement', 'treasury', Symbols.rule_rounded, tr('Relevé bancaire'), () => const BankStatementScreen(), sub: tr('Pointer le relevé, commission sur les cartes')),
        tab('documents', Symbols.receipt_long_rounded, tr('Factures et documents'), HomeShell.documents, sub: tr('Factures, tickets de caisse, à vérifier')),
      ],
    ),
    (
      icon: Symbols.groups_rounded,
      title: tr('Équipe'),
      entries: [
        if (locked('planning'))
          feature('planning', 'planning', Symbols.calendar_month_rounded, tr('Planning'), () => const PlanningScreen())
        else if (shows('planning'))
          tab('planning', Symbols.calendar_month_rounded, tr('Planning'), HomeShell.planning, sub: tr('Horaires de l\'équipe')),
        if (shows('planning')) feature('attendance', 'planning', Symbols.how_to_reg_rounded, tr('Pointage'), () => const AttendanceScreen(), sub: tr('Présents, absents, retards')),
        if (shows('planning'))
          feature('lateness', 'planning', Symbols.more_time_rounded, tr('Retards et heures supplémentaires'), () => const LatenessScreen(), sub: tr('Pointage des employés sur le mois')),
        page('staff_requests', Symbols.inbox_rounded, tr('Demandes du personnel'), () => const StaffRequestsScreen(), sub: tr('Congés, arrêts maladie, avances, documents')),
        if (shows('payroll')) feature('hr', 'payroll', Symbols.diversity_3_rounded, tr('Salariés et contrats'), () => const HrScreen(), sub: tr('Contrats, bulletins, congés, départ, attestations')),
        if (shows('payroll'))
          feature('contracts', 'payroll', Symbols.contract_rounded, tr('Tous les contrats'), () => const ContractsScreen(), sub: tr('Relire ou réimprimer les contrats de l\'équipe')),
        // Le gérant : son équipe sans les salaires
        if (!shows('payroll') && (me?.canManage ?? false)) page('team_hr', Symbols.diversity_3_rounded, tr('Mon équipe'), () => const TeamHrScreen(), sub: tr('Contrats, congés et demandes')),
        if (shows('payroll')) feature('payroll', 'payroll', Symbols.badge_rounded, tr('Préparation de la paie'), () => const PayrollScreen(), sub: tr('Calculer, payer, clôturer la période')),
        if (shows('payroll')) feature('payslips', 'payroll', Symbols.receipt_long_rounded, tr('Bulletins de paie'), () => const PayslipsScreen(), sub: tr('Tous les bulletins, période par période')),
        if (shows('payroll'))
          feature('declarations', 'payroll', Symbols.account_balance_rounded, tr('Déclarations'), () => const DeclarationsScreen(), sub: tr('CNSS du trimestre, impôts retenus (IRPP) à verser')),
        if (shows('payroll'))
          feature('payroll_rates', 'payroll', Symbols.percent_rounded, tr('Taux de paie'), () => const PayrollRatesScreen(), sub: tr('CNSS, TFP, FOPROLOS, CSS, IRPP et SMIG, par date')),
        if (me?.isOwner ?? false) page('establishments', Symbols.store_rounded, tr('Mes établissements'), () => const EstablishmentsScreen(), sub: tr('Leurs ventes, passer de l\'un à l\'autre, en ajouter')),
        if (me?.canManage ?? true) page('accounts', Symbols.manage_accounts_rounded, tr('Comptes et accès'), () => const AccountsScreen(), sub: tr('Qui peut se connecter et faire quoi')),
      ],
    ),
  ].where((g) => g.entries.isNotEmpty).toList();
  return (top: top, groups: groups);
}

/// Le menu de l'ordinateur, blanc : recherche, les sections et leurs pages, puis le compte.
/// Une seule section est ouverte à la fois, en plus de celle de la page affichée.
class _SideMenu extends StatefulWidget {
  const _SideMenu({required this.spaces, required this.space, required this.isCurrent, required this.onEntry, required this.onSearch});

  /// Les sections de ce compte ; vide : un menu d'un seul tenant
  final List<_Space> spaces;

  /// Section en cours ('all' : tout le menu)
  final String space;
  final bool Function(_Entry e) isCurrent;
  final void Function(String space, _Entry e) onEntry;
  final VoidCallback onSearch;

  @override
  State<_SideMenu> createState() => _SideMenuState();
}

class _SideMenuState extends State<_SideMenu> {
  /// Menu réduit aux icônes, choisi par l'utilisateur.
  bool? _compact;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final me = SessionScope.of(context).me;
    final extended = !(_compact ?? false);
    final pending = PendingOrders.of(context)?.count ?? 0;

    Widget item(String space, _Entry e) => _MenuItem(
      icon: e.icon,
      label: e.label,
      locked: e.locked,
      badge: e.badge ? pending : 0,
      selected: space == widget.space && widget.isCurrent(e),
      extended: extended,
      onTap: () => widget.onEntry(space, e),
    );
    List<Widget> pages(String space) {
      final m = _menu(me, space);
      return [
        for (final e in m.top) item(space, e),
        for (final g in m.groups) ...[
          if (m.groups.length > 1 && extended)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.s, Space.s, Space.s, Space.xxs),
              child: Text(g.title, style: TypeScale.small.copyWith(color: p.inkMuted)),
            ),
          for (final e in g.entries) item(space, e),
        ],
      ];
    }

    // Le menu montre l'espace en cours ; on en change avec le dock
    final here = widget.spaces.where((s) => s.id == widget.space).firstOrNull;
    final list = [if (here != null) _SpaceName(space: here, extended: extended), ...pages(widget.space)];

    return Container(
      width: extended ? 244 : 72,
      decoration: BoxDecoration(
        color: p.menu,
        border: BorderDirectional(end: BorderSide(color: p.border)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(Space.m, Space.m, Space.xs, Space.xs),
              child: extended ? _brand(me) : Center(child: Column(children: [_logo(), _collapse(false)])),
            ),
            Padding(padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.s, Space.xs), child: _search(extended)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: Space.s),
                children: list,
              ),
            ),
            const Divider(height: 1),
            Padding(padding: const EdgeInsets.all(Space.s), child: _foot(me, extended)),
          ],
        ),
      ),
    );
  }

  Widget _logo() => Image.asset('assets/logo.png', width: 36, height: 36, semanticLabel: 'Logo Mhasbi');

  Widget _collapse(bool extended) => IconButton(
    tooltip: extended ? tr('Réduire le menu') : tr('Agrandir le menu'),
    onPressed: () => setState(() => _compact = extended),
    color: Palette.current.inkMuted,
    icon: Icon(extended ? Symbols.left_panel_close_rounded : Symbols.left_panel_open_rounded, size: 20),
  );

  Widget _brand(Me? me) => Row(
    children: [
      _logo(),
      const SizedBox(width: Space.s),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Mhasbi',
              style: TextStyle(fontFamily: 'Audiowide', fontSize: 17, height: 1.3, color: Palette.current.ink),
            ),
            if (me != null && me.establishments.length > 1)
              InkWell(
                onTap: () => pickEstablishment(context),
                child: Tooltip(
                  message: tr('Changer d\'établissement'),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          me.cafe,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TypeScale.small.copyWith(color: Palette.current.inkSecondary),
                        ),
                      ),
                      Icon(Symbols.unfold_more_rounded, size: 16, color: Palette.current.inkMuted),
                    ],
                  ),
                ),
              )
            else if (me != null)
              Text(
                me.cafe,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TypeScale.small.copyWith(color: Palette.current.inkMuted),
              ),
          ],
        ),
      ),
      _collapse(true),
    ],
  );

  Widget _search(bool extended) => Tooltip(
    message: tr('Rechercher une page (Ctrl+K)'),
    child: OutlinedButton(
      onPressed: widget.onSearch,
      style: OutlinedButton.styleFrom(
        foregroundColor: Palette.current.inkSecondary,
        backgroundColor: Palette.current.isDark ? Palette.current.field : const Color(0xFFF3F7FE),
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: Space.s),
        side: BorderSide(color: Palette.current.isDark ? Palette.current.border : const Color(0xFFC3D0E8)),
        textStyle: TypeScale.table,
      ),
      child: Row(
        mainAxisAlignment: extended ? MainAxisAlignment.start : MainAxisAlignment.center,
        children: [
          const Icon(Symbols.search_rounded, size: 20),
          if (extended) ...[const SizedBox(width: Space.xs), Expanded(child: Text(tr('Rechercher…'), maxLines: 1)), Text('Ctrl K', style: TypeScale.small.copyWith(color: Palette.current.inkMuted))],
        ],
      ),
    ),
  );

  /// Le compte connecté : réglages et déconnexion.
  Widget _foot(Me? me, bool extended) {
    final session = SessionScope.of(context);
    final settings = IconButton(
      tooltip: tr('Réglages'),
      color: Palette.current.inkSecondary,
      icon: const Icon(Symbols.settings_rounded, size: 20),
      onPressed: () => widget.onEntry(widget.spaces.any((s) => s.id == 'config') ? 'config' : widget.space, _settingsEntry()),
    );
    final logout = IconButton(tooltip: tr('Se déconnecter'), color: Palette.current.inkSecondary, icon: const Icon(Symbols.logout_rounded, size: 20), onPressed: session.logout);
    if (!extended) return Column(children: [settings, logout]);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: Space.s),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  me?.displayName ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TypeScale.table.copyWith(fontWeight: FontWeight.w500, color: Palette.current.ink),
                ),
                Text(
                  me?.roleLabel ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TypeScale.small.copyWith(color: Palette.current.inkMuted),
                ),
              ],
            ),
          ),
          settings,
          logout,
        ],
      ),
    );
  }
}

/// Le menu du téléphone, dans une feuille : pages de l'espace en cours, autres espaces, puis le compte.
class _MenuSheet extends StatelessWidget {
  const _MenuSheet({
    required this.spaces,
    required this.space,
    required this.badges,
    required this.pending,
    required this.isCurrent,
    required this.onEntry,
    required this.onSpace,
    required this.onSearch,
  });

  final List<_Space> spaces;
  final String space;
  final ValueNotifier<Map<String, int>> badges;
  final int pending;
  final bool Function(_Entry e) isCurrent;
  final void Function(String space, _Entry e) onEntry;
  final ValueChanged<String> onSpace;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final m = _menu(me, space);
    Widget item(_Entry e) =>
        _MenuItem(icon: e.icon, label: e.label, locked: e.locked, badge: e.badge ? pending : 0, selected: isCurrent(e), extended: true, onTap: () => onEntry(space, e));
    Widget title(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(Space.s, Space.s, Space.s, 2),
      child: Text(text, style: Txt.h3.copyWith(color: Palette.current.inkSecondary)),
    );
    return Column(
      key: const ValueKey('menu'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _MenuItem(icon: Symbols.search_rounded, label: tr('Rechercher…'), selected: false, extended: true, onTap: onSearch),
        for (final e in m.top) item(e),
        for (final g in m.groups) ...[if (m.groups.length > 1) title(g.title), for (final e in g.entries) item(e)],
        if (spaces.length > 1) ...[
          title(tr('Autres espaces')),
          for (final s in spaces)
            if (s.id != space) _MenuItem(icon: s.icon, label: _spaceTitle(s), badge: badges.value[s.id] ?? 0, selected: false, extended: true, onTap: () => onSpace(s.id)),
        ],
        if ((me?.establishments.length ?? 0) > 1) ...[
          title(tr('Autres établissements')),
          for (final e in me!.establishments)
            if (e['id'] != me.cafeId)
              _MenuItem(icon: Symbols.store_rounded, label: e['name'] as String, selected: false, extended: true, onTap: () => enterEstablishment(context, e['id'] as int)),
        ],
        const SizedBox(height: Space.xs),
        const Divider(height: 1),
        _MenuItem(
          icon: Symbols.logout_rounded,
          label: tr('Se déconnecter'),
          selected: false,
          extended: true,
          onTap: () {
            Navigator.pop(context);
            SessionScope.of(context).logout();
          },
        ),
      ],
    );
  }
}

/// Une page du menu. Page affichée : fond bleu, texte blanc, icône jaune.
class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.icon, required this.label, required this.selected, required this.extended, required this.onTap, this.locked = false, this.badge = 0});

  final IconData icon;
  final String label;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;
  final bool locked;

  /// Nombre à signaler (commandes en attente) ; 0 : rien.
  final int badge;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    const strong = Colors.white;
    final color = selected ? Palette.yellow : p.menuIcon;
    final mark = Badge(
      isLabelVisible: !extended && badge > 0,
      label: Text('$badge'),
      backgroundColor: Palette.yellow,
      textColor: Palette.onYellow,
      child: Icon(icon, color: color, size: extended ? 20 : 24, fill: 1),
    );
    return Semantics(
      button: true,
      selected: selected,
      child: Tooltip(
        message: extended ? '' : label,
        child: Material(
          color: selected ? Palette.blue : Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.field),
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.field),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: extended ? Space.s : 0, vertical: 6),
                child: extended
                    ? Row(
                        children: [
                          mark,
                          const SizedBox(width: Space.s),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 2,
                              style: TypeScale.table.copyWith(color: selected ? strong : p.ink, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                            ),
                          ),
                          if (locked) LockMark(color: selected ? strong : p.inkSecondary),
                          if (badge > 0) Badge(label: Text('$badge'), backgroundColor: Palette.yellow, textColor: Palette.onYellow),
                        ],
                      )
                    : Center(child: mark),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Nom de l'espace en cours, en tête de ses pages.
class _SpaceName extends StatelessWidget {
  const _SpaceName({required this.space, required this.extended});

  final _Space space;
  final bool extended;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(space.icon, size: 20, color: Palette.current.isDark ? Palette.current.primary : Palette.blue, fill: 1);
    return Semantics(
      header: true,
      label: tr('Espace {0}', [_spaceTitle(space)]),
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(extended ? Space.s : 0, Space.xs, extended ? Space.s : 0, Space.xs),
        child: extended
            ? Row(
                children: [
                  icon,
                  const SizedBox(width: Space.xs),
                  Expanded(
                    child: Text(_spaceTitle(space), style: TypeScale.h3),
                  ),
                ],
              )
            : Tooltip(message: _spaceTitle(space), child: icon),
      ),
    );
  }
}

String _spaceTitle(_Space s) => switch (s.id) {
  'hr' => tr('Ressources humaines'),
  'config' => tr('Configuration'),
  _ => s.label,
};
