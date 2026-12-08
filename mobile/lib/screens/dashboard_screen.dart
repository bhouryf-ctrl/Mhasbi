import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'day_screen.dart';
import 'documents_screen.dart';
import 'home_shell.dart';
import 'planning_screen.dart';
import 'purchase_order_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'stock_screen.dart';
import 'summary_screen.dart';
import 'treasury_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final api = session.api;
    return Scaffold(
      appBar: AppBar(
        title: Text(session.me?.cafe ?? 'Mhasbi'),
        actions: [
          if (!isWide(context))
            IconButton(
              tooltip: tr('Planning'),
              icon: const Icon(Icons.calendar_month_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PlanningScreen())),
            ),
          if (!isWide(context))
          IconButton(
            tooltip: tr('Réglages'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: Loader<(Json, Json)>(
        load: () async {
          final results = await Future.wait([api.get('/api/dashboard'), api.get('/api/alerts')]);
          return (results[0] as Json, results[1] as Json);
        },
        builder: (context, data, reload) => _Body(dashboard: data.$1, alerts: data.$2),
      ),
    );
  }
}

const _navy = Color(0xFF0B1E48);
const _gold = Color(0xFFFFC432);

class _Body extends StatelessWidget {
  const _Body({required this.dashboard, required this.alerts});

  final Json dashboard;
  final Json alerts;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final lowStock = (alerts['lowStock'] as List).cast<Json>().map(Product.fromJson).toList();
    final dues = (alerts['paymentsDue'] as List).cast<Json>().map(Due.fromJson).toList();
    final invoicesToVerify = alerts['invoicesToVerify'] as int;
    final closuresToVerify = alerts['closuresToVerify'] as int;
    final change = (dashboard['revenueChange'] as num?)?.toDouble();
    final byDay = (dashboard['revenueByDay'] as List).cast<Json>();
    final top = (dashboard['salesByArticle'] as List).cast<Json>();
    final today = isoDate(DateTime.now());
    final todayRevenue = byDay.where((d) => d['date'] == today).fold<int>(0, (s, d) => s + (d['revenue'] as int));
    final toVerify = invoicesToVerify + closuresToVerify;
    final overdue = dues.where((d) => d.overdue).toList();
    final soon = dues.where((d) => !d.overdue).toList();

    final hero = _Hero(
      name: session.me?.displayName,
      todayRevenue: todayRevenue,
      stats: [
        (tr("Aujourd'hui"), dt(todayRevenue), null),
        (tr('À vérifier'), '$toVerify', toVerify > 0 ? _gold : null),
        (tr('Stock bas'), '${lowStock.length}', lowStock.isNotEmpty ? _gold : null),
      ],
    );

    final todo = <Widget>[
      _BigTitle(tr('À faire'), tr('Ce qui demande votre attention aujourd\'hui.')),
      Padding(padding: const EdgeInsets.only(bottom: 10), child: _MyDay(dashboard: dashboard)),
      if (toVerify > 0)
        _TodoCard(
          icon: Icons.fact_check_outlined,
          tone: Tone.info,
          title: tr('{0} à vérifier', [[
            if (invoicesToVerify > 0) tr('{0} facture{1}', [invoicesToVerify, invoicesToVerify > 1 ? 's' : '']),
            if (closuresToVerify > 0) tr('{0} clôture{1}', [closuresToVerify, closuresToVerify > 1 ? 's' : '']),
          ].join(' et ')]),
          sub: tr('Relisez et validez en un geste.'),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DocumentsScreen(onlyToVerify: true))),
        ),
      if (overdue.isNotEmpty)
        _TodoCard(
          icon: Icons.schedule,
          tone: Tone.danger,
          title: tr('{0} paiement(s) en retard', [overdue.length]),
          sub: overdue.map((d) => d.label).join(' · '),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TreasuryScreen())),
        ),
      if (lowStock.isNotEmpty)
        _TodoCard(
          icon: Icons.inventory_2_outlined,
          tone: Tone.warn,
          title: tr('Stock bas : préparer la commande'),
          sub: lowStock.map((p) => p.name).join(', '),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchaseOrderScreen())),
        ),
      _TodoCard(
        icon: Icons.summarize_outlined,
        tone: Tone.info,
        title: tr('Résumé de la journée, à partager'),
        sub: tr('Ventes, dépenses et solde, prêts à envoyer.'),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SummaryScreen())),
      ),
    ];

    final sales = <Widget>[
      _BigTitle(tr('Vos ventes'), tr('Les 7 derniers jours, jour par jour.')),
      _RevenueBars(days: byDay, total: dashboard['revenue'] as int, change: change),
    ];

    final side = <Widget>[
      _BigTitle(tr('Meilleures ventes'), tr('Ce que vos clients préfèrent cette semaine.')),
      RowsCard(empty: tr('Aucune vente validée cette semaine.'), children: [
        for (final (i, a) in top.take(5).indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _Rank(i + 1),
            title: Text(a['article'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(tr('{0} vendus', [a['quantity']])),
            trailing: Text(dt(a['amount'] as int), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: _navy)),
          ),
      ]),
      if (soon.isNotEmpty) ...[
        _BigTitle(tr('À payer sous 3 jours'), null),
        RowsCard(children: [
          for (final d in soon) InfoRow(label: d.label, sub: tr('Échéance {0}', [date(d.dueDate)]), value: dt(d.amount)),
        ]),
      ],
      if (lowStock.isNotEmpty) ...[
        _BigTitle(tr('Stock bas'), null),
        RowsCard(children: [
          for (final p in lowStock)
            InfoRow(
              label: p.name,
              sub: tr('Seuil : {0}', [quantity(p.minThreshold, p.unit)]),
              value: p.display,
              valueColor: AppColors.warn,
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProductScreen(productId: p.id))),
            ),
        ]),
      ],
    ];

    if (isWide(context)) {
      // Ordinateur : le bandeau en haut, l'activité à gauche, le classement et le stock à droite
      return ScreenList(children: [
        hero,
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...todo, ...sales])),
          const SizedBox(width: 24),
          Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: side)),
        ]),
      ]);
    }
    return ScreenList(children: [hero, ...todo, ...sales, ...side]);
  }
}

