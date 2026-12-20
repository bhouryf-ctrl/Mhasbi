import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/pending_orders.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'count_screen.dart';
import 'day_screen.dart';
import 'documents_screen.dart';
import 'home_shell.dart';
import 'purchase_order_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'stock_screen.dart';
import 'subscription_screen.dart';
import 'summary_screen.dart';
import 'treasury_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final api = session.api;
    final loader = Loader<(Json, Json)>(
      load: () async {
        final results = await Future.wait([api.get('/api/dashboard'), api.get('/api/alerts')]);
        return (results[0] as Json, results[1] as Json);
      },
      builder: (context, data, reload) => _Body(dashboard: data.$1, alerts: data.$2),
    );
    if (isWide(context)) {
      return Scaffold(
        body: Column(
          children: [
            const _WebHeader(),
            Expanded(child: loader),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(session.me?.cafe ?? 'Mhasbi'),
        actions: [
          IconButton(
            tooltip: tr('Réglages'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: loader,
    );
  }
}

/// En-tête de l'accueil sur ordinateur : titre, établissement et date, actions principales.
class _WebHeader extends StatelessWidget {
  const _WebHeader();

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    const size = Size(0, 42);
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(bottom: BorderSide(color: AppColors.line)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    tr('Accueil'),
                    style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AppColors.navy),
                  ),
                ),
                Text(
                  [
                    if (me?.cafe != null) me!.cafe,
                    if (me?.displayName != null) tr('Bonjour {0}', [me!.displayName]),
                    date(isoDate(DateTime.now()), long: true, weekday: true),
                  ].join(' · '),
                  style: const TextStyle(color: AppColors.muted, fontSize: 13),
                ),
              ],
            ),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: size),
            icon: const Icon(Icons.point_of_sale_outlined, size: 19),
            label: Text(tr('Fermer la caisse')),
            onPressed: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: size),
            icon: const Icon(Icons.receipt_long_outlined, size: 19),
            label: Text(tr('Recevoir une facture')),
            onPressed: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.invoice),
          ),
        ],
      ),
    );
  }
}

const _pieColors = [AppColors.gaugeBlue, AppColors.gaugeGreen, AppColors.gaugeOrange, Color(0xFF8E5BD9), Color(0xFFE84A6F), Color(0xFF9AA5B1)];

