import 'dart:async';
import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/band.dart';
import '../ui/bento.dart' show EqualRow;
import '../ui/charts.dart';
import '../ui/paper.dart';
import '../ui/pieces.dart';
import '../ui/trend.dart';
import '../ui/widgets.dart';
import 'dashboard_figures.dart';
import 'day_screen.dart';
import 'documents_screen.dart';
import 'finish_day_screen.dart';
import 'getting_started.dart';
import 'home_shell.dart';
import 'hr_screen.dart';
import 'leak_screen.dart';
import 'month_board.dart';
import 'orders_screen.dart';
import 'payroll_campaign.dart';
import 'purchase_order_screen.dart';
import 'reservations_screen.dart';
import 'service_kit.dart';
import 'staff_screen.dart';
import 'subscription_screen.dart';
import 'suppliers_screen.dart';
import 'table_service.dart';
import 'treasury_screen.dart';

/// « Bonjour, Sami » le matin, « Bonsoir » dès 18 h et avant 5 h (cafés ouverts tard, Ramadan).
String greeting(Me? me) {
  final first = (me?.displayName ?? '').replaceAll(RegExp(r'\(.*?\)'), '').trim().split(RegExp(r'\s+')).first;
  final h = DateTime.now().hour;
  final evening = h < 5 || h >= 18;
  if (first.isEmpty) return evening ? tr('Bonsoir') : (h < 12 ? tr('Bonjour') : tr('Bon après-midi'));
  return evening ? tr('Bonsoir, {0}', [first]) : (h < 12 ? tr('Bonjour, {0}', [first]) : tr('Bon après-midi, {0}', [first]));
}

/// Sur téléphone, seulement le jour : l'établissement est déjà écrit dans le menu.
String homeSub(BuildContext context, Me? me) {
  final today = isoDate(businessToday());
  if (MediaQuery.sizeOf(context).width < Breakpoints.tablet) return date(today, weekday: true);
  return [if (me?.cafe != null) me!.cafe, date(today, long: true, weekday: true)].join(' · ');
}

