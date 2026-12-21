import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'subscription_screen.dart';

/// Contrôle anti-fuite : ce que les ventes auraient dû consommer (ventes × compositions), comparé à
/// ce qui est vraiment sorti du stock (comptage de début + livraisons − comptage de fin), pertes
/// déclarées à part ; plus l'argent qui manque en caisse.
class LeakScreen extends StatefulWidget {
  const LeakScreen({super.key});

  @override
  State<LeakScreen> createState() => _LeakScreenState();
}

/// Libellé, ton et icône d'un statut anti-fuite.
({String label, PillTone tone, IconData icon}) leakStatus(String? status) => switch (status) {
  'leak' => (label: tr('Fuite probable'), tone: PillTone.terracotta, icon: Symbols.warning_rounded),
  'watch' => (label: tr('À surveiller'), tone: PillTone.warning, icon: Symbols.visibility_rounded),
  'normal' => (label: tr('Normal'), tone: PillTone.success, icon: Symbols.check_circle_rounded),
  _ => (label: tr('Données incomplètes'), tone: PillTone.neutral, icon: Symbols.help_rounded),
};

Widget leakPill(String? status, {bool dense = true}) {
  final s = leakStatus(status);
  return StatusPill(s.label, tone: s.tone, icon: s.icon, dense: dense);
}

/// Sur téléphone, le détail s'ouvre dans une feuille du bas ; sur grand écran, en page.
Future<void> openLeakDetail(BuildContext context, String title, Widget body) {
  if (isWide(context)) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: body,
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scroll) => PrimaryScrollController(controller: scroll, child: body),
    ),
  );
}

class _LeakScreenState extends State<LeakScreen> {
  String _period = 'month';
  String? _service;
  final String _date = isoDate(DateTime.now());

