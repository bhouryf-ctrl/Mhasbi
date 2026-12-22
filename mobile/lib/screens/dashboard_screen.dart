import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'count_screen.dart';
import 'day_screen.dart';
import 'documents_screen.dart';
import 'handover_screen.dart';
import 'home_shell.dart';
import 'leak_screen.dart';
import 'purchase_order_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'staff_screen.dart';
import 'reservations_screen.dart';
import 'hr_screen.dart';
import 'stock_screen.dart';
import 'subscription_screen.dart';
import 'summary_screen.dart';
import 'treasury_screen.dart';

/// Accueil : en-tête qui suit l'heure, grille « bento » (ventes en tuile héros, stock bas en safran),
/// courbe des 7 jours, ventes par article, cartes d'analyse, à payer et raccourcis.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    DashboardLayout.load();
    final api = SessionScope.of(context).api;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Loader<(Json, Json, Json?)>(
          load: () async {
            final leaks = SessionScope.of(context).me?.has('leak_control') ?? false;
            final results = await Future.wait([
              api.get('/api/dashboard'),
              api.get('/api/alerts'),
              // La fuite du mois ne doit jamais empêcher l'accueil de s'afficher
              if (leaks) api.get('/api/leaks', {'period': 'month'}).catchError((_) => null),
            ]);
            return (results[0] as Json, results[1] as Json, results.length > 2 ? results[2] as Json? : null);
          },
          builder: (context, data, reload) => _Body(dashboard: data.$1, alerts: data.$2, leaks: data.$3),
        ),
      ),
    );
  }
}

/// Moment de la journée : change l'ambiance de l'en-tête et le message.
enum _Moment { morning, afternoon, evening }

_Moment _moment(DateTime now) => now.hour < 12
    ? _Moment.morning
    : now.hour < 18
    ? _Moment.afternoon
    : _Moment.evening;

class _Body extends StatelessWidget {
  const _Body({required this.dashboard, required this.alerts, this.leaks});

  final Json dashboard;
  final Json alerts;
  final Json? leaks;

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final lowStock = (alerts['lowStock'] as List).cast<Json>().map(Product.fromJson).toList();
    final dues = (alerts['paymentsDue'] as List).cast<Json>().map(Due.fromJson).toList();
    final invoicesToVerify = alerts['invoicesToVerify'] as int;
    final closuresToVerify = alerts['closuresToVerify'] as int;
    final change = (dashboard['revenueChange'] as num?)?.toDouble();
    final byDay = (dashboard['revenueByDay'] as List).cast<Json>();
    final top = (dashboard['salesByArticle'] as List).cast<Json>();
    final now = DateTime.now();
    final today = isoDate(now);
    final todayRevenue = byDay.where((d) => d['date'] == today).fold<int>(0, (s, d) => s + (d['revenue'] as int));
    // Comptages et clôtures du jour pas encore validés : annoncés à part, hors chiffre d'affaires
    final pendingToday = (dashboard['period'] as Json?)?['to'] == today ? (dashboard['revenueToVerifyToday'] as int? ?? 0) : 0;
    final pastDays = byDay.where((d) => d['date'] != today && (d['revenue'] as int) > 0).toList();
    final average = pastDays.isEmpty ? 0 : pastDays.fold<int>(0, (s, d) => s + (d['revenue'] as int)) ~/ pastDays.length;
    final toVerify = invoicesToVerify + closuresToVerify;
    final overdue = dues.where((d) => d.overdue).toList();
    final soon = dues.where((d) => !d.overdue).toList();
    final money = me?.canSeeMoney ?? true;
    final width = MediaQuery.sizeOf(context).width;
    final wide = isWide(context);
    final moment = _moment(now);

