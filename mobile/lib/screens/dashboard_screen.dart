import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../ui/article_image.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import 'catalog_screen.dart';
import 'count_screen.dart';
import 'day_screen.dart';
import 'decisions_view.dart';
import 'finish_day_screen.dart';
import 'getting_started.dart';
import 'documents_screen.dart';
import 'expenses_screen.dart';
import 'handover_screen.dart';
import 'home_shell.dart';
import 'payroll_campaign.dart';
import 'leak_screen.dart';
import 'planning_screen.dart';
import 'purchase_order_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'staff_screen.dart';
import 'reservations_screen.dart';
import 'hr_screen.dart';
import 'stock_screen.dart';
import 'subscription_screen.dart';
import 'treasury_screen.dart';

/// Accueil « bento » sur 12 colonnes (1280 px au plus) :
/// en-tête vivant (lumière de l'heure, phrase du jour, anneau d'objectif, actions rapides),
/// ventes (jour / 7 jours / 30 jours, période d'avant en pointillé), jours forts, meilleurs articles,
/// catégories, trésorerie, stock à surveiller, anti-fuite, équipe du jour, phrases d'analyse et fil de la journée.
/// Tous les chiffres viennent des écrans détaillés (mêmes API) : rien n'est estimé.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    DashboardLayout.load();
    final session = SessionScope.of(context);
    final api = session.api;
    final me = session.me;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Loader<_Data>(
          skeleton: const _BentoSkeleton(),
          load: () async {
            final today = DateTime.now();
            final iso = isoDate(today);
            final money = me?.canSeeMoney ?? true;
            // Le gérant qui ne voit pas l'argent n'a droit qu'aux 30 derniers jours : ne pas demander plus (sinon tout reste vide)
            final from = isoDate(today.subtract(Duration(days: money ? 62 : 30)));
            Future<Object?> soft(Future<Object?> f) => f.catchError((_) => null);
            final r = await Future.wait<Object?>([
              api.get('/api/dashboard'),
              api.get('/api/alerts'),
              // Les tuiles en plus ne doivent jamais empêcher l'accueil de s'afficher
              if (me?.has('leak_control') ?? false) soft(api.get('/api/leaks', {'period': 'month'})) else Future.value(null),
              soft(api.get('/api/dashboard', {'from': from, 'to': iso})),
              soft(api.get('/api/articles')),
              if (money && (me?.has('treasury') ?? true)) soft(api.get('/api/treasury')) else Future.value(null),
              soft(api.get('/api/planning', {'week': iso})),
              soft(api.get('/api/closures')),
              if (me?.salesMode == 'register') soft(api.get('/api/till')) else Future.value(null),
              if (money) soft(api.get('/api/analytics/decisions')) else Future.value(null),
            ]);
            return _Data(
              dashboard: r[0] as Json,
              alerts: r[1] as Json,
              leaks: r[2] as Json?,
              history: ((r[3] as Json?)?['revenueByDay'] as List? ?? const []).cast<Json>(),
              articles: (r[4] as List? ?? const []).cast<Json>(),
              treasury: r[5] as Json?,
              shifts: ((r[6] as Json?)?['shifts'] as List? ?? const []).cast<Json>().where((s) => s['date'] == iso).toList(),
              closures: (r[7] as List? ?? const []).cast<Json>().where((c) => c['businessDate'] == iso).toList(),
              tickets: ((r[8] as Json?)?['tickets'] as List? ?? const []).cast<Json>().where((t) => t['cancelled'] != true).toList(),
              decisions: ((r[9] as Json?)?['decisions'] as List?)?.cast<Json>(),
            );
          },
          builder: (context, data, reload) => _Body(data: data),
        ),
      ),
    );
  }
}

class _Data {
  const _Data({
    required this.dashboard,
    required this.alerts,
    required this.leaks,
    required this.history,
    required this.articles,
    required this.treasury,
    required this.shifts,
    required this.closures,
    required this.tickets,
    this.decisions,
  });

  final Json dashboard;
  final Json alerts;
  final Json? leaks;

  /// Ventes validées des 63 derniers jours (aujourd'hui compris).
  final List<Json> history;
  final List<Json> articles;
  final Json? treasury;
  final List<Json> shifts;
  final List<Json> closures;
  final List<Json> tickets;

  /// « Que faire cette semaine » : null quand on ne voit pas l'argent ou que le calcul n'a pas répondu.
  final List<Json>? decisions;
}

/// Moment de la journée : change la lumière de l'en-tête et le message.
enum _Moment { morning, afternoon, evening }

// Avant 5 h, c'est encore la soirée (cafés ouverts tard, Ramadan) : « Bonsoir », pas « Bonjour »
_Moment _moment(DateTime now) => now.hour < 5
    ? _Moment.evening
    : now.hour < 12
    ? _Moment.morning
    : now.hour < 18
    ? _Moment.afternoon
    : _Moment.evening;

class _Body extends StatefulWidget {
  const _Body({required this.data});