/// Bandeau d'accueil : salutation, grand titre, les deux scans du quotidien et les chiffres clés.
class _Hero extends StatelessWidget {
  const _Hero({required this.name, required this.todayRevenue, required this.stats});

  final String? name;
  final int todayRevenue;
  final List<(String, String, Color?)> stats;

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final now = DateTime.now();
    final title = Text.rich(
      TextSpan(children: [
        TextSpan(text: '${todayRevenue > 0 ? tr('Aujourd\'hui,') : tr('Scannez,')}\n'),
        TextSpan(
          text: todayRevenue > 0 ? tr('{0} de ventes.', [dt(todayRevenue)]) : tr('Mhasbi fait les comptes.'),
          style: const TextStyle(color: _gold),
        ),
      ]),
      style: TextStyle(color: Colors.white, fontSize: wide ? 40 : 28, fontWeight: FontWeight.w800, height: 1.1, letterSpacing: -.8),
    );
    final pills = [
      _Pill(
        icon: Icons.receipt_long_outlined,
        label: tr('Scanner une facture'),
        primary: true,
        onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.invoice),
      ),
      _Pill(
        icon: Icons.point_of_sale_outlined,
        label: tr('Scanner le bordereau de clôture'),
        primary: false,
        onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure),
      ),
    ];
    // Téléphone : boutons pleine largeur, l'un sous l'autre
    final actions = wide
        ? Wrap(spacing: 10, runSpacing: 10, children: pills)
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [pills[0], const SizedBox(height: 10), pills[1]]);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: EdgeInsets.all(wide ? 32 : 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(wide ? 28 : 22),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF1B3F8F), _navy]),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 8, height: 8, decoration: const BoxDecoration(color: _gold, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              [if (name != null) tr('Bonjour {0}', [name]), date(isoDate(now), long: true, weekday: true)].join(' · '),
              style: const TextStyle(color: Color(0xCCFFFFFF), fontWeight: FontWeight.w600),
            ),
          ),
        ]),
        SizedBox(height: wide ? 18 : 12),
        title,
        SizedBox(height: wide ? 24 : 18),
        actions,
        SizedBox(height: wide ? 28 : 20),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (label, value, color) in stats)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0x1FFFFFFF),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0x26FFFFFF)),
              ),
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '$label   ', style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 13)),
                TextSpan(text: value, style: TextStyle(color: color ?? Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
              ])),
            ),
        ]),
      ]),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.primary, required this.onTap});

  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? _navy : Colors.white;
    return Material(
      color: primary ? _gold : Colors.transparent,
      shape: StadiumBorder(side: primary ? BorderSide.none : const BorderSide(color: Color(0x80FFFFFF), width: 1.5)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: fg, size: 20),
            const SizedBox(width: 10),
            Flexible(child: Text(label, style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w700))),
          ]),
        ),
      ),
    );
  }
}

/// Titre de section : gros, gras, avec une phrase d'explication.
class _BigTitle extends StatelessWidget {
  const _BigTitle(this.title, this.sub);

  final String title;
  final String? sub;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 22, 2, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(header: true, child: Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _navy, letterSpacing: -.4))),
          if (sub != null) ...[
            const SizedBox(height: 2),
            Text(sub!, style: const TextStyle(color: AppColors.muted)),
          ],
        ]),
      );
}

