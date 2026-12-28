import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/waiting_tables.dart';
import '../ui/pastrami.dart';
import '../ui/widgets.dart';
import '../core/trade.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import 'accounts_screen.dart';
import 'dashboard_screen.dart';
import 'handover_screen.dart';
import 'kitchen_screen.dart';
import 'service_kit.dart';
import 'table_service.dart';
import 'ticket_screen.dart';
import 'count_screen.dart';
import 'finish_day_screen.dart';
import 'hr_daily_screens.dart';
import 'my_hr_screen.dart';
import 'away_orders.dart';
import 'orders_screen.dart';
import 'pastry_screen.dart';
import 'planning_screen.dart';
import 'scan_screen.dart';
import 'staff_screen.dart';
import 'team_goals_screen.dart';
import 'till_screen.dart';

/// Accueil d'un salarié, « Mon service » : un grand bouton pour ce qu'il a à faire maintenant, les autres dessous.
/// Pas de barre du bas : chaque écran s'ouvre par-dessus et revient ici.
class EmployeeHome extends StatefulWidget {
  const EmployeeHome({super.key});

  @override
  State<EmployeeHome> createState() => _EmployeeHomeState();
}

class _EmployeeHomeState extends State<EmployeeHome> {
  final _screen = ValueNotifier<String?>('home');
  DayView? _day;
  List<Json> _orders = const [];
  Object? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    // Les commandes des clients arrivent sans que l'écran soit touché
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_screen.value == 'home') _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _screen.dispose();
    super.dispose();
  }

  Me? get _me => SessionScope.of(context).me;
  bool get _hasOrders => _me?.has('express_order') ?? false;
  bool get _hasTill => (_me?.has('register') ?? false) && (_me?.canUseTill ?? false);
  bool get _counts => _me?.canCountSales ?? false;

  Future<void> _load() async {
    final api = SessionScope.api(context);
    final orders = _hasOrders;
    try {
      final day = await loadDay(context);
      final list = orders ? (await api.get('/api/orders', {'status': 'today', 'away': '1'}) as List).cast<Json>() : const <Json>[];
      if (mounted) setState(() => (_day = day, _orders = list, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Widget? _page(String id) => switch (id) {
    'orders' when _hasOrders => const OrdersScreen(),
    'kitchen' when _hasOrders => const KitchenScreen(),
    'till' when _hasTill => const TillScreen(),
    'count' when _counts => const CountScreen(),
    'handover' when _me?.canHandover ?? false => const HandoverScreen(),
    'closure' => const TicketScreen(),
    'delivery' => const ScanScreen(),
    'production' when _me?.makesPastries ?? false => const ProductionScreen(),
    'cakes' when _me?.makesPastries ?? false => const CakeOrdersScreen(),
    'planning' => const MyPlanningScreen(),
    'staff_requests' => const StaffRequestsScreen(),
    'me' => const _Me(),
    _ => null,
  };

  /// Ouvre un écran, aussi à la demande de Pastrami (le guide).
  Future<void> _open(String id) async {
    // La fin de service se fait ici, sur « Mon service »
    if (id == 'home' || id == 'finish') return Navigator.popUntil(context, (r) => r.isFirst);
    final page = _page(id);
    if (page == null) return;
    unawaited(_push(id, page));
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  Future<void> _push(String id, Widget page) async {
    _screen.value = id;
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    if (!mounted) return;
    _screen.value = 'home';
    await _load();
  }

  /// Service à compter maintenant : le premier qui manque, sinon le dernier fait.
  DayStep? get _count {
    final all = _day?.steps.where((s) => s.kind == StepKind.sales && s.service != null && s.go == 'count').toList() ?? const <DayStep>[];
    return all.where((s) => !s.done).firstOrNull ?? all.lastOrNull;
  }

  Future<void> _drawer(int closureId) => whenDayOpen(context, () async {
    if (mounted && await employeeDrawer(context, closureId, before: _day?.step('cash')?['drawerBefore'] as String?)) await _load();
  });

  List<Widget> _buttons() {
    final restaurant = _me?.businessType == 'restaurant';
    final count = _counts ? _count : null;
    final left = _day?.steps.where((s) => s.kind == StepKind.leftovers).firstOrNull;
    final ticket = _day?.steps.where((s) => s.kind == StepKind.check).firstOrNull;
    final all = withWaiting([..._orders], SessionScope.api(context).status.pending);
    final busy = BusyTable.of(all).length + awayOpen(all).length;
    final cash = _day?.step('cash');
    final drawer = cash == null ? null : cash['closureId'] as int?;
    final closed = _day?.closed ?? false;
    final entries = <(IconData, String, String?, bool, VoidCallback)>[
      if (restaurant && _hasOrders) (Symbols.room_service_rounded, tr('Commandes des tables'), tr('{0} en cours', [busy]), false, () => _open('orders')),
      if (count != null)
        (
          count.done ? Symbols.check_circle_rounded : Symbols.checklist_rounded,
          count.done ? count.title : countNow(count.service!),
          count.sub,
          count.done,
          () => _push('count', CountScreen(service: count.service)),
        )
      else if (_counts)
        (Symbols.checklist_rounded, tr('Compter les ventes'), null, false, () => _open('count')),
      if (ticket != null)
        (
          ticket.data?['closureId'] != null || ticket.pending ? Symbols.check_circle_rounded : Symbols.photo_camera_rounded,
          tr('Photographier le ticket'),
          ticket.data?['closureId'] != null && !ticket.done ? tr('Envoyé. Le gérant le vérifie.') : ticket.sub,
          ticket.data?['closureId'] != null || ticket.pending,
          ticket.data?['closureId'] != null || ticket.pending ? () => showDone(context, tr('Le ticket est déjà envoyé')) : () => _open('closure'),
        ),
      if (_hasTill && _count == null) (Symbols.point_of_sale_rounded, tr('Caisse'), null, false, () => _open('till')),
      if (left != null && (_me?.canHandover ?? false)) (left.done ? Symbols.check_circle_rounded : Symbols.swap_horiz_rounded, left.title, left.sub, left.done, () => _open('handover')),
      if (drawer != null)
        (
          cash!['done'] == true ? Symbols.check_circle_rounded : Symbols.savings_rounded,
          tr('Compter le tiroir'),
          cash['done'] == true ? tr('Tiroir compté') : (closed ? tr('Pas compté') : tr('À compter')),
          cash['done'] == true,
          cash['done'] == true ? () => showDone(context, tr('Le gérant peut le corriger')) : () => _drawer(drawer),
        ),
    ];
    if (entries.isEmpty) entries.add((Symbols.photo_camera_rounded, tr('Photographier le ticket'), tr('Ticket de caisse (Z)'), false, () => _open('closure')));
    return [for (final (i, (icon, title, sub, done, tap)) in entries.indexed) _ServiceButton(icon: icon, title: title, sub: sub, done: done, main: i == 0 && !done, onTap: tap)];
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    final width = MediaQuery.sizeOf(context).width;
    final restaurant = me?.businessType == 'restaurant';
    final desktop = width >= Breakpoints.desktop;
    final gap = desktop ? 18.0 : 14.0;
    Widget stack(List<Widget> all) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, w) in all.indexed) ...[if (i > 0) SizedBox(height: gap), w],
      ],
    );
    final left = stack([
      Semantics(header: true, child: Text(tr('Mon service'), style: Txt.h2)),
      if (_error != null) FailNote(tr('Le service du jour ne se charge pas.'), onRetry: _load),
      if (_day != null)
        ..._buttons()
      else if (_error == null)
        const Center(
          child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
        ),
    ]);
    final right = stack([
      if (_hasOrders) TablesCard(BusyTable.of(withWaiting([..._orders], SessionScope.api(context).status.pending)), onTable: (t) => _push('orders', OrdersScreen(table: t?.id))),
      _mine(me),
    ]);
    return PastramiHost(
      screen: _screen,
      openScreen: _open,
      child: BandPage(
        title: greeting(me),
        sub: homeSub(context, me),
        onRefresh: _load,
        actions: [
          if (_hasTill) BandAction(icon: Symbols.point_of_sale_rounded, label: tr('Caisse'), onTap: () => _open('till')),
          if (_hasOrders && !restaurant) BandAction(icon: Symbols.room_service_rounded, label: tr('Commandes des tables'), onTap: () => _open('orders')),
          if (_hasOrders) BandAction(icon: restaurant ? Symbols.skillet_rounded : Symbols.local_cafe_rounded, label: trade['stations'], onTap: () => _open('kitchen')),
        ],
        children: [
          if (width < Breakpoints.tablet)
            stack([left, right])
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: desktop ? 150 : 125, child: left),
                SizedBox(width: gap),
                Expanded(flex: 100, child: right),
              ],
            ),
        ],
      ),
    );
  }

  /// Photos à envoyer, planning, demandes et compte.
  Widget _mine(Me? me) {
    final p = Palette.current;
    Widget row(IconData icon, String title, String id) => Line(
      lead: Icon(icon, size: 24, color: p.isDark ? p.ink : p.primary),
      title: title,
      onTap: () => _open(id),
    );
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 8),
      children: [
        Lines(
          children: [
            if (me?.makesPastries ?? false) ...[
              row(Symbols.bakery_dining_rounded, tr('Production du jour'), 'production'),
              row(Symbols.cake_rounded, tr('Commandes de gâteaux'), 'cakes'),
            ],
            row(Symbols.photo_camera_rounded, tr('Photographier le ticket de caisse'), 'closure'),
            row(Symbols.local_shipping_rounded, tr('Photographier une facture'), 'delivery'),
            if (me?.has('planning') ?? true) row(Symbols.calendar_month_rounded, tr('Mon planning'), 'planning'),
            row(Symbols.inbox_rounded, tr('Mes demandes'), 'staff_requests'),
            row(Symbols.person_rounded, tr('Mon espace'), 'me'),
          ],
        ),
      ],
    );
  }
}