/// Accueil : les ventes du jour, ce qui reste à faire ce soir, les achats à traiter et l'argent.
/// Les autres chiffres sont plus bas, sous « Plus de chiffres », avec leur réglage.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DayView? _day;
  bool _loaded = false;

  /// Ventes par jour des 30 derniers jours
  Map<String, int>? _sales;
  int _toVerify = 0;
  Json _alerts = const {};
  Json? _totals;
  Json? _treasury;

  /// Marges et charges du mois (combien il a rapporté), bilan du mois, objectif du mois ; nuls tant qu'on ne les sait pas.
  Json? _profit;
  Json? _monthReport;
  Json? _monthGoal;
  List<Json> _orders = const [];
  bool _confetti = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  /// D'abord les derniers chiffres gardés sur l'appareil, puis ceux du serveur.
  Future<void> _open() async {
    final fresh = _load();
    await Api.saved(() => _load(saved: true));
    await fresh;
  }

  bool _fresh = false;

  Future<void> _load({bool saved = false}) async {
    final session = SessionScope.of(context);
    final api = session.api;
    final me = session.me;
    final now = DateTime.now();
    Future<T?> soft<T>(Future<T> f) async {
      try {
        return await f;
      } catch (_) {
        return null;
      }
    }

    Future<Object?> get(String path, [Map<String, String>? q]) => soft<Object?>(api.get(path, q));
    final day = soft(loadDay(context));
    final r = await Future.wait<Object?>([
      get('/api/dashboard', {'from': isoDate(now.subtract(const Duration(days: 30))), 'to': isoDate(now)}),
      get('/api/alerts'),
      get('/api/documents/totals'),
      if ((me?.isOwner ?? true) && (me?.has('treasury') ?? true)) get('/api/treasury') else Future<Object?>.value(),
      if (me?.has('express_order') ?? false) get('/api/orders', {'status': 'today'}) else Future<Object?>.value(),
      if ((me?.canSeeMoney ?? false) && (me?.shows('analytics') ?? false)) get('/api/reports/profit', {'month': currentMonth()}) else Future<Object?>.value(),
      if (me?.canSeeMoney ?? false) get('/api/reports/month', {'month': currentMonth()}) else Future<Object?>.value(),
      if ((me?.canSeeMoney ?? false) && (me?.has('analytics') ?? false)) get('/api/analytics/levers') else Future<Object?>.value(),
    ]);
    final d = await day;
    if (!mounted) return;
    final board = r[0] as Json?;
    // Rien de gardé pour ce compte et ce jour, ou le serveur a déjà répondu
    if (saved && (_fresh || board == null || d == null)) return;
    if (!saved) _fresh = true;
    setState(() {
      _loaded = true;
      _day = d;
      _sales = board == null ? null : {for (final x in (board['revenueByDay'] as List).cast<Json>()) x['date'] as String: x['revenue'] as int};
      _toVerify = board?['revenueToVerifyToday'] as int? ?? 0;
      _alerts = r[1] as Json? ?? const {};
      _totals = r[2] as Json?;
      _treasury = r[3] as Json?;
      _profit = r[5] as Json?;
      _monthReport = r[6] as Json?;
      _monthGoal = ((r[7] as Json?)?['levers'] as List? ?? const []).cast<Json>().where((l) => l['kind'] == 'month').firstOrNull?['figures'] as Json?;
      _orders = (r[4] as List? ?? const []).cast<Json>();
    });
    if (!saved) unawaited(_celebrate());
  }

  String get _today => isoDate(businessToday());
  int? get _sold => _sales == null ? null : _sales![_today] ?? 0;
  int? _back(int days) => _sales?[isoDate(businessToday().subtract(Duration(days: days)))];

  /// Objectif du jour : moyenne des 4 mêmes jours de semaine précédents qui ont des ventes validées.
  int? get _goal {
    final past = [for (var k = 1; k <= 4; k++) _back(7 * k) ?? 0].where((v) => v > 0).toList();
    return past.isEmpty ? null : past.reduce((a, b) => a + b) ~/ past.length;
  }

  int? get _percent => _goal == null || _sold == null ? null : (_sold! / _goal! * 100).round();

  /// Confettis une seule fois par jour, quand l'objectif du jour est atteint.
  Future<void> _celebrate() async {
    if ((_percent ?? 0) < 100 || !mounted || Motion.reduced(context)) return;
    final prefs = await SharedPreferences.getInstance();
    final key = 'dashboard.goal.$_today';
    if (prefs.getBool(key) ?? false) return;
    await prefs.setBool(key, true);
    if (mounted) setState(() => _confetti = true);
  }

  Future<void> _push(Widget screen) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen)).then((_) => _load());

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final width = MediaQuery.sizeOf(context).width;
    final page = BandPage(
      home: true,
      title: greeting(me),
      sub: homeSub(context, me),
      actions: _actions(me),
      onRefresh: _load,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [const SubscriptionBanner(), if (me?.isOwner ?? false) const GettingStartedCard(), if (!_loaded) const PageSkeleton() else _main(me, width)],
        ),
        if (_loaded)
          _figures(
            width,
            (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Paie à clôturer et déclarations du mois : le propriétaire qui gère la paie
                if ((me?.isOwner ?? false) && (me?.has('payroll') ?? false)) ...[const HrAlertsCard(cafeOnly: true), const SizedBox(height: Space.m)],
                const DashboardFigures(),
              ],
            ),
          ),
      ],
    );
    if (!_confetti) return page;
    return Stack(
      children: [
        page,
        Positioned.fill(child: _Confetti(onDone: () => setState(() => _confetti = false))),
      ],
    );
  }

  /// Les graphiques : affichés d'office dès la tablette, repliés sur téléphone.
  Widget _figures(double width, WidgetBuilder builder) => width < Breakpoints.tablet ? Fold(title: tr('Plus de chiffres'), builder: builder) : Builder(builder: builder);

  /// Les chiffres du jour en une rangée de cartes (tablette et ordinateur).
  Widget _kpis(Me? me) {
    final d = _day;
    final week = [for (var k = 0; k < 7; k++) _back(k) ?? 0].fold(0, (a, b) => a + b);
    final money = me?.canSeeMoney ?? true;
    final bank = (_treasury?['balances'] as Json?)?['bank'] as int?;
    final (String drawer, int? cash) = d != null && d.closed && d.kept != null
        ? (tr('Laissé pour demain'), d.kept)
        : d?.counted != null
        ? (tr('Compté dans le tiroir'), d!.counted)
        : (tr('Attendu dans le tiroir'), d?.expected);
    String value(int? v) => v == null ? '–' : dt(v);
    return KpiStrip(
      bottom: 0,
      items: [
        Kpi(
          icon: Symbols.payments_rounded,
          label: tr('Ventes du jour'),
          value: value(_sold),
          note: _toVerify > 0 ? tr('+ {0} à vérifier', [dt(_toVerify)]) : '${tr('Hier')} ${value(_sales == null ? null : _back(1) ?? 0)}',
          onTap: () => HomeShell.open(context, 'day'),
          child: _goalBar(),
        ),
        Kpi(icon: Symbols.calendar_month_rounded, label: tr('7 jours'), value: value(_sales == null ? null : week), note: d == null ? null : '${tr('Aujourd\'hui')} : ${articles(d.items)}'),
        if (money) Kpi(icon: Symbols.point_of_sale_rounded, label: drawer, value: value(cash)),
        if (money && (me?.isOwner ?? true) && (me?.has('treasury') ?? true))
          Kpi(icon: Symbols.account_balance_rounded, label: tr('Banque'), value: value(bank), onTap: () => openFeature(context, 'treasury', const TreasuryScreen())),
      ],
    );
  }

  List<BandAction> _actions(Me? me) {
    final closed = _day?.closed ?? false;
    final restaurant = me?.businessType == 'restaurant';
    return [
      if (closed)
        BandAction(icon: Symbols.today_rounded, label: tr('Voir la journée'), sub: tr('Clôturée'), primary: true, onTap: () => HomeShell.open(context, 'day'))
      else
        BandAction(
          icon: Symbols.bedtime_rounded,
          label: tr('Clôturer la journée'),
          guideId: 'home.close',
          sub: _day != null && _day!.missing.isEmpty ? tr('Tout est prêt') : tr('Ventes, restes et tiroir'),
          primary: true,
          onTap: () => HomeShell.open(context, 'finish'),
        ),
      // Établissement qui a sa propre caisse : compter, puis photographier le ticket final
      if (me?.salesMode == 'ticket' && !closed) ...[
        BandAction(icon: Symbols.checklist_rounded, label: tr('Compter les ventes'), onTap: () => HomeShell.open(context, 'count')),
        BandAction(icon: Symbols.photo_camera_rounded, label: tr('Photographier le ticket'), onTap: () => HomeShell.open(context, 'closure')),
      ],
      if (me?.shows('register') ?? false) BandAction(icon: Symbols.point_of_sale_rounded, label: tr('Caisse'), onTap: () => HomeShell.open(context, 'till')),
      if (me?.shows('express_order') ?? false)
        if (restaurant)
          BandAction(icon: Symbols.skillet_rounded, label: trade['stations'], onTap: () => HomeShell.open(context, 'kitchen'))
        else
          BandAction(icon: Symbols.room_service_rounded, label: tr('Commandes des tables'), onTap: () => HomeShell.open(context, 'orders')),
      if (closed)
        BandAction(icon: Symbols.bedtime_rounded, label: tr('Clôture'), guideId: 'home.close', onTap: () => HomeShell.open(context, 'finish'))
      else
        BandAction(icon: Symbols.today_rounded, label: tr('Suivi'), onTap: () => HomeShell.open(context, 'day')),
      if ((me?.has('purchase_order') ?? true) && me?.salesMode != 'ticket') BandAction(icon: Symbols.shopping_cart_rounded, label: tr('Commander du stock'), onTap: () => HomeShell.open(context, 'purchase_order')),
    ];
  }

  /// Où en est l'objectif du jour, sous les ventes du jour.
  Widget? _goalBar() => _percent == null
      ? null
      : Semantics(
          label: '${tr('Objectif du jour')} : $_percent %',
          excludeSemantics: true,
          child: Row(
            children: [
              Expanded(child: LevelGauge(value: _percent! / 100, color: Palette.yellow, height: 6)),
              const SizedBox(width: Space.xs),
              Text('${ltr('$_percent %')} ${tr('objectif')}', style: TypeScale.small),
            ],
          ),
        );

  /// L'objectif et les ventes du mois comme les analyses les comptent.
  int? _monthSales(String month) => (_monthGoal?['monthToDate'] as num?)?.toInt() ?? _sales?.entries.where((e) => e.key.startsWith(month)).fold<int>(0, (t, e) => t + e.value);

  /// Le propriétaire voit d'abord ce que le mois a rapporté, puis ce qui attend, puis la journée.
  Widget _main(Me? me, double width) {
    final desktop = width >= Breakpoints.desktop;
    final phone = width < Breakpoints.tablet;
    final gap = desktop ? 16.0 : 12.0;
    final failed = _sales == null || _day == null;
    Widget stack(List<Widget> all) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, w) in all.indexed) ...[if (i > 0) SizedBox(height: gap), w],
      ],
    );
    Widget side(List<(int, Widget)> all) => all.length == 1
        ? all.first.$2
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, (flex, w)) in all.indexed) ...[if (i > 0) SizedBox(width: gap), Expanded(flex: flex, child: w)],
            ],
          );
    final busy = BusyTable.of([..._orders]);
    final money = me?.canSeeMoney ?? true;
    final month = currentMonth();
    final result = (_profit?['month'] as Json?)?['result'] as int?;
    final openDays = (_profit?['month'] as Json?)?['openDays'] as int?;
    void open(String id) => HomeShell.open(context, id);
    final tiles = money
        ? monthKpis(
            month: month,
            sales: _monthSales(month),
            openDays: openDays,
            monthReport: _monthReport,
            wages: me?.has('payroll') ?? false,
            vat: me?.has('accounting') ?? false,
            owed: _totals?['unpaid'] as int?,
            late: _totals?['overdueCount'] as int? ?? 0,
            open: open,
            onSuppliers: () => _push(const SuppliersScreen()),
          )
        : const <Kpi>[];
    final gain = result == null ? null : GainCard(report: _profit!, month: month, onTap: () => open('analytics_profit'));
    final share = result == null ? null : MoneyShare(report: _profit!, onTap: () => open('analytics_profit'));
    final top = _profit == null || TopEarners.of(_profit!, 1).isEmpty ? null : TopEarners(report: _profit!);
    final goal = _monthGoal == null ? null : MonthGoal(figures: _monthGoal!, onTap: () => open('analytics_report'));
    final todo = _todo(me, busy);
    final day = [
      if (me?.businessType == 'restaurant' && (me?.has('express_order') ?? false) && !failed) TablesCard(busy, onTable: (t) => _push(OrdersScreen(table: t?.id))),
      _tasks(),
    ];
    final cash = _money(me);
    final error = failed ? FailNote(tr('Les chiffres du jour ne se chargent pas.'), onRetry: _load) : null;
    if (phone) return stack([?error, ?gain, if (tiles.isNotEmpty) KpiStrip(bottom: 0, items: tiles), ?todo, _salesCard(), ...day, ?cash, ?share, ?top, ?goal]);
    final three = desktop && [todo, top, goal].nonNulls.length == 3;
    return stack([
      ?error,
      if (tiles.isNotEmpty) KpiStrip(bottom: 0, items: tiles),
      if (gain != null) desktop ? EqualRow(columns: 5, gap: gap, spans: const [3, 2], children: [gain, share!]) : gain,
      if (three) EqualRow(columns: 12, gap: gap, spans: const [4, 5, 3], children: [todo!, top!, goal!]) else ...[?todo, if (top != null || goal != null) side([if (top != null) (100, top), if (goal != null) (100, goal)])],
      if (gain != null && !desktop) share!,
      Padding(
        padding: const EdgeInsets.only(top: Space.xs),
        child: Semantics(header: true, child: Text(tr('Aujourd\'hui'), style: Txt.h2)),
      ),
      DayRibbon(orders: [for (final o in _orders) ?DateTime.tryParse('${o['createdAt']}')?.toLocal()]),
      _kpis(me),
      side([(desktop ? 150 : 125, stack(day)), (100, _weekCard())]),
    ]);
  }

  EdgeInsets get _pad => EdgeInsets.all(MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? 20 : Space.m);

  // ---- Ventes du jour

  void _yesterday() => _push(DayScreen(initialDay: isoDate(businessToday().subtract(const Duration(days: 1)))));

  /// Les 7 derniers jours en barres, à côté des chiffres du jour (tablette et ordinateur).
  Widget _weekCard() {
    final days = [for (var k = 6; k >= 0; k--) businessToday().subtract(Duration(days: k))];
    final names = shortDays();
    return Panel(
      padding: _pad,
      title: tr('Ventes des 7 derniers jours'),
      children: [
        if (_sales == null)
          Text('–', style: Txt.muted)
        else
          BarChart(
            values: [for (var k = 6; k >= 0; k--) (_back(k) ?? 0).toDouble()],
            labels: [for (final d in days) names[d.weekday - 1]],
            tips: [for (final d in days) date(isoDate(d), weekday: true)],
            highlight: 6,
            height: 168,
          ),
      ],
    );
  }

  /// Le chiffre du jour, et la semaine : aujourd'hui en jaune.
  Widget _salesCard() {
    final p = Palette.current;
    final waiting = _day == null || _day!.closed ? const <Json>[] : _day!.salesServices.where((s) => s['done'] != true);
    final days = [for (var k = 6; k >= 0; k--) _back(k) ?? 0];
    final names = shortDays();
    final small = Txt.muted;
    final counted = _day == null
        ? null
        : [
            articles(_day!.items),
            for (final s in waiting) tr('{0} à compter', [trServer(s['label'] as String).toLowerCase()]),
          ].join(' · ');
    return CardBox(
      padding: _pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Ventes du jour'), style: Txt.h2),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(_sold == null ? '–' : dt(_sold), style: Txt.big),
                ),
              ),
              const SizedBox(width: 10),
              Semantics(
                button: true,
                child: InkWell(
                  onTap: _yesterday,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text('${tr('Hier')} ${_sales == null ? '–' : dt(_back(1) ?? 0)}', style: small),
                  ),
                ),
              ),
            ],
          ),
          if (counted != null) Text(counted, style: small),
          if (_toVerify > 0) Text(tr('+ {0} à vérifier', [dt(_toVerify)]), style: Txt.muted.copyWith(color: p.warningInk)),
          if (_goalBar() case final bar?) Padding(padding: const EdgeInsets.only(top: 10), child: bar),
          const SizedBox(height: 14),
          if (_sales != null)
            BarChart(
              values: [for (final v in days) v.toDouble()],
              labels: [for (var i = 0; i < 7; i++) names[businessToday().subtract(Duration(days: 6 - i)).weekday - 1]],
              tips: [for (var i = 0; i < 7; i++) date(isoDate(businessToday().subtract(Duration(days: 6 - i))), weekday: true)],
              highlight: 6,
              height: 104,
            ),
        ],
      ),
    );
  }

  // ---- À faire ce soir

  Widget _tasks() {
    final d = _day;
    final h = DateTime.now().hour;
    final evening = h >= 16 || h < 5;
    final steps = d?.steps ?? const <DayStep>[];
    final left = d?.missing.length ?? 0;
    final done = steps.length - left;
    final next = d?.next;
    final String title;
    String? note;
    if (d == null) {
      title = evening ? tr('Ce soir') : tr('Aujourd\'hui');
    } else if (d.closed) {
      title = tr('Journée clôturée');
      note = tr('à {0}', [d.closedAt]);
    } else if (left == 0) {
      title = tr('Prêt à clôturer');
    } else {
      title = evening ? tr('À faire ce soir') : tr('À faire aujourd\'hui');
      note = done == 1 ? tr('1 faite sur {0}', [steps.length]) : tr('{0} faites sur {1}', [done, steps.length]);
    }
    return Panel(
      padding: _pad,
      title: title,
      trailing: note == null ? null : Text(note, style: Txt.muted),
      children: [
        if (d == null)
          Text('–', style: Txt.muted)
        else
          Lines(
            children: [for (final s in steps) TaskRow(step: s, next: s == next, onTap: () => openStep(context, d, s).then((_) => _load()))],
          ),
      ],
    );
  }

  // ---- À traiter

  /// Tout ce qui attend quelqu'un : achats et stock, salle, équipe, réservations, fuites.
  Widget? _todo(Me? me, List<BusyTable> busy) {
    final rows = [..._buying(me), ..._others(me, busy)];
    return rows.isEmpty
        ? null
        : Panel(
            title: tr('À traiter'),
            padding: _pad,
            gap: 4,
            children: [Lines(children: [for (final (i, r) in rows.indexed) HueScope(index: i + 1, child: r)])],
          );
  }

  List<_Row> _buying(Me? me) {
    final low = ((_alerts['lowStock'] as List?) ?? const []).cast<Json>();
    final late = _totals?['overdueCount'] as int? ?? 0;
    final check = _totals?['invoicesToVerify'] as int? ?? _alerts['invoicesToVerify'] as int? ?? 0;
    final money = me?.canSeeMoney ?? true;
    final names = [for (final p in low.take(2)) p['name'] as String].join(tr(', '));
    final rows = [
      if (late > 0 && money)
        _Row(
          icon: Symbols.event_busy_rounded,
          title: late == 1 ? tr('1 facture en retard') : tr('{0} factures en retard', [late]),
          sub: dt(_totals!['overdue'] as int),
          pill: tr('En retard'),
          onTap: () => _push(const SuppliersScreen()),
        ),
      if (check > 0)
        _Row(
          icon: Symbols.receipt_long_rounded,
          title: check == 1 ? tr('Facture à vérifier') : tr('Factures à vérifier'),
          sub: '$check',
          onTap: () => _push(const DocumentsScreen(onlyToVerify: true)),
        ),
      if (low.isNotEmpty && (me?.has('purchase_order') ?? true))
        _Row(icon: Symbols.shopping_cart_rounded, title: tr('Produits à commander'), sub: low.length > 2 ? '$names +${low.length - 2}' : names, onTap: () => _push(const PurchaseOrderScreen())),
      if (me?.has('purchase_order') ?? true)
        for (final r in ((_alerts['priceRises'] as List?) ?? const []).cast<Json>().take(1))
          _Row(icon: Trend.up, title: tr('Prix en hausse : {0}', [r['product']]), sub: ltr('+${percent((r['percent'] as num).toDouble())}'), onTap: () => _push(const PurchaseOrderScreen())),
    ];
    return rows;
  }

  /// Ce qui attend quelqu'un ailleurs : la salle, l'équipe, les réservations, les fuites.
  List<_Row> _others(Me? me, List<BusyTable> busy) {
    final fresh = math.max(PendingOrders.of(context)?.count ?? 0, _orders.where((o) => o['status'] == 'pending').length);
    final requests = _alerts['staffRequests'] as int? ?? 0;
    final bookings = _alerts['reservationsToConfirm'] as int? ?? 0;
    final closures = _alerts['closuresToVerify'] as int? ?? 0;
    final rows = [
      if (fresh > 0 && me?.businessType != 'restaurant')
        _Row(icon: Symbols.room_service_rounded, title: tr('Commandes des tables à valider'), sub: '$fresh', onTap: () => HomeShell.open(context, 'orders')),
      if (closures > 0) _Row(icon: Symbols.fact_check_rounded, title: tr('Tickets de caisse à vérifier'), sub: '$closures', onTap: () => _push(const DocumentsScreen(onlyToVerify: true))),
      if (requests > 0) _Row(icon: Symbols.inbox_rounded, title: tr('Demandes du personnel'), sub: '$requests', pill: tr('À valider'), onTap: () => _push(const StaffRequestsScreen())),
      if (bookings > 0) _Row(icon: Symbols.event_seat_rounded, title: tr('Réservations à confirmer'), sub: '$bookings', onTap: () => _push(const ReservationsScreen())),
      for (final l in ((_alerts['leaks'] as List?) ?? const []).cast<Json>().take(2))
        _Row(icon: Symbols.shield_rounded, title: tr('Fuite probable : {0}', [l['product']]), sub: dt(l['gapValue'] as int), onTap: () => _push(const LeakScreen())),
      for (final c in ((_alerts['contractsEnding'] as List?) ?? const []).cast<Json>())
        _Row(
          icon: Symbols.event_busy_rounded,
          title: (c['daysLeft'] as int) < 0 ? contractNotice(c) : c['name'] as String,
          sub: (c['daysLeft'] as int) < 0 ? null : '${tr('Contrat')} ${tr('jusqu\'au {0}', [date(c['contractEnd'] as String)])}',
          pill: (c['daysLeft'] as int) > 1 ? tr('{0} jours', [c['daysLeft']]) : null,
          onTap: () => _push(EmployeeHrScreen(employeeId: c['employeeId'] as int, name: c['name'] as String)),
        ),
    ];
    return rows;
  }

  // ---- Argent

  Widget? _money(Me? me) {
    if (!(me?.canSeeMoney ?? true)) return null;
    final d = _day;
    String value(int? v) => v == null ? '–' : dt(v);
    final bank = (_treasury?['balances'] as Json?)?['bank'] as int?;
    final rows = [
      if (d != null && d.closed && d.kept != null)
        SumRow(tr('Laissé pour demain'), value(d.kept))
      else if (d?.counted != null)
        SumRow(tr('Compté dans le tiroir'), value(d!.counted))
      else
        SumRow(tr('Attendu dans le tiroir'), value(d?.expected)),
      if ((me?.isOwner ?? true) && (me?.has('treasury') ?? true)) SumRow(tr('Banque'), value(bank)),
    ];
    final open = (me?.isOwner ?? false) && (me?.shows('treasury') ?? false);
    return Panel(
      title: tr('Argent'),
      tone: BlockTone.sun,
      padding: _pad,
      trailing: open ? QuietButton(label: tr('Voir'), onTap: () => openFeature(context, 'treasury', const TreasuryScreen())) : null,
      children: [SumList(rows, line: Palette.current.sunLine)],
    );
  }
}