  String get _heroLabel => switch (_period) {
    'service' => tr('Fuite estimée ce service'),
    'day' => tr('Fuite estimée aujourd\'hui'),
    'week' => tr('Fuite estimée cette semaine'),
    _ => tr('Fuite estimée ce mois'),
  };

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final api = SessionScope.api(context);
    final locked = !(me?.has('leak_control') ?? true);
    return Scaffold(
      appBar: Navigator.canPop(context) ? AppBar(toolbarHeight: 48) : null,
      body: locked
          ? LockedPreview(plan: 'Pro', feature: 'leak_control', child: _content(context, _sample, () async {}))
          : Loader<Json>(key: ValueKey('$_period|$_service'), load: () async => (await api.get('/api/leaks', {'period': _period, 'date': _date, 'service': ?_service})) as Json, builder: _content),
    );
  }

  Widget _content(BuildContext context, Json data, Future<void> Function() reload) {
    final services = (data['services'] as List? ?? const []).cast<String>();
    final hero = data['hero'] as Json;
    final top = (data['top'] as List).cast<Json>();
    final insights = (data['insights'] as List).cast<String>();
    final reliability = data['reliability'] as Json;
    final heat = data['heatmap'] as Json;

    final me = SessionScope.of(context).me;
    final periods = [('service', tr('Service')), ('day', tr('Jour')), ('week', tr('Semaine')), ('month', tr('Mois'))];
    final filters = Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (key, label) in periods) FilterPill(label: label, selected: _period == key, onTap: () => setState(() => _period = key)),
        if (services.isNotEmpty) ...[
          Container(
            width: 1,
            height: 24,
            margin: const EdgeInsets.symmetric(horizontal: Space.xs),
            color: Palette.current.border,
          ),
          if (_period != 'service') FilterPill(label: tr('Tous les services'), selected: _service == null, onTap: () => setState(() => _service = null)),
          for (final s in services)
            FilterPill(
              label: trServer(s),
              icon: Symbols.schedule_rounded,
              selected: _service == s || (_period == 'service' && _service == null && data['service'] == s),
              onTap: () => setState(() => _service = s),
            ),
        ],
      ],
    );

    final heroCard = _Hero(label: _heroLabel, hero: hero);
    final topCard = _Panel(
      title: tr('Les 5 plus gros écarts'),
      child: top.isEmpty
          ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Aucun écart de stock'), message: tr('Les produits comptés sont dans leurs tolérances.'))
          : Column(children: [for (final p in top) _TopRow(p)]),
    );
    final heatCard = _Panel(
      title: tr('Jours et services'),
      trailing: Text(tr('Touchez une case'), style: TypeScale.small),
      child: _Heatmap(heat),
    );
    final insightCard = _Panel(
      title: tr('En une phrase'),
      child: Column(
        children: [
          for (final s in insights)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(Symbols.lightbulb_rounded, size: 18, color: Palette.current.accentInk),
                  ),
                  const SizedBox(width: Space.xs),
                  Expanded(child: Text(trServer(s), style: TypeScale.body)),
                ],
              ),
            ),
          if (insights.isEmpty) Text(tr('Pas encore assez de données.'), style: TypeScale.small),
        ],
      ),
    );

    return PageBody(
      children: [
        PageHeader(
          title: tr('Contrôle anti-fuite'),
          subtitle: tr('Ce que les ventes auraient dû consommer, comparé à ce qui est vraiment sorti du stock.'),
          actions: [
            if ((me?.has('leak_control') ?? false) && (me?.shows('leak_team') ?? false))
              GuideTarget(
                'leak.team',
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LeakTeamScreen())),
                  icon: Icon(me?.locked('leak_team') ?? false ? Symbols.lock_rounded : Symbols.groups_rounded, size: 20),
                  label: Text(tr('Par équipe')),
                ),
              ),
          ],
        ),
        const SizedBox(height: Space.s),
        GuideTarget('leak.filters', child: filters),
        const SizedBox(height: Space.m),
        TwoPane(
          main: [
            heroCard,
            const SizedBox(height: Space.m),
            GuideTarget('leak.heatmap', child: heatCard),
            const SizedBox(height: Space.m),
            GuideTarget('leak.top', child: topCard),
          ],
          side: [
            GuideTarget('leak.reliability', child: _Reliability(reliability)),
            const SizedBox(height: Space.m),
            insightCard,
          ],
          sideFirstOnPhone: false,
        ),
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Surface(
    padding: const EdgeInsets.all(Space.m),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: TypeScale.h3)),
            ?trailing,
          ],
        ),
        const SizedBox(height: Space.s),
        child,
      ],
    ),
  );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.label, required this.hero});

  final String label;
  final Json hero;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final change = (hero['change'] as num?)?.toDouble();
    const onHero = Color(0xFFFFFFFF);
    const soft = Color(0xCCFFFFFF);
    return Container(
      decoration: BoxDecoration(color: p.hero, borderRadius: BorderRadius.circular(Radii.hero), boxShadow: Shadows.md),
      child: Container(
        padding: const EdgeInsets.all(Space.l),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.hero),
          gradient: RadialGradient(
            center: AlignmentDirectional.topEnd.resolve(Directionality.of(context)),
            radius: 1.2,
            colors: [p.terracotta.withValues(alpha: .22), p.terracotta.withValues(alpha: 0)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                const Icon(Symbols.shield_rounded, color: soft, size: 20),
                const SizedBox(width: Space.xs),
                Expanded(
                  child: Text(label, style: TypeScale.label.copyWith(color: soft)),
                ),
              ],
            ),
            const SizedBox(height: Space.s),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  child: CountUp(
                    value: hero['total'] as int,
                    builder: (context, v) => Amount(v.round(), size: 44, color: onHero),
                  ),
                ),
                const SizedBox(width: Space.s),
                if (change != null) DeltaPill(change, upIsGood: false),
              ],
            ),
            const SizedBox(height: Space.s),
            Text('${tr('Stock')} : ${dt(hero['stock'] as int)}  ·  ${tr('Argent')} : ${dt(hero['money'] as int)}', style: TypeScale.body.copyWith(color: soft)),
            if (hero['previous'] != null && (hero['previous'] as int) > 0) ...[
              const SizedBox(height: Space.xxs),
              Text(tr('Période précédente : {0}', [dt(hero['previous'] as int)]), style: TypeScale.small.copyWith(color: const Color(0x99FFFFFF))),
            ],
          ],
        ),
      ),
    );
  }
}

class _Reliability extends StatelessWidget {
  const _Reliability(this.data);

  final Json data;