    void open(Widget screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    Future<void> openDay() async {
      final next = await Navigator.push<DocKind>(context, MaterialPageRoute(builder: (_) => const DayScreen()));
      if (next != null && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
    }

    // ---- En-tête qui suit l'heure
    final firstName = (me?.displayName ?? '').replaceAll(RegExp(r'\(.*?\)'), '').trim().split(RegExp(r'\s+')).first;
    final greeting = switch (moment) {
      _Moment.morning => firstName.isEmpty ? tr('Bon matin') : tr('Bon matin, {0}', [firstName]),
      _Moment.afternoon => firstName.isEmpty ? tr('Bon après-midi') : tr('Bon après-midi, {0}', [firstName]),
      _Moment.evening => firstName.isEmpty ? tr('Bonsoir') : tr('Bonsoir, {0}', [firstName]),
    };
    final synthesis = todayRevenue > 0 && average > 0
        ? tr('{0} de ventes validées aujourd\'hui, soit {1} d\'une journée moyenne.', [dt(todayRevenue), percent(100 * todayRevenue / average)])
        : todayRevenue > 0
        ? tr('{0} de ventes validées aujourd\'hui.', [dt(todayRevenue)])
        : pendingToday > 0
        ? tr('{0} de ventes du jour attendent votre vérification.', [dt(pendingToday)])
        : tr('Pas encore de ventes validées aujourd\'hui.');
    final reminder = switch (moment) {
      _Moment.morning when lowStock.isNotEmpty => (
        icon: Symbols.shopping_cart_rounded,
        text: lowStock.length == 1 ? tr('1 article à commander') : tr('{0} articles à commander', [lowStock.length]),
        onTap: () => (me?.has('purchase_order') ?? true) ? open(const PurchaseOrderScreen()) : open(const StockScreen()),
      ),
      _Moment.evening when me?.shows('handover') ?? false => (
        icon: Symbols.swap_horiz_rounded,
        text: tr('Pensez à la passation de service'),
        onTap: () => openFeature(context, 'handover', const HandoverScreen()),
      ),
      _Moment.evening when dashboard['dayComplete'] == false => (
        icon: Symbols.point_of_sale_rounded,
        text: tr('Pensez à fermer la caisse du jour'),
        onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure),
      ),
      _ => null,
    };
    final hero = _Hero(
      moment: moment,
      greeting: greeting,
      synthesis: synthesis,
      subtitle: [if (me?.cafe != null) me!.cafe, date(today, long: true, weekday: true)].join(' · '),
      reminder: reminder,
      onInvoice: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.invoice),
      onClosure: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure),
      onSettings: wide ? null : () => open(const SettingsScreen()),
    );

    // ---- À faire maintenant : ce qui attend quelqu'un, le plus pressé d'abord
    final pendingOrders = PendingOrders.of(context)?.count ?? 0;
    final p = Palette.current;
    final todo = [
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
          text: tr('Fermer la caisse du jour'),
          onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure),
        ),
      // Alertes anti-fuite (formule Premium)
      for (final l in (alerts['leaks'] as List? ?? const []).cast<Json>().take(2))
        _Todo(icon: Symbols.shield_rounded, color: p.terracotta, text: tr('Fuite probable : {0} ({1})', [l['product'], dt(l['gapValue'] as int)]), onTap: () => open(const LeakScreen())),
      if ((alerts['staffRequests'] as int? ?? 0) > 0)
        _Todo(
          icon: Symbols.inbox_rounded,
          color: p.primary,
          text: alerts['staffRequests'] == 1 ? tr('1 demande de l\'équipe à traiter') : tr('{0} demandes de l\'équipe à traiter', [alerts['staffRequests']]),
          onTap: () => open(const StaffRequestsScreen()),
        ),
      // Contrats à durée déterminée qui se terminent bientôt (propriétaire)
      if ((alerts['reservationsToConfirm'] as int? ?? 0) > 0)
        _Todo(icon: Symbols.event_seat_rounded, color: p.warning, text: tr('{0} réservation(s) à confirmer', [alerts['reservationsToConfirm']]), onTap: () => open(const ReservationsScreen())),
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
    final todoPanel = todo.isEmpty
        ? null
        : _Panel(
            title: tr('À faire maintenant'),
            child: Column(children: todo),
          );

    // ---- Tuiles de chiffres
    final sales = _SalesHero(
      today: todayRevenue,
      days: byDay,
      todayIso: today,
      change: change,
      caption: pendingToday > 0
          ? tr('+ {0} à vérifier', [dt(pendingToday)])
          : average == 0
          ? tr('Pas encore de moyenne sur la semaine')
          : tr('{0} d\'une journée moyenne ({1})', [percent(100 * todayRevenue / average), dt(average)]),
      week: dashboard['revenue'] as int,
      chartHeight: wide ? 170 : 130,
      onTap: openDay,
    );
    final verifyCard = KpiCard(
      label: tr('À vérifier'),
      value: toVerify,
      icon: Symbols.fact_check_rounded,
      tone: toVerify > 0 ? p.warningInk : null,
      note: toVerify == 0
          ? tr('Tout est vérifié')
          : [
              if (invoicesToVerify > 0) tr('{0} facture{1}', [invoicesToVerify, invoicesToVerify > 1 ? 's' : '']),
              if (closuresToVerify > 0) tr('{0} clôture{1}', [closuresToVerify, closuresToVerify > 1 ? 's' : '']),
            ].join(' · '),
      onTap: () => open(const DocumentsScreen(onlyToVerify: true)),
    );
    final lateCard = KpiCard(
      label: tr('Paiements en retard'),
      value: overdue.length,
      icon: Symbols.timer_rounded,
      tone: overdue.isNotEmpty ? p.dangerInk : null,
      note: overdue.isEmpty ? tr('Aucun retard') : (money ? dt(overdue.fold<int>(0, (s, d) => s + d.amount)) : null),
      onTap: () => openFeature(context, 'treasury', const TreasuryScreen()),
    );
    final stockCard = KpiCard(
      label: tr('Stock bas'),
      value: lowStock.length,
      icon: Symbols.inventory_2_rounded,
      accent: lowStock.isNotEmpty,
      note: lowStock.isEmpty ? tr('Stock suffisant') : tr('Sous le seuil, à racheter :'),
      items: [for (final s in lowStock.take(3)) '${s.name} · ${s.display}'],
      onTap: () => lowStock.isEmpty || !(me?.has('purchase_order') ?? true) ? open(const StockScreen()) : open(const PurchaseOrderScreen()),
    );

    // Anti-fuite : la fuite estimée du mois ; hors formule, la tuile annonce la formule Pro
    final leakHero = leaks?['hero'] as Json?;
    final leakTop = (leaks?['top'] as List? ?? const []).cast<Json>();
    final leakCard = leakHero != null
        ? KpiCard(
            label: tr('Anti-fuite · ce mois'),
            value: leakHero['total'] as int,
            money: true,
            icon: Symbols.shield_rounded,
            tone: (leakHero['total'] as int) > 0 ? p.terracottaInk : null,
            delta: (leakHero['change'] as num?)?.toDouble(),
            upIsGood: false,
            note: tr('Stock {0} · Caisse {1}', [dt(leakHero['stock'] as int), dt(leakHero['money'] as int)]),
            items: [for (final t in leakTop.take(2)) '${t['product']} · ${dt(t['gapValue'] as int)}'],
            onTap: () => open(const LeakScreen()),
          )
        : (me?.locked('leak_control') ?? false)
        ? KpiCard(label: tr('Anti-fuite'), value: 0, icon: Symbols.shield_lock_rounded, note: tr('Disponible dans la formule {0}', ['Pro']), onTap: () => open(const LeakScreen()))
        : null;

    // ---- Analyses en une phrase, calculées à partir des chiffres déjà là
    final insights = _insights(top: top, byDay: byDay, change: change, lowStock: lowStock, today: today);
    final insightPanel = insights.isEmpty
        ? null
        : _Panel(
            title: tr('En une phrase'),
            icon: Symbols.auto_awesome_rounded,
            child: Column(
              children: [
                for (final (i, text) in insights.indexed)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : Space.xs),
                    child: _Insight(text: text, onTap: openDay),
                  ),
              ],
            ),
          );

    final articles = _Panel(
      title: tr('Ventes par article'),
      trailing: Text(tr('7 derniers jours'), style: TypeScale.small),
      child: top.isEmpty
          ? EmptyState(title: tr('Aucune vente validée cette semaine'), message: tr('Les ventes apparaîtront ici dès la première clôture vérifiée.'), art: EmptyArt.register, compact: true)
          : _ArticleBars(articles: top),
    );

    final duesPanel = _Panel(
      title: tr('À payer sous 3 jours'),
      child: soon.isEmpty
          ? EmptyState(title: tr('Rien à payer dans les 3 jours'), art: EmptyArt.notebook, compact: true)
          : Column(
              children: [
                for (final d in soon) _Line(label: d.label, sub: tr('Échéance {0}', [date(d.dueDate)]), amount: d.amount, onTap: () => openFeature(context, 'treasury', const TreasuryScreen())),
              ],
            ),
    );

    final shortcuts = [
      (Symbols.today_rounded, tr('Ma journée'), tr('Ventes, dépenses et résumé'), openDay),
      (Symbols.ios_share_rounded, tr('Résumé du jour'), tr('À partager sur WhatsApp'), () => open(const SummaryScreen())),
      if (me?.has('purchase_order') ?? true) (Symbols.shopping_cart_rounded, tr('Commander'), tr('Ce qu\'il faut racheter'), () => open(const PurchaseOrderScreen())),
      if (me?.canCountSales ?? false) (Symbols.calculate_rounded, tr('Compter les ventes'), tr('Service par service'), () => open(const CountScreen())),
      if ((me?.has('treasury') ?? true) && money) (Symbols.account_balance_wallet_rounded, tr('Banque et caisse'), tr('Soldes et paiements'), () => open(const TreasuryScreen())),
    ];
    Widget shortcutGrid(int columns) => _Grid(
      columns: columns,
      children: [for (final s in shortcuts) ActionTile(icon: s.$1, label: s.$2, sub: s.$3, onTap: s.$4)],
    );
    final shortcutPanel = _Panel(title: tr('Raccourcis'), child: shortcutGrid(width >= 1300 || (!wide && width >= 700) ? 3 : (width >= 480 ? 2 : 1)));

    const gap = SizedBox(width: Space.m, height: Space.m);
    final side = width >= 1100 ? Space.l : Space.m;

    // ---- Blocs que le propriétaire range lui-même (glisser-déposer), dans l'ordre enregistré sur l'appareil
    final narrowFigures = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        sales,
        gap,
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: verifyCard),
              const SizedBox(width: Space.s),
              Expanded(child: lateCard),
            ],
          ),
        ),
        gap,
        stockCard,
        if (leakCard != null) ...[gap, leakCard],
      ],
    );
    Widget row(List<Widget> tiles, List<int> flex) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, t) in tiles.indexed) ...[if (i > 0) gap, Expanded(flex: flex[i], child: t)],
        ],
      ),
    );
    final wideFigures = row(
      [
        sales,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: stockCard),
            gap,
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: verifyCard),
                  gap,
                  Expanded(child: lateCard),
                ],
              ),
            ),
            if (leakCard != null) ...[gap, Expanded(child: leakCard)],
          ],
        ),
      ],
      [3, 2],
    );
    final available = <String, Widget>{'figures': wide ? wideFigures : narrowFigures, 'shortcuts': shortcutPanel, 'articles': articles, 'insights': ?insightPanel, if (money) 'dues': duesPanel};

    return ValueListenableBuilder<DashboardLayout>(
      valueListenable: DashboardLayout.current,
      builder: (context, layout, _) {
        final order = layout.visible.where(available.containsKey).toList();
        final blocks = <Widget>[];
        if (wide) {
          // Sur ordinateur, deux blocs simples qui se suivent partagent une ligne
          String? pending;
          void flush() {
            if (pending != null) blocks.add(available[pending]!);
            pending = null;
          }

          for (final id in order) {
            if (id == 'figures') {
              flush();
              blocks.add(available[id]!);
            } else if (pending == null) {
              pending = id;
            } else {
              blocks.add(row([available[pending]!, available[id]!], [3, 2]));
              pending = null;
            }
          }
          flush();
        } else {
          blocks.addAll(order.map((id) => available[id]!));
        }
        final arrange = Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton.icon(
            onPressed: () => showDashboardArranger(context, available.keys.toSet()),
            icon: const Icon(Symbols.drag_indicator_rounded, size: 18),
            label: Text(tr('Réorganiser l\'accueil')),
          ),
        );
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SubscriptionBanner(),
            hero,
            gap,
            if (todoPanel != null) ...[todoPanel, gap],
            for (final (i, b) in blocks.indexed) ...[if (i > 0) gap, b],
            const SizedBox(height: Space.s),
            arrange,
          ],
        );
        return ListView(
          padding: wide ? EdgeInsets.fromLTRB(side, side, side, Space.xl) : const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 1320 : 760),
                child: content,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Ordre et blocs masqués de l'accueil, gardés sur l'appareil.