  final _Data data;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  String _range = 'day';
  bool _confetti = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _celebrate());
  }

  /// Confettis une seule fois par jour, quand l'objectif du jour est atteint.
  Future<void> _celebrate() async {
    final goal = _goal(widget.data.history, DateTime.now());
    final today = _todayRevenue(widget.data.dashboard);
    if (goal == null || today < goal || !mounted || Motion.reduced(context)) return;
    final prefs = await SharedPreferences.getInstance();
    final key = 'dashboard.goal.${isoDate(businessToday())}';
    if (prefs.getBool(key) ?? false) return;
    await prefs.setBool(key, true);
    if (mounted) setState(() => _confetti = true);
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final dashboard = d.dashboard;
    final alerts = d.alerts;
    final me = SessionScope.of(context).me;
    final p = Palette.current;
    final lowStock = (alerts['lowStock'] as List).cast<Json>().map(Product.fromJson).toList();
    final dues = (alerts['paymentsDue'] as List).cast<Json>().map(Due.fromJson).toList();
    final invoicesToVerify = alerts['invoicesToVerify'] as int;
    final closuresToVerify = alerts['closuresToVerify'] as int;
    final change = (dashboard['revenueChange'] as num?)?.toDouble();
    final byDay = (dashboard['revenueByDay'] as List).cast<Json>();
    final top = (dashboard['salesByArticle'] as List).cast<Json>();
    final now = DateTime.now();
    final today = isoDate(now);
    final todayRevenue = _todayRevenue(dashboard);
    final pendingToday = (dashboard['period'] as Json?)?['to'] == today ? (dashboard['revenueToVerifyToday'] as int? ?? 0) : 0;
    final toVerify = invoicesToVerify + closuresToVerify;
    final overdue = dues.where((d) => d.overdue).toList();
    final money = me?.canSeeMoney ?? true;
    final width = MediaQuery.sizeOf(context).width;
    final moment = _moment(now);
    final goal = _goal(d.history, now);
    final byName = {for (final a in d.articles) a['name'] as String: a};

    void open(Widget screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    Future<void> openDay() async {
      final next = await Navigator.push<DocKind>(context, MaterialPageRoute(builder: (_) => const DayScreen()));
      if (next != null && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
    }

    // ---- À faire maintenant : ce qui attend quelqu'un, le plus pressé d'abord
    final pendingOrders = PendingOrders.of(context)?.count ?? 0;
    final todo = <_Todo>[
      if (pendingOrders > 0)
        _Todo(
          icon: Symbols.room_service_rounded,
          color: p.danger,
          text: pendingOrders == 1 ? tr('1 commande de table à valider') : tr('{0} commandes de table à valider', [pendingOrders]),
          onTap: () => HomeShell.goTo(context, HomeShell.orders),
        ),
      if (toVerify > 0)
        _Todo(
          icon: Symbols.fact_check_rounded,
          color: p.warningInk,
          text: toVerify == 1 ? tr('1 document à vérifier') : tr('{0} documents à vérifier', [toVerify]),
          onTap: () => open(const DocumentsScreen(onlyToVerify: true)),
        ),
      if (dashboard['dayComplete'] == false && now.hour >= 18)
        _Todo(
          icon: Symbols.point_of_sale_rounded,
          color: p.primary,
          text: tr('Finir ma journée'),
          onTap: () => open(const FinishDayScreen()),
        ),
      for (final l in (alerts['leaks'] as List? ?? const []).cast<Json>().take(2))
        _Todo(icon: Symbols.shield_rounded, color: p.terracotta, text: tr('Fuite probable : {0} ({1})', [l['product'], dt(l['gapValue'] as int)]), onTap: () => open(const LeakScreen())),
      if ((alerts['staffRequests'] as int? ?? 0) > 0)
        _Todo(
          icon: Symbols.inbox_rounded,
          color: p.primary,
          text: alerts['staffRequests'] == 1 ? tr('1 demande de l\'équipe à traiter') : tr('{0} demandes de l\'équipe à traiter', [alerts['staffRequests']]),
          onTap: () => open(const StaffRequestsScreen()),
        ),
      if ((alerts['reservationsToConfirm'] as int? ?? 0) > 0)
        _Todo(icon: Symbols.event_seat_rounded, color: p.warning, text: tr('{0} réservation(s) à confirmer', [alerts['reservationsToConfirm']]), onTap: () => open(const ReservationsScreen())),
      if (me?.has('purchase_order') ?? true)
        for (final r in (alerts['priceRises'] as List? ?? const []).cast<Json>().take(1))
          _Todo(
            icon: Symbols.trending_up_rounded,
            color: p.warning,
            text: tr('{0} a augmenté de {1}', [r['product'], percent((r['percent'] as num).toDouble())]),
            onTap: () => open(const PurchaseOrderScreen()),
          ),
      for (final c in (alerts['contractsEnding'] as List? ?? const []).cast<Json>())
        _Todo(
          icon: Symbols.event_busy_rounded,
          color: p.warning,
          text: contractNotice(c),
          onTap: () => open(EmployeeHrScreen(employeeId: c['employeeId'] as int, name: c['name'] as String)),
        ),
      if (overdue.isNotEmpty && money)
        _Todo(
          icon: Symbols.timer_rounded,
          color: p.danger,
          text: tr('{0} paiement(s) en retard : {1}', [overdue.length, dt(overdue.fold<int>(0, (s, d) => s + d.amount))]),
          onTap: () => openFeature(context, 'treasury', const TreasuryScreen()),
        ),
    ];

    // ---- En-tête vivant
    final firstName = (me?.displayName ?? '').replaceAll(RegExp(r'\(.*?\)'), '').trim().split(RegExp(r'\s+')).first;
    final greeting = switch (moment) {
      _Moment.morning => firstName.isEmpty ? tr('Bonjour') : tr('Bonjour, {0}', [firstName]),
      _Moment.afternoon => firstName.isEmpty ? tr('Bon après-midi') : tr('Bon après-midi, {0}', [firstName]),
      _Moment.evening => firstName.isEmpty ? tr('Bonsoir') : tr('Bonsoir, {0}', [firstName]),
    };
    final sentence = <String>[
      if (todayRevenue > 0 && goal != null)
        tr('{0} de ventes validées, {1} de l\'objectif du jour.', [dt(todayRevenue), percent((100 * todayRevenue / goal).roundToDouble())])
      else if (todayRevenue > 0)
        tr('{0} de ventes validées aujourd\'hui.', [dt(todayRevenue)])
      else if (pendingToday > 0)
        tr('{0} de ventes du jour attendent votre vérification.', [dt(pendingToday)])
      else
        tr('Pas encore de ventes validées aujourd\'hui.'),
      if (todo.isEmpty) tr('Rien ne vous attend : tout est à jour.') else todo.length == 1 ? tr('1 chose vous attend.') : tr('{0} choses vous attendent.', [todo.length]),
    ].join(' ');
    final quick = <_Quick>[
      (id: 'receive', icon: Symbols.receipt_long_rounded, label: tr('Recevoir une facture'), short: tr('Facture reçue'), onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.invoice)),
      (id: 'finish', icon: Symbols.bedtime_rounded, label: tr('Finir ma journée'), short: tr('Finir ma journée'), onTap: () => open(const FinishDayScreen())),
      if (me?.canCountSales ?? false) (id: 'count', icon: Symbols.calculate_rounded, label: tr('Compter les ventes'), short: tr('Compter les ventes'), onTap: () => open(const CountScreen())),
      (id: 'day', icon: Symbols.today_rounded, label: tr('Ma journée'), short: tr('Ma journée'), onTap: openDay),
      if (me?.has('purchase_order') ?? true) (id: 'order', icon: Symbols.shopping_cart_rounded, label: tr('Commander'), short: tr('Commander'), onTap: () => open(const PurchaseOrderScreen())),
      if (me?.shows('handover') ?? false) (id: 'handover', icon: Symbols.swap_horiz_rounded, label: tr('Ce qui reste et la casse'), short: tr('Ce qui reste et la casse'), onTap: () => openFeature(context, 'handover', const HandoverScreen())),
    ];
    final hero = _LivingHero(
      now: now,
      greeting: greeting,
      sentence: sentence,
      subtitle: [if (me?.cafe != null) me!.cafe, date(today, long: true, weekday: true)].join(' · '),
      today: todayRevenue,
      goal: goal,
      quick: quick,
      onSettings: isWide(context) ? null : () => open(const SettingsScreen()),
    );

    // ---- Tuiles
    final tiles = <BentoTile>[
      (
        id: 'sales',
        span: 8,
        child: _SalesTile(
          range: _range,
          onRange: (r) => setState(() => _range = r),
          today: todayRevenue,
          pending: pendingToday,
          change: change,
          week: dashboard['revenue'] as int,
          history: d.history,
          weekDays: byDay,
          tickets: d.tickets,
          closures: d.closures,
          dayComplete: dashboard['dayComplete'] == true,
          onTap: openDay,
        ),
      ),
      if (d.decisions != null)
        (
          id: 'decisions',
          span: 8,
          child: DecisionsTile(
            decisions: d.decisions!,
            onOpen: (screen) => switch (screen) {
              'catalog' || 'menu' => open(const CatalogScreen()),
              'leaks' => open(const LeakScreen()),
              'expenses' => open(const ExpensesScreen()),
              _ => null,
            },
          ),
        ),
      (id: 'heatmap', span: 4, child: _HeatTile(history: d.history, now: now)),
      (id: 'articles', span: 4, child: _TopTile(top: top, byName: byName, onTap: openDay)),
      (id: 'categories', span: 4, child: _CategoryTile(top: top, byName: byName)),
      if (money && d.treasury != null) (id: 'cash', span: 4, child: _CashTile(treasury: d.treasury!, onTap: () => openFeature(context, 'treasury', const TreasuryScreen()))),
      (id: 'stock', span: 4, child: _StockTile(low: lowStock, onTap: () => lowStock.isEmpty || !(me?.has('purchase_order') ?? true) ? open(const StockScreen()) : open(const PurchaseOrderScreen()))),
      if (d.leaks != null || (me?.locked('leak_control') ?? false)) (id: 'leak', span: 4, child: _LeakTile(leaks: d.leaks, onTap: () => open(const LeakScreen()))),
      if (me?.shows('planning') ?? true) (id: 'team', span: 4, child: _TeamTile(shifts: d.shifts, onTap: () => open(const PlanningScreen()))),
      (
        id: 'insights',
        span: 4,
        child: _InsightTile(
          lines: [
            ..._insights(top: top, byDay: byDay, change: change, lowStock: lowStock, today: today),
            for (final s in ((d.leaks?['insights'] as List?) ?? const []).cast<String>().take(1)) trServer(s),
          ].take(4).toList(),
          onTap: openDay,
        ),
      ),
      (id: 'timeline', span: 8, child: _TimelineTile(shifts: d.shifts, closures: d.closures, tickets: d.tickets, now: now)),
      if (money && dues.any((d) => !d.overdue))
        (
          id: 'dues',
          span: 4,
          child: BentoPanel(
            title: tr('À payer sous 3 jours'),
            icon: Symbols.event_upcoming_rounded,
            child: Column(
              children: [
                for (final due in dues.where((d) => !d.overdue).take(4))
                  _Line(label: due.label, sub: tr('Échéance {0}', [date(due.dueDate)]), amount: due.amount, onTap: () => openFeature(context, 'treasury', const TreasuryScreen())),
              ],
            ),
          ),
        ),
    ];
    final available = {for (final t in tiles) t.id: t};

    return ValueListenableBuilder<DashboardLayout>(
      valueListenable: DashboardLayout.current,
      builder: (context, layout, _) {
        final order = layout.visible.where(available.containsKey).map((id) => available[id]!).toList();
        final columns = width >= 1100 ? 12 : (width >= 640 ? 2 : 1);
        final side = width >= 1100 ? Space.l : Space.m;
        var step = 0;
        Widget enter(Widget w) => Enter(index: step++, child: w);
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SubscriptionBanner(),
            enter(hero),
            if (me?.isOwner ?? false) const GettingStartedCard(),
            if (todo.isNotEmpty) ...[const SizedBox(height: Space.m), enter(_TodoStrip(todo: todo))],
            // Paie à clôturer et déclarations du mois : le propriétaire qui gère la paie
            if ((me?.isOwner ?? false) && (me?.has('payroll') ?? false)) ...[const SizedBox(height: Space.m), const HrAlertsCard(cafeOnly: true)],
            const SizedBox(height: Space.m),
            Bento(columns: columns, tiles: [for (final t in order) (id: t.id, span: t.span, child: enter(t.child))]),
            const SizedBox(height: Space.s),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(onPressed: () => showDashboardArranger(context, available.keys.toSet()), icon: const Icon(Symbols.tune_rounded, size: 18), label: Text(tr('Personnaliser'))),
            ),
          ],
        );
        return Stack(
          children: [
            ListView(
              padding: EdgeInsets.fromLTRB(side, width >= 1100 ? side : Space.s, side, Space.xl),
              children: [
                Center(
                  child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1280), child: content),
                ),
              ],
            ),
            if (_confetti) Positioned.fill(child: _Confetti(onDone: () => setState(() => _confetti = false))),
          ],
        );
      },
    );
  }
}

