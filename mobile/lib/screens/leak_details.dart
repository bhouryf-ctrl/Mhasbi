import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/charts.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'leak_screen.dart';
import 'shelf_parts.dart';
import 'subscription_screen.dart';

/// Libellé, ton et icône d'un statut anti-fuite.
({String label, PillTone tone, IconData icon}) leakStatus(String? status) => switch (status) {
  'leak' => (label: tr('Fuite probable'), tone: PillTone.terracotta, icon: Symbols.warning_rounded),
  'watch' => (label: tr('À surveiller'), tone: PillTone.warning, icon: Symbols.visibility_rounded),
  'normal' => (label: tr('Normal'), tone: PillTone.success, icon: Symbols.check_circle_rounded),
  'unmeasured' => (label: tr('Stock pas compté'), tone: PillTone.neutral, icon: Symbols.help_rounded),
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
        builder: (_) => BandPage(title: title, body: body),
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

Color _cellColor(Json? c) {
  final p = Palette.current;
  if (c == null) return p.surfaceAlt;
  return switch (c['status'] as String?) {
    'leak' => p.terracotta,
    'watch' => p.accent,
    'normal' => p.successSoft,
    // Caisse juste mais stock pas compté : gris, pas vert
    'unmeasured' => p.border,
    _ => (c['incomplete'] as int? ?? 0) > 0 ? p.border : p.surfaceAlt,
  };
}

/// Jours × services : une case par service, colorée par le pire statut ; défile à l'horizontale.
class LeakHeatmap extends StatelessWidget {
  const LeakHeatmap(this.heat, {super.key});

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
                child: Text(d.substring(8), textAlign: TextAlign.center, style: TypeScale.small.copyWith(fontSize: 13)),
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
                        borderRadius: BorderRadius.circular(Radii.tag),
                        onTap: cell(d, s) == null ? null : () => openLeakDetail(context, '${date(d, long: true)} · ${s == null ? tr('Journée') : trServer(s)}', LeakServiceTicket(day: d, service: s)),
                        child: Container(
                          width: size,
                          height: size,
                          decoration: BoxDecoration(
                            color: _cellColor(cell(d, s)),
                            borderRadius: BorderRadius.circular(Radii.tag),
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
            for (final (status, label) in [
              ('normal', tr('Normal')),
              ('watch', tr('À surveiller')),
              ('leak', tr('Fuite probable')),
              ('unmeasured', tr('Stock pas compté')),
              (null, tr('Pas de donnée')),
            ])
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
                  Text(label, style: TypeScale.small.copyWith(fontSize: 13)),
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
                  if (series.length < 2)
                    SizedBox(
                      height: 120,
                      child: Center(
                        child: Text(tr('Il faut au moins deux jours comptés pour tracer la courbe.'), style: TypeScale.small, textAlign: TextAlign.center),
                      ),
                    )
                  else
                    TrendChart(
                      // Attendu = ventes × composition + pertes déclarées ; l'écart avec le réel est la fuite non expliquée
                      values: [for (final s in series) (s['real'] as int).toDouble()],
                      compare: [for (final s in series) ((s['expected'] as int) + (s['losses'] as int)).toDouble()],
                      labels: [for (final s in series) date(s['day'] as String)],
                      labelEvery: (series.length / 5).ceil().clamp(1, 31),
                      color: p.terracotta,
                      valueLabel: tr('Réel'),
                      compareLabel: tr('Attendu'),
                      height: 180,
                      semantics: tr('Attendu et réel sur {0} jours.', [series.length]),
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
                                child: LinearProgressIndicator(value: (a['share'] as num) / 100, minHeight: 8, color: Charts.rank, backgroundColor: p.surfaceAlt),
                              ),
                            ),
                            SizedBox(
                              width: 56,
                              child: Text(percent(a['share'] as num), textAlign: TextAlign.right, style: TypeScale.small),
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
      Text(label, style: TypeScale.small.copyWith(fontSize: 13)),
    ],
  );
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
                child: Text(left, style: mono.copyWith(fontWeight: bold ? FontWeight.w600 : null)),
              ),
              const SizedBox(width: Space.s),
              Text(
                right,
                style: mono.copyWith(color: color, fontWeight: bold ? FontWeight.w600 : null),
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
                    style: mono.copyWith(fontWeight: FontWeight.w600),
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
                  line(tr('Écart non expliqué'), dt(d['cash'] as int)),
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
    return BandPage(
      title: tr('Anti-fuite par équipe'),
      body: me?.has('leak_team') ?? true
          ? Loader<Json>(load: () async => (await api.get('/api/leaks/team', {'weeks': '4'})) as Json, builder: (context, d, reload) => _teamContent(context, d))
          : const Padding(
              padding: EdgeInsets.all(18),
              child: LeakLocked(feature: 'leak_team'),
            ),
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
                framed: true,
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
                      tr('Stock {0} · Caisse {1}', [dt(l['stock'] as int), dt(l['money'] as int)]),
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

/// Fermé par la formule : ce que l'écran apporte, et la formule qui l'ouvre.
class LeakLocked extends StatelessWidget {
  const LeakLocked({super.key, required this.feature});

  final String feature;

  @override
  Widget build(BuildContext context) => Solo(
    child: Blank(
      icon: Symbols.lock_rounded,
      title: feature == 'leak_team' ? tr('Inclus dans Premium') : tr('Inclus dans Pro et Premium'),
      text: [
        feature == 'leak_team' ? tr('Compare les écarts selon l\'équipe présente.') : tr('Compare le stock compté aux ventes et aux achats.'),
        if (!(SessionScope.of(context).me?.isOwner ?? false)) tr('Demandez au propriétaire de choisir cette formule.'),
      ].join('\n'),
      action: feature == 'leak_team' && (SessionScope.of(context).me?.isOwner ?? false)
          ? FilledButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SubscriptionScreen(feature: feature))),
              child: Text(tr('Voir les formules')),
            )
          : null,
    ),
  );
}
