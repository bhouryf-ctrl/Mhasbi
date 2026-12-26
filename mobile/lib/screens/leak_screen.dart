import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'article_form.dart';
import 'day_screen.dart';
import 'inventory_screen.dart';
import 'leak_details.dart';
import 'shelf_parts.dart';
import 'stock_screen.dart';
import 'subscription_screen.dart';

export 'leak_details.dart';

/// Contrôle anti-fuite : ce qui manque, le calcul en clair et les causes à vérifier, un produit à la fois ;
/// plus bas, les autres produits, l'argent, les services et la fiabilité des comptages.
class LeakScreen extends StatefulWidget {
  const LeakScreen({super.key});

  @override
  State<LeakScreen> createState() => _LeakScreenState();
}

class _LeakScreenState extends State<LeakScreen> {
  var _loader = GlobalKey<BandLoaderState<Json>>();
  final _scroll = ScrollController();
  String _period = 'month';
  String? _service;
  int? _product;

  /// Articles qui utilisent le produit affiché
  final _details = <int, Json>{};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<Json> _load() async {
    final data = await SessionScope.api(context).get('/api/leaks', {'period': _period, 'date': isoDate(businessToday()), 'service': ?_service}) as Json;
    if (!mounted) return data;
    data['all'] = await SessionScope.api(context).get('/api/products');
    if (!mounted) return data;
    _details.clear();
    if (_shown(data) case final p?) await _loadDetail(p['productId'] as int);
    return data;
  }

  Future<void> _loadDetail(int id) async {
    if (_details.containsKey(id)) return;
    try {
      _details[id] = await SessionScope.api(context).get('/api/leaks/products/$id') as Json;
    } catch (_) {
      // Le calcul reste affiché, sans la dose ni la recette
    }
  }

  Future<void> _reload() async => _loader.currentState?.reload();

  static List<Json> _measured(Json data) => (data['products'] as List).cast<Json>().where((p) => (p['complete'] as int) > 0).toList();

  static List<String> _notMeasured(Json data) {
    final done = {for (final p in _measured(data)) p['productId']};
    return [
      for (final p in (data['all'] as List).cast<Json>())
        if (!done.contains(p['id'])) p['name'] as String,
    ];
  }

  /// Produit affiché : celui choisi, sinon le plus gros écart.
  Json? _shown(Json data) {
    final list = _measured(data);
    return list.where((p) => p['productId'] == _product).firstOrNull ?? list.firstOrNull;
  }

  void _filter(VoidCallback change) => setState(() {
    change();
    _loader = GlobalKey();
  });