int _todayRevenue(Json dashboard) {
  final today = isoDate(businessToday());
  return (dashboard['revenueByDay'] as List).cast<Json>().where((d) => d['date'] == today).fold<int>(0, (s, d) => s + (d['revenue'] as int));
}

/// Objectif du jour : moyenne des 4 mêmes jours de semaine précédents qui ont des ventes validées.
int? _goal(List<Json> history, DateTime now) {
  final days = {for (final d in history) d['date'] as String: d['revenue'] as int};
  final past = [for (var k = 1; k <= 4; k++) days[isoDate(now.subtract(Duration(days: 7 * k)))] ?? 0].where((v) => v > 0).toList();
  if (past.isEmpty) return null;
  return past.reduce((a, b) => a + b) ~/ past.length;
}

// ---------------------------------------------------------------------------------------------
// Grille et chorégraphie d'ouverture
// ---------------------------------------------------------------------------------------------

/// Squelette de l'accueil pendant le chargement : la forme de la grille, sans chiffres.
class _BentoSkeleton extends StatelessWidget {
  const _BentoSkeleton();

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 1100 ? 12 : (width >= 640 ? 2 : 1);
    Widget box(double h) => Surface(
      child: SizedBox(
        height: h,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SkeletonBox(width: 120),
            const SizedBox(height: Space.s),
            const SkeletonBox(width: 180, height: 32),
            const Spacer(),
            SkeletonBox(height: h * 0.35),
          ],
        ),
      ),
    );
    return Semantics(
      label: tr('Chargement…'),
      child: ListView(
        padding: EdgeInsets.all(width >= 1100 ? Space.l : Space.m),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1280),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SkeletonBox(height: 200, radius: Radii.hero),
                  const SizedBox(height: Space.m),
                  Bento(
                    columns: columns,
                    tiles: [
                      (id: 'a', span: 8, child: box(260)),
                      (id: 'b', span: 4, child: box(260)),
                      for (final id in ['c', 'd', 'e']) (id: id, span: 4, child: box(180)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Confettis (petits rectangles et ronds, jamais d'étoiles) qui tombent pendant 2,4 s.
class _Confetti extends StatefulWidget {
  const _Confetti({required this.onDone});

  final VoidCallback onDone;

  @override
  State<_Confetti> createState() => _ConfettiState();
}

class _ConfettiState extends State<_Confetti> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))
    ..forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  final _seed = math.Random(7);
  late final _bits = List.generate(
    70,
    (_) => (x: _seed.nextDouble(), delay: _seed.nextDouble() * 0.35, speed: 0.7 + _seed.nextDouble() * 0.6, spin: _seed.nextDouble() * 6, kind: _seed.nextInt(3), drift: _seed.nextDouble() - 0.5),
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final colors = [p.accent, p.primary, p.success, p.data, const Color(0xFF8FA6D9)];
    return IgnorePointer(
      child: Semantics(
        label: tr('Objectif du jour atteint'),
        liveRegion: true,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(painter: _ConfettiPainter(_c.value, _bits, colors)),
        ),
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.t, this.bits, this.colors);

  final double t;
  final List<({double x, double delay, double speed, double spin, int kind, double drift})> bits;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (i, b) in bits.indexed) {
      final k = ((t - b.delay) / (1 - b.delay)).clamp(0.0, 1.0);
      if (k <= 0) continue;
      final y = -20 + k * b.speed * (size.height + 40);
      final x = b.x * size.width + math.sin(k * 6 + b.spin) * 24 + b.drift * 80 * k;
      final paint = Paint()..color = colors[i % colors.length].withValues(alpha: 1 - math.max(0, k - 0.75) * 4);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(b.spin + k * 8);
      if (b.kind == 0) {
        canvas.drawCircle(Offset.zero, 3.5, paint);
      } else {
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: b.kind == 1 ? 10 : 6, height: 4), const Radius.circular(1.5)), paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter o) => o.t != t;
}

// ---------------------------------------------------------------------------------------------
// En-tête vivant
// ---------------------------------------------------------------------------------------------

/// Bleu nuit, avec une lumière qui suit l'heure : aube dorée, midi clair, fin d'après-midi cuivrée, nuit profonde.
class _LivingHero extends StatelessWidget {
  const _LivingHero({
    required this.now,
    required this.greeting,
    required this.sentence,
    required this.subtitle,
    required this.today,
    required this.goal,
    required this.quick,
    required this.onSettings,
  });

  final DateTime now;
  final String greeting;
  final String sentence;
  final String subtitle;
  final int today;
  final int? goal;
  final List<_Quick> quick;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < Breakpoints.tablet;
    const onHero = Color(0xFFFFFFFF), onHeroSoft = Color(0xD9FFFFFF);
    final h = now.hour + now.minute / 60;
    final night = h < 6 || h >= 20;
    final ratio = goal == null || goal == 0 ? null : today / goal!;
    final ring = goal == null || narrow
        ? null
        : GoalRing(
            value: ratio!,
            size: 140,
            stroke: 12,
            track: const Color(0x26FFFFFF),
            color: ratio >= 1 ? p.success : p.accent,
            semantics: tr('Objectif du jour : {0} sur {1}', [dt(today), dt(goal)]),
            center: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(ltr('${(ratio * 100).round()} %'), style: TypeScale.bricolage(30, weight: 700).copyWith(color: onHero)),
                Text(tr('de l\'objectif'), style: TypeScale.plex(11).copyWith(color: onHeroSoft)),
                Text(
                  dtShort(goal!),
                  style: TypeScale.plex(11, weight: FontWeight.w600).copyWith(color: p.accent),
                ),
              ],
            ),
          );
    Widget pill(int i) => _HeroPill(icon: quick[i].icon, label: quick[i].label, onTap: quick[i].onTap, primary: i == 0);
    final pills = Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      children: [
        GuideTarget('home.receive', child: pill(0)),
        GuideTarget('home.close', child: pill(1)),
        for (var i = 2; i < quick.length; i++) pill(i),
      ],
    );
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(night ? Symbols.dark_mode_rounded : (h < 16 ? Symbols.wb_sunny_rounded : Symbols.wb_twilight_rounded), size: 20, color: p.accent),
            const SizedBox(width: Space.xs),
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TypeScale.small.copyWith(color: onHeroSoft),
              ),
            ),
            if (onSettings != null)
              IconButton(
                tooltip: tr('Réglages'),
                onPressed: onSettings,
                icon: const Icon(Symbols.settings_rounded, color: onHeroSoft, size: 24),
              ),
          ],
        ),
        const SizedBox(height: Space.xs),
        Semantics(
          header: true,
          child: Text(greeting, style: TypeScale.bricolage(narrow ? 28 : 38, weight: 700).copyWith(color: onHero, height: 1.08, letterSpacing: -0.5)),
        ),
        const SizedBox(height: Space.xs),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Text(sentence, style: TypeScale.plex(narrow ? 15 : 17).copyWith(color: onHeroSoft, height: 1.4)),
        ),
        if (narrow && ratio != null) ...[const SizedBox(height: Space.s), _HeroGoal(today: today, goal: goal!, ratio: ratio)],
        const SizedBox(height: Space.m),
        if (narrow) _HeroPhoneActions(quick: quick) else pills,
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.hero),
      child: DecoratedBox(
        decoration: BoxDecoration(color: p.hero, boxShadow: Shadows.lg),
        child: Padding(
          padding: EdgeInsets.all(narrow ? Space.m : Space.l + 4),
          child: ring == null
              ? texts
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: texts),
                    const SizedBox(width: Space.l),
                    ring,
                  ],
                ),
        ),
      ),
    );
  }
}