/// Grand bouton d'un service : bleu nuit pour le premier, blanc ensuite, coche quand c'est fait.
class _ServiceButton extends StatelessWidget {
  const _ServiceButton({required this.icon, required this.title, required this.sub, required this.done, required this.main, required this.onTap});

  final IconData icon;
  final String title;
  final String? sub;
  final bool done;
  final bool main;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final ink = main ? Colors.white : (p.isDark ? p.ink : p.primary);
    return Semantics(
      button: true,
      child: Material(
        color: main ? p.hero : p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: main ? p.hero : p.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: main ? 104 : 84),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                Icon(icon, size: 30, color: done ? p.success : ink),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Txt.h2.copyWith(fontSize: 19, height: 1.25, color: ink)),
                      if (sub != null) Text(sub!, style: Txt.muted.copyWith(fontSize: 15, color: main ? const Color(0xFFD3D9E8) : p.inkSecondary)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.arrow_back_rounded : Symbols.arrow_forward_rounded, size: 24, color: ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// « Moi » : mon planning, mon compte, se déconnecter.
class _Me extends StatelessWidget {
  const _Me();

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    return Scaffold(
      appBar: PageBar(title: Text(me?.displayName ?? tr('Mon espace'))),
      body: ScreenList(
        children: [
          const TeamGoalsCard(),
          if (me?.has('planning') ?? true) const ClockCard(),
          RowsCard(
            children: [
              if (me?.has('planning') ?? true)
                ListTile(
                  leading: const Icon(Symbols.calendar_month_rounded),
                  title: Text(tr('Mon planning')),
                  subtitle: Text(tr('Mes services de la semaine')),
                  trailing: const Icon(Symbols.chevron_right_rounded),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyPlanningScreen())),
                ),
              ListTile(
                leading: const Icon(Symbols.inbox_rounded),
                title: Text(tr('Mes demandes')),
                subtitle: Text(tr('Congé, arrêt maladie, avance, document')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StaffRequestsScreen())),
              ),
              ListTile(
                leading: const Icon(Symbols.volunteer_activism_rounded),
                title: Text(tr('Mes pourboires')),
                subtitle: Text(tr('Ma part des pourboires du mois')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyTipsScreen())),
              ),
              ListTile(
                leading: const Icon(Symbols.receipt_long_rounded),
                title: Text(tr('Mes bulletins')),
                subtitle: Text(tr('Bulletins de paie des mois clôturés')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyHrScreen())),
              ),
              ListTile(
                leading: const Icon(Symbols.beach_access_rounded),
                title: Text(tr('Mes congés')),
                subtitle: Text(tr('Jours acquis, pris et qui restent')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyHrScreen(leaveOnly: true))),
              ),
              ListTile(
                leading: const Icon(Symbols.manage_accounts_rounded),
                title: Text(tr('Mon compte')),
                subtitle: Text(tr('Nom, mot de passe, langue')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyAccountScreen())),
              ),
              ListTile(leading: const Icon(Symbols.logout_rounded), title: Text(tr('Se déconnecter')), onTap: () => SessionScope.of(context).logout()),
            ],
          ),
        ],
      ),
    );
  }
}