/// Tableau de bord en tuiles : jauges, ventes de la semaine, répartition par article et listes de suivi.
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
    // Comptages et clôtures du jour pas encore validés : annoncés à part, hors chiffre d'affaires
    final pendingToday = (dashboard['period'] as Json?)?['to'] == today ? (dashboard['revenueToVerifyToday'] as int? ?? 0) : 0;
    final pastDays = byDay.where((d) => d['date'] != today && (d['revenue'] as int) > 0).toList();
    final average = pastDays.isEmpty ? 0 : pastDays.fold<int>(0, (s, d) => s + (d['revenue'] as int)) ~/ pastDays.length;
    final toVerify = invoicesToVerify + closuresToVerify;
    final overdue = dues.where((d) => d.overdue).toList();
    final soon = dues.where((d) => !d.overdue).toList();
    final wide = isWide(context);

    void open(Widget screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

    // À faire maintenant : ce qui attend quelqu'un, le plus pressé d'abord ; rien si tout est fait
    final pendingOrders = PendingOrders.of(context)?.count ?? 0;
    final todo = <Widget>[
      if (pendingOrders > 0)
        _Todo(
          icon: Icons.room_service_outlined,
          tone: Tone.danger,
          text: pendingOrders == 1 ? tr('1 commande de table à valider') : tr('{0} commandes de table à valider', [pendingOrders]),
          onTap: () => HomeShell.goTo(context, HomeShell.orders),
        ),
      if (toVerify > 0)
        _Todo(
          icon: Icons.fact_check_outlined,
          tone: Tone.warn,
          text: toVerify == 1 ? tr('1 document à vérifier') : tr('{0} documents à vérifier', [toVerify]),
          onTap: () => open(const DocumentsScreen(onlyToVerify: true)),
        ),
      if (dashboard['dayComplete'] == false && DateTime.now().hour >= 18)
        _Todo(
          icon: Icons.point_of_sale_outlined,
          tone: Tone.info,
          text: tr('Fermer la caisse du jour'),
          onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure),
        ),
      if (overdue.isNotEmpty && (session.me?.canSeeMoney ?? true))
        _Todo(
          icon: Icons.timer_outlined,
          tone: Tone.danger,
          text: tr('{0} paiement(s) en retard : {1}', [overdue.length, dt(overdue.fold<int>(0, (s, d) => s + d.amount))]),
          onTap: () => openFeature(context, 'treasury', const TreasuryScreen()),
        ),
    ];
    final todoTile = todo.isEmpty
        ? null
        : _Tile(
            title: tr('À faire maintenant'),
            child: Column(children: todo),
          );

    final gauges = [
      _Gauge(
        title: tr('Ventes du jour'),
        value: dt(todayRevenue),
        ratio: average == 0 ? 0 : todayRevenue / average,
        color: AppColors.gaugeGreen,
        icon: Icons.trending_up,
        caption: pendingToday > 0
            ? tr('+ {0} à vérifier', [dt(pendingToday)])
            : average == 0
            ? tr('Pas encore de moyenne')
            : tr('{0} de la moyenne', [percent(100 * todayRevenue / average)]),
        onTap: () => open(const DayScreen()),
      ),
      _Gauge(
        title: tr('À vérifier'),
        value: '$toVerify',
        ratio: toVerify / 5,
        color: AppColors.gaugeBlue,
        icon: Icons.fact_check_outlined,
        caption: toVerify == 0
            ? tr('Tout est vérifié')
            : [
                if (invoicesToVerify > 0) tr('{0} facture{1}', [invoicesToVerify, invoicesToVerify > 1 ? 's' : '']),
                if (closuresToVerify > 0) tr('{0} clôture{1}', [closuresToVerify, closuresToVerify > 1 ? 's' : '']),
              ].join(' · '),
        onTap: () => open(const DocumentsScreen(onlyToVerify: true)),
      ),
      _Gauge(
        title: tr('Paiements en retard'),
        value: '${overdue.length}',
        ratio: overdue.length / 5,
        color: AppColors.gaugeRed,
        icon: Icons.timer_outlined,
        caption: overdue.isEmpty ? tr('Aucun retard') : dt(overdue.fold<int>(0, (s, d) => s + d.amount)),
        onTap: () => openFeature(context, 'treasury', const TreasuryScreen()),
      ),
      _Gauge(
        title: tr('Stock bas'),
        value: '${lowStock.length}',
        ratio: lowStock.length / 5,
        color: AppColors.gaugeOrange,
        icon: Icons.inventory_2_outlined,
        caption: lowStock.isEmpty ? tr('Stock suffisant') : tr('Préparer la commande'),
        onTap: () => lowStock.isEmpty || !(session.me?.has('purchase_order') ?? true) ? open(const StockScreen()) : open(const PurchaseOrderScreen()),
      ),
    ];

    final actions = _Tile(
      title: tr('Actions rapides'),
      child: Column(
        children: [
          _ActionRow(
            icon: Icons.receipt_long_outlined,
            label: tr('Recevoir une facture'),
            onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.invoice),
          ),
          _ActionRow(
            icon: Icons.point_of_sale_outlined,
            label: tr('Fermer la caisse'),
            onTap: () => HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure),
          ),
          _ActionRow(
            icon: Icons.today_outlined,
            label: tr('Ma journée'),
            onTap: () async {
              final next = await Navigator.push<DocKind>(context, MaterialPageRoute(builder: (_) => const DayScreen()));
              if (next != null && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
            },
          ),
          if (SessionScope.of(context).me?.canCountSales ?? false) _ActionRow(icon: Icons.calculate_outlined, label: tr('Compter les ventes du service'), onTap: () => open(const CountScreen())),
          _ActionRow(icon: Icons.summarize_outlined, label: tr('Résumé de la journée, à partager'), onTap: () => open(const SummaryScreen()), last: true),
        ],
      ),
    );

    final sales = _Tile(
      title: tr('Ventes · 7 derniers jours'),
      trailing: change == null
          ? null
          : Tooltip(
              message: tr('{0}{1} vs semaine précédente', [change >= 0 ? '+' : '', percent(change)]),
              child: Badge2('${change >= 0 ? '▲ +' : '▼ '}${percent(change)}', tone: change >= 0 ? Tone.ok : Tone.danger),
            ),
      child: _RevenueBars(days: byDay, total: dashboard['revenue'] as int),
    );

    final pie = _Tile(
      title: tr('Ventes par article'),
      child: top.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Text(tr('Aucune vente validée cette semaine.'), style: const TextStyle(color: AppColors.muted)),
            )
          : _SalesPie(articles: top),
    );

    final duesTile = _Tile(
      title: tr('À payer sous 3 jours'),
      child: soon.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(14),
              child: Text(tr('Rien à payer dans les 3 jours.'), style: const TextStyle(color: AppColors.muted)),
            )
          : Column(
              children: [
                for (final d in soon) _ListLine(label: d.label, sub: tr('Échéance {0}', [date(d.dueDate)]), value: dt(d.amount), onTap: () => openFeature(context, 'treasury', const TreasuryScreen())),
              ],
            ),
    );

    final stockTile = _Tile(
      title: tr('Stock bas'),
      child: lowStock.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(14),
              child: Text(tr('Stock suffisant'), style: const TextStyle(color: AppColors.muted)),
            )
          : Column(
              children: [
                for (final p in lowStock)
                  _ListLine(
                    label: p.name,
                    sub: tr('Seuil : {0}', [quantity(p.minThreshold, p.unit)]),
                    value: p.display,
                    valueColor: AppColors.warn,
                    onTap: () => open(ProductScreen(productId: p.id)),
                  ),
              ],
            ),
    );

    final heading = Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 2,
        children: [
          Text(
            tr('Accueil'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
          Text(
            [
              if (session.me?.displayName != null) tr('Bonjour {0}', [session.me!.displayName]),
              date(today, long: true, weekday: true),
            ].join(' · '),
            style: const TextStyle(color: AppColors.muted, fontSize: 13),
          ),
        ],
      ),
    );

    if (wide) {
      const gap = SizedBox(width: 16, height: 16);
      final shortcuts = _Tile(
        title: tr('Raccourcis'),
        expand: true,
        child: Column(
          children: [
            _ActionRow(
              icon: Icons.today_outlined,
              label: tr('Ma journée'),
              dense: true,
              onTap: () async {
                final next = await Navigator.push<DocKind>(context, MaterialPageRoute(builder: (_) => const DayScreen()));
                if (next != null && context.mounted) HomeShell.goTo(context, HomeShell.scan, argument: next);
              },
            ),
            _ActionRow(icon: Icons.summarize_outlined, label: tr('Résumé de la journée, à partager'), dense: true, onTap: () => open(const SummaryScreen())),
            if (SessionScope.of(context).me?.has('purchase_order') ?? true)
              _ActionRow(icon: Icons.shopping_cart_outlined, label: tr('Commander aux fournisseurs'), dense: true, onTap: () => open(const PurchaseOrderScreen())),
            if ((SessionScope.of(context).me?.has('treasury') ?? true) && (SessionScope.of(context).me?.canSeeMoney ?? true))
              _ActionRow(icon: Icons.account_balance_wallet_outlined, label: tr('Banque et caisse'), dense: true, onTap: () => open(const TreasuryScreen()), last: true),
          ],
        ),
      );
      Widget row(List<Widget> tiles, List<int> flex) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, t) in tiles.indexed) ...[if (i > 0) gap, Expanded(flex: flex[i], child: t)],
        ],
      );
      return LayoutBuilder(
        builder: (context, box) {
          // La grille occupe toute la hauteur ; en dessous de 780 px, la page défile.
          final height = box.maxHeight < 780 ? 780.0 : box.maxHeight;
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: SizedBox(
              height: height,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    const SubscriptionBanner(),
                    if (todoTile != null) ...[todoTile, gap],
                    Expanded(flex: 26, child: row(gauges, [1, 1, 1, 1])),
                    gap,
                    Expanded(flex: 40, child: row([sales.copyWith(expand: true), pie.copyWith(expand: true)], [3, 2])),
                    gap,
                    Expanded(flex: 34, child: row([duesTile.copyWith(expand: true), stockTile.copyWith(expand: true), shortcuts], [1, 1, 1])),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }
    const gap = SizedBox(width: 10, height: 10);
    return ScreenList(
      children: [
        heading,
        const SubscriptionBanner(),
        if (todoTile != null) ...[todoTile, gap],
        SizedBox(
          height: 176,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: gauges[0]),
              gap,
              Expanded(child: gauges[1]),
            ],
          ),
        ),
        gap,
        SizedBox(
          height: 176,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: gauges[2]),
              gap,
              Expanded(child: gauges[3]),
            ],
          ),
        ),
        gap,
        actions,
        gap,
        sales,
        gap,
        pie,
        gap,
        duesTile,
        gap,
        stockTile,
      ],
    );
  }
}