/// Une action rapide du bandeau : icône, libellé, libellé court (téléphone), geste.
typedef _Quick = ({String id, IconData icon, String label, String short, VoidCallback onTap});

/// Téléphone : l'objectif du jour en une barre, à la place de l'anneau.
class _HeroGoal extends StatelessWidget {
  const _HeroGoal({required this.today, required this.goal, required this.ratio});

  final int today;
  final int goal;
  final double ratio;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      label: tr('Objectif du jour : {0} sur {1}', [dt(today), dt(goal)]),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${ltr('${(ratio * 100).round()} %')} ${tr('de l\'objectif')} · ${dtShort(goal)}',
            style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: const Color(0xD9FFFFFF)),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.pill),
            child: LinearProgressIndicator(value: ratio.clamp(0, 1).toDouble(), minHeight: 8, color: ratio >= 1 ? p.success : p.accent, backgroundColor: const Color(0x26FFFFFF)),
          ),
        ],
      ),
    );
  }
}

/// Téléphone : deux grands boutons, les autres actions derrière « … », pour que « À faire maintenant » reste visible.
class _HeroPhoneActions extends StatelessWidget {
  const _HeroPhoneActions({required this.quick});

  final List<_Quick> quick;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final count = quick.where((q) => q.id == 'count').firstOrNull;
    final receive = quick.firstWhere((q) => q.id == 'receive');
    final first = count ?? receive;
    final second = count == null ? quick.firstWhere((q) => q.id == 'finish') : receive;
    final others = quick.where((q) => q != first && q != second).toList();
    const dark = Color(0xFF1F1B16);

    Widget big(_Quick q, {bool primary = false}) {
      final button = SizedBox(
        height: 48,
        child: Material(
          color: primary ? p.accent : const Color(0x1FFFFFFF),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.field + 2),
            side: BorderSide(color: primary ? p.accent : const Color(0x40FFFFFF)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: q.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(q.short, maxLines: 1, style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: primary ? dark : Colors.white)),
                ),
              ),
            ),
          ),
        ),
      );
      return Expanded(child: q.id == 'receive' ? GuideTarget('home.receive', child: button) : (q.id == 'finish' ? GuideTarget('home.close', child: button) : button));
    }

    final more = IconButton(
      tooltip: tr('Autres actions'),
      style: IconButton.styleFrom(minimumSize: const Size(48, 48), backgroundColor: const Color(0x1FFFFFFF), foregroundColor: Colors.white),
      icon: const Icon(Symbols.more_horiz_rounded, size: 24),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.xs, 0, Space.xs, Space.s),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final q in others)
                  ListTile(
                    leading: Icon(q.icon),
                    title: Text(q.label),
                    onTap: () {
                      Navigator.pop(sheet);
                      q.onTap();
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Row(
      children: [
        big(first, primary: true),
        const SizedBox(width: Space.xs),
        big(second),
        if (others.isNotEmpty) ...[const SizedBox(width: Space.xs), if (others.any((q) => q.id == 'finish')) GuideTarget('home.close', child: more) else more],
      ],
    );
  }
}

class _HeroPill extends StatelessWidget {
  const _HeroPill({required this.icon, required this.label, required this.onTap, this.primary = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final fg = primary ? const Color(0xFF1F1B16) : const Color(0xFFFFFFFF);
    return Material(
      color: primary ? p.accent : const Color(0x1FFFFFFF),
      shape: StadiumBorder(side: BorderSide(color: primary ? p.accent : const Color(0x40FFFFFF))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// « À faire maintenant » : une bande de lignes sous l'en-tête (deux colonnes sur grand écran).
class _TodoStrip extends StatelessWidget {
  const _TodoStrip({required this.todo});

  final List<_Todo> todo;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    return BentoPanel(
      title: tr('À faire maintenant'),
      icon: Symbols.notifications_active_rounded,
      trailing: BentoCount(todo.length),
      child: wide && todo.length > 1 ? _Grid(columns: 2, children: todo) : Column(children: todo),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Tuile des ventes
// ---------------------------------------------------------------------------------------------

class _SalesTile extends StatelessWidget {
  const _SalesTile({
    required this.range,
    required this.onRange,
    required this.today,
    required this.pending,
    required this.change,
    required this.week,
    required this.history,
    required this.weekDays,
    required this.tickets,
    required this.closures,
    required this.dayComplete,
    required this.onTap,
  });

  final String range;
  final ValueChanged<String> onRange;
  final int today;
  final int pending;
  final double? change;
  final int week;
  final List<Json> history;
  final List<Json> weekDays;
  final List<Json> tickets;
  final List<Json> closures;
  final bool dayComplete;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final now = DateTime.now();
    final days = {for (final d in history) d['date'] as String: (d['revenue'] as int).toDouble()};
    double at(int back) => days[isoDate(now.subtract(Duration(days: back)))] ?? 0;
    // Avant la toute première vente enregistrée, il n'y a pas de donnée : la courbe d'avant reste vide plutôt qu'à zéro
    final first = days.entries.where((e) => e.value > 0).map((e) => e.key).fold<String?>(null, (a, k) => a == null || k.compareTo(a) < 0 ? k : a);
    double? was(int back) {
      final day = isoDate(now.subtract(Duration(days: back)));
      return first == null || day.compareTo(first) < 0 ? null : (days[day] ?? 0);
    }

    final short = shortDays();

    // Chiffre principal et comparaison honnête de la période choisie
    late final int big;
    late final String caption;
    double? delta;
    late final Widget chart;
    switch (range) {
      case 'week':
        big = week;
        delta = change;
        // L'évolution est calculée sur des jours terminés : le dire, pour qu'elle ne contredise pas les montants affichés
        caption = delta != null && !dayComplete
            ? tr('7 derniers jours, aujourd\'hui compris · évolution sur les 7 jours terminés, comparés aux 7 d\'avant')
            : tr('7 derniers jours, aujourd\'hui compris');
        final labels = [for (var k = 6; k >= 0; k--) short[now.subtract(Duration(days: k)).weekday - 1].replaceAll('.', '')];
        final cur = [for (var k = 6; k >= 0; k--) at(k)];
        final prev = [for (var k = 13; k >= 7; k--) was(k)];
        final bestI = cur.indexed.fold<(int, double)>((-1, 0), (b, e) => e.$2 > b.$2 ? (e.$1, e.$2) : b).$1;
        chart = TrendChart(
          values: cur,
          compare: history.isEmpty ? null : prev,
          labels: labels,
          tips: [for (var k = 6; k >= 0; k--) date(isoDate(now.subtract(Duration(days: k))), weekday: true)],
          valueLabel: tr('Cette semaine'),
          compareLabel: tr('Semaine d\'avant'),
          annotations: bestI >= 0 && cur.where((v) => v > 0).length >= 3 ? {bestI: tr('Meilleur jour')} : const {},
          height: wide ? 190 : 150,
          semantics: tr('Ventes des 7 derniers jours : {0}.', [dt(week)]),
        );
      case 'month':
        final cur = [for (var k = 29; k >= 0; k--) at(k)];
        final prev = [for (var k = 59; k >= 30; k--) was(k)];
        big = cur.fold<double>(0, (s, v) => s + v).round();
        caption = tr('30 derniers jours, aujourd\'hui compris');
        // Comparaison sur des jours terminés seulement (hier et avant), jamais contre une période vide
        final done = cur.take(29).fold<double>(0, (s, v) => s + v);
        final before = [for (var k = 58; k >= 30; k--) at(k)].fold<double>(0, (s, v) => s + v);
        // … et seulement si la période d'avant est entièrement couverte par des données
        delta = done > 0 && before > 0 && was(58) != null ? (done - before) / before * 100 : null;
        chart = TrendChart(
          values: cur,
          compare: history.isEmpty ? null : prev,
          labels: [for (var k = 29; k >= 0; k--) ltr('${now.subtract(Duration(days: k)).day}')],
          tips: [for (var k = 29; k >= 0; k--) date(isoDate(now.subtract(Duration(days: k))), weekday: true)],
          valueLabel: tr('30 jours'),
          compareLabel: tr('30 jours d\'avant'),
          labelEvery: 5,
          height: wide ? 190 : 150,
          semantics: tr('Ventes des 30 derniers jours : {0}.', [dt(big)]),
        );
      default:
        big = today;
        caption = pending > 0 ? tr('+ {0} à vérifier', [dt(pending)]) : tr('Ventes validées aujourd\'hui');
        // Même jour la semaine dernière, seulement quand la journée est complète
        final last = at(7);
        delta = dayComplete && last > 0 && today > 0 ? (today - last) / last * 100 : null;
        chart = _HourChart(tickets: tickets, now: now, height: wide ? 190 : 150);
    }

    final toggle = SegmentedButton<String>(
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        textStyle: TypeScale.plex(12, weight: FontWeight.w600),
      ),
      segments: [
        ButtonSegment(value: 'day', label: Text(tr('Jour'))),
        ButtonSegment(value: 'week', label: Text(tr('7 jours'))),
        ButtonSegment(value: 'month', label: Text(tr('30 jours'))),
      ],
      selected: {range},
      onSelectionChanged: (s) => onRange(s.first),
    );

    // Matin / soir : clôtures validées du jour, par service
    final services = <String, int>{};
    for (final c in closures.where((c) => c['status'] == 'validated')) {
      final name = c['register'] as String;
      services[name] = (services[name] ?? 0) + ((c['totalCollected'] as int? ?? 0) - (c['partnerDiscount'] as int? ?? 0));
    }
    final split = services.entries.where((e) => e.value > 0).toList();

    return Surface(
      onTap: onTap,
      semanticLabel: tr('Ventes'),
      padding: const EdgeInsets.all(Space.m + 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Space.s,
            runSpacing: Space.xs,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(Radii.field)),
                    child: Icon(Symbols.trending_up_rounded, size: 20, color: p.accentInk),
                  ),
                  const SizedBox(width: Space.xs),
                  Text(tr('Ventes').toUpperCase(), style: TypeScale.label),
                ],
              ),
              toggle,
            ],
          ),
          const SizedBox(height: Space.s),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Space.s,
            runSpacing: 4,
            children: [
              CountUp(
                key: ValueKey('$range$big'),
                value: big,
                builder: (_, v) => Amount(v.round(), size: wide ? 52 : 40),
              ),
              if (delta != null)
                Tooltip(
                  message: switch (range) {
                    'week' => tr('7 derniers jours, par rapport aux 7 jours d\'avant'),
                    'month' => tr('29 jours terminés, par rapport aux 29 jours d\'avant'),
                    _ => tr('Par rapport au même jour la semaine dernière'),
                  },
                  child: DeltaPill(delta),
                ),
            ],
          ),
          Text(caption, style: TypeScale.small),
          const SizedBox(height: Space.m),
          chart,
          if (range != 'day' && history.isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            ChartLegend(items: [(Charts.curve, range == 'week' ? tr('Cette semaine') : tr('30 derniers jours'), false), (Charts.compare, tr('Période d\'avant'), true)]),
          ],
          if (range == 'day' && split.isNotEmpty) ...[
            const SizedBox(height: Space.s),
            SegmentBar(slices: [for (final (i, e) in split.indexed) Slice(e.key, e.value, Charts.series[i % Charts.series.length])]),
          ],
        ],
      ),
    );
  }
}