/// Mes services de la semaine.
class MyPlanningScreen extends StatefulWidget {
  const MyPlanningScreen({super.key});

  @override
  State<MyPlanningScreen> createState() => _MyPlanningScreenState();
}

class _MyPlanningScreenState extends State<MyPlanningScreen> {
  DateTime _monday = mondayOf(DateTime.now());
  var _loader = GlobalKey<LoaderState<Json>>();

  void _shiftWeek(int delta) => setState(() {
    _monday = DateTime(_monday.year, _monday.month, _monday.day + 7 * delta);
    _loader = GlobalKey();
  });

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final week = isoDate(_monday);
    return Scaffold(
      appBar: PageBar(title: Text(tr('Mon planning'))),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Semaine précédente'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => _shiftWeek(-1)),
              Expanded(
                child: Text(
                  tr('Semaine du {0}', [date(week)]),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                ),
              ),
              IconButton(tooltip: tr('Semaine suivante'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: () => _shiftWeek(1)),
            ],
          ),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/my-planning', {'week': week}) as Json,
              builder: (context, w, _) {
                if (w['linked'] != true) {
                  return ScreenList(
                    children: [
                      Notice(
                        tr('Votre compte n\'est pas encore relié au planning. Demandez au propriétaire de vous associer dans « Comptes et accès ».'),
                        tone: Tone.info,
                        icon: Symbols.link_off_rounded,
                      ),
                    ],
                  );
                }
                final shifts = (w['shifts'] as List).cast<Json>();
                final today = isoDate(businessToday());
                return ScreenList(
                  children: [
                    StatCard(
                      // Le titre suit la semaine affichée
                      label: !DateTime.now().isBefore(_monday) && DateTime.now().difference(_monday).inDays < 7
                          ? tr('Heures prévues cette semaine')
                          : tr('Heures prévues la semaine du {0}', [date(week)]),
                      value: hours(w['totalMinutes'] as int),
                    ),
                    const SizedBox(height: 8),
                    RowsCard(
                      empty: tr('Aucun service prévu cette semaine.'),
                      children: [
                        for (final s in shifts)
                          InfoRow(
                            label: date(s['date'] as String, weekday: true) + (s['date'] == today ? tr(' · aujourd\'hui') : ''),
                            sub: s['note'] as String?,
                            value: ltr('${s['start']} – ${s['end']}'),
                            valueSub: s['overnight'] == true ? tr('fin le lendemain') : hours(s['minutes'] as int),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