  @override
  Widget build(BuildContext context) {
    final level = data['level'] as String;
    final reasons = (data['reasons'] as List).cast<Json>();
    final score = (data['score'] as num?)?.toDouble() ?? 0;
    final (label, tone) = switch (level) {
      'good' => (tr('Fiables'), PillTone.success),
      'partial' => (tr('En partie fiables'), PillTone.accent),
      _ => (tr('Peu fiables'), PillTone.warning),
    };
    return _Panel(
      title: tr('Fiabilité des données'),
      trailing: StatusPill(label, tone: tone, dense: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              level == 'none'
                  ? Container(
                      width: 92,
                      height: 92,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Palette.current.border, width: 9),
                      ),
                      child: Text('—', style: TypeScale.bricolage(22)),
                    )
                  : RingGauge(value: score / 100, size: 92),
              const SizedBox(width: Space.m),
              Expanded(child: Text(trServer(data['message'] as String), style: TypeScale.small)),
            ],
          ),
          if (reasons.isNotEmpty) ...[
            const SizedBox(height: Space.s),
            for (final r in reasons.take(3))
              Padding(
                padding: const EdgeInsets.only(top: Space.xxs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Symbols.fact_check_rounded, size: 16, color: Palette.current.inkMuted),
                    ),
                    const SizedBox(width: Space.xs),
                    Expanded(child: Text('${r['product']} : ${trServer(r['reason'] as String)}', style: TypeScale.small)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _TopRow extends StatelessWidget {
  const _TopRow(this.p);

  final Json p;

  @override
  Widget build(BuildContext context) {
    final pal = Palette.current;
    final unit = p['unit'] as String;
    final expected = p['expected'] as int;
    final real = p['real'] as int;
    // Chaque produit à sa propre échelle : on compare l'attendu et le réel, pas des litres à des unités
    final max = math.max(1, math.max(expected, real));
    Widget bar(String label, int value, Color color) => Row(
      children: [
        SizedBox(width: 64, child: Text(label, style: TypeScale.small)),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => Align(
              alignment: AlignmentDirectional.centerStart,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: value / max),
                duration: Motion.of(context, Motion.count),
                curve: Motion.curve,
                builder: (context, t, _) => Container(
                  height: 8,
                  width: box.maxWidth * t.clamp(0, 1),
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(Radii.pill)),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: Space.xs),
        SizedBox(
          width: 72,
          child: Text(quantity(value, unit), style: TypeScale.small, textAlign: TextAlign.end),
        ),
      ],
    );
    return InkWell(
      borderRadius: BorderRadius.circular(Radii.field),
      onTap: () => openLeakDetail(context, p['product'] as String, LeakProductView(productId: p['productId'] as int)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs, horizontal: Space.xxs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(p['product'] as String, style: TypeScale.body.copyWith(fontWeight: FontWeight.w600)),
                ),
                leakPill(p['status'] as String?),
              ],
            ),
            const SizedBox(height: Space.xxs),
            bar(tr('Attendu'), expected, pal.primary.withValues(alpha: .55)),
            const SizedBox(height: 3),
            bar(tr('Réel'), real, pal.terracotta),
            const SizedBox(height: Space.xxs),
            Text(
              '${tr('Écart')} : ${quantity(p['gap'] as int, unit)}${p['gapPct'] == null ? '' : ' (${percent(p['gapPct'] as num)})'} · ${dt(p['gapValue'] as int)}'
              '${(p['losses'] as int) > 0 ? ' · ${tr('pertes déclarées')} ${quantity(p['losses'] as int, unit)}' : ''}',
              style: TypeScale.small.copyWith(color: pal.inkSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

Color _cellColor(Json? c) {
  final p = Palette.current;
  if (c == null) return p.surfaceAlt;
  return switch (c['status'] as String?) {
    'leak' => p.terracotta,
    'watch' => p.accent,
    'normal' => p.successSoft,
    _ => (c['incomplete'] as int? ?? 0) > 0 ? p.border : p.surfaceAlt,
  };
}

/// Jours × services : une case par service, colorée par le pire statut ; défile à l'horizontale.
class _Heatmap extends StatelessWidget {
  const _Heatmap(this.heat);

  final Json heat;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final days = (heat['days'] as List).cast<String>();
    final cells = (heat['cells'] as List).cast<Json>();
    final services = [...(heat['services'] as List).cast<String>()];
    final hasDay = cells.any((c) => c['service'] == null);
    final rows = [...services.map<String?>((s) => s), if (hasDay) null];
    Json? cell(String day, String? s) => cells.where((c) => c['day'] == day && c['service'] == s).firstOrNull;
    const size = 30.0;
    final grid = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const SizedBox(width: 72),
            for (final d in days)
              SizedBox(
                width: size + 4,
                child: Text(d.substring(8), textAlign: TextAlign.center, style: TypeScale.small.copyWith(fontSize: 11)),
              ),
          ],
        ),
        for (final s in rows)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 72,
                  child: Text(s == null ? tr('Journée') : trServer(s), style: TypeScale.small, overflow: TextOverflow.fade, softWrap: false),
                ),
                for (final d in days)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Tooltip(
                      message: '${date(d)} · ${s == null ? tr('Journée') : trServer(s)}${cell(d, s) == null ? '' : ' · ${dt(cell(d, s)!['value'] as int)}'}',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: cell(d, s) == null ? null : () => openLeakDetail(context, '${date(d, long: true)} · ${s == null ? tr('Journée') : trServer(s)}', LeakServiceTicket(day: d, service: s)),
                        child: Container(
                          width: size,
                          height: size,
                          decoration: BoxDecoration(
                            color: _cellColor(cell(d, s)),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: p.border.withValues(alpha: .6)),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: Space.s),
        Wrap(
          spacing: Space.s,
          runSpacing: Space.xxs,
          children: [
            for (final (status, label) in [('normal', tr('Normal')), ('watch', tr('À surveiller')), ('leak', tr('Fuite probable')), (null, tr('Pas de donnée'))])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: _cellColor(status == null ? null : {'status': status}),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: p.border),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(label, style: TypeScale.small.copyWith(fontSize: 12)),
                ],
              ),
          ],
        ),
      ],
    );
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: grid);
  }
}