/// Courbe heure par heure des tickets encaissés à la caisse aujourd'hui, avec la ligne « maintenant ».
class _HourChart extends StatelessWidget {
  const _HourChart({required this.tickets, required this.now, required this.height});

  final List<Json> tickets;
  final DateTime now;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (tickets.isEmpty) {
      return EmptyState(
        compact: true,
        art: EmptyArt.register,
        title: tr('La courbe heure par heure arrive avec la caisse'),
        message: tr('Elle se dessine dès le premier ticket encaissé dans Mhasbi. Les chiffres du jour restent ceux des clôtures validées.'),
      );
    }
    final hours = <int, double>{};
    for (final t in tickets) {
      final at = DateTime.parse(t['createdAt'] as String).toLocal();
      hours[at.hour] = (hours[at.hour] ?? 0) + (t['total'] as int);
    }
    final first = math.min(hours.keys.reduce(math.min), now.hour);
    final start = math.max(0, first - 1);
    final end = math.min(23, math.max(hours.keys.reduce(math.max), now.hour) + 1);
    final values = <double?>[for (var h = start; h <= end; h++) h > now.hour ? null : (hours[h] ?? 0)];
    final total = tickets.fold<int>(0, (s, t) => s + (t['total'] as int));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrendChart(
          values: values,
          labels: [for (var h = start; h <= end; h++) ltr('${h}h')],
          tips: [for (var h = start; h <= end; h++) ltr('${h}h – ${h + 1}h')],
          valueLabel: tr('Encaissé'),
          now: (now.hour - start) + now.minute / 60,
          height: height,
          labelEvery: math.max(1, ((end - start) / 8).ceil()),
          semantics: tr('Encaissé à la caisse aujourd\'hui, heure par heure : {0} en tout.', [dt(total)]),
        ),
        const SizedBox(height: 4),
        Text(tr('Encaissé à la caisse heure par heure ({0} tickets, {1})', [tickets.length, dt(total)]), style: TypeScale.small),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Autres tuiles
// ---------------------------------------------------------------------------------------------

/// Jours forts : jours de la semaine × 5 dernières semaines (ventes validées).
class _HeatTile extends StatelessWidget {
  const _HeatTile({required this.history, required this.now});

  final List<Json> history;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final days = {for (final d in history) d['date'] as String: (d['revenue'] as int).toDouble()};
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    final weeks = [for (var w = 4; w >= 0; w--) monday.subtract(Duration(days: 7 * w))];
    final values = [
      for (var wd = 0; wd < 7; wd++) [for (final w in weeks) w.add(Duration(days: wd)).isAfter(now) ? null : (days[isoDate(w.add(Duration(days: wd)))] ?? 0)],
    ];
    final has = values.expand((r) => r).whereType<double>().any((v) => v > 0);
    // Jour de la semaine le plus fort en moyenne
    String? best;
    var bestAvg = 0.0;
    for (var wd = 0; wd < 7; wd++) {
      final vs = values[wd].whereType<double>().where((v) => v > 0).toList();
      if (vs.isEmpty) continue;
      final avg = vs.reduce((a, b) => a + b) / vs.length;
      if (avg > bestAvg) (bestAvg, best) = (avg, longDays()[wd]);
    }
    return BentoPanel(
      title: tr('Vos jours forts'),
      icon: Symbols.grid_view_rounded,
      trailing: Text(tr('5 semaines'), style: TypeScale.small),
      child: !has
          ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Pas encore assez de jours'), message: tr('La carte se remplit avec les clôtures validées.'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HeatGrid(
                  rows: [for (final d in shortDays()) d.replaceAll('.', '')],
                  columns: [for (var w = 4; w >= 1; w--) ltr('S-$w'), tr('En cours')],
                  values: values,
                  highlight: (now.weekday - 1, 4),
                  format: dtShort,
                ),
                if (best != null) ...[
                  const SizedBox(height: Space.xs),
                  Text(tr('Le {0} est votre meilleur jour : {1} en moyenne.', [best.toLowerCase(), dtShort(bestAvg)]), style: TypeScale.small),
                ],
              ],
            ),
    );
  }
}

/// Les 5 articles qui rapportent le plus sur 7 jours, avec leur photo.
class _TopTile extends StatelessWidget {
  const _TopTile({required this.top, required this.byName, required this.onTap});