/// Une ligne de « À faire maintenant » : une pastille colorée, la tâche, une flèche.
class _Todo extends StatelessWidget {
  const _Todo({required this.icon, required this.tone, required this.text, required this.onTap});

  final IconData icon;
  final Tone tone;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      Tone.danger => AppColors.danger,
      Tone.warn => AppColors.warn,
      Tone.ok => AppColors.ok,
      _ => AppColors.navy,
    };
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
            ),
            Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left : Icons.chevron_right, color: AppColors.muted),
          ],
        ),
      ),
    );
  }
}

/// Tuile du tableau de bord : un en-tête sobre souligné, puis le contenu.
class _Tile extends StatelessWidget {
  const _Tile({required this.title, required this.child, this.trailing, this.expand = false});

  final String title;
  final Widget child;
  final Widget? trailing;

  /// Remplit la hauteur donnée par la grille ; le contenu défile s'il dépasse.
  final bool expand;

  _Tile copyWith({bool? expand}) => _Tile(title: title, trailing: trailing, expand: expand ?? this.expand, child: child);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.line),
      boxShadow: const [BoxShadow(color: Color(0x0A000000), blurRadius: 6, offset: Offset(0, 2))],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AppColors.navy),
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
        const Divider(),
        if (expand) Expanded(child: _Fill(child: child)) else child,
      ],
    ),
  );
}