/// Détail d'un produit : courbe attendu / réel (écart en terracotta), périodes, articles, tolérance.
class LeakProductView extends StatelessWidget {
  const LeakProductView({super.key, required this.productId});

  final int productId;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<Json>(
      load: () async => (await api.get('/api/leaks/products/$productId')) as Json,
      builder: (context, d, reload) {
        final p = Palette.current;
        final unit = d['unit'] as String;
        final totals = d['totals'] as Json;
        final series = (d['series'] as List).cast<Json>();
        final periods = (d['periods'] as List).cast<Json>();
        final articles = (d['articles'] as List).cast<Json>();
        return ScreenList(
          maxWidth: 900,
          children: [
            Row(
              children: [
                Expanded(child: Text(d['product'] as String, style: TypeScale.h2)),
                leakPill(totals['status'] as String?, dense: false),
              ],
            ),
            const SizedBox(height: Space.xxs),
            Text(
              tr('{0} derniers jours · tolérance {1} %', [periods.isEmpty ? 30 : DateTime.parse(d['to'] as String).difference(DateTime.parse(d['from'] as String)).inDays + 1, d['tolerance']]),
              style: TypeScale.small,
            ),
            const SizedBox(height: Space.m),
            Wrap(
              spacing: Space.l,
              runSpacing: Space.s,
              children: [
                _Figure(tr('Attendu'), quantity(totals['expected'] as int, unit)),
                _Figure(tr('Réel'), quantity(totals['real'] as int, unit)),
                _Figure(tr('Pertes déclarées'), quantity(totals['losses'] as int, unit)),
                _Figure(tr('Écart non expliqué'), '${quantity(totals['gap'] as int, unit)}${totals['gapPct'] == null ? '' : ' · ${percent(totals['gapPct'] as num)}'}', color: p.terracottaInk),
                _Figure(tr('Valeur'), dt(totals['gapValue'] as int), color: p.terracottaInk),
              ],
            ),
            const SizedBox(height: Space.m),
            Surface(
              padding: const EdgeInsets.fromLTRB(Space.s, Space.m, Space.s, Space.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Attendu et réel, jour par jour'), style: TypeScale.h3),
                  const SizedBox(height: Space.s),
                  SizedBox(
                    height: 180,
                    child: series.length < 2
                        ? Center(
                            child: Text(tr('Il faut au moins deux jours comptés pour tracer la courbe.'), style: TypeScale.small, textAlign: TextAlign.center),
                          )
                        : _GapChart(series),
                  ),
                  const SizedBox(height: Space.xs),
                  Wrap(spacing: Space.m, children: [_Legend(p.primary, tr('Attendu (ventes × composition + pertes déclarées)')), _Legend(p.terracotta, tr('Réel (sorti du stock)'))]),
                ],
              ),
            ),
            SectionTitle(tr('Articles qui utilisent ce produit')),
            if (articles.isEmpty)
              Notice(tr('Aucun article vendu sur la période n\'utilise ce produit dans sa composition.'), tone: Tone.info, icon: Symbols.info_rounded)
            else
              Surface(
                child: Column(
                  children: [
                    for (final a in articles)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.xxs),
                        child: Row(
                          children: [
                            Expanded(flex: 3, child: Text('${a['article']} · ${a['sold']} × ${quantity(a['perUnit'] as int, unit)}', style: TypeScale.body)),
                            Expanded(
                              flex: 2,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(Radii.pill),
                                child: LinearProgressIndicator(value: (a['share'] as num) / 100, minHeight: 8, color: p.accent, backgroundColor: p.surfaceAlt),
                              ),
                            ),
                            SizedBox(
                              width: 56,
                              child: Text(percent(a['share'] as num), textAlign: TextAlign.end, style: TypeScale.small),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            SectionTitle(tr('Services')),
            RowsCard(
              empty: tr('Pas encore de comptage pour ce produit.'),
              children: [
                for (final r in periods)
                  InfoRow(
                    label: '${date(r['day'] as String, weekday: true)} · ${r['service'] == null ? tr('Journée') : trServer(r['service'] as String)}',
                    sub: r['incomplete'] != null
                        ? trServer(r['incomplete'] as String)
                        : '${tr('Attendu')} ${quantity(r['expected'] as int, unit)} · ${tr('Réel')} ${quantity(r['real'] as int, unit)}${(r['losses'] as int) > 0 ? ' · ${tr('pertes')} ${quantity(r['losses'] as int, unit)}' : ''}',
                    value: r['gap'] == null ? null : quantity(r['gap'] as int, unit),
                    valueSub: r['gapValue'] == null ? null : dt(r['gapValue'] as int),
                    leading: Icon(leakStatus(r['status'] as String?).icon, color: _cellColor({'status': r['status'], 'incomplete': 1}) == p.border ? p.inkMuted : null),
                  ),
              ],
            ),
            SectionTitle(tr('Tolérance')),
            _ToleranceEditor(productId: productId, initial: d['tolerance'] as int, onSaved: reload),
          ],
        );
      },
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, {this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: TypeScale.small),
      Text(value, style: TypeScale.bricolage(18, weight: 700).copyWith(color: color ?? Palette.current.ink)),
    ],
  );
}

class _Legend extends StatelessWidget {
  const _Legend(this.color, this.label);

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 14, height: 3, color: color),
      const SizedBox(width: 6),
      Text(label, style: TypeScale.small.copyWith(fontSize: 12)),
    ],
  );
}