class DashboardLayout {
  const DashboardLayout(this.order, this.hidden);

  final List<String> order;
  final Set<String> hidden;

  static const all = ['figures', 'shortcuts', 'articles', 'insights', 'dues'];
  static const _key = 'dashboard.layout';
  static final current = ValueNotifier<DashboardLayout>(const DashboardLayout(all, {}));
  static bool _loaded = false;

  static String label(String id) => switch (id) {
    'figures' => tr('Chiffres du jour'),
    'shortcuts' => tr('Raccourcis'),
    'articles' => tr('Ventes par article'),
    'insights' => tr('En une phrase'),
    'dues' => tr('À payer sous 3 jours'),
    _ => id,
  };

  static IconData icon(String id) => switch (id) {
    'figures' => Symbols.monitoring_rounded,
    'shortcuts' => Symbols.bolt_rounded,
    'articles' => Symbols.bar_chart_rounded,
    'insights' => Symbols.auto_awesome_rounded,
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
    // Un bloc ajouté dans une version plus récente se place à la fin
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
          Text(tr('Réorganiser l\'accueil'), style: AppText.h2),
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

// ---------------------------------------------------------------------------------------------
// En-tête
// ---------------------------------------------------------------------------------------------

typedef _Reminder = ({IconData icon, String text, VoidCallback onTap});

/// Carte héros bleu nuit : ambiance selon l'heure (matin doré, après-midi neutre, soir profond),
/// salutation, phrase de synthèse, rappel du moment et actions principales.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.moment,
    required this.greeting,
    required this.synthesis,
    required this.subtitle,
    required this.reminder,
    required this.onInvoice,
    required this.onClosure,
    required this.onSettings,
  });

  final _Moment moment;
  final String greeting;
  final String synthesis;
  final String subtitle;
  final _Reminder? reminder;
  final VoidCallback onInvoice;
  final VoidCallback onClosure;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final narrow = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    const onHero = Color(0xFFFFFFFF), onHeroSoft = Color(0xD9FFFFFF);
    // Lueur : dorée le matin, discrète l'après-midi, presque éteinte le soir
    final glow = switch (moment) {
      _Moment.morning => p.accent.withValues(alpha: 0.42),
      _Moment.afternoon => p.accent.withValues(alpha: 0.16),
      _Moment.evening => p.terracotta.withValues(alpha: 0.12),
    };
    final base = moment == _Moment.evening ? p.sidebarDeep : p.hero;
    final actions = Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      children: [
        GuideTarget(
          'home.receive',
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: p.accent, foregroundColor: const Color(0xFF1F1B16)),
            icon: const Icon(Symbols.receipt_long_rounded, size: 20),
            label: Text(tr('Recevoir une facture')),
            onPressed: onInvoice,
          ),
        ),
        GuideTarget(
          'home.close',
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: onHero,
              backgroundColor: Colors.transparent,
              side: const BorderSide(color: Color(0x66FFFFFF)),
            ),
            icon: const Icon(Symbols.point_of_sale_rounded, size: 20),
            label: Text(tr('Fermer la caisse')),
            onPressed: onClosure,
          ),
        ),
      ],
    );
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              switch (moment) {
                _Moment.morning => Symbols.wb_sunny_rounded,
                _Moment.afternoon => Symbols.coffee_rounded,
                _Moment.evening => Symbols.dark_mode_rounded,
              },
              size: 20,
              color: p.accent,
            ),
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
          child: Text(greeting, style: TypeScale.bricolage(narrow ? 28 : 34, weight: 700).copyWith(color: onHero, height: 1.1)),
        ),
        const SizedBox(height: Space.xs),
        Text(synthesis, style: TypeScale.body.copyWith(color: onHeroSoft)),
        if (reminder != null) ...[
          const SizedBox(height: Space.s),
          Material(
            color: const Color(0x1FFFFFFF),
            borderRadius: BorderRadius.circular(Radii.pill),
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.pill),
              onTap: reminder!.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(reminder!.icon, size: 16, color: p.accent),
                    const SizedBox(width: Space.xs),
                    Flexible(
                      child: Text(
                        reminder!.text,
                        style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: onHero),
                      ),
                    ),
                    const SizedBox(width: Space.xxs),
                    const Icon(Symbols.chevron_right_rounded, size: 16, color: onHeroSoft),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.hero),
      child: Container(
        decoration: BoxDecoration(color: base, boxShadow: Shadows.md),
        child: Container(
          decoration: BoxDecoration(
            gradient: RadialGradient(center: const AlignmentDirectional(0.9, -1.1).resolve(Directionality.of(context)), radius: 1.3, colors: [glow, glow.withValues(alpha: 0)]),
          ),
          child: Padding(
            padding: EdgeInsets.all(narrow ? Space.m : Space.l),
            child: MediaQuery.sizeOf(context).width < 1000
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      texts,
                      const SizedBox(height: Space.m),
                      actions,
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(child: texts),
                      const SizedBox(width: Space.l),
                      actions,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Tuiles
// ---------------------------------------------------------------------------------------------

/// Carte de section : titre (h3), élément à droite, contenu.
class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.trailing, this.icon});

  final String title;
  final Widget child;
  final Widget? trailing;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Surface(
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (icon != null) ...[Icon(icon, size: 20, color: p.accentInk), const SizedBox(width: Space.xs)],
              Expanded(
                child: Semantics(header: true, child: Text(title, style: TypeScale.h3)),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: Space.s),
          child,
        ],
      ),
    );
  }
}