  Future<void> _count([int? id]) async {
    final products = await _products();
    if (products == null || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => InventoryScreen(products: products, only: id),
      ),
    );
    await _reload();
  }

  Future<List<Product>?> _products() async {
    try {
      return [for (final p in (await SessionScope.api(context).get('/api/products') as List).cast<Json>()) Product.fromJson(p)];
    } catch (e) {
      if (mounted) showError(context, e);
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final title = tr('Contrôle anti-fuite');
    if (!(me?.has('leak_control') ?? true)) {
      return BandPage(
        title: title,
        actions: [
          if (me?.isOwner ?? false)
            BandAction(
              icon: Symbols.workspace_premium_rounded,
              label: tr('Voir les formules'),
              primary: true,
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen(feature: 'leak_control'))),
            ),
        ],
        children: const [LeakLocked(feature: 'leak_control')],
      );
    }
    return BandLoader<Json>(
      key: _loader,
      title: title,
      load: _load,
      builder: (context, data, reload) {
        final shown = _shown(data);
        final measured = _measured(data).where((p) => p != shown).toList();
        final others = _notMeasured(data);
        return BandPage(
          title: title,
          onRefresh: reload,
          controller: _scroll,
          actions: [BandAction(icon: Symbols.checklist_rounded, label: tr('Faire un inventaire'), primary: true, onTap: _count)],
          children: [
            if (shown == null) ...[
              Solo(
                child: Blank(icon: Symbols.hourglass_empty_rounded, title: tr('Pas encore mesurable'), text: tr('Il faut deux inventaires du même produit.')),
              ),
              if (others.isNotEmpty) _notYet(others),
              _filters(data),
            ] else
              _columns(
                Panel(children: [_filters(data), ..._answer(shown)]),
                Stack2(
                  children: [
                    if ((shown['gap'] as int) > 0 && shown['status'] != 'normal') _causes(shown),
                    if (measured.isNotEmpty) GuideTarget('leak.top', child: _others(measured)),
                    if (others.isNotEmpty) _notYet(others),
                  ],
                ),
              ),
            _columns(
              Stack2(
                children: [
                  _money(data),
                  if ((data['insights'] as List).isNotEmpty)
                    Panel(
                      title: tr('À retenir'),
                      gap: 8,
                      children: [for (final s in (data['insights'] as List).cast<String>()) Text(trServer(s), style: Txt.body)],
                    ),
                ],
              ),
              Stack2(
                children: [
                  GuideTarget(
                    'leak.heatmap',
                    child: Panel(title: tr('Jours et services'), children: [LeakHeatmap(data['heatmap'] as Json)]),
                  ),
                  GuideTarget('leak.reliability', child: _reliability(data['reliability'] as Json)),
                ],
              ),
            ),
            if (me?.shows('leak_team') ?? false)
              MorePanel(
                items: [
                  MoreLine(
                    Symbols.groups_rounded,
                    tr('Écarts par équipe'),
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LeakTeamScreen())),
                    guideId: 'leak.team',
                    locked: me?.locked('leak_team') ?? false,
                  ),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _columns(Widget a, Widget b) => MediaQuery.sizeOf(context).width < Breakpoints.desktop
      ? Stack2(children: [a, b])
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 100, child: a),
            const SizedBox(width: 18),
            Expanded(flex: 105, child: b),
          ],
        );

  Widget _filters(Json data) {
    final services = (data['services'] as List? ?? const []).cast<String>();
    return GuideTarget(
      'leak.filters',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Seg<String>(
            options: [if (services.isNotEmpty) ('service', tr('Service')), ('day', tr('Jour')), ('week', tr('Semaine')), ('month', tr('Mois'))],
            value: _period,
            onPick: (v) => _filter(() => _period = v),
          ),
          if (services.length > 1) ...[
            const SizedBox(height: 8),
            Choices<String>(
              options: [if (_period != 'service') ('', tr('Tous les services')), for (final s in services) (s, trServer(s))],
              value: _service ?? (_period == 'service' ? data['service'] as String? : ''),
              onPick: (v) => _filter(() => _service = v.isEmpty ? null : v),
            ),
          ],
        ],
      ),
    );
  }

  // --- Le produit

  /// L'article qui utilise le plus ce produit : (nom, quantité par vente, numéro).
  (String, int, int)? _mainArticle(Json p) {
    final list = (_details[p['productId']]?['articles'] as List? ?? const []).cast<Json>();
    final a = list.firstOrNull;
    return a == null || (a['perUnit'] as int) <= 1 ? null : (a['article'] as String, a['perUnit'] as int, a['articleId'] as int);
  }

  static (String, Mood) _status(String? s) => switch (s) {
    'leak' => (tr('Fuite probable'), Mood.bad),
    'watch' => (tr('À surveiller'), Mood.warn),
    'normal' => (tr('Normal'), Mood.ok),
    _ => (tr('Données incomplètes'), Mood.plain),
  };

  List<Widget> _answer(Json p) {
    final c = Palette.current;
    final unit = p['unit'] as String;
    final gap = p['gap'] as int;
    final e = p['equation'] as Json?;
    final (label, mood) = _status(p['status'] as String?);
    final main = trade.hasRecipes ? _mainArticle(p) : null;
    final portions = main == null ? 0 : (gap.abs() / main.$2).round();
    final value = dt((p['gapValue'] as int).abs());
    return [
      Row(
        children: [
          ProductThumb(p['product'] as String, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p['product'] as String, style: Txt.strong.copyWith(fontSize: 18)),
                if (e != null) Text(tr('Du {0} au {1}', [dayMonth(e['from'] as String), dayMonth(e['to'] as String)]), style: Txt.muted),
              ],
            ),
          ),
          Tag(label, mood: mood),
        ],
      ),
      Text.rich(
        TextSpan(
          children: gap == 0
              ? [TextSpan(text: tr('Aucun écart'))]
              : [
                  TextSpan(text: '${gap > 0 ? tr('Il manque') : tr('Il y a en plus')} '),
                  TextSpan(
                    text: amountOf(gap.abs(), unit),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: portions > 0 ? '${tr(', soit {0} × {1}.', [portions, main!.$1])} ${tr('À l\'achat : {0}.', [value])}' : '. ${tr('À l\'achat : {0}.', [value])}'),
                ],
        ),
        style: Txt.mid.copyWith(fontSize: MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? 24 : 22, height: 1.35, fontWeight: FontWeight.w600),
      ),
      if (p['gapPct'] != null) Text(tr('Écart de {0} des ventes. Normal jusqu\'à {1}.', [percent((p['gapPct'] as num).abs()), percent(p['tolerance'] as num)]), style: Txt.body),
      Column(
        children: [
          if (e != null) ...[
            _step('', tr('Au départ'), amountOf(e['start'] as int, unit), sub: dayMonth(e['from'] as String), first: true),
            _step('+', tr('Acheté'), amountOf(e['bought'] as int, unit)),
            _step('−', trade.hasRecipes ? tr('Vendu selon les recettes') : tr('Vendu'), amountOf(e['sold'] as int, unit)),
            _step('−', tr('Pertes notées'), amountOf(e['losses'] as int, unit)),
            _step('=', tr('Devrait rester'), amountOf(e['left'] as int, unit), strong: true),
            _step('', tr('Compté'), amountOf(e['counted'] as int, unit), sub: dayMonth(e['to'] as String)),
          ] else ...[
            // Périodes qui ne se suivent pas : les sorties sont comparées sans stock de départ
            _step('', tr('Sorti du stock'), amountOf(p['real'] as int, unit), first: true),
            _step('−', trade.hasRecipes ? tr('Vendu selon les recettes') : tr('Vendu'), amountOf(p['expected'] as int, unit)),
            _step('−', tr('Pertes notées'), amountOf(p['losses'] as int, unit)),
          ],
          if (gap != 0) _step('', gap > 0 ? tr('Il manque') : tr('En plus'), amountOf(gap.abs(), unit), result: p['status'] == 'normal' ? c.ink : c.dangerInk),
        ],
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Quiet(
          tr('Détail par jour et tolérance'),
          icon: Symbols.show_chart_rounded,
          onTap: () async {
            await openLeakDetail(context, p['product'] as String, LeakProductView(productId: p['productId'] as int));
            await _reload();
          },
        ),
      ),
    ];
  }

  Widget _step(String sign, String label, String value, {String? sub, bool strong = false, bool first = false, Color? result}) {
    final c = Palette.current;
    final style = result != null
        ? Txt.strong.copyWith(fontSize: 18, fontWeight: FontWeight.w700, color: result)
        : strong
        ? Txt.strong
        : Txt.body;
    return Container(
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: first
            ? null
            : Border(
                top: BorderSide(color: strong ? c.ink : c.border, width: strong ? 1.5 : 1),
              ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 16,
            child: Text(
              sign,
              textAlign: TextAlign.center,
              style: Txt.strong.copyWith(fontSize: 18, color: c.inkSecondary),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: style),
                if (sub != null) Text(sub, style: Txt.muted),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(value, style: style),
        ],
      ),
    );
  }

  Widget _causes(Json p) {
    final id = p['productId'] as int, gap = p['gap'] as int, expected = p['expected'] as int;
    final main = _mainArticle(p);
    // Au-delà d'un quart en plus, la dose n'explique pas l'écart
    final dose = trade.hasRecipes && main != null && p['unit'] != 'u' && expected > 0 && gap / expected <= .28 ? main.$2 * (1 + gap / expected) : null;
    return Panel(
      title: tr('Causes à vérifier'),
      gap: 6,
      children: [
        Lines(
          children: [
            if (dose != null)
              _Cause(
                icon: Symbols.scale_rounded,
                title: tr('Dose trop forte'),
                text: tr('{0} {2} au lieu de {1} {2} par {3} expliquent tout l\'écart.', [decimal(dose, digits: 1), main!.$2, unitLabels[p['unit']], main.$1]),
                action: tr('Voir la recette'),
                onTap: () async {
                  if (await openArticle(context, main.$3)) await _reload();
                },
              ),
            _Cause(
              icon: Symbols.remove_circle_rounded,
              title: tr('Perte non notée'),
              action: tr('Noter une perte'),
              onTap: () async {
                final products = await _products();
                if (products == null || !mounted) return;
                await noteLoss(context, products, only: products.where((x) => x.id == id).firstOrNull, onChanged: _reload);
              },
            ),
            _Cause(
              icon: Symbols.point_of_sale_rounded,
              title: tr('Ventes non comptées'),
              action: tr('Voir les ventes'),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DayScreen())),
            ),
            _Cause(icon: Symbols.checklist_rounded, title: tr('Erreur de comptage'), action: tr('Recompter'), onTap: () => _count(id)),
          ],
        ),
      ],
    );
  }

  Widget _others(List<Json> list) => Panel(
    title: tr('Autres produits mesurés'),
    gap: 6,
    children: [
      Lines(
        children: [
          for (final p in list)
            Line(
              title: p['product'] as String,
              sub: (p['gap'] as int) == 0
                  ? tr('Aucun écart')
                  : '${(p['gap'] as int) > 0 ? tr('Il manque') : tr('En plus')} ${amountOf((p['gap'] as int).abs(), p['unit'] as String)}, ${dt((p['gapValue'] as int).abs())}',
              trailing: Builder(
                builder: (_) {
                  final (label, mood) = _status(p['status'] as String?);
                  return Tag(label, mood: mood);
                },
              ),
              onTap: () async {
                await _loadDetail(p['productId'] as int);
                if (!mounted) return;
                setState(() => _product = p['productId'] as int);
                _scroll.jumpTo(0);
              },
            ),
        ],
      ),
    ],
  );

  Widget _notYet(List<String> list) => Panel(
    gap: 8,
    children: [
      CountTitle(tr('Pas encore mesurables'), list.length),
      Text(list.join(lang.isArabic ? '، ' : ', '), style: Txt.body.copyWith(height: 1.6)),
      Text(tr('Il faut deux inventaires du même produit.'), style: Txt.muted),
    ],
  );

  // --- La période

  Widget _money(Json data) {
    final hero = data['hero'] as Json;
    final measured = hero['stockMeasured'] != false;
    final change = (hero['change'] as num?)?.toDouble();
    return Panel(
      title: tr('Montant estimé'),
      gap: 6,
      children: [
        if (measured || (hero['money'] as int) > 0)
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(dt(hero['total'] as int), style: Txt.mid),
              if (change != null) DeltaPill(change, upIsGood: false),
            ],
          ),
        Pair(tr('Stock'), measured ? dt(hero['stock'] as int) : tr('pas encore mesuré')),
        Pair(tr('Caisse'), dt(hero['money'] as int)),
        if ((hero['previous'] as int? ?? 0) > 0) Pair(tr('Période précédente'), dt(hero['previous'] as int)),
      ],
    );
  }

  Widget _reliability(Json r) {
    final (label, mood) = switch (r['level']) {
      'good' => (tr('Fiables'), Mood.ok),
      'partial' => (tr('En partie fiables'), Mood.warn),
      _ => (tr('Peu fiables'), Mood.warn),
    };
    return Panel(
      title: tr('Fiabilité des données'),
      trailing: Tag(label, mood: mood),
      gap: 8,
      children: [
        Text(trServer(r['message'] as String), style: Txt.body),
        for (final x in (r['reasons'] as List).cast<Json>().take(3)) Text('${x['product']} : ${trServer(x['reason'] as String)}', style: Txt.muted),
      ],
    );
  }
}

/// Une cause possible, avec le geste qui la vérifie.
class _Cause extends StatelessWidget {
  const _Cause({required this.icon, required this.title, required this.action, required this.onTap, this.text});

  final IconData icon;
  final String title;
  final String? text;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final button = OutlinedButton(onPressed: onTap, child: Text(action));
      final words = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Txt.strong),
          if (text != null) Text(text!, style: Txt.muted),
        ],
      );
      final side = box.maxWidth >= 480;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          crossAxisAlignment: side ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 24, color: Palette.current.inkSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: side ? words : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [words, const SizedBox(height: 8), button]),
            ),
            if (side) ...[const SizedBox(width: 12), button],
          ],
        ),
      );
    },
  );
}
