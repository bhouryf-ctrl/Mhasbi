import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'leak_screen.dart';
import 'stock_screen.dart' show ProductThumb;

/// Passation de fin de service : pour les produits suivis à chaque service (verres, 3al, moatter,
/// maassel, charbon…), on note ce qui reste et ce qui a été cassé. La casse devient une perte,
/// le stock est mis au restant compté, et les écarts sont signalés au gérant.
class HandoverScreen extends StatefulWidget {
  const HandoverScreen({super.key});

  @override
  State<HandoverScreen> createState() => _HandoverScreenState();
}

class _HandoverScreenState extends State<HandoverScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();

  Future<void> _choose(List<Product> all) async {
    final api = SessionScope.api(context);
    final chosen = {for (final p in all.where((p) => p.shiftCheck)) p.id};
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: .8,
          builder: (context, scroll) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(tr('Produits comptés à chaque service'), style: AppText.h2),
              ),
              Expanded(
                child: ListView(
                  controller: scroll,
                  children: [
                    for (final p in all)
                      CheckboxListTile(
                        value: chosen.contains(p.id),
                        title: Text(p.name),
                        subtitle: Text(p.display),
                        onChanged: (v) => setSheet(() => v == true ? chosen.add(p.id) : chosen.remove(p.id)),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: ActionButton(
                  label: tr('Enregistrer'),
                  onPressed: () async {
                    for (final p in all) {
                      if (p.shiftCheck != chosen.contains(p.id)) await api.patch('/api/products/${p.id}', {'shiftCheck': chosen.contains(p.id)});
                    }
                    if (context.mounted) Navigator.pop(context, true);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true) await _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final manager = SessionScope.of(context).me?.canManage ?? true;
    return Scaffold(
      appBar: PageBar(title: Text(tr('Ce qui reste et la casse'))),
      body: Loader<Json>(
        key: _loader,
        load: () async {
          final handover = await api.get('/api/handover') as Json;
          // Choisir les produits suivis : réservé au gérant (l'employé ne voit pas le stock)
          final stock = manager ? await api.get('/api/stock') as Json : null;
          return {'products': stock?['products'] ?? const [], 'tracked': handover['products'] ?? const [], 'services': handover['services']};
        },
        builder: (context, data, reload) {
          final all = (data['products'] as List).cast<Json>().map(Product.fromJson).toList();
          // Sans le restant attendu : on compte ce qu'on voit, sans être influencé
          final tracked = (data['tracked'] as List).cast<Json>().map(Product.fromJson).toList();
          final services = [for (final s in (data['services'] as List).cast<Json>()) s['label'] as String];
          if (tracked.isEmpty && !manager) {
            return ScreenList(
              children: [
                Notice(tr('Aucun produit à compter pour le moment. Le gérant choisit les produits à compter à chaque service.'), tone: Tone.info, icon: Symbols.swap_horiz_rounded),
              ],
            );
          }
          if (tracked.isEmpty) {
            return ScreenList(
              children: [
                Notice(
                  tr(
                    'Choisissez les produits à compter à chaque fin de service : verres, 3al, aluminium, moatter, maassel, charbon… Ceux qui se cassent ou se perdent facilement.',
                  ),
                  tone: Tone.info,
                  icon: Symbols.swap_horiz_rounded,
                ),
                const SizedBox(height: 12),
                ActionButton(label: tr('Choisir les produits'), icon: Symbols.checklist_rounded, onPressed: () => _choose(all)),
              ],
            );
          }
          return _HandoverForm(key: ValueKey(tracked.map((p) => p.id).join(',')), products: tracked, services: services, api: api, onChoose: manager ? () => _choose(all) : null);
        },
      ),
    );
  }
}

class _HandoverForm extends StatefulWidget {
  const _HandoverForm({super.key, required this.products, required this.services, required this.api, required this.onChoose});

  final List<Product> products;
  final List<String> services;
  final Api api;

  /// Choisir les produits suivis (gérant) ; null pour un employé.
  final Future<void> Function()? onChoose;

  @override
  State<_HandoverForm> createState() => _HandoverFormState();
}

class _HandoverFormState extends State<_HandoverForm> {
  late final Map<int, TextEditingController> _remaining = {for (final p in widget.products) p.id: TextEditingController()};
  late final Map<int, TextEditingController> _broken = {for (final p in widget.products) p.id: TextEditingController()};
  late String _service = _current();

  String _current() {
    if (widget.services.isEmpty) return tr('Journée');
    // En fin de matinée on passe le matin ; le soir, on clôt le dernier service
    return DateTime.now().hour < 16 ? widget.services.first : widget.services.last;
  }

  @override
  void dispose() {
    for (final c in [..._remaining.values, ..._broken.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final counts = <Json>[];
    for (final p in widget.products) {
      final text = _remaining[p.id]!.text.trim();
      final brokenText = _broken[p.id]!.text.trim();
      if (text.isEmpty && brokenText.isEmpty) continue;
      // Casse seule : la perte est notée, le reste n'est pas compté
      final remaining = text.isEmpty
          ? null
          : parseCount(text, p.unit) ??
                (throw ApiException(0, [
                  tr('« {0} » : quantité illisible.', [p.name]),
                ]));
      final broken = brokenText.isEmpty
          ? 0
          : parseCount(brokenText, p.unit) ??
                (throw ApiException(0, [
                  tr('« {0} » : casse illisible.', [p.name]),
                ]));
      counts.add({'productId': p.id, 'remaining': ?remaining, 'broken': broken});
    }
    if (counts.isEmpty) throw ApiException(0, [tr('Indiquez le restant ou la casse d\'au moins un produit.')]);
    final result = await widget.api.post('/api/handover', {'service': _service, 'counts': counts}) as Json;
    if (!mounted) return;
    await Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => _HandoverResult(result: result)));
  }

  int _step = 0;

  bool _entered(Product p) => _remaining[p.id]!.text.trim().isNotEmpty || _broken[p.id]!.text.trim().isNotEmpty;

  /// Produits dont le restant ou la casse a été saisi.
  int get _filled => widget.products.where(_entered).length;

  void _go(int step) => setState(() => _step = step);

  @override
  Widget build(BuildContext context) {
    final steps = [tr('Service'), tr('Compter'), tr('Vérifier')];
    final body = switch (_step) {
      0 => _serviceStep(),
      1 => _countStep(),
      _ => _checkStep(),
    };
    return Column(
      children: [
        Expanded(
          child: PageBody(
            children: [
              StepHeader(steps: steps, current: _step, onTap: _go),
              const SizedBox(height: Space.s),
              AnimatedSwitcher(
                duration: Motion.of(context, Motion.open),
                child: KeyedSubtree(
                  key: ValueKey(_step),
                  child: _step == 1 ? GuideTarget('handover.count', child: body) : body,
                ),
              ),
            ],
          ),
        ),
        StickyBar(
          child: Row(
            children: [
              if (_step > 0) OutlinedButton.icon(onPressed: () => _go(_step - 1), icon: const Icon(Symbols.arrow_back_rounded, size: 18), label: Text(tr('Retour'))),
              const SizedBox(width: Space.s),
              Expanded(
                child: Text(_step == 1 ? tr('{0} / {1} produits comptés', [_filled, widget.products.length]) : _service, style: TypeScale.small, overflow: TextOverflow.ellipsis),
              ),
              if (_step < 2)
                FilledButton.icon(
                  onPressed: _step == 1 && _filled == 0 ? null : () => _go(_step + 1),
                  icon: const Icon(Symbols.arrow_forward_rounded, size: 18),
                  label: Text(tr('Suivant')),
                )
              else
                Flexible(
                  flex: 2,
                  child: GuideTarget(
                    'handover.validate',
                    child: ActionButton(label: tr('Valider la fin de service'), icon: Symbols.check_rounded, onPressed: _save),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _serviceStep() {
    final services = widget.services.isEmpty ? [tr('Journée')] : widget.services;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Fin de quel service ?'), style: TypeScale.h2),
        const SizedBox(height: Space.xxs),
        Text(tr('Choisissez le service qui se termine.'), style: TypeScale.small),
        const SizedBox(height: Space.m),
        GuideTarget(
          'handover.service',
          child: ResponsiveGrid(
            phone: 2,
            tablet: 3,
            desktop: 4,
            children: [
              for (final s in services)
                ChoiceCard(
                  icon: services.indexOf(s) == 0 && services.length > 1 ? Symbols.wb_sunny_rounded : Symbols.dark_mode_rounded,
                  title: s,
                  selected: _service == s,
                  tone: PillTone.accent,
                  onTap: () => setState(() {
                    _service = s;
                    _step = 1;
                  }),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _countStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(tr('Comptez ce qui reste'), style: TypeScale.h2)),
            if (widget.onChoose != null) TextButton.icon(onPressed: widget.onChoose, icon: const Icon(Symbols.tune_rounded, size: 20), label: Text(tr('Produits'))),
          ],
        ),
        const SizedBox(height: Space.xxs),
        Text(tr('Les produits laissés vides ne sont pas comptés.'), style: TypeScale.small),
        const SizedBox(height: Space.m),
        ResponsiveGrid(
          phone: 1,
          tablet: 2,
          desktop: 2,
          children: [
            for (final p in widget.products)
              Surface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        ProductThumb(p.name, size: 36),
                        const SizedBox(width: Space.s),
                        Expanded(child: Text(p.name, style: TypeScale.h3)),
                        if (_remaining[p.id]!.text.trim().isNotEmpty) Icon(Symbols.check_circle_rounded, size: 20, fill: 1, color: Palette.current.success),
                      ],
                    ),
                    const SizedBox(height: Space.s),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _remaining[p.id],
                            onChanged: (_) => setState(() {}),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(isDense: true, labelText: tr('Restant'), suffixText: countUnit(p.unit)),
                          ),
                        ),
                        const SizedBox(width: Space.s),
                        Expanded(
                          child: TextField(
                            controller: _broken[p.id],
                            onChanged: (_) => setState(() {}),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(isDense: true, labelText: tr('Cassé / perdu'), suffixText: countUnit(p.unit)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _checkStep() {
    final p = Palette.current;
    final filled = widget.products.where(_entered).toList();
    final skipped = widget.products.length - filled.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Vérifiez avant de valider'), style: TypeScale.h2),
        const SizedBox(height: Space.xxs),
        Text(tr('Service : {0}', [_service]), style: TypeScale.small),
        const SizedBox(height: Space.m),
        Surface(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final x in filled) ...[
                if (x != filled.first) Divider(height: 1, color: p.border),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
                  child: Row(
                    children: [
                      ProductThumb(x.name, size: 32),
                      const SizedBox(width: Space.s),
                      Expanded(child: Text(x.name, style: TypeScale.body)),
                      if (_remaining[x.id]!.text.trim().isNotEmpty) Text('${_remaining[x.id]!.text.trim()} ${countUnit(x.unit)}', style: TypeScale.number),
                      if (_broken[x.id]!.text.trim().isNotEmpty) ...[
                        const SizedBox(width: Space.s),
                        StatusPill(tr('cassé {0}', ['${_broken[x.id]!.text.trim()} ${countUnit(x.unit)}']), tone: PillTone.danger),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (skipped > 0) ...[
          const SizedBox(height: Space.s),
          InfoHint(tr('{0} produit(s) non compté(s) : ils ne seront pas pris en compte.', [skipped])),
        ],
      ],
    );
  }
}

class _HandoverResult extends StatelessWidget {
  const _HandoverResult({required this.result});

  final Json result;

  @override
  Widget build(BuildContext context) {
    final rows = (result['rows'] as List).cast<Json>();
    final gapValue = result['gapValue'] as int;
    final brokenValue = result['brokenValue'] as int;
    final missing = rows.where((r) => (r['gap'] as int) < 0).toList();
    final leaks = rows.where((r) => r['leak'] is Json && ['leak', 'watch'].contains((r['leak'] as Json)['status'])).toList();
    return Scaffold(
      appBar: PageBar(title: Text(tr('Fin de service · {0}', [result['service']]))),
      body: ScreenList(
        children: [
          Row(
            children: [
              Expanded(
                child: StatCard(compact: true, label: tr('Casse'), value: dt(brokenValue)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: StatCard(
                  compact: true,
                  label: tr('Écart'),
                  value: dt(gapValue, sign: true),
                  note: gapValue < 0 ? tr('Manque') : (gapValue > 0 ? tr('Surplus') : tr('Aucun écart')),
                  noteColor: gapValue < 0 ? AppColors.danger : AppColors.ok,
                ),
              ),
            ],
          ),
          if (missing.isNotEmpty)
            Notice(
              tr('Il manque : {0}. À vérifier avec l\'équipe du service.', [
                missing.map((r) => '${r['product']} (${quantity(-(r['gap'] as int), r['unit'] as String)})').join(', '),
              ]),
              tone: Tone.danger,
              icon: Symbols.report_rounded,
            ),
          // Contrôle anti-fuite : produits dont l'écart dépasse la tolérance, comparé aux ventes du service
          if (leaks.isNotEmpty) ...[
            SectionTitle(tr('Contrôle anti-fuite')),
            Surface(
              child: Column(
                children: [
                  for (final r in leaks)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${r['product']} · ${tr('attendu {0}, sorti {1}', [quantity((r['leak'] as Json)['expected'] as int, r['unit'] as String), quantity((r['leak'] as Json)['real'] as int, r['unit'] as String)])}',
                              style: TypeScale.body,
                            ),
                          ),
                          const SizedBox(width: Space.xs),
                          leakPill((r['leak'] as Json)['status'] as String?),
                        ],
                      ),
                    ),
                  const SizedBox(height: Space.xs),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LeakScreen())),
                      icon: const Icon(Symbols.shield_rounded, size: 18),
                      label: Text(tr('Voir le contrôle anti-fuite')),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.s),
          ],
          RowsCard(
            children: [
              for (final r in rows)
                InfoRow(
                  label: r['product'] as String,
                  sub: [
                    if (r['remaining'] != null) tr('restant {0}', [quantity(r['remaining'] as int, r['unit'] as String)]),
                    if ((r['broken'] as int) > 0) tr('cassé {0}', [quantity(r['broken'] as int, r['unit'] as String)]),
                    if (r['remaining'] != null) tr('attendu {0}', [quantity(r['expected'] as int, r['unit'] as String)]),
                  ].join(' · '),
                  value: r['remaining'] == null
                      ? tr('pas compté')
                      : (r['gap'] as int) == 0
                      ? tr('OK')
                      : '${(r['gap'] as int) > 0 ? '+' : ''}${quantity(r['gap'] as int, r['unit'] as String)}',
                  valueColor: (r['gap'] as int) < 0 ? AppColors.danger : ((r['gap'] as int) > 0 ? AppColors.ok : AppColors.ok),
                ),
            ],
          ),
          const SizedBox(height: 10),
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Terminer'))),
        ],
      ),
    );
  }
}