/// Tuile héros des ventes : chiffre du jour en grand, variation sur 7 jours, courbe lissée safran.
class _SalesHero extends StatelessWidget {
  const _SalesHero({required this.today, required this.days, required this.todayIso, required this.change, required this.caption, required this.week, required this.chartHeight, required this.onTap});

  final int today;
  final List<Json> days;
  final String todayIso;
  final double? change;
  final String caption;
  final int week;
  final double chartHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Surface(
      onTap: onTap,
      semanticLabel: tr('Ventes du jour'),
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: p.successSoft, borderRadius: BorderRadius.circular(Radii.field)),
                child: Icon(Symbols.trending_up_rounded, size: 20, color: p.successInk),
              ),
              const SizedBox(width: Space.xs),
              Expanded(child: Text(tr('Ventes du jour').toUpperCase(), style: TypeScale.label)),
              if (change != null)
                Tooltip(message: tr('7 derniers jours, par rapport à la semaine précédente'), child: DeltaPill(change!))
              else
                Text(tr('Pas encore de comparaison'), style: TypeScale.small),
            ],
          ),
          const SizedBox(height: Space.s),
          CountUp(value: today, builder: (_, v) => Amount(v.round(), size: 40)),
          const SizedBox(height: Space.xxs),
          Text(caption, style: TypeScale.small),
          const SizedBox(height: Space.m),
          _AreaChart(days: days, todayIso: todayIso, height: chartHeight),
          const SizedBox(height: Space.xs),
          Row(
            children: [
              Expanded(child: Text(tr('Total des 7 derniers jours'), style: TypeScale.small)),
              Amount(week, size: 18),
            ],
          ),
        ],
      ),
    );
  }
}