class _GapChart extends StatelessWidget {
  const _GapChart(this.series);

  final List<Json> series;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Motion.of(context, Motion.page),
    curve: Motion.curve,
    builder: (context, t, _) => CustomPaint(
      size: Size.infinite,
      painter: _GapPainter(
        // Attendu = ventes × composition + pertes déclarées : l'aire entre les deux courbes est l'écart non expliqué
        expected: [for (final s in series) ((s['expected'] as int) + (s['losses'] as int)).toDouble()],
        real: [for (final s in series) (s['real'] as int).toDouble()],
        progress: t,
        rtl: Directionality.of(context) == TextDirection.rtl,
      ),
    ),
  );
}

class _GapPainter extends CustomPainter {
  _GapPainter({required this.expected, required this.real, required this.progress, required this.rtl});

  final List<double> expected;
  final List<double> real;
  final double progress;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Palette.current;
    final top = [...expected, ...real].fold<double>(1, math.max) * 1.1;
    final n = expected.length;
    Offset at(int i, double v) {
      final x = n == 1 ? size.width / 2 : size.width * i / (n - 1);
      return Offset(rtl ? size.width - x : x, size.height - size.height * (v / top) * progress);
    }

    final grid = Paint()
      ..color = p.border
      ..strokeWidth = 1;
    for (var k = 0; k <= 3; k++) {
      final y = size.height * k / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    // Aire de l'écart : là où le réel dépasse l'attendu, en terracotta
    final gap = Path();
    for (var i = 0; i < n; i++) {
      final o = at(i, math.max(real[i], expected[i]));
      i == 0 ? gap.moveTo(o.dx, o.dy) : gap.lineTo(o.dx, o.dy);
    }
    for (var i = n - 1; i >= 0; i--) {
      final o = at(i, expected[i]);
      gap.lineTo(o.dx, o.dy);
    }
    gap.close();
    canvas.drawPath(gap, Paint()..color = p.terracotta.withValues(alpha: .28));

    void line(List<double> values, Color color) {
      final path = Path();
      for (var i = 0; i < n; i++) {
        final o = at(i, values[i]);
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
      for (var i = 0; i < n; i++) {
        canvas.drawCircle(at(i, values[i]), 3, Paint()..color = color);
      }
    }

    line(expected, p.primary);
    line(real, p.terracotta);
  }

  @override
  bool shouldRepaint(_GapPainter old) => old.progress != progress || old.expected != expected || old.real != real;
}

class _ToleranceEditor extends StatefulWidget {
  const _ToleranceEditor({required this.productId, required this.initial, required this.onSaved});

  final int productId;
  final int initial;
  final Future<void> Function() onSaved;

  @override
  State<_ToleranceEditor> createState() => _ToleranceEditorState();
}

class _ToleranceEditorState extends State<_ToleranceEditor> {
  late double _value = widget.initial.toDouble();
  bool _saving = false;

  @override
  Widget build(BuildContext context) => Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Un écart jusqu\'à {0} % de la consommation attendue est normal (mousse de lait, purge du moulin…). Jusqu\'au double : à surveiller. Au-delà : fuite probable.', [_value.round()]),
          style: TypeScale.small.copyWith(fontSize: 14),
        ),
        Row(
          children: [
            Expanded(
              child: Slider(value: _value, min: 1, max: 30, divisions: 29, label: '${_value.round()} %', onChanged: (v) => setState(() => _value = v)),
            ),
            Text('${_value.round()} %', style: TypeScale.h3),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(
            onPressed: _saving || _value.round() == widget.initial
                ? null
                : () async {
                    setState(() => _saving = true);
                    try {
                      await SessionScope.api(context).put('/api/leaks/products/${widget.productId}/tolerance', {'tolerance': _value.round()});
                      if (context.mounted) showDone(context, tr('Tolérance enregistrée.'));
                      await widget.onSaved();
                    } catch (e) {
                      if (context.mounted) showError(context, e);
                    } finally {
                      if (mounted) setState(() => _saving = false);
                    }
                  },
            child: Text(tr('Enregistrer')),
          ),
        ),
      ],
    ),
  );
}