  final List<Json> top;
  final Map<String, Json> byName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final sorted = [...top]..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
    final shown = sorted.take(5).toList();
    final max = shown.isEmpty ? 1 : math.max(1, shown.first['amount'] as int);
    return BentoPanel(
      title: tr('Meilleurs articles'),
      icon: Symbols.local_cafe_rounded,
      trailing: Text(tr('7 jours'), style: TypeScale.small),
      onTap: onTap,
      child: shown.isEmpty
          ? EmptyState(title: tr('Aucune vente validée cette semaine'), message: tr('Les ventes apparaîtront ici dès la première clôture vérifiée.'), art: EmptyArt.register, compact: true)
          : Column(
              children: [
                for (final (i, a) in shown.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Semantics(
                      label: tr('{0} : {1}, {2} vendus', [a['article'], dt(a['amount'] as int), a['quantity']]),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 40,
                            height: 40,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: byName[a['article']] == null
                                  ? ColoredBox(
                                      color: p.accentSoft,
                                      child: Center(
                                        child: Text(ltr('${i + 1}'), style: TypeScale.bricolage(16, weight: 700).copyWith(color: p.accentInk)),
                                      ),
                                    )
                                  : ArticleImage(
                                      articleId: byName[a['article']]!['id'] as int,
                                      name: a['article'] as String,
                                      category: byName[a['article']]!['category'] as String?,
                                      hasPhoto: byName[a['article']]!['hasPhoto'] == true,
                                      iconSize: 20,
                                    ),
                            ),
                          ),
                          const SizedBox(width: Space.s),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        a['article'] as String,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TypeScale.plex(14, weight: FontWeight.w600),
                                      ),
                                    ),
                                    Text(dt(a['amount'] as int), style: TypeScale.number.copyWith(fontSize: 13)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                ThresholdGauge(value: (a['amount'] as int) / max, height: 6, color: i == 0 ? Charts.main : Charts.series.first.withValues(alpha: 0.75)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Répartition des ventes de la semaine par catégorie d'article.
class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.top, required this.byName});

  final List<Json> top;
  final Map<String, Json> byName;

  @override
  Widget build(BuildContext context) {
    final by = <String, int>{};
    for (final a in top) {
      final cat = (byName[a['article']]?['category'] as String?)?.trim();
      final key = cat == null || cat.isEmpty ? tr('Sans catégorie') : cat;
      by[key] = (by[key] ?? 0) + (a['amount'] as int);
    }
    final entries = by.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
    final main = entries.take(5).toList();
    final rest = entries.skip(5).fold<int>(0, (s, e) => s + e.value);
    final total = entries.fold<int>(0, (s, e) => s + e.value);
    final colors = Charts.series;
    return BentoPanel(
      title: tr('Par catégorie'),
      icon: Symbols.donut_large_rounded,
      trailing: Text(tr('7 jours'), style: TypeScale.small),
      child: entries.isEmpty
          ? EmptyState(compact: true, art: EmptyArt.cup, title: tr('Pas encore de ventes à répartir'))
          : Center(
              child: DonutChart(
                size: 132,
                slices: [for (final (i, e) in main.indexed) Slice(e.key, e.value, colors[i % colors.length]), if (rest > 0) Slice(tr('Autres'), rest, Palette.current.borderStrong)],
                center: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(dtShort(total), style: TypeScale.bricolage(16, weight: 700)),
                    Text(tr('en tout'), style: TypeScale.small.copyWith(fontSize: 11)),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Banque et caisse : solde total, détail, courbe du solde sur 30 jours (reconstituée à partir des mouvements).
class _CashTile extends StatelessWidget {
  const _CashTile({required this.treasury, required this.onTap});

  final Json treasury;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final b = treasury['balances'] as Json;
    final total = b['total'] as int;
    final movements = (treasury['movements'] as List? ?? const []).cast<Json>();
    // Solde à la fin de chaque jour : solde d'aujourd'hui moins les mouvements arrivés après
    final now = DateTime.now();
    final oldest = movements.isEmpty ? null : movements.map((m) => m['date'] as String).reduce((a, c) => a.compareTo(c) < 0 ? a : c);
    final series = <double>[];
    String? since;
    for (var k = 29; k >= 0; k--) {
      final day = isoDate(now.subtract(Duration(days: k)));
      if (oldest == null || day.compareTo(oldest) < 0) continue;
      since ??= day;
      final after = movements.where((m) => (m['date'] as String).compareTo(day) > 0).fold<int>(0, (s, m) => s + (m['amount'] as int));
      series.add((total - after).toDouble());
    }
    final due = treasury['dueWithin30Days'] as int? ?? 0;
    return BentoPanel(
      title: tr('Banque et caisse'),
      icon: Symbols.account_balance_wallet_rounded,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CountUp(value: total, builder: (_, v) => Amount(v.round(), size: 30)),
          const SizedBox(height: 2),
          Text(tr('Caisse {0} · Banque {1}', [dt(b['cash'] as int), dt(b['bank'] as int)]), style: TypeScale.small),
          const SizedBox(height: Space.s),
          if (series.length > 1) ...[
            Semantics(
              label: tr('Évolution du solde depuis le {0}', [date(since)]),
              child: Sparkline(series, height: 54, color: Charts.series.first),
            ),
            const SizedBox(height: 4),
            Text(tr('Solde depuis le {0}', [date(since)]), style: TypeScale.small.copyWith(fontSize: 11)),
          ],
          if (due > 0) ...[
            const SizedBox(height: Space.xs),
            Row(
              children: [
                Icon(Symbols.event_upcoming_rounded, size: 16, color: p.warningInk),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(tr('{0} à payer sous 30 jours', [dt(due)]), style: TypeScale.plex(13, weight: FontWeight.w500)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Stock à surveiller : produits sous leur seuil, avec une jauge (le trait marque le seuil).
class _StockTile extends StatelessWidget {
  const _StockTile({required this.low, required this.onTap});

  final List<Product> low;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return BentoPanel(
      title: tr('Stock à surveiller'),
      icon: Symbols.inventory_2_rounded,
      trailing: low.isEmpty ? null : BentoCount(low.length),
      onTap: onTap,
      child: low.isEmpty
          ? BentoPositive(icon: Symbols.check_circle_rounded, title: tr('Stock suffisant'), text: tr('Aucun produit sous son seuil.'))
          : Column(
              children: [
                for (final s in low.take(4))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                s.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TypeScale.plex(14, weight: FontWeight.w600),
                              ),
                            ),
                            Text(
                              s.display,
                              style: TypeScale.plex(12, weight: FontWeight.w600).copyWith(color: p.terracottaInk),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        // Le seuil est au milieu de la jauge : la barre montre où en est le stock par rapport à lui
                        ThresholdGauge(value: s.minThreshold <= 0 ? 0 : s.quantity / (2 * s.minThreshold), threshold: 0.5, height: 7),
                      ],
                    ),
                  ),
                if (low.length > 4) Text(tr('+ {0} autres', [low.length - 4]), style: TypeScale.small),
              ],
            ),
    );
  }
}

/// Anti-fuite du mois : montant, fiabilité des comptages (anneau), état positif quand rien ne fuit.
class _LeakTile extends StatelessWidget {
  const _LeakTile({required this.leaks, required this.onTap});

  final Json? leaks;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final hero = leaks?['hero'] as Json?;
    if (hero == null) {
      return BentoPanel(
        title: tr('Anti-fuite'),
        icon: Symbols.shield_lock_rounded,
        onTap: onTap,
        child: BentoPositive(icon: Symbols.workspace_premium_rounded, title: tr('Disponible dans la formule {0}', ['Pro']), text: tr('Repérez le stock et l\'argent qui manquent.')),
      );
    }
    final total = hero['total'] as int;
    final score = ((leaks?['reliability'] as Json?)?['score'] as num? ?? 0).toDouble();
    final top = (leaks?['top'] as List? ?? const []).cast<Json>();
    return BentoPanel(
      title: tr('Anti-fuite · ce mois'),
      icon: Symbols.shield_rounded,
      onTap: onTap,
      child: total <= 0 && hero['stockMeasured'] == false
          ? BentoPositive(
              icon: Symbols.inventory_rounded,
              title: tr('Stock pas encore compté'),
              text: tr('Sans comptage du stock, la fuite n\'est pas mesurée. Faites un comptage complet pour la voir.'),
            )
          : total <= 0
          ? BentoPositive(icon: Symbols.verified_rounded, title: tr('Aucune fuite ce mois'), text: tr('Stock et caisse tombent juste. Bravo à l\'équipe.'))
          : Row(
              children: [
                GoalRing(
                  value: score / 100,
                  size: 86,
                  stroke: 8,
                  color: score >= 70 ? p.success : (score >= 40 ? p.accent : p.terracotta),
                  semantics: tr('Fiabilité des comptages : {0} sur 100', [score.round()]),
                  center: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(ltr('${score.round()}'), style: TypeScale.bricolage(20, weight: 700)),
                      Text(tr('fiable'), style: TypeScale.small.copyWith(fontSize: 10)),
                    ],
                  ),
                ),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Amount(total, size: 24, color: p.terracottaInk),
                      Text(tr('Stock {0} · Caisse {1}', [dt(hero['stock'] as int), dt(hero['money'] as int)]), style: TypeScale.small),
                      for (final t in top.take(2)) Text('${t['product']} · ${dt(t['gapValue'] as int)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TypeScale.plex(12)),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

/// Équipe du jour : qui travaille, à quelle heure, et s'il a pointé.
class _TeamTile extends StatelessWidget {
  const _TeamTile({required this.shifts, required this.onTap});

  final List<Json> shifts;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final sorted = [...shifts]..sort((a, b) => (a['start'] as String).compareTo(b['start'] as String));
    return BentoPanel(
      title: tr('Équipe du jour'),
      icon: Symbols.groups_rounded,
      trailing: sorted.isEmpty ? null : BentoCount(sorted.length),
      onTap: onTap,
      child: sorted.isEmpty
          ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Personne au planning aujourd\'hui'))
          : Column(
              children: [
                for (final s in sorted.take(5))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 15,
                          backgroundColor: p.primarySoft,
                          child: Text(
                            (s['employee'] as String? ?? '?').characters.first.toUpperCase(),
                            style: TypeScale.plex(12, weight: FontWeight.w700).copyWith(color: p.isDark ? p.ink : p.primary),
                          ),
                        ),
                        const SizedBox(width: Space.xs),
                        Expanded(
                          child: Text(
                            s['employee'] as String? ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TypeScale.plex(14, weight: FontWeight.w500),
                          ),
                        ),
                        Text(ltr('${s['start']}–${s['end']}'), style: TypeScale.plex(12).copyWith(color: p.inkMuted)),
                        const SizedBox(width: Space.xs),
                        _Presence(shift: s),
                      ],
                    ),
                  ),
                if (sorted.length > 5) Text(tr('+ {0} autres', [sorted.length - 5]), style: TypeScale.small),
              ],
            ),
    );
  }
}

class _Presence extends StatelessWidget {
  const _Presence({required this.shift});

  final Json shift;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final late = (shift['lateMinutes'] as int? ?? 0) > 0;
    final (Color c, String label) = switch (shift['attendance']) {
      'absent' => (p.danger, tr('Absent')),
      _ when shift['clockIn'] != null => (late ? p.warning : p.success, late ? tr('En retard') : tr('Arrivé')),
      'present' => (p.success, tr('Présent')),
      _ => (p.borderStrong, tr('Pas encore pointé')),
    };
    return Tooltip(
      message: label,
      child: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
      ),
    );
  }
}

/// « En une phrase » : ce que disent les chiffres, sans jargon.
class _InsightTile extends StatelessWidget {
  const _InsightTile({required this.lines, required this.onTap});