/// Contenu d'une tuile à hauteur imposée : les graphiques s'étirent, les listes défilent.
class _Fill extends StatelessWidget {
  const _Fill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child is _RevenueBars || child is _SalesPie ? child : SingleChildScrollView(child: child);
}

/// Jauge en demi-cercle avec icône, valeur et libellé.
class _Gauge extends StatelessWidget {
  const _Gauge({required this.title, required this.value, required this.ratio, required this.color, required this.icon, required this.caption, required this.onTap});

  final String title;
  final String value;
  final double ratio;
  final Color color;
  final IconData icon;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.card,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: const BorderSide(color: AppColors.line),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Semantics(
        button: true,
        label: '$title : $value. $caption',
        child: ExcludeSemantics(
          child: LayoutBuilder(
            builder: (context, box) {
              // Taille de l'arc : selon la place, entre 120 et 200 px de large
              final byHeight = box.hasBoundedHeight ? (box.maxHeight - 64) / .62 : 150.0;
              final w = byHeight.clamp(110.0, 200.0).clamp(110.0, box.maxWidth - 24);
              final gauge = SizedBox(
                width: w,
                height: w * .62,
                child: CustomPaint(
                  painter: _ArcPainter(ratio: ratio.clamp(0, 1).toDouble(), color: color),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(w * .2, w * .17, w * .2, 0),
                    child: Column(
                      children: [
                        Icon(icon, color: color, size: w * .14),
                        SizedBox(height: w * .02),
                        SizedBox(
                          height: w * .17,
                          child: FittedBox(
                            child: Text(
                              value,
                              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: AppColors.navy, fontFeatures: [FontFeature.tabularFigures()]),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
              return Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      gauge,
                      const SizedBox(height: 4),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        caption,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.muted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}

/// Arc de 220° ouvert vers le bas : piste grise, valeur en couleur.
class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.ratio, required this.color});

  final double ratio;
  final Color color;

  static const _start = 3.14159 * (1 - 20 / 180);
  static const _sweep = 3.14159 * (220 / 180);

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * .075;
    final radius = size.width / 2 - stroke / 2;
    final rect = Rect.fromCircle(center: Offset(size.width / 2, radius + stroke / 2), radius: radius);
    final paint = Paint()
      ..color = AppColors.gaugeTrack
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, _start, _sweep, false, paint);
    if (ratio > 0) canvas.drawArc(rect, _start, _sweep * ratio, false, paint..color = color);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.ratio != ratio || old.color != color;
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.icon, required this.label, required this.onTap, this.last = false, this.dense = false});

  final bool dense;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool last;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: dense ? 7 : 12),
          child: Row(
            children: [
              Container(
                width: dense ? 30 : 34,
                height: dense ? 30 : 34,
                decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(6)),
                child: Icon(icon, color: AppColors.navy, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left : Icons.chevron_right, color: AppColors.muted),
            ],
          ),
        ),
      ),
      if (!last) Divider(indent: 14, endIndent: 14, height: dense ? 1 : 16),
    ],
  );
}