/// Ouvre une étape du soir : à faire, là où elle se fait ; faite, dans la clôture.
Future<void> openStep(BuildContext context, DayView day, DayStep step) async {
  final screen = step.done || day.closed ? null : stepScreen(step);
  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen ?? FinishDayScreen(step: step.id)));
}

/// Une étape du soir : rond, titre, où elle en est, et le geste sur la prochaine.
class TaskRow extends StatelessWidget {
  const TaskRow({super.key, required this.step, required this.next, required this.onTap});

  final DayStep step;
  final bool next;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? 66 : 60),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              StepDot(done: step.done, next: next),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(step.title, style: Txt.strong),
                    Text(step.sub, style: Txt.muted.copyWith(color: step.gap == null ? null : gapColor(step.gap!))),
                    if (step.pending)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Tag(tr('À envoyer'), mood: Mood.warn),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (next)
                Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: p.isDark ? p.primary : p.hero, borderRadius: BorderRadius.circular(10)),
                  child: Text(step.action, style: Txt.strong.copyWith(fontSize: 15, color: p.isDark ? p.onPrimary : Colors.white)),
                )
              else
                Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded, size: 22, color: p.inkSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// Les tables qui attendent, la plus pressée d'abord.
class TablesCard extends StatelessWidget {
  const TablesCard(this.busy, {super.key, required this.onTable, this.cap = 4});