  final List<String> lines;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => BentoPanel(
    title: tr('En une phrase'),
    icon: Symbols.lightbulb_rounded,
    child: lines.isEmpty
        ? EmptyState(compact: true, art: EmptyArt.cup, title: tr('Les analyses arrivent avec quelques jours de ventes'))
        : Column(
            children: [
              for (final (i, text) in lines.indexed)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : Space.xs),
                  child: _Insight(text: text, onTap: onTap),
                ),
            ],
          ),
  );
}

/// Fil de la journée : arrivées prévues, premier et dernier ticket, clôtures, avec un repère « maintenant ».
class _TimelineTile extends StatelessWidget {
  const _TimelineTile({required this.shifts, required this.closures, required this.tickets, required this.now});

  final List<Json> shifts;
  final List<Json> closures;
  final List<Json> tickets;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    String hm(DateTime d) => ltr('${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}');
    final events = <(String, IconData, Color, String)>[
      for (final s in shifts) (s['start'] as String, Symbols.badge_rounded, p.primary, tr('{0} commence ({1})', [s['employee'], s['post'] ?? tr('service')])),
      if (tickets.isNotEmpty)
        ...() {
          final times = tickets.map((t) => DateTime.parse(t['createdAt'] as String).toLocal()).toList()..sort();
          return [
            (hm(times.first), Symbols.receipt_rounded, p.accentInk, tr('Premier ticket de la journée')),
            if (times.length > 1) (hm(times.last), Symbols.receipt_rounded, p.accentInk, tr('Dernier ticket ({0} en tout)', [times.length])),
          ];
        }(),
      for (final c in closures)
        (
          c['createdAt'] == null ? '—' : hm(DateTime.parse(c['createdAt'] as String).toLocal()),
          c['status'] == 'validated' ? Symbols.task_alt_rounded : Symbols.pending_rounded,
          c['status'] == 'validated' ? p.success : p.warningInk,
          c['status'] == 'validated'
              ? tr('Clôture {0} validée · {1}', [c['register'], dt((c['totalCollected'] as int? ?? 0) - (c['partnerDiscount'] as int? ?? 0))])
              : tr('Clôture {0} à vérifier', [c['register']]),
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final nowHm = hm(now);
    final insertAt = events.indexWhere((e) => e.$1.compareTo(nowHm) > 0);
    return BentoPanel(
      title: tr('Fil de la journée'),
      icon: Symbols.timeline_rounded,
      child: events.isEmpty
          ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('La journée n\'a pas encore commencé'), message: tr('Le planning, les tickets et les clôtures s\'afficheront ici.'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, e) in events.indexed) ...[
                  if (i == insertAt) _NowMark(time: nowHm),
                  _Event(time: e.$1, icon: e.$2, color: e.$3, text: e.$4, last: i == events.length - 1 && insertAt != -1 ? false : i == events.length - 1, past: e.$1.compareTo(nowHm) <= 0),
                ],
                if (insertAt == -1) _NowMark(time: nowHm),
              ],
            ),
    );
  }
}

class _Event extends StatelessWidget {
  const _Event({required this.time, required this.icon, required this.color, required this.text, required this.last, required this.past});

  final String time;
  final IconData icon;
  final Color color;
  final String text;
  final bool last;
  final bool past;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 46,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                time,
                style: TypeScale.plex(12, weight: FontWeight.w600).copyWith(color: past ? p.inkSecondary : p.inkMuted),
              ),
            ),
          ),
          SizedBox(
            width: 28,
            child: Column(
              children: [
                const SizedBox(height: 6),
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: past ? 0.16 : 0.07),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 14, color: past ? color : color.withValues(alpha: 0.5)),
                ),
                if (!last) Expanded(child: Container(width: 2, color: p.border)),
              ],
            ),
          ),
          const SizedBox(width: Space.xs),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                text,
                style: TypeScale.plex(14, weight: FontWeight.w500).copyWith(color: past ? p.ink : p.inkSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NowMark extends StatelessWidget {
  const _NowMark({required this.time});

  final String time;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 46,
            child: Text(
              time,
              style: TypeScale.plex(12, weight: FontWeight.w700).copyWith(color: p.terracottaInk),
            ),
          ),
          Container(
            width: 10,
            height: 10,
            margin: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(color: p.terracotta, shape: BoxShape.circle),
          ),
          Expanded(child: Container(height: 1.5, color: p.terracotta.withValues(alpha: 0.6))),
          const SizedBox(width: Space.xs),
          Text(
            tr('maintenant'),
            style: TypeScale.plex(11, weight: FontWeight.w600).copyWith(color: p.terracottaInk),
          ),
        ],
      ),
    );
  }
}

/// Ordre et blocs masqués de l'accueil, gardés sur l'appareil.
class DashboardLayout {
  const DashboardLayout(this.order, this.hidden);

  final List<String> order;
  final Set<String> hidden;

  static const all = ['decisions', 'sales', 'heatmap', 'articles', 'categories', 'cash', 'stock', 'leak', 'team', 'insights', 'timeline', 'dues'];
  static const _key = 'dashboard.layout.v2';
  static final current = ValueNotifier<DashboardLayout>(const DashboardLayout(all, {}));
  static bool _loaded = false;