class _ListLine extends StatelessWidget {
  const _ListLine({required this.label, required this.sub, required this.value, required this.onTap, this.valueColor});

  final String label;
  final String sub;
  final String value;
  final VoidCallback onTap;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(sub, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(fontWeight: FontWeight.w700, color: valueColor ?? AppColors.navy, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ],
      ),
    ),
  );
}

/// Répartition des ventes de la semaine : anneau et légende avec montants.
class _SalesPie extends StatelessWidget {
  const _SalesPie({required this.articles});

  final List<Json> articles;

  @override
  Widget build(BuildContext context) {
    final sorted = [...articles]..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
    final parts = <(String, int)>[
      for (final a in sorted.take(5)) (a['article'] as String, a['amount'] as int),
      if (sorted.length > 5) (tr('Autres'), sorted.skip(5).fold<int>(0, (s, a) => s + (a['amount'] as int))),
    ];
    final total = parts.fold<int>(0, (s, p) => s + p.$2);
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.hasBoundedHeight ? (box.maxHeight - 28).clamp(110.0, 210.0) : 130.0;
        return Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              SizedBox(
                width: size,
                height: size,
                child: CustomPaint(
                  painter: _PiePainter(values: [for (final p in parts) p.$2.toDouble()]),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr('Total'), style: const TextStyle(color: AppColors.muted, fontSize: 11)),
                        FittedBox(
                          child: Text(
                            decimal(total / 1000, digits: 0),
                            style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy, fontSize: size * .13),
                          ),
                        ),
                        Text(currency, style: const TextStyle(color: AppColors.muted, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final (i, p) in parts.indexed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(color: _pieColors[i % _pieColors.length], borderRadius: BorderRadius.circular(2)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(p.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                            ),
                            Text(
                              total == 0 ? '—' : percent(100 * p.$2 / total),
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.navy),
                            ),
                          ],
                        ),
                      ),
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

class _PiePainter extends CustomPainter {
  _PiePainter({required this.values});

  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<double>(0, (s, v) => s + v);
    if (total <= 0) return;
    final stroke = size.width * .2;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - stroke / 2);
    var start = -3.14159 / 2;
    for (final (i, v) in values.indexed) {
      final sweep = 2 * 3.14159 * v / total;
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..color = _pieColors[i % _pieColors.length]
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_PiePainter old) => old.values != values;
}

/// Chiffre d'affaires de la semaine et histogramme par jour (aujourd'hui en vert).
class _RevenueBars extends StatelessWidget {
  const _RevenueBars({required this.days, required this.total});

  final List<Json> days;
  final int total;

  @override
  Widget build(BuildContext context) {
    final max = days.fold<int>(1, (m, d) => (d['revenue'] as int) > m ? d['revenue'] as int : m);
    final today = isoDate(DateTime.now());
    Widget bars(double height) => Stack(
      children: [
        // Lignes de repère
        for (final f in [0.0, .5, 1.0])
          Positioned(
            left: 0,
            right: 0,
            bottom: 22 + (height - 44) * f,
            child: Container(height: 1, color: AppColors.line),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final d in days)
              Expanded(
                child: Semantics(
                  label: '${date(d['date'] as String, weekday: true)} : ${dt(d['revenue'] as int)}',
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(decimal((d['revenue'] as int) / 1000, digits: 0), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                      const SizedBox(height: 4),
                      FractionallySizedBox(
                        widthFactor: .55,
                        child: Container(
                          height: (height - 44) * (d['revenue'] as int) / max,
                          decoration: BoxDecoration(
                            color: d['date'] == today ? AppColors.gaugeGreen : AppColors.navySoft.withValues(alpha: .8),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 16,
                        child: Text(shortDays()[DateTime.parse(d['date'] as String).weekday - 1].replaceAll('.', ''), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Chiffre d\'affaires TTC'), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        Text(
          dt(total),
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.navy, fontFeatures: [FontFeature.tabularFigures()]),
        ),
        const SizedBox(height: 10),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (!box.hasBoundedHeight) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                header,
                SizedBox(height: 130, child: bars(130)),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              Expanded(child: LayoutBuilder(builder: (context, b) => bars(b.maxHeight))),
            ],
          ),
        );
      },
    );
  }
}