class _TodoCard extends StatelessWidget {
  const _TodoCard({required this.icon, required this.tone, required this.title, required this.sub, required this.onTap});

  final IconData icon;
  final Tone tone;
  final String title;
  final String sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (tone) {
      Tone.danger => (AppColors.danger, AppColors.dangerSoft),
      Tone.warn => (AppColors.warn, AppColors.warnSoft),
      Tone.ok => (AppColors.ok, AppColors.okSoft),
      _ => (AppColors.accent, AppColors.accentSoft),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: AppColors.line)),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: fg, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: tone == Tone.info ? AppColors.text : fg)),
                  const SizedBox(height: 2),
                  Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted)),
                ]),
              ),
              const SizedBox(width: 8),
              Container(
                width: 32,
                height: 32,
                decoration: const BoxDecoration(color: AppColors.bg, shape: BoxShape.circle),
                child: Icon(Directionality.of(context) == TextDirection.rtl ? Icons.arrow_back : Icons.arrow_forward, size: 18, color: _navy),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Rank extends StatelessWidget {
  const _Rank(this.n);

  final int n;

  @override
  Widget build(BuildContext context) => Container(
        width: 32,
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: n == 1 ? _gold : AppColors.bg, shape: BoxShape.circle, border: Border.all(color: n == 1 ? _gold : AppColors.line)),
        child: Text('$n', style: const TextStyle(fontWeight: FontWeight.w800, color: _navy)),
      );
}

/// Chiffre d'affaires de la semaine et histogramme par jour (aujourd'hui en doré).
class _RevenueBars extends StatelessWidget {
  const _RevenueBars({required this.days, required this.total, required this.change});

  final List<Json> days;
  final int total;
  final double? change;

  @override
  Widget build(BuildContext context) {
    final max = days.fold<int>(1, (m, d) => (d['revenue'] as int) > m ? d['revenue'] as int : m);
    final today = isoDate(DateTime.now());
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: AppColors.line)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Chiffre d\'affaires TTC'), style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 4),
          Wrap(crossAxisAlignment: WrapCrossAlignment.end, spacing: 12, children: [
            Text(dt(total), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: _navy, letterSpacing: -.6)),
            if (change != null)
              Container(
                margin: const EdgeInsets.only(bottom: 5),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: change! >= 0 ? AppColors.okSoft : AppColors.dangerSoft, borderRadius: BorderRadius.circular(20)),
                child: Text(
                  tr('{0}{1} vs semaine précédente', [change! >= 0 ? '+' : '', percent(change!)]),
                  style: TextStyle(color: change! >= 0 ? AppColors.ok : AppColors.danger, fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
          ]),
          const SizedBox(height: 18),
          SizedBox(
            height: 130,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final d in days)
                Expanded(
                  child: Semantics(
                    label: '${date(d['date'] as String, weekday: true)} : ${dt(d['revenue'] as int)}',
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Text(decimal((d['revenue'] as int) / 1000, digits: 0), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                      const SizedBox(height: 4),
                      Container(
                        height: 80 * (d['revenue'] as int) / max,
                        margin: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: d['date'] == today ? _gold : const Color(0xFF1B3F8F),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(shortDays()[DateTime.parse(d['date'] as String).weekday - 1].replaceAll('.', ''), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                    ]),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Entrée « Ma journée » : les ventes d'hier et d'aujourd'hui, produit par produit.
class _MyDay extends StatelessWidget {
  const _MyDay({required this.dashboard});

  final Json dashboard;

  Future<void> _open(BuildContext context) async {
    final next = await Navigator.push<DocKind>(context, MaterialPageRoute(builder: (_) => const DayScreen()));
    if (next != null && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
  }

  @override
  Widget build(BuildContext context) {
    final byDay = (dashboard['revenueByDay'] as List).cast<Json>();
    final today = isoDate(DateTime.now());
    final todayRevenue = byDay.where((d) => d['date'] == today).fold<int>(0, (s, d) => s + (d['revenue'] as int));
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: AppColors.line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _open(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.today_outlined, color: AppColors.accent, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Ma journée'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text(
                  todayRevenue > 0 ? tr('Aujourd\'hui : {0} de ventes', [dt(todayRevenue)]) : tr('Produits vendus et dépenses, jour par jour'),
                  style: const TextStyle(color: AppColors.muted),
                ),
              ]),
            ),
            Container(
              width: 32,
              height: 32,
              decoration: const BoxDecoration(color: AppColors.bg, shape: BoxShape.circle),
              child: Icon(Directionality.of(context) == TextDirection.rtl ? Icons.arrow_back : Icons.arrow_forward, size: 18, color: _navy),
            ),
          ]),
        ),
      ),
    );
  }
}