  static String label(String id) => switch (id) {
    'sales' => tr('Ventes'),
    'heatmap' => tr('Vos jours forts'),
    'articles' => tr('Meilleurs articles'),
    'categories' => tr('Par catégorie'),
    'cash' => tr('Banque et caisse'),
    'stock' => tr('Stock à surveiller'),
    'leak' => tr('Anti-fuite'),
    'team' => tr('Équipe du jour'),
    'insights' => tr('En une phrase'),
    'decisions' => tr('Que faire cette semaine'),
    'timeline' => tr('Fil de la journée'),
    'dues' => tr('À payer sous 3 jours'),
    _ => id,
  };

  static IconData icon(String id) => switch (id) {
    'sales' => Symbols.trending_up_rounded,
    'heatmap' => Symbols.grid_view_rounded,
    'articles' => Symbols.local_cafe_rounded,
    'categories' => Symbols.donut_large_rounded,
    'cash' => Symbols.account_balance_wallet_rounded,
    'stock' => Symbols.inventory_2_rounded,
    'leak' => Symbols.shield_rounded,
    'team' => Symbols.groups_rounded,
    'insights' => Symbols.lightbulb_rounded,
    'decisions' => Symbols.task_alt_rounded,
    'timeline' => Symbols.timeline_rounded,
    'dues' => Symbols.event_upcoming_rounded,
    _ => Symbols.widgets_rounded,
  };

  /// Blocs visibles, dans l'ordre choisi.
  List<String> get visible => order.where((id) => !hidden.contains(id)).toList();

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_key);
    if (saved == null) return;
    final order = saved.map((s) => s.replaceFirst('-', '')).where(all.contains).toList();
    // « Que faire cette semaine » se place en tête ; un autre bloc ajouté dans une version plus récente, à la fin
    if (!order.contains('decisions')) order.insert(0, 'decisions');
    order.addAll(all.where((id) => !order.contains(id)));
    current.value = DashboardLayout(order, {
      for (final s in saved)
        if (s.startsWith('-')) s.substring(1),
    });
  }

  static Future<void> save(DashboardLayout layout) async {
    current.value = layout;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [for (final id in layout.order) layout.hidden.contains(id) ? '-$id' : id]);
  }
}

/// Glisser-déposer les blocs de l'accueil, et masquer ceux qui ne servent pas.
Future<void> showDashboardArranger(BuildContext context, Set<String> available) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (context) => _Arranger(available: available),
);

class _Arranger extends StatefulWidget {
  const _Arranger({required this.available});

  final Set<String> available;

  @override
  State<_Arranger> createState() => _ArrangerState();
}

class _ArrangerState extends State<_Arranger> {
  late List<String> _order = DashboardLayout.current.value.order.where(widget.available.contains).toList();
  late final Set<String> _hidden = {...DashboardLayout.current.value.hidden};

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Personnaliser l\'accueil'), style: AppText.h2),
          const SizedBox(height: 4),
          Text(tr('Faites glisser un bloc avec la poignée pour changer sa place. Décochez ceux que vous ne voulez pas voir.'), style: TypeScale.small),
          const SizedBox(height: Space.s),
          Flexible(
            child: ReorderableListView(
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              onReorderItem: (from, to) => setState(() => _order.insert(to, _order.removeAt(from))),
              children: [
                for (final (i, id) in _order.indexed)
                  Card(
                    key: ValueKey(id),
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: ReorderableDragStartListener(index: i, child: const Icon(Symbols.drag_indicator_rounded)),
                      title: Text(
                        DashboardLayout.label(id),
                        style: TypeScale.plex(15, weight: FontWeight.w600).copyWith(color: _hidden.contains(id) ? AppColors.muted : null),
                      ),
                      subtitle: Text(_hidden.contains(id) ? tr('Masqué') : tr('Position {0}', [i + 1]), style: TypeScale.small),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(DashboardLayout.icon(id), color: AppColors.muted),
                          Checkbox(value: !_hidden.contains(id), onChanged: (v) => setState(() => v == true ? _hidden.remove(id) : _hidden.add(id))),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Space.s),
          Row(
            children: [
              TextButton(
                onPressed: () => setState(() {
                  _order = DashboardLayout.all.where(widget.available.contains).toList();
                  _hidden.clear();
                }),
                child: Text(tr('Ordre par défaut')),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () async {
                  final rest = DashboardLayout.current.value.order.where((id) => !_order.contains(id));
                  await DashboardLayout.save(DashboardLayout([..._order, ...rest], _hidden));
                  if (context.mounted) Navigator.pop(context);
                },
                icon: const Icon(Symbols.check_rounded),
                label: Text(tr('Enregistrer')),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Une à trois phrases qui expliquent les chiffres de la semaine.
List<String> _insights({required List<Json> top, required List<Json> byDay, required double? change, required List<Product> lowStock, required String today}) {
  final out = <String>[];
  final total = top.fold<int>(0, (s, a) => s + (a['amount'] as int));
  if (top.isNotEmpty && total > 0) {
    final best = top.reduce((a, b) => (a['amount'] as int) >= (b['amount'] as int) ? a : b);
    out.add(tr('{0} représente {1} des ventes cette semaine.', [best['article'], percent(100 * (best['amount'] as int) / total)]));
  }
  if (change != null && change.abs() >= 5) {
    out.add(
      change > 0
          ? tr('Vos ventes sont en hausse de {0} par rapport à la semaine précédente.', [percent(change)])
          : tr('Vos ventes sont en baisse de {0} par rapport à la semaine précédente.', [percent(-change)]),
    );
  }
  final active = byDay.where((d) => (d['revenue'] as int) > 0).toList();
  if (active.length >= 3) {
    final best = active.reduce((a, b) => (a['revenue'] as int) >= (b['revenue'] as int) ? a : b);
    out.add(tr('Meilleure journée de la semaine : {0}, avec {1}.', [date(best['date'] as String, weekday: true), dt(best['revenue'] as int)]));
  }
  if (lowStock.isNotEmpty && out.length < 3) {
    out.add(
      lowStock.length == 1
          ? tr('{0} est passé sous son seuil : pensez à le commander.', [lowStock.first.name])
          : tr('{0} produits sont sous leur seuil, dont {1}.', [lowStock.length, lowStock.first.name]),
    );
  }
  return out.take(3).toList();
}

/// Carte d'analyse : une phrase, une étincelle, fond safran doux.
class _Insight extends StatelessWidget {
  const _Insight({required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Material(
      color: p.accentSoft,
      borderRadius: BorderRadius.circular(Radii.card - 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.card - 4),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Space.s),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Symbols.auto_awesome_rounded, size: 20, color: p.accentInk),
              const SizedBox(width: Space.xs),
              Expanded(
                child: Text(
                  text,
                  style: TypeScale.plex(14, weight: FontWeight.w500).copyWith(color: p.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Une ligne de « À faire maintenant » : pastille colorée, la tâche, une flèche.
class _Todo extends StatelessWidget {
  const _Todo({required this.icon, required this.color, required this.text, required this.onTap});

  final IconData icon;
  final Color color;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.field),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.12), shape: BoxShape.circle),
              child: Icon(icon, size: 20, color: color),
            ),
            const SizedBox(width: Space.s),
            Expanded(
              child: Text(
                text,
                style: TypeScale.plex(15, weight: FontWeight.w500).copyWith(color: p.ink),
              ),
            ),
            Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, size: 20, color: p.inkMuted),
          ],
        ),
      ),
    );
  }
}

/// Ligne de liste : libellé, détail, montant aligné à droite.
class _Line extends StatelessWidget {
  const _Line({required this.label, required this.sub, required this.amount, this.onTap});

  final String label;
  final String sub;
  final int amount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(Radii.field),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TypeScale.plex(15, weight: FontWeight.w500),
                ),
                Text(sub, style: TypeScale.small),
              ],
            ),
          ),
          const SizedBox(width: Space.s),
          Amount(amount, size: 17),
        ],
      ),
    ),
  );
}

/// Grille simple à colonnes égales (raccourcis).
class _Grid extends StatelessWidget {
  const _Grid({required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < columns; j++) ...[if (j > 0) const SizedBox(width: Space.s), Expanded(child: i + j < children.length ? children[i + j] : const SizedBox())],
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final (i, r) in rows.indexed) ...[if (i > 0) const SizedBox(height: Space.s), r],
      ],
    );
  }
}