/// Un service en détail, présenté comme un ticket de caisse.
class LeakServiceTicket extends StatelessWidget {
  const LeakServiceTicket({super.key, required this.day, this.service});

  final String day;
  final String? service;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<Json>(
      load: () async => (await api.get('/api/leaks/service', {'date': day, 'service': ?service})) as Json,
      builder: (context, d, reload) {
        final p = Palette.current;
        final team = (d['team'] as List).cast<Json>();
        final products = (d['products'] as List).cast<Json>();
        final money = (d['money'] as List).cast<Json>();
        final mono = TypeScale.plex(14, weight: FontWeight.w500).copyWith(color: p.ink, fontFeatures: const [ui.FontFeature.tabularFigures()]);
        Widget line(String left, String right, {Color? color, bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(left, style: mono.copyWith(fontWeight: bold ? FontWeight.w700 : null)),
              ),
              const SizedBox(width: Space.s),
              Text(
                right,
                style: mono.copyWith(color: color, fontWeight: bold ? FontWeight.w700 : null),
              ),
            ],
          ),
        );
        return ScreenList(
          maxWidth: 520,
          children: [
            Container(
              padding: const EdgeInsets.all(Space.l),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(Radii.field),
                border: Border.all(color: p.border),
                boxShadow: Shadows.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(Symbols.receipt_long_rounded, color: p.inkSecondary),
                  const SizedBox(height: Space.xs),
                  Text(
                    date(d['date'] as String, long: true, weekday: true).toUpperCase(),
                    textAlign: TextAlign.center,
                    style: mono.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(d['service'] == null ? tr('Journée entière') : tr('Service du {0}', [trServer(d['service'] as String)]), textAlign: TextAlign.center, style: mono),
                  const SizedBox(height: Space.s),
                  Center(child: leakPill(d['status'] as String?, dense: false)),
                  const _Dashes(),
                  Text(tr('Équipe'), style: mono.copyWith(color: p.inkSecondary)),
                  const SizedBox(height: Space.xs),
                  if (team.isEmpty)
                    Text(tr('Personne au planning pour ce service.'), style: TypeScale.small)
                  else
                    Wrap(
                      spacing: Space.s,
                      runSpacing: Space.xs,
                      children: [
                        for (final m in team)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InitialsAvatar(m['name'] as String, size: 28),
                              const SizedBox(width: 6),
                              Text(m['name'] as String, style: TypeScale.body),
                            ],
                          ),
                      ],
                    ),
                  const _Dashes(),
                  Text(tr('Produits'), style: mono.copyWith(color: p.inkSecondary)),
                  if (products.isEmpty) Text(tr('Aucun comptage pour ce service.'), style: TypeScale.small),
                  for (final r in products)
                    r['incomplete'] != null
                        ? line(r['product'] as String, tr('incomplet'), color: p.inkMuted)
                        : line(
                            '${r['product']}  ${quantity(r['gap'] as int, r['unit'] as String)}${r['gapPct'] == null ? '' : ' (${percent(r['gapPct'] as num)})'}',
                            dt(r['gapValue'] as int),
                            color: r['status'] == 'leak' ? p.terracottaInk : (r['status'] == 'watch' ? p.warningInk : null),
                          ),
                  const _Dashes(),
                  Text(tr('Caisse'), style: mono.copyWith(color: p.inkSecondary)),
                  if (money.isEmpty) Text(tr('Caisse non comptée pour ce service.'), style: TypeScale.small),
                  for (final m in money)
                    line(
                      '${tr('Attendu')} ${dt(m['expected'] as int?)} · ${tr('compté')} ${dt(m['counted'] as int?)}',
                      dt(m['gap'] as int?, sign: true),
                      color: (m['gap'] as int) < 0 ? p.terracottaInk : null,
                    ),
                  const _Dashes(),
                  line(tr('Écart de stock'), dt(d['stock'] as int)),
                  line(tr('Argent non expliqué'), dt(d['cash'] as int)),
                  const SizedBox(height: Space.xxs),
                  line(tr('TOTAL'), dt(d['total'] as int), bold: true, color: (d['total'] as int) > 0 ? p.terracottaInk : null),
                ],
              ),
            ),
            const SizedBox(height: Space.m),
            Text(tr('Un écart n\'est pas une preuve : vérifiez d\'abord les compositions, les comptages et les pertes non déclarées.'), style: TypeScale.small, textAlign: TextAlign.center),
          ],
        );
      },
    );
  }
}