/// Courbe lissée des 7 jours, aire dégradée safran, info-bulle au survol ou au toucher.
class _AreaChart extends StatefulWidget {
  const _AreaChart({required this.days, required this.todayIso, required this.height});

  final List<Json> days;
  final String todayIso;
  final double height;

  @override
  State<_AreaChart> createState() => _AreaChartState();
}

class _AreaChartState extends State<_AreaChart> {
  int? _hover;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final days = widget.days;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    if (days.isEmpty) return SizedBox(height: widget.height);
    final values = [for (final d in days) (d['revenue'] as int).toDouble()];
    const labelsHeight = 22.0;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final step = days.length > 1 ? w / days.length : w;
        double xOf(int i) {
          final x = step * i + step / 2;
          return rtl ? w - x : x;
        }

        int indexAt(double dx) {
          final x = rtl ? w - dx : dx;
          return (x / step).floor().clamp(0, days.length - 1);
        }

        final hover = _hover;
        final chartH = widget.height - labelsHeight;
        final max = values.fold<double>(1, (m, v) => v > m ? v : m);
        return MouseRegion(
          onHover: (e) => setState(() => _hover = indexAt(e.localPosition.dx)),
          onExit: (_) => setState(() => _hover = null),
          child: GestureDetector(
            onTapDown: (e) => setState(() => _hover = indexAt(e.localPosition.dx)),
            child: SizedBox(
              height: widget.height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    bottom: labelsHeight,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: Motion.of(context, const Duration(milliseconds: 700)),
                      curve: Motion.curve,
                      builder: (_, t, _) => CustomPaint(
                        painter: _AreaPainter(
                          values: values,
                          xs: [for (var i = 0; i < days.length; i++) xOf(i)],
                          max: max,
                          progress: t,
                          line: p.accent,
                          today: days.indexWhere((d) => d['date'] == widget.todayIso),
                          hover: hover,
                          grid: p.border,
                          dot: p.surface,
                        ),
                      ),
                    ),
                  ),
                  for (var i = 0; i < days.length; i++)
                    Positioned(
                      left: xOf(i) - step / 2,
                      width: step,
                      bottom: 0,
                      height: labelsHeight - 4,
                      child: Text(
                        shortDays()[DateTime.parse(days[i]['date'] as String).weekday - 1].replaceAll('.', ''),
                        textAlign: TextAlign.center,
                        style: TypeScale.small.copyWith(
                          fontSize: 12,
                          color: days[i]['date'] == widget.todayIso ? p.ink : p.inkMuted,
                          fontWeight: days[i]['date'] == widget.todayIso ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  if (hover != null)
                    Positioned(
                      left: (xOf(hover) - 70).clamp(0, w - 140),
                      width: 140,
                      top: (chartH - 8 - (chartH - 16) * values[hover] / max - 52).clamp(-8, chartH),
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: 6),
                          decoration: BoxDecoration(color: p.ink, borderRadius: BorderRadius.circular(Radii.field), boxShadow: Shadows.md),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(date(days[hover]['date'] as String, weekday: true), style: TypeScale.plex(12).copyWith(color: p.surface.withValues(alpha: 0.8))),
                              Text(
                                dt(days[hover]['revenue'] as int),
                                style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: p.surface, fontFeatures: const [FontFeature.tabularFigures()]),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AreaPainter extends CustomPainter {
  _AreaPainter({
    required this.values,
    required this.xs,
    required this.max,
    required this.progress,
    required this.line,
    required this.today,
    required this.hover,
    required this.grid,
    required this.dot,
  });

  final List<double> values;
  final List<double> xs;
  final double max;
  final double progress;
  final Color line;
  final int today;
  final int? hover;
  final Color grid;
  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    // Lignes de repère discrètes
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final f in [0.0, 0.5, 1.0]) {
      final y = 8 + (h - 16) * f;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final pts = [for (var i = 0; i < values.length; i++) Offset(xs[i], h - 8 - (h - 16) * (values[i] / max) * progress)];
    final path = smoothPath(pts);
    final area = Path.from(path)
      ..lineTo(pts.last.dx, h)
      ..lineTo(pts.first.dx, h)
      ..close();
    canvas.drawPath(
      area,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [line.withValues(alpha: 0.32), line.withValues(alpha: 0.02)]).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
    for (var i = 0; i < pts.length; i++) {
      final strong = i == today || i == hover;
      if (!strong) continue;
      if (i == hover) canvas.drawLine(Offset(pts[i].dx, 8), Offset(pts[i].dx, h), Paint()..color = line.withValues(alpha: 0.4));
      canvas.drawCircle(pts[i], 6, Paint()..color = dot);
      canvas.drawCircle(
        pts[i],
        6,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    }
  }

  @override
  bool shouldRepaint(_AreaPainter old) => old.progress != progress || old.hover != hover || old.values != values || old.line != line;
}

/// Ventes par article en barres horizontales classées, animées à l'affichage.
class _ArticleBars extends StatelessWidget {
  const _ArticleBars({required this.articles});

  final List<Json> articles;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final sorted = [...articles]..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
    final total = sorted.fold<int>(0, (s, a) => s + (a['amount'] as int));
    final shown = sorted.take(6).toList();
    final max = shown.isEmpty ? 1 : shown.first['amount'] as int;
    return Column(
      children: [
        for (final (i, a) in shown.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Semantics(
              label: '${a['article']} : ${dt(a['amount'] as int)}',
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          a['article'] as String,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TypeScale.plex(14, weight: FontWeight.w500),
                        ),
                      ),
                      const SizedBox(width: Space.xs),
                      Text(dt(a['amount'] as int), style: TypeScale.number.copyWith(fontSize: 14)),
                      SizedBox(
                        width: 52,
                        child: Text(total == 0 ? '' : percent(100 * (a['amount'] as int) / total), textAlign: TextAlign.end, style: TypeScale.small),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  LayoutBuilder(
                    builder: (context, box) => Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: (a['amount'] as int) / max),
                        duration: Motion.of(context, Duration(milliseconds: 500 + 60 * i)),
                        curve: Motion.curve,
                        builder: (_, f, _) => Container(
                          height: 8,
                          width: (box.maxWidth * f).clamp(4, box.maxWidth),
                          decoration: BoxDecoration(
                            color: i == 0 ? p.accent : p.primary.withValues(alpha: 0.78 - i * 0.1),
                            borderRadius: BorderRadius.circular(Radii.pill),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (sorted.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: Space.xs),
            child: Text(tr('+ {0} autres articles : {1}', [sorted.length - shown.length, dt(sorted.skip(shown.length).fold<int>(0, (s, a) => s + (a['amount'] as int)))]), style: TypeScale.small),
          ),
      ],
    );
  }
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
      child: SizedBox(
        height: 56,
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
