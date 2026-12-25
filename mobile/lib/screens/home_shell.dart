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
import 'handover_screen.dart';
import 'hr_daily_screens.dart';
import 'hr_extra_screens.dart';
import 'hr_screen.dart';
import 'kitchen_screen.dart';
import 'leak_screen.dart';
import 'management_screen.dart';
import 'orders_screen.dart';
import 'partners_screen.dart';
import 'pastry_screen.dart';
import 'payroll_screen.dart';
import 'planning_screen.dart';
import 'purchase_order_screen.dart';
import 'quick_actions.dart';
import 'reservations_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'space_dashboards.dart';
import 'staff_screen.dart';
import 'stock_screen.dart';
import 'subscription_screen.dart';
import 'suppliers_screen.dart';
import 'tables_screen.dart';
import 'tax_calendar_screen.dart';
import 'till_screen.dart';
import 'treasury_screen.dart';
import 'user_guide.dart';
import 'vat_return_screen.dart';

/// Navigation principale, avec des mots simples, rangée comme la journée d'un café.
/// Les espaces (Service, Ressources humaines, Réservations, Configuration) sont dans un dock flottant
/// en bas ; le menu latéral ne montre que les pages de l'espace choisi.
/// Ordinateur : menu latéral repliable ; tablette et téléphone : le même menu dans un tiroir.
/// Partout : Ctrl+K (⌘K) cherche dans tous les espaces ; Alt+1 à Alt+4 change d'espace.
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

  /// Tiroir du menu (tablette, téléphone)
  final _scaffold = GlobalKey<ScaffoldState>();

  /// Une fenêtre ou un volet est ouvert dans la zone de contenu : le dock se cache
  final _popup = ValueNotifier(false);
  late final _observer = _PopupObserver(_popup);

  /// Pastilles du dock : ce qui attend dans chaque espace
  final _badges = ValueNotifier<Map<String, int>>(const {});
  Timer? _badgeTimer;

  String get _storeKey => 'space:${SessionScope.of(context).me?.email ?? ''}';

  /// Les espaces de ce compte : ceux dont le menu a au moins une page
  List<_Space> _available(Me? me) => [
    for (final s in _spaces())
      if (_hasPages(me, s.id)) s,
  ];

  bool _hasPages(Me? me, String space) {
    final m = _menu(me, space);
    return m.groups.any((g) => g.entries.isNotEmpty);
  }

  /// Plusieurs espaces : le dock et le menu par espace ; sinon tout le menu, sans dock
  bool _spaced(Me? me) => (me?.canManage ?? false) && _available(me).length > 1;

  String _spaceFor(Me? me) {
    if (!_spaced(me)) return 'all';
    final all = _available(me);
    return all.any((s) => s.id == _space) ? _space : all.first.id;
  }

  void _setSpace(String space, {bool fromDock = true}) {
    final me = SessionScope.of(context).me;
    if (!_spaced(me) || !_available(me).any((s) => s.id == space)) return;
    if (space == _spaceFor(me)) {
      // Espace déjà ouvert : sur tablette et téléphone, le dock ouvre son menu
      if (fromDock && !_desktop) _scaffold.currentState?.openDrawer();
      return;
    }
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

  bool get _desktop => MediaQuery.sizeOf(context).width >= Breakpoints.desktop;

  /// Les onglets sont recréés à chaque visite pour afficher des chiffres à jour.
  int _generation = 0;
  Object? _argument;

  /// Navigation de la zone de contenu : les pages s'y ouvrent, le menu et le dock restent autour.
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

  /// Ctrl/⌘+K : recherche ; Alt+1 à Alt+4 : changer d'espace.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final keys = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.keyK && (keys.isControlPressed || keys.isMetaPressed)) {
      if (!_paletteOpen) _palette();
      return true;
    }
    const digits = [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4];
    final i = digits.indexOf(event.logicalKey);
    if (i >= 0 && keys.isAltPressed && !_paletteOpen) {
      final me = SessionScope.of(context).me;
      final spaces = _spaced(me) ? _available(me) : const <_Space>[];
      if (i < spaces.length) {
        _setSpace(spaces[i].id, fromDock: false);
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
    _popup.dispose();
    _badges.dispose();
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
    return [...menu.top, for (final g in menu.groups) ...g.entries, _settingsEntry(), _subscriptionEntry(), _guideEntry()];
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
      _scaffold.currentState?.openDrawer();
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
    final route = MaterialPageRoute<Object>(settings: RouteSettings(name: _screen.value), builder: (_) => screen());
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
    _paletteOpen = true;
    final chosen = await showDialog<_Entry>(
      context: context,
      builder: (_) => _CommandPalette(entries: _all(), spaceOf: spaced ? (e) => names[_spaceOf(e.id)] : null),
    );
    _paletteOpen = false;
    if (chosen != null && mounted) _go(chosen);
  }

  /// Menu latéral : il referme le tiroir avant d'ouvrir la page (tablette, téléphone)
  Widget _side(Me? me, int tab, {required bool drawer}) {
    void close() {
      if (drawer) _scaffold.currentState?.closeDrawer();
    }

    return _SideMenu(
      selected: tab,
      argument: _argument,
      current: _page,
      onSelected: (t, {Object? argument}) {
        close();
        select(t, argument: argument);
      },
      onOpen: (label, screen) {
        close();
        return openPage(label, screen);
      },
      onSearch: () {
        close();
        _palette();
      },
      space: _spaceFor(me),
      inDrawer: drawer,
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    if (!(me?.canManage ?? true)) return PendingOrdersWatcher(child: const EmployeeHome());
    final width = MediaQuery.sizeOf(context).width;
    final desktop = width >= Breakpoints.desktop;
    final phone = width < Breakpoints.tablet;
    final space = _spaceFor(me);
    final spaces = _spaced(me) ? _available(me) : const <_Space>[];
    final tab = _tab == HomeShell.more ? HomeShell.home : _tab;
    Widget screen(int tab) => switch (tab) {
      HomeShell.stock => const StockScreen(),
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

    // Raccourcis du bandeau bleu : ceux de l'espace ouvert ; dans le Service, ceux de l'accueil
    final quick = quickActions(me);
    final own = _spaceShortcuts(me, space);

    // Zone à part pour l'accessibilité : sans elle, les pages de la zone masqueraient le menu aux lecteurs d'écran
    final content = Semantics(
      container: true,
      explicitChildNodes: true,
      child: NavigatorPopHandler<Object?>(
        onPopWithResult: (_) => _content.currentState?.maybePop(),
        child: HeroShortcuts(
          items: own.isEmpty ? [for (final a in quick) a.button] : own,
          onOpen: (context, id) => own.isEmpty ? openQuickAction(context, quick.firstWhere((a) => a.button.id == id)) : openById(id),
          child: Navigator(
            key: _content,
            observers: [_observer],
            pages: [MaterialPage<void>(key: key, name: _tabId(tab, _argument), child: screen(tab))],
            onDidRemovePage: (_) {},
          ),
        ),
      ),
    );

    final body = spaces.isEmpty
        ? content
        : _DockedArea(
            popup: _popup,
            badges: _badges,
            spaces: spaces,
            space: space,
            phone: phone,
            onSpace: _setSpace,
            onMenu: desktop ? null : () => _scaffold.currentState?.openDrawer(),
            child: content,
          );

    return PastramiHost(
      screen: _screen,
      openScreen: openById,
      child: PendingOrdersWatcher(
        onOpen: () => select(HomeShell.orders),
        child: shortcuts(
          Scaffold(
            key: _scaffold,
            drawer: desktop ? null : Drawer(width: 288, backgroundColor: Palette.current.sidebar, child: _side(me, tab, drawer: true)),
            body: desktop
                ? Row(
                    children: [
                      _side(me, tab, drawer: false),
                      Expanded(child: body),
                    ],
                  )
                : body,
          ),
        ),
      ),
    );
  }
}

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
  const _DockedArea({required this.child, required this.popup, required this.badges, required this.spaces, required this.space, required this.phone, required this.onSpace, required this.onMenu});

  final Widget child;
  final ValueNotifier<bool> popup;
  final ValueNotifier<Map<String, int>> badges;
  final List<_Space> spaces;
  final String space;
  final bool phone;
  final void Function(String id, {bool fromDock}) onSpace;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context).bottom;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final pending = PendingOrders.of(context)?.count ?? 0;
    return ListenableBuilder(
      listenable: Listenable.merge([popup, badges, BottomBarPresence.count]),
      builder: (context, _) {
        final on = !keyboard && !popup.value && BottomBarPresence.count.value == 0;
        final band = SpaceDock.height + Space.m + (phone ? Space.xs : Space.m) + safe;
        final dock = SpaceDock(
          visible: on,
          fullWidth: phone,
          compact: MediaQuery.sizeOf(context).width < Breakpoints.desktop,
          current: space,
          onSelect: (id) => onSpace(id),
          onMenu: onMenu,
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
            Positioned.fill(
              child: AnimatedPadding(
                duration: Motion.of(context, Motion.page),
                curve: Motion.curve,
                padding: EdgeInsets.only(bottom: on ? band : 0),
                child: child,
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

  /// Mots qu'on tape pour trouver une page sans connaître son nom
  static const _keywords = {
    'accounting': 'comptable comptabilite grand livre balance bilan tva compte ecritures expert',
    'summary': 'resultat benefice perte marge tva chiffre',
    'declarations': 'cnss irpp impot impots retenue source declaration trimestre fisc',
    'payroll': 'paie paye salaire salaires payer cloturer virement',
    'payslips': 'bulletin bulletins fiche paie paye salaire',
    'hr': 'salarie employe contrat cnss dossier rh personnel attestation conge',
    'staff_requests': 'demande conge avance arret maladie absence document',
    'expenses': 'depense frais loyer charges facture achat',
    'treasury': 'banque caisse tresorerie solde virement argent prevision',
    'bank_statement': 'releve bancaire rapprochement pointer commission carte tpe',
    'fiscal': 'nacef caisse fiscale cloture z journal ticket annulation homologation',
    'analytics_team': 'reporting personnel masse salariale productivite prevision ventes heure marge prime cost',
    'lateness': 'retard heures supplementaires pointage',
    'attendance': 'pointage presence absent retard badge',
    'planning': 'horaires emploi du temps semaine service ramadan',
    'documents': 'facture ticket papier scan fournisseur',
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
                                    child: Text(space, style: AppText.small.copyWith(fontSize: 11.5, color: p.inkSecondary)),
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
  (id: 'analytics', icon: Symbols.monitoring_rounded, label: tr('Analyses'), sub: tr('Ventes par produit, tendances, objectifs du jour')),
  (id: 'reservations', icon: Symbols.event_seat_rounded, label: tr('Réservations'), sub: tr('Carnet, demandes en ligne, tables')),
  (id: 'config', icon: Symbols.tune_rounded, label: tr('Config'), sub: tr('Comptes et accès, réglages, abonnement')),
];

const _hrPages = {'planning', 'staff_requests', 'hr', 'contracts', 'team_hr', 'payroll', 'payslips', 'declarations'};
const _reservationPages = {'reservations', 'reservations_all'};
const _comptaPages = {'summary', 'accounting', 'treasury', 'bank_statement', 'expenses'};
const _configPages = {'accounts', 'settings', 'subscription', 'guide'};
const _analyticsPages = {'analytics_products', 'analytics_goals', 'analytics_report', 'analytics_types', 'analytics_table', 'analytics_team'};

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

/// Les pages d'un espace mises en raccourcis dans son bandeau bleu, avec leur nom court pour le téléphone.
/// Vide pour le Service : ce sont les raccourcis de l'accueil.
List<HeroShortcut> _spaceShortcuts(Me? me, String space) {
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
      'analytics_report': tr('Comparer'),
      'analytics_team': tr('Équipe'),
      'analytics_types': tr('Saisons'),
      'analytics_products': tr('Produits'),
      'analytics_goals': tr('Objectifs'),
      'analytics_table': tr('Tableaux'),
    },
    'reservations' => {'reservations': tr('Carnet'), 'reservations_all': tr('Toutes'), 'tables': tr('Tables')},
    'config' => {'accounts': tr('Comptes'), 'settings': tr('Réglages'), 'subscription': tr('Abonnement'), 'guide': tr('Guide')},
    _ => const <String, String>{},
  };
  if (names.isEmpty) return const [];
  final pages = {for (final g in _menu(me, space).groups) for (final e in g.entries) e.id: e};
  return [
    for (final MapEntry(key: id, value: short) in names.entries)
      if (pages[id] case final e?) (id: id, icon: e.icon, label: e.label, short: short),
  ];
}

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
          (icon: Symbols.payments_rounded, title: tr('Paie'), entries: pick(['payroll', 'payslips', 'declarations'])),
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
          (icon: Symbols.badge_rounded, title: tr('Paie et déclarations'), entries: pick(['payslips', 'declarations'])),
        ],
      );
    case 'analytics':
      // Les ventes sur de longues périodes : comme l'argent, cachées au gérant si le propriétaire le veut
      if (!(me?.canSeeMoney ?? false)) return (top: const <_Entry>[], groups: const <_Group>[]);
      return (
        top: [board(tr('Vue d\'ensemble des ventes'))],
        groups: [
          (icon: Symbols.monitoring_rounded, title: tr('Analyses'), entries: pick(['analytics_report', 'analytics_team', 'analytics_types', 'analytics_products', 'analytics_goals', 'analytics_table'])),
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
        top: [board(tr('Vue d\'ensemble'))],
        groups: [
          (
            icon: Symbols.tune_rounded,
            title: tr('Configuration'),
            entries: [
              ...pick(['accounts']),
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
  final pastries = const ['tea_room', 'bakery'].contains(me?.businessType);

  final top = <_Entry>[
    tab('home', Symbols.home_rounded, tr('Accueil'), HomeShell.home),
    page('finish', Symbols.bedtime_rounded, tr('Finir ma journée'), () => const FinishDayScreen(), sub: tr('Ventes, reste et casse, argent de la caisse, résumé')),
    page('day', Symbols.today_rounded, tr('Ma journée'), () => const DayScreen(), sub: tr('Ventes, dépenses et résumé du jour')),
    if (shows('register')) feature('till', 'register', Symbols.point_of_sale_rounded, tr('Caisse'), () => const TillScreen(), sub: tr('Encaisser une vente, tickets du jour')),
    if (shows('express_order')) tab('orders', Symbols.room_service_rounded, tr('Commandes des tables'), HomeShell.orders, sub: tr('Valider, servir, encaisser'), badge: true),
    if (shows('express_order')) feature('kitchen', 'express_order', Symbols.skillet_rounded, tr('Cuisine et bar'), () => const KitchenScreen(), sub: tr('Les plats à préparer, à laisser ouvert sur une tablette')),
  ];
  final groups = <_Group>[
    (
      icon: Symbols.storefront_rounded,
      title: tr('Ventes'),
      entries: [
        if ((me?.canCountSales ?? false) || locked('sales_count'))
          feature('count', 'sales_count', Symbols.calculate_rounded, tr('Compter les ventes'), () => const CountScreen(), sub: tr('Sans caisse, service par service')),
        if (shows('handover')) feature('handover', 'handover', Symbols.swap_horiz_rounded, tr('Ce qui reste et la casse'), () => const HandoverScreen(), sub: tr('Verres, chichas… à chaque fin de service')),
        tab('closure', Symbols.lock_clock_rounded, tr('Photo du ticket de caisse'), HomeShell.scan, argument: DocKind.closure, sub: tr('Le ticket « Z » de fin de journée')),
        if (money && (shows('register') || shows('express_order')))
          feature('fiscal', shows('register') && !locked('register') ? 'register' : 'express_order', Symbols.lock_rounded, tr('Clôture Z et journal'), () => const FiscalScreen(), sub: tr('Clôturer la journée, chaque vente et annulation')),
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
        tab('stock', Symbols.inventory_2_rounded, tr('Stock et pertes'), HomeShell.stock, sub: tr('Ce qu\'il reste, casse, inventaire')),
        tab('delivery', Symbols.local_shipping_rounded, tr('Recevoir une facture'), HomeShell.scan, argument: DocKind.invoice, sub: tr('Photo de la facture du fournisseur')),
        if (shows('purchase_order'))
          feature('purchase_order', 'purchase_order', Symbols.shopping_cart_rounded, tr('Commandes fournisseurs'), () => const PurchaseOrderScreen(), sub: tr('Ce qu\'il faut racheter')),
        page('suppliers', Symbols.contacts_rounded, tr('Fournisseurs'), () => const SuppliersScreen(), sub: tr('Contacts et achats')),
        if (money && shows('analytics')) feature('analytics_products', 'analytics', Symbols.trending_up_rounded, tr('Produits et tendances'), () => const AnalyticsScreen(initialView: 'products'), sub: tr('Chaque produit mois par mois')),
        if (money && shows('analytics')) feature('analytics_goals', 'analytics', Symbols.flag_rounded, tr('Objectifs du jour'), () => const AnalyticsScreen(initialView: 'goals'), sub: tr('À vendre aujourd\'hui, par serveur')),
        if (money && shows('analytics')) feature('analytics_report', 'analytics', Symbols.compare_arrows_rounded, tr('Comparer et agir'), () => const AnalyticsScreen(initialView: 'report'), sub: tr('Comparer les jours, semaines, mois, années ; pistes pour vendre plus')),
        if (money && shows('analytics')) feature('analytics_types', 'analytics', Symbols.sunny_rounded, tr('Types et saisons'), () => const AnalyticsScreen(initialView: 'types'), sub: tr('Plats, vins, bières… et ce qui se vend plus l\'été ou l\'hiver')),
        if (money && shows('analytics')) feature('analytics_table', 'analytics', Symbols.table_chart_rounded, tr('Tableaux des ventes'), () => const AnalyticsScreen(initialView: 'table'), sub: tr('Jour par jour, mois par mois, par jour de la semaine')),
        if (money && shows('analytics')) feature('analytics_team', 'analytics', Symbols.groups_rounded, tr('Équipe et prévision'), () => const AnalyticsScreen(initialView: 'team'), sub: tr('Marge, ventes par heure, ventes attendues')),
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
        if (money && shows('accounting')) feature('accounting', 'accounting', Symbols.menu_book_rounded, tr('Comptabilité'), () => const AccountingScreen(), sub: tr('Grand livre, balance des comptes, bilan, envoi au comptable')),
        if (money && shows('accounting')) feature('vat', 'accounting', Symbols.percent_rounded, tr('Déclaration de TVA'), () => const VatReturnScreen(), sub: tr('Par taux, crédit reporté, à payer chaque mois')),
        if (money && shows('accounting') && (me?.isOwner ?? false))
          feature('taxes', 'accounting', Symbols.event_upcoming_rounded, tr('Impôts et échéances'), () => const TaxCalendarScreen(), sub: tr('Retenues à la source, TCL, acomptes, calendrier')),
        if (shows('treasury')) feature('expenses', 'treasury', Symbols.payments_rounded, tr('Dépenses'), () => const ExpensesScreen(), sub: tr('Loyer, frais fixes, achats payés')),
        if (money && shows('treasury'))
          feature('treasury', 'treasury', Symbols.account_balance_wallet_rounded, tr('Banque et caisse'), () => const TreasuryScreen(), sub: tr('Soldes et paiements à venir')),
        if (money && shows('treasury'))
          feature('bank_statement', 'treasury', Symbols.rule_rounded, tr('Relevé de la banque'), () => const BankStatementScreen(), sub: tr('Pointer le relevé, commission sur les cartes')),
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
        if (shows('payroll'))
          feature('contracts', 'payroll', Symbols.contract_rounded, tr('Tous les contrats'), () => const ContractsScreen(), sub: tr('Relire ou réimprimer les contrats de l\'équipe')),
        // Le gérant : son équipe sans les salaires
        if (!shows('payroll') && (me?.canManage ?? false)) page('team_hr', Symbols.diversity_3_rounded, tr('Mon équipe'), () => const TeamHrScreen(), sub: tr('Contrats, congés et demandes')),
        if (shows('payroll')) feature('payroll', 'payroll', Symbols.badge_rounded, tr('Lancer la paie'), () => const PayrollScreen(), sub: tr('Calculer, payer, clôturer la période')),
        if (shows('payroll')) feature('payslips', 'payroll', Symbols.receipt_long_rounded, tr('Bulletins de paie'), () => const PayslipsScreen(), sub: tr('Tous les bulletins, période par période')),
        if (shows('payroll'))
          feature('declarations', 'payroll', Symbols.account_balance_rounded, tr('Déclarations'), () => const DeclarationsScreen(), sub: tr('CNSS du trimestre, impôts retenus (IRPP) à verser')),
        if (me?.canManage ?? true) page('accounts', Symbols.manage_accounts_rounded, tr('Comptes et accès'), () => const AccountsScreen(), sub: tr('Qui peut se connecter et faire quoi')),
      ],
    ),
  ].where((g) => g.entries.isNotEmpty).toList();
  return (top: top, groups: groups);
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
    this.inDrawer = false,
  });

  /// Espace en cours ('all' : tout le menu, sans espaces)
  final String space;

  /// Dans le tiroir (tablette, téléphone) : toujours déplié
  final bool inDrawer;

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
const _groupTitle = Color(0xCCB3BAC6);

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
    final extended = widget.inDrawer || !(_compact ?? MediaQuery.sizeOf(context).width < 1100);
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

    // Fond uni bleu nuit, filet à droite
    final spaceInfo = _spaces().where((s) => s.id == widget.space).firstOrNull;
    return Container(
      width: widget.inDrawer ? null : (extended ? 256 : 84),
      decoration: BoxDecoration(
        color: p.sidebar,
        border: const BorderDirectional(end: BorderSide(color: Color(0x0FFFFFFF))),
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
                        if (!widget.inDrawer) collapse,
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
            // Espace en cours : son nom, en titre discret
            if (spaceInfo != null) _SpaceTitle(space: spaceInfo, extended: extended),
            Expanded(
              // Changement d'espace : le menu change en fondu, avec un léger glissement
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.page),
                switchInCurve: Motion.curve,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(a),
                    child: child,
                  ),
                ),
                child: ListView(
                  key: ValueKey(widget.space),
                  padding: const EdgeInsets.only(bottom: Space.xs, top: Space.xxs),
                  children: [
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
    final fg = active ? const Color(0xFFB3BAC6) : _groupTitle;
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
/// Nom de l'espace en cours, sous le logo et l'établissement.
class _SpaceTitle extends StatelessWidget {
  const _SpaceTitle({required this.space, required this.extended});

  final _Space space;
  final bool extended;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.page),
      child: Padding(
        key: ValueKey(space.id),
        padding: EdgeInsets.fromLTRB(extended ? Space.m : Space.xs, Space.xs, extended ? Space.m : Space.xs, Space.xxs),
        child: Semantics(
          header: true,
          label: tr('Espace {0}', [_spaceTitle(space)]),
          excludeSemantics: true,
          child: extended
              ? Row(
                  children: [
                    Icon(space.icon, size: 16, color: p.accent, fill: 1),
                    const SizedBox(width: Space.xs),
                    Expanded(
                      child: Text(
                        _spaceTitle(space).toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TypeScale.label.copyWith(color: _onSideFaint, fontSize: 11, letterSpacing: 1.1, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                )
              : Tooltip(
                  message: _spaceTitle(space),
                  child: Icon(space.icon, size: 18, color: p.accent, fill: 1),
                ),
        ),
      ),
    );
  }
}

String _spaceTitle(_Space s) => switch (s.id) {
  'hr' => tr('Ressources humaines'),
  'config' => tr('Configuration'),
  _ => s.label,
};

/// Page affichée au propriétaire à la connexion : un grand bouton par espace.