class _Dashes extends StatelessWidget {
  const _Dashes();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Space.s),
    child: LayoutBuilder(
      builder: (context, box) => Text(
        List.filled((box.maxWidth / 4).floor(), '-').join(),
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: TypeScale.small.copyWith(color: Palette.current.borderStrong, letterSpacing: 1),
      ),
    ),
  );
}

/// Écarts selon la composition de l'équipe (formule Premium, propriétaire et gérant).
class LeakTeamScreen extends StatelessWidget {
  const LeakTeamScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final api = SessionScope.api(context);
    final locked = !(me?.has('leak_team') ?? true);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Anti-fuite par équipe'))),
      body: locked
          ? LockedPreview(plan: 'Premium', feature: 'leak_team', child: _teamContent(context, _teamSample))
          : Loader<Json>(load: () async => (await api.get('/api/leaks/team', {'weeks': '4'})) as Json, builder: (context, d, reload) => _teamContent(context, d)),
    );
  }

  Widget _teamContent(BuildContext context, Json d) {
    final p = Palette.current;
    final groups = (d['groups'] as List).cast<Json>();
    final average = d['average'] as int;
    return ScreenList(
      maxWidth: 900,
      children: [
        Text(tr('Les 4 dernières semaines, selon qui travaillait pendant chaque service.'), style: TypeScale.small.copyWith(fontSize: 14)),
        const SizedBox(height: Space.m),
        Notice(trServer(d['note'] as String), tone: Tone.info, icon: Symbols.balance_rounded),
        const SizedBox(height: Space.s),
        Text(tr('Écart moyen sur tous les services : {0}', [dt(average)]), style: TypeScale.small.copyWith(fontSize: 14)),
        const SizedBox(height: Space.s),
        if (groups.isEmpty)
          EmptyState(
            art: EmptyArt.notebook,
            title: tr('Pas encore assez de services comptés'),
            message: tr('Faites la passation à chaque fin de service et remplissez le planning : les compositions apparaîtront ici.'),
          ),
        for (final g in groups)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 32.0 + 22 * (math.min((g['team'] as List).length, 5) - 1),
                        height: 32,
                        child: Stack(
                          children: [
                            for (final (i, n) in (g['team'] as List).cast<String>().take(5).indexed)
                              PositionedDirectional(
                                start: 22.0 * i,
                                child: Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(shape: BoxShape.circle, color: p.surface),
                                  child: InitialsAvatar(n, size: 28),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      StatusPill(tr('{0} / service', [dt(g['average'] as int)]), tone: (g['average'] as int) > average * 1.5 && average > 0 ? PillTone.terracotta : PillTone.neutral, dense: true),
                    ],
                  ),
                  const SizedBox(height: Space.xs),
                  Text(trServer(g['sentence'] as String), style: TypeScale.body),
                  const SizedBox(height: Space.xxs),
                  Text(
                    tr('{0} services · total {1}{2}', [
                      g['services'],
                      dt(g['total'] as int),
                      (g['leaks'] as int) > 0 ? ' · ${tr('{0} avec fuite probable', [g['leaks']])}' : '',
                    ]),
                    style: TypeScale.small,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Aperçu flouté d'un écran hors formule, avec la formule qui l'ouvre.
class LockedPreview extends StatelessWidget {
  const LockedPreview({super.key, required this.plan, required this.feature, required this.child});

  final String plan;
  final String feature;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final owner = SessionScope.of(context).me?.isOwner ?? false;
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: Opacity(opacity: .75, child: child),
              ),
            ),
          ),
        ),
        Positioned.fill(child: ColoredBox(color: p.background.withValues(alpha: .35))),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.l),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Surface(
                elevated: true,
                padding: const EdgeInsets.all(Space.l),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(color: p.accentSoft, shape: BoxShape.circle),
                      child: Icon(Symbols.shield_lock_rounded, color: p.accentInk, size: 30),
                    ),
                    const SizedBox(height: Space.m),
                    Text(tr('Disponible dans la formule {0}', [plan]), style: TypeScale.h2, textAlign: TextAlign.center),
                    const SizedBox(height: Space.xs),
                    Text(
                      feature == 'partners'
                          ? tr('Proposez des remises aux entreprises, clubs et écoles voisins : cartes membres, codes, rapport du mois et facturation, sans jamais fausser la caisse.')
                          : feature == 'evening_summary'
                          ? tr('Chaque soir, vos ventes, vos sorties d\'argent, la caisse et la fuite estimée arrivent sur votre WhatsApp.')
                          : feature == 'leak_team'
                          ? tr('Voyez les écarts selon la composition de l\'équipe et recevez une alerte dès qu\'une fuite probable apparaît.')
                          : tr('Mhasbi compare ce que vos ventes auraient dû consommer à ce qui est vraiment sorti du stock, et vous montre où part l\'argent.'),
                      style: TypeScale.body.copyWith(color: p.inkSecondary),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: Space.l),
                    if (owner)
                      FilledButton.icon(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SubscriptionScreen(feature: feature))),
                        icon: const Icon(Symbols.workspace_premium_rounded),
                        label: Text(tr('Voir les formules')),
                      )
                    else
                      Text(tr('Demandez au propriétaire de choisir cette formule.'), style: TypeScale.small, textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Exemple affiché flouté derrière le cadenas.
final Json _sample = {
  'services': ['Matin', 'Soir'],
  'hero': {'total': 186400, 'stock': 151400, 'money': 35000, 'previous': 210000, 'change': -11.2},
  'top': [
    {'productId': 0, 'product': 'Café en grain', 'unit': 'g', 'expected': 18400, 'real': 20100, 'losses': 0, 'gap': 1700, 'gapPct': 9.2, 'gapValue': 54400, 'status': 'watch'},
    {'productId': 0, 'product': 'Charbon chicha', 'unit': 'u', 'expected': 900, 'real': 1040, 'losses': 0, 'gap': 140, 'gapPct': 15.6, 'gapValue': 42000, 'status': 'leak'},
    {'productId': 0, 'product': 'Lait', 'unit': 'ml', 'expected': 64000, 'real': 66500, 'losses': 1000, 'gap': 1500, 'gapPct': 2.3, 'gapValue': 2700, 'status': 'normal'},
  ],
  'insights': ['« Café en grain » explique 36 % de la fuite de stock ce mois.', 'Le service du soir concentre 70 % des écarts de stock.'],
  'reliability': {'level': 'good', 'score': 94, 'message': 'Données fiables : presque toutes les périodes ont un comptage au début et à la fin.', 'reasons': <Json>[]},
  'heatmap': {
    'days': [for (var i = 1; i <= 14; i++) '2026-12-${i.toString().padLeft(2, '0')}'],
    'services': ['Matin', 'Soir'],
    'cells': [
      for (var i = 1; i <= 14; i++)
        for (final s in ['Matin', 'Soir'])
          {
            'day': '2026-12-${i.toString().padLeft(2, '0')}',
            'service': s,
            'value': 0,
            'status': (i * (s == 'Soir' ? 3 : 1)) % 7 == 0 ? 'leak' : ((i + (s == 'Soir' ? 1 : 0)) % 4 == 0 ? 'watch' : 'normal'),
            'incomplete': 0,
          },
    ],
  },
};

final Json _teamSample = {
  'average': 6200,
  'note': 'Un écart n\'est pas une preuve : vérifiez d\'abord les compositions, les comptages et les pertes non déclarées.',
  'groups': [
    {
      'team': ['Ali', 'Sami'],
      'services': 9,
      'total': 99000,
      'leaks': 3,
      'average': 11000,
      'sentence': 'Pendant les 9 services où travaillaient Ali et Sami, l\'écart moyen est de 11,000 DT par service.',
    },
    {
      'team': ['Ines', 'Sami'],
      'services': 12,
      'total': 48000,
      'leaks': 0,
      'average': 4000,
      'sentence': 'Pendant les 12 services où travaillaient Ines et Sami, l\'écart moyen est de 4,000 DT par service.',
    },
  ],
};

/// Ligne « Fuite estimée du jour » du résumé et de la journée ; rien si aucun comptage ni caisse comptée.
class LeakDayLine extends StatelessWidget {
  const LeakDayLine(this.leak, {super.key});

  final Json? leak;

  @override
  Widget build(BuildContext context) {
    final l = leak;
    if (l == null || ((l['counted'] as int? ?? 0) == 0 && (l['money'] as int? ?? 0) == 0)) return const SizedBox.shrink();
    final p = Palette.current;
    final total = l['total'] as int;
    final products = (l['products'] as List? ?? const []).cast<Json>();
    return Padding(
      padding: const EdgeInsets.only(top: Space.xs),
      child: Surface(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LeakScreen())),
        color: total > 0 ? p.terracottaSoft : null,
        child: Row(
          children: [
            Icon(Symbols.shield_rounded, color: total > 0 ? p.terracottaInk : p.successInk),
            const SizedBox(width: Space.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Fuite estimée du jour'), style: TypeScale.label),
                  Text(
                    [
                      tr('Stock {0} · Argent {1}', [dt(l['stock'] as int), dt(l['money'] as int)]),
                      if (products.isNotEmpty) products.map((p) => p['product']).join(', '),
                    ].join(' · '),
                    style: TypeScale.small,
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.s),
            Text(dt(total), style: TypeScale.bricolage(18, weight: 700).copyWith(color: total > 0 ? p.terracottaInk : p.ink)),
          ],
        ),
      ),
    );
  }
}