  final List<BusyTable> busy;

  /// null : voir toutes les tables
  final ValueChanged<BusyTable?> onTable;
  final int cap;

  @override
  Widget build(BuildContext context) => Panel(
    title: tr('Tables en cours'),
    padding: EdgeInsets.all(MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? 20 : Space.m),
    trailing: busy.isEmpty ? null : (busy.length > cap ? QuietButton(label: tr('Voir les {0}', [busy.length]), onTap: () => onTable(null)) : Text('${busy.length}', style: Txt.muted)),
    children: [
      if (busy.isEmpty)
        Text(tr('Aucune table en attente'), style: Txt.muted)
      else
        Lines(
          children: [
            for (final b in busy.take(cap))
              Line(
                lead: TableChip(b.name),
                title: stateWords(b.state).$1,
                subWidget: Text(linesText(b.lines), maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.muted),
                trailing: Text(waited(b.minutes), style: Txt.muted),
                arrow: false,
                onTap: () => onTable(b),
              ),
          ],
        ),
    ],
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, this.sub, this.pill, required this.onTap});

  final IconData icon;
  final String title;
  final String? sub;

  /// Où ça en est : « En retard », « À valider ».
  final String? pill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Line(
    lead: IconDisc(icon, size: 38),
    title: title,
    sub: sub,
    trailing: pill == null ? null : StatusPill(pill!, tone: HueScope.of(context) % 2 == 1 ? PillTone.warning : PillTone.primary, dense: true),
    onTap: onTap,
  );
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
    final colors = [p.accent, p.primary, p.success, p.data, p.borderStrong];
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
