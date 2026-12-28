import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/offline.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'closure_screen.dart';
import 'count_screen.dart';
import 'day_screen.dart';
import 'handover_screen.dart';
import 'orders_screen.dart';
import 'service_kit.dart';
import 'team_goals_screen.dart';
import 'ticket_screen.dart';
import 'till_screen.dart';

/// Ouvre l'écran d'une étape du soir. null : l'étape se fait dans la clôture elle-même (tiroir).
Widget? stepScreen(DayStep step, {bool correct = false}) => switch (step.go) {
  'till' => const TillScreen(),
  'orders' => const OrdersScreen(),
  'count' => CountScreen(service: step.service, correct: correct),
  'photo' when step.done => ClosureScreen(closureId: step.data!['closureId'] as int),
  'photo' => TicketScreen(service: step.service),
  'check' when step.data?['closureId'] != null => ClosureScreen(closureId: step.data!['closureId'] as int),
  'check' => const TicketScreen(),
  'handover' => HandoverScreen(correct: correct),
  _ => null,
};

/// Clôture de la journée : les étapes du soir, le calcul du tiroir, puis « Clôturer la journée ».
class FinishDayScreen extends StatefulWidget {
  const FinishDayScreen({super.key, this.step});

  /// Étape ouverte en arrivant
  final String? step;

  @override
  State<FinishDayScreen> createState() => _FinishDayScreenState();
}

enum _Form { none, float, expense }

class _FinishDayScreenState extends State<FinishDayScreen> {
  DayView? _day;
  Object? _error;
  late String? _open = widget.step;
  bool _shut = false;
  bool _busy = false;
  bool _failed = false;

  final _counted = TextEditingController();
  final _label = TextEditingController();
  final _amount = TextEditingController();
  String? _reason;
  _Form _form = _Form.none;
  Draft? _draft;
  bool _wasOnline = true;

  Json _draftJson() => {'day': _day?.json['date'], 'counted': _counted.text, 'reason': _reason};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_draft != null) return;
    final api = SessionScope.api(context);
    _draft = Draft(api.storage, 'drawer-draft:${SessionScope.of(context).me?.draftKey}');
    _wasOnline = api.status.online;
    _status = api.status..addListener(_network);
    _load(first: true);
  }

  @override
  void dispose() {
    _draft?.flush(_draftJson);
    _status?.removeListener(_network);
    for (final c in [_counted, _label, _amount]) {
      c.dispose();
    }
    super.dispose();
  }

  OfflineStatus? _status;

  /// Au retour du réseau, les envois gardés sont partis : relire la journée.
  void _network() {
    final status = _status!;
    final sent = status.pending.isEmpty && ((_day?.steps.any((s) => s.pending) ?? false) || _day?.closing['pend'] == true);
    final back = status.online && (!_wasOnline || sent);
    _wasOnline = status.online;
    if (back && mounted) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool first = false}) async {
    if (!mounted) return;
    try {
      final day = await loadDay(context);
      final draft = first ? await _draft!.read() : null;
      if (!mounted) return;
      setState(() {
        _day = day;
        _error = null;
        if (draft != null && draft['day'] == day.json['date'] && _drawer(day)?['counted'] == null) {
          _counted.text = draft['counted'] as String? ?? '';
          _reason = draft['reason'] as String?;
          if (_counted.text.isNotEmpty) _open ??= _drawerStep(day)?.id;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Tiroir affiché : celui de l'étape ouverte, sinon le premier à compter.
  DayStep? _drawerStep(DayView day) {
    final all = day.steps.where((s) => s.kind == StepKind.drawer);
    return all.where((s) => s.id == _open).firstOrNull ?? all.where((s) => !s.done).firstOrNull ?? all.lastOrNull;
  }

  Json? _drawer(DayView day) => _drawerStep(day)?.data;
  int? get _value => moneyError(_counted.text) == null ? parseDt(_counted.text) : null;
  bool get _wide => MediaQuery.sizeOf(context).width >= Breakpoints.desktop;

  /// Tout est fait, ou seul le tiroir reste et son montant est déjà écrit.
  bool _ready(DayView d) => d.missing.isEmpty || (d.missing.length == 1 && d.missing.first.kind == StepKind.drawer && _value != null && d.missing.first.data?['before'] == null);

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final day = _day;
    if (me?.isEmployee ?? false) return BandPage(title: tr('Clôture de la journée'), children: const [ManagersOnly()]);
    return BandPage(
      title: tr('Clôture de la journée'),
      sub: day != null && day.json['date'] != isoDate(DateTime.now()) ? tr('Journée du {0}', [date(day.json['date'] as String, long: true)]) : null,
      actions: [
        if (day != null)
          day.closed
              ? BandAction(icon: Symbols.today_rounded, label: tr('Voir la journée'), primary: true, onTap: () => _push(const DayScreen()))
              : BandAction(icon: Symbols.nightlight_rounded, label: tr('Clôturer la journée'), guideId: 'finish.close', primary: _ready(day), onTap: _busy ? null : _close),
      ],
      onRefresh: _load,
      children: [
        if (day == null)
          _error == null ? const _Waiting() : FailNote(tr('La journée ne se charge pas.'), onRetry: _load)
        else ...[
          if (_error != null) FailNote(tr('La journée ne se charge pas.'), onRetry: _load),
          if (_failed) FailNote(tr('La clôture n\'est pas passée. Rien n\'est perdu.'), onRetry: _close) else if (day.closed) _closedNote(day),
          _wide ? _wideSteps(day) : _phoneSteps(day),
          const TeamGoalsCard(),
        ],
      ],
    );
  }

  Widget _closedNote(DayView d) {
    final gap = d.gap;
    final missing = d.missing;
    final ok = missing.isEmpty && (gap ?? 0) == 0;
    final lines = [
      [
        tr('Clôturée à {0}', [d.closedAt]),
        dt(d.sales),
        if (d.closing['pend'] == true) tr('à envoyer'),
      ].join(' · '),
      [
        missing.isNotEmpty ? tr('Sans : {0}', [missing.map((s) => s.title).join(', ')]) : (gap == null ? tr('Tiroir compté') : gapText(gap)),
        if (d.kept != null) tr('laissé pour demain {0}', [dt(d.kept)]),
      ].join(' · '),
    ];
    return Note(lines.join('\n'), mood: ok ? Mood.ok : Mood.warn, action: tr('Rouvrir'), onAction: _reopen);
  }

  // ----- étapes -----

  String? _current(DayView d) {
    if (d.steps.any((s) => s.id == _open)) return _shut && !_wide ? null : _open;
    if (_shut && !_wide) return null;
    if (d.closed) return _wide ? _drawerStep(d)?.id : null;
    return d.next?.id ?? _drawerStep(d)?.id;
  }

  Widget _header(DayView d, DayStep s, {required bool open}) {
    final p = Palette.current;
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: () => setState(() {
          _shut = open && !_wide;
          _open = s.id;
          _form = _Form.none;
        }),
        child: Container(
          constraints: BoxConstraints(minHeight: _wide ? 76 : 68),
          padding: EdgeInsetsDirectional.fromSTEB(_wide && open ? 13 : 16, 10, 16, 10),
          decoration: _wide && open
              ? BoxDecoration(
                  color: p.primarySoft,
                  border: BorderDirectional(start: BorderSide(color: p.primary, width: 3)),
                )
              : null,
          child: Row(
            children: [
              StepDot(done: s.done, next: s.id == d.next?.id),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title, style: Txt.strong),
                    Text(s.sub, style: Txt.muted.copyWith(color: s.gap == null ? null : gapColor(s.gap!))),
                    if (s.pending)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Tag(tr('À envoyer'), mood: Mood.warn),
                      ),
                  ],
                ),
              ),
              Icon(
                _wide
                    ? (Directionality.of(context) == TextDirection.rtl ? Symbols.chevron_left_rounded : Symbols.chevron_right_rounded)
                    : (open ? Symbols.expand_less_rounded : Symbols.expand_more_rounded),
                size: 24,
                color: p.inkSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _phoneSteps(DayView d) {
    final current = _current(d);
    return Panel(
      padding: EdgeInsets.zero,
      children: [
        Lines(
          children: [
            for (final s in d.steps)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(d, s, open: s.id == current),
                  if (s.id == current) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 18), child: _panel(d, s)),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _wideSteps(DayView d) {
    final current = _current(d);
    final step = d.steps.where((s) => s.id == current).firstOrNull ?? d.steps.first;
    return LayoutBuilder(
      builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: (box.maxWidth * .32).clamp(320, 400),
            child: Panel(
              padding: EdgeInsets.zero,
              children: [
                Lines(children: [for (final s in d.steps) _header(d, s, open: s == step)]),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Panel(
              gap: 16,
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
              children: [
                Text(step.title, style: Txt.h2.copyWith(fontSize: 20)),
                _panel(d, step),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stack(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, c) in children.indexed) ...[if (i > 0) const SizedBox(height: 16), c],
    ],
  );

  Widget _acts(List<Widget> buttons) => Wrap(spacing: 10, runSpacing: 10, children: buttons);

  Widget _panel(DayView d, DayStep s) => switch (s.kind) {
    StepKind.sales => _salesPanel(d, s),
    StepKind.check => _stack([
      Text(s.sub, style: Txt.body),
      if (!s.pending) _acts([s.done ? OutlinedButton(onPressed: () => _do(s), child: Text(tr('Voir la comparaison'))) : FilledButton(onPressed: () => _do(s), child: Text(s.data?['closureId'] == null ? tr('Photographier le ticket') : tr('Comparer au comptage')))]),
    ]),
    StepKind.leftovers => _leftPanel(d, s),
    StepKind.drawer =>
      s.data == null
          ? _stack([
              Text(s.done ? tr('Le tiroir est compté.') : tr('Enregistrez d\'abord les ventes du jour.'), style: Txt.body),
              if (d.steps.first.kind == StepKind.sales && !d.steps.first.done && !d.closed) _acts([FilledButton(onPressed: () => _do(d.steps.first), child: Text(d.steps.first.action))]),
            ])
          : s.done
          ? _countedPanel(d, s)
          : _drawerPanel(d, s),
  };

  Widget _salesPanel(DayView d, DayStep s) {
    if (!s.done) {
      return _stack([
        Text(
          s.started
              ? tr('{0} comptés, pas encore enregistrés.', [articles(_day!.drafts[s.service] ?? 0)])
              : s.go == 'count'
              ? tr('Aucun article compté.')
              : tr('Aucune vente pour l\'instant.'),
          style: Txt.body,
        ),
        _acts([
          FilledButton(
            onPressed: () => _do(s),
            child: Text(
              s.started
                  ? tr('Reprendre le comptage')
                  : switch (s.go) {
                      'till' => tr('Ouvrir la caisse'),
                      'orders' => tr('Voir les commandes'),
                      'photo' => tr('Photographier le ticket'),
                      _ => countSalesOf(s.service ?? ''),
                    },
            ),
          ),
          // Avec sa propre caisse, le ticket a son étape à part
          if (s.go == 'count' && d.step('check') == null)
            OutlinedButton.icon(
              onPressed: () => _push(TicketScreen(service: s.service)),
              icon: const Icon(Symbols.photo_camera_rounded, size: 20),
              label: Text(tr('Photographier le ticket')),
            ),
        ]),
      ]);
    }
    final lines = (s.data?['lines'] as List? ?? const []).cast<Json>();
    return _stack([
      LayoutBuilder(
        builder: (context, box) {
          Widget line(Json l, bool first) => Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: first
                ? null
                : BoxDecoration(
                    border: Border(top: BorderSide(color: Palette.current.border)),
                  ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 40),
                  child: Text(decimal(l['quantity'] as num), style: Txt.strong),
                ),
                Expanded(child: Text(l['label'] as String, style: Txt.body)),
                const SizedBox(width: 10),
                Text(dt(l['amount'] as int?), style: Txt.body),
              ],
            ),
          );
          if (box.maxWidth < 620) return Column(children: [for (final (i, l) in lines.indexed) line(l, i == 0)]);
          return Column(
            children: [
              for (var i = 0; i < lines.length; i += 2)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: line(lines[i], i == 0)),
                    const SizedBox(width: 36),
                    Expanded(child: i + 1 < lines.length ? line(lines[i + 1], i == 0) : const SizedBox.shrink()),
                  ],
                ),
            ],
          );
        },
      ),
      if (!s.pending)
        _acts([
          switch (s.go) {
            'till' => OutlinedButton(onPressed: () => _do(s), child: Text(tr('Voir les tickets'))),
            'orders' => OutlinedButton(onPressed: () => _do(s), child: Text(tr('Voir les commandes'))),
            _ => OutlinedButton.icon(onPressed: () => _correct(s), icon: const Icon(Symbols.edit_rounded, size: 20), label: Text(tr('Corriger'))),
          },
          if (s.go == 'count')
            QuietButton(
              label: tr('Détail de la vente'),
              onTap: () => _push(ClosureScreen(closureId: s.data!['closureId'] as int)),
            ),
        ]),
    ]);
  }

  Widget _leftPanel(DayView d, DayStep s) {
    final noted = d.handovers;
    return _stack([
      if (noted.isEmpty) Text(tr('Ce qui reste en rayon et en réserve, et ce qui a été cassé.'), style: Txt.body) else for (final h in noted) LeftoverLines(h, title: noted.length > 1),
      _acts([
        if (!s.done)
          FilledButton(onPressed: () => _do(s), child: Text(s.started ? tr('Reprendre les restants') : tr('Noter les restants')))
        else if (!s.pending)
          OutlinedButton.icon(onPressed: () => _correct(s), icon: const Icon(Symbols.edit_rounded, size: 20), label: Text(tr('Corriger'))),
      ]),
    ]);
  }

  // ----- tiroir -----

  List<SumRow> _sum(DayView d, Json x, {required bool edit}) {
    final waiting = d.missing.where((s) => s.kind == StepKind.sales && s.service != null);
    return [
      SumRow(
        tr('Monnaie de départ'),
        dt(x['float'] as int),
        widget: !edit
            ? null
            : TextButton.icon(
                onPressed: () => setState(() {
                  _form = _Form.float;
                  _amount.text = dtInput(x['float'] as int);
                }),
                style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: EdgeInsets.zero),
                iconAlignment: IconAlignment.end,
                icon: Icon(Symbols.edit_rounded, size: 19, semanticLabel: tr('Changer la monnaie de départ')),
                label: Text(dt(x['float'] as int)),
              ),
      ),
      for (final s in (x['sales'] as List).cast<Json>())
        SumRow('+ ${DayView.serviceTitle({'label': s['label'], 'kind': d.services.where((v) => v['label'] == s['label']).firstOrNull?['kind']})}', dt(s['amount'] as int)),
      for (final s in waiting) SumRow('+ ${s.title}', tr('pas comptées'), color: Palette.current.warningInk),
      if (x['repaid'] != 0) SumRow('+ ${tr('Crédits remboursés')}', dt(x['repaid'] as int)),
      if (x['other'] != 0) SumRow(tr('Différence du ticket'), dt(x['other'] as int, sign: true)),
      if (x['card'] != 0) SumRow('− ${tr('Carte et D17')}', dt(x['card'] as int)),
      if (x['credit'] != 0) SumRow('− ${tr('Crédit client')}', dt(x['credit'] as int)),
      if (x['open'] != 0) SumRow('− ${tr('Additions pas encore réglées')}', dt(x['open'] as int)),
      if (x['partners'] != 0) SumRow('− ${tr('Remises partenaires')}', dt(x['partners'] as int)),
      for (final e in (x['expenses'] as List).cast<Json>())
        SumRow(
          '− ${trServer(e['label'] as String)}',
          dt(e['amount'] as int),
          widget: !edit || e['removable'] != true
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(dt(e['amount'] as int), style: Txt.body.copyWith(fontWeight: FontWeight.w500)),
                    IconButton(tooltip: tr('Enlever cette dépense'), onPressed: _busy ? null : () => _removeExpense(e), icon: const Icon(Symbols.close_rounded, size: 20)),
                  ],
                ),
        ),
      SumRow(tr('Attendu dans le tiroir'), dt(x['expected'] as int), total: true),
    ];
  }

  Widget _formBox(Json x) {
    if (_form == _Form.none) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: QuietButton(
          icon: Symbols.add_rounded,
          label: tr('Ajouter une dépense'),
          onTap: () => setState(() {
            _form = _Form.expense;
            _label.clear();
            _amount.clear();
          }),
        ),
      );
    }
    final expense = _form == _Form.expense;
    final value = parseDt(_amount.text);
    final ok = moneyError(_amount.text) == null && value != null && (!expense || (value > 0 && _label.text.trim().isNotEmpty));
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Palette.current.primarySoft, borderRadius: BorderRadius.circular(Radii.card)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (expense) ...[
            Field(label: tr('Dépense payée en espèces'), controller: _label, hint: tr('Pain, taxi, glace…'), autofocus: true, onChanged: (_) => setState(() {})),
            const SizedBox(height: 12),
          ],
          Field(
            label: expense ? tr('Montant') : tr('Monnaie de départ'),
            controller: _amount,
            unit: currency,
            hint: '0,000',
            decimal: true,
            autofocus: !expense,
            error: moneyError(_amount.text),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          _acts([
            OutlinedButton(onPressed: ok && !_busy ? () => expense ? _addExpense(value) : _setFloat(x, value) : null, child: Text(expense ? tr('Ajouter') : tr('Changer'))),
            QuietButton(label: tr('Fermer'), onTap: () => setState(() => _form = _Form.none)),
          ]),
        ],
      ),
    );
  }

  static List<(String, String)> get _reasons => [('monnaie', tr('Erreur de monnaie')), ('depense', tr('Dépense oubliée')), ('vente', tr('Vente mal comptée'))];

  /// Tiroir déjà compté plus tôt (le midi) : sans savoir ce qui y est resté, l'attendu et l'écart seraient faux.
  Widget _leftInDrawer(Json x) {
    final before = x['before'] as Json;
    final counted = before['counted'] as int, usual = x['float'] as int;
    return _stack([
      Note(tr('Tiroir déjà compté avec « {0} » : {1}. Combien y est resté ?', [trServer(before['label'] as String), dt(counted)]), mood: Mood.warn),
      if (_form == _Form.float)
        _formBox(x)
      else
        _acts([
          OutlinedButton(onPressed: _busy ? null : () => _setFloat(x, counted), child: Text(tr('Tout est resté : {0}', [dt(counted)]))),
          if (usual != counted) OutlinedButton(onPressed: _busy ? null : () => _setFloat(x, usual), child: Text(tr('Il reste {0}', [dt(usual)]))),
          QuietButton(
            label: tr('Autre montant'),
            onTap: () => setState(() {
              _form = _Form.float;
              _amount.clear();
            }),
          ),
        ]),
    ]);
  }

  Widget _drawerPanel(DayView d, DayStep s) {
    final x = s.data!;
    if (x['before'] != null) return _leftInDrawer(x);
    final uncounted = d.missing.where((m) => m.kind == StepKind.sales && m.service != null).toList();
    final gap = _value == null ? null : _value! - (x['expected'] as int);
    final warning = d.step('cash')?['openWarning'] as String?;
    final left = _stack([
      Field(
        label: tr('Argent compté dans le tiroir'),
        controller: _counted,
        unit: currency,
        hint: '0,000',
        decimal: true,
        error: moneyError(_counted.text),
        input: [LengthLimitingTextInputFormatter(14)],
        onChanged: (_) => setState(() => _draft!.save(_draftJson)),
      ),
      if (gap != null)
        Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(gapText(gap), style: Txt.big.copyWith(fontSize: 30, color: uncounted.isNotEmpty ? Palette.current.warningInk : gapColor(gap))),
              if (uncounted.isNotEmpty) Text(tr('Écart provisoire'), style: Txt.muted),
            ],
          ),
        ),
      if (gap != null && gap != 0)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Motif (facultatif)'), style: Txt.h3),
            const SizedBox(height: 8),
            Choices<String>(
              options: _reasons,
              value: _reason,
              onPick: (r) => setState(() {
                if (r == 'depense' && _reason != r) {
                  _form = _Form.expense;
                  _label.clear();
                  _amount.clear();
                }
                _reason = _reason == r ? null : r;
                _draft!.save(_draftJson);
              }),
            ),
          ],
        ),
    ]);
    final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [SumList(_sum(d, x, edit: true)), _formBox(x)]);
    return _stack([
      if (uncounted.isNotEmpty) Note(tr('Comptez d\'abord : {0}. Sinon l\'écart est faux.', [uncounted.map((m) => m.title).join(', ')]), mood: Mood.warn),
      if (warning != null) Note(trServer(warning), mood: Mood.warn, action: tr('Voir les commandes'), onAction: () => _push(const OrdersScreen())),
      LayoutBuilder(
        builder: (context, box) => box.maxWidth < 720
            ? _stack([left, right])
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: left),
                  const SizedBox(width: 36),
                  Expanded(child: right),
                ],
              ),
      ),
      _wide ? Align(alignment: AlignmentDirectional.centerStart, child: _saveDrawer(d, x)) : _saveDrawer(d, x),
    ]);
  }

  Widget _saveDrawer(DayView d, Json x) => OutlinedButton(onPressed: _value == null || _busy ? null : () => _countDrawer(x), child: Text(tr('Enregistrer le tiroir')));

  Widget _countedPanel(DayView d, DayStep s) {
    final x = s.data!;
    final gap = x['gap'] as int?;
    final reason = _reasons.where((r) => r.$1 == x['reason']).firstOrNull;
    final edit = !d.closed && !s.pending;
    return _stack([
      if (gap != null) Text(gapText(gap), style: Txt.big.copyWith(fontSize: 30, color: gapColor(gap))),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SumList([
              ..._sum(d, x, edit: edit),
              SumRow(x['countedBy'] == null ? tr('Compté') : tr('Compté par {0}', [x['countedBy']]), dt(x['counted'] as int)),
              if (reason != null && gap != 0) SumRow(tr('Motif'), reason.$2),
              if (d.closed && d.kept != null) ...[SumRow(tr('Retiré du tiroir'), dt(d.closing['taken'] as int?)), SumRow(tr('Laissé pour demain'), dt(d.kept))],
            ]),
            if (edit) _formBox(x),
          ],
        ),
      ),
      if (!s.pending)
        _acts([
          OutlinedButton.icon(onPressed: _busy ? null : () => _correct(s), icon: const Icon(Symbols.edit_rounded, size: 20), label: Text(tr('Corriger'))),
          QuietButton(
            label: tr('Pourboires et paiements'),
            onTap: () => _push(ClosureScreen(closureId: x['closureId'] as int)),
          ),
        ]),
    ]);
  }

  // ----- gestes -----

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    await _load();
  }

  Future<void> _do(DayStep s) => whenDayOpen(context, () async {
    final screen = stepScreen(s);
    if (screen != null && mounted) await _push(screen);
  });

  Future<void> _correct(DayStep s) => whenDayOpen(context, () async {
    if (!mounted) return;
    if (s.kind != StepKind.drawer) {
      await _push(stepScreen(s, correct: true)!);
      return;
    }
    // Le montant revient dans le champ, prêt à être changé
    await _run(() async {
      final x = s.data!;
      await SessionScope.api(context).post('/api/closures/${x['closureId']}/cash-count', {'countedCash': null, 'openingFloat': x['float'], 'reason': null});
      _counted.text = dtInput(x['counted'] as int);
      _reason = x['reason'] as String?;
      _draft!.save(_draftJson);
      _open = s.id;
      _shut = false;
    });
  });

  /// Un envoi à la fois, puis la journée est relue.
  Future<bool> _run(Future<void> Function() send) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      await send();
      if (mounted) await _load();
      return true;
    } catch (e) {
      if (mounted) showError(context, e);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setFloat(Json x, int value) async {
    final api = SessionScope.api(context);
    final path = '/api/closures/${x['closureId']}/cash-count';
    Json body(int? float) => {'countedCash': x['counted'], 'openingFloat': float};
    if (await _run(() => api.post(path, body(value))) && mounted) {
      setState(() => _form = _Form.none);
      showDone(context, tr('Monnaie de départ changée'), onUndo: () => _run(() => api.post(path, body(x['before'] != null ? null : x['float'] as int))));
    }
  }

  Future<void> _addExpense(int value) async {
    final api = SessionScope.api(context);
    int? id;
    if (await _run(() async => id = (await api.post('/api/day/expense', {'label': _label.text.trim(), 'amount': value}) as Json)['id'] as int) && mounted) {
      setState(() => _form = _Form.none);
      showDone(context, tr('Dépense ajoutée'), onUndo: () => _run(() => api.delete('/api/day/expense/$id')));
    }
  }

  Future<void> _removeExpense(Json e) async {
    final api = SessionScope.api(context);
    if (await _run(() => api.delete('/api/day/expense/${e['id']}')) && mounted) {
      showDone(context, tr('Dépense enlevée'), onUndo: () => _run(() => api.post('/api/day/expense', {'label': e['label'], 'amount': e['amount']})));
    }
  }

  /// Enregistre le tiroir ; un écart de plus de 100 DT est à confirmer.
  Future<bool> _countDrawer(Json x) async {
    final value = _value;
    if (value == null || x['before'] != null) return false;
    final gap = value - (x['expected'] as int);
    if (gap.abs() > 100000) {
      final ok = await confirmSheet(
        context,
        title: tr('Vérifiez le montant'),
        content: SumList([SumRow(tr('Compté'), dt(value)), SumRow(tr('Attendu dans le tiroir'), dt(x['expected'] as int)), SumRow(tr('Écart'), gapText(gap), total: true, color: gapColor(gap))]),
        ok: tr('C\'est juste'),
        cancel: tr('Corriger'),
      );
      if (!ok || !mounted) return false;
    }
    final api = SessionScope.api(context);
    final path = '/api/closures/${x['closureId']}/cash-count';
    var queued = false;
    final done = await _run(() async {
      queued = await api.postOrQueue(path, {'countedCash': value, 'openingFloat': x['float'], 'reason': _reason}, label: tr('Tiroir : {0}', [dt(value)])) == null;
      _counted.clear();
      _reason = null;
      _form = _Form.none;
      await _draft!.clear();
    });
    if (!done || !mounted) return false;
    if (queued) {
      showDone(context, tr('Gardé ici, envoi au retour du réseau'));
    } else {
      showDone(context, tr('Tiroir enregistré'), onUndo: () => _run(() => api.post(path, {'countedCash': null, 'openingFloat': x['float'], 'reason': null})));
    }
    return true;
  }

  Future<void> _reopen() async {
    if (await reopenDay(context) && mounted) {
      setState(() => _open = null);
      await _load();
    }
  }

  Future<void> _close() async {
    final d = _day!;
    final drawer = _drawer(d);
    // Montant écrit mais pas encore enregistré : le tiroir d'abord
    if (_value != null && drawer != null && drawer['counted'] == null && drawer['before'] == null && !await _countDrawer(drawer)) return;
    if (!mounted) return;
    final day = _day!;
    final result = await openSheet<Object>(
      context,
      title: day.missing.isNotEmpty
          ? (day.missing.length > 1 ? tr('Il manque {0} étapes', [day.missing.length]) : tr('Il manque une étape'))
          : (day.gap ?? 0) != 0
          ? tr('Clôturer avec un écart ?')
          : tr('Clôturer la journée ?'),
      builder: (_) => _CloseSheet(day),
    );
    if (!mounted) return;
    if (result is DayStep) {
      final screen = stepScreen(result);
      if (screen != null) {
        await _push(screen);
      } else {
        setState(() {
          _open = result.id;
          _shut = false;
        });
      }
      return;
    }
    if (result is! Json) return;
    final api = SessionScope.api(context);
    setState(() => (_busy = true, _failed = false));
    try {
      final queued = await api.postOrQueue('/api/day/close', {'date': day.json['date'], ...result}, label: tr('Clôture de la journée')) == null;
      _open = null;
      _form = _Form.none;
      await _load();
      if (!mounted) return;
      queued ? showDone(context, tr('Gardé ici, envoi au retour du réseau')) : showDone(context, tr('Journée clôturée'), onUndo: () => _run(() => api.post('/api/day/reopen', {'keepCount': true})));
    } catch (e) {
      if (mounted) {
        setState(() => _failed = true);
        showError(context, e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => const SizedBox(height: 320, child: PageSkeleton());
}

/// Dernière question avant de clôturer : ce qui manque, l'écart, et l'argent retiré ou laissé.
class _CloseSheet extends StatefulWidget {
  const _CloseSheet(this.day);

  final DayView day;

  @override
  State<_CloseSheet> createState() => _CloseSheetState();
}

class _CloseSheetState extends State<_CloseSheet> {
  final _taken = TextEditingController();
  final _kept = TextEditingController();

  @override
  void dispose() {
    _taken.dispose();
    _kept.dispose();
    super.dispose();
  }

  /// L'un donne l'autre.
  void _link(TextEditingController from, TextEditingController to, int inside) => setState(() {
    final v = moneyError(from.text) == null ? parseDt(from.text) : null;
    to.text = v == null || v > inside ? '' : dtInput(inside - v);
  });

  @override
  Widget build(BuildContext context) {
    final d = widget.day;
    final gap = d.gap;
    final inside = d.counted;
    final missing = d.missing;
    String? error = moneyError(_taken.text) ?? moneyError(_kept.text);
    if (error == null && inside != null && ((parseDt(_taken.text) ?? 0) > inside || (parseDt(_kept.text) ?? 0) > inside)) error = tr('Le tiroir contient {0}', [dt(inside)]);
    final taken = parseDt(_taken.text);
    void close() => Navigator.pop<Object>(context, <String, dynamic>{
      if (inside != null && taken != null) ...{'taken': taken, 'kept': inside - taken},
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in missing)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                const StepDot(done: false),
                const SizedBox(width: 10),
                Expanded(child: Text(s.title, style: Txt.strong)),
              ],
            ),
          ),
        SumList([
          SumRow(tr('Ventes du jour'), dt(d.sales)),
          if (gap != null && inside != null) ...[
            SumRow(tr('Attendu dans le tiroir'), dt(d.expected)),
            SumRow(tr('Compté'), dt(inside)),
            SumRow(tr('Écart'), gapText(gap), total: true, color: gapColor(gap)),
          ],
        ]),
        if (inside != null) ...[
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Field(label: tr('Retiré du tiroir'), controller: _taken, unit: currency, hint: tr('facultatif'), decimal: true, onChanged: (_) => _link(_taken, _kept, inside)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Field(label: tr('Laissé pour demain'), controller: _kept, unit: currency, hint: tr('facultatif'), decimal: true, onChanged: (_) => _link(_kept, _taken, inside)),
              ),
            ],
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Semantics(
                liveRegion: true,
                child: Text(error, style: Txt.muted.copyWith(color: Palette.current.dangerInk)),
              ),
            ),
        ],
        const SizedBox(height: 14),
        if (missing.isNotEmpty) ...[
          FilledButton(onPressed: () => Navigator.pop<Object>(context, missing.first), child: Text(tr('Compléter'))),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: error == null ? close : null, child: Text(tr('Clôturer quand même'))),
        ] else
          Row(
            children: [
              Expanded(
                child: OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('Revenir'))),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(onPressed: error == null ? close : null, child: Text(tr('Clôturer'))),
              ),
            ],
          ),
      ],
    );
  }
}

/// Tiroir compté par un employé : il ne voit pas l'attendu, le gérant corrige ensuite s'il le faut.
/// [before] : service avec lequel le tiroir a déjà été compté ce jour-là ; ce qui y est resté est alors à écrire.
Future<bool> employeeDrawer(BuildContext context, int closureId, {String? before}) async {
  final me = SessionScope.of(context).me;
  final float = TextEditingController(text: before == null && (me?.cashFloat ?? 0) > 0 ? dtInput(me!.cashFloat) : '');
  final counted = TextEditingController();
  final ok = await openSheet<bool>(
    context,
    title: tr('Compter le tiroir'),
    builder: (c) => StatefulBuilder(
      builder: (c, set) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (before != null) ...[Note(tr('Tiroir déjà compté avec « {0} » : écrivez ce qui y est resté.', [trServer(before)])), const SizedBox(height: 12)],
          Field(label: before == null ? tr('Monnaie de départ') : tr('Argent resté dans le tiroir'), controller: float, unit: currency, hint: '0,000', decimal: true, error: moneyError(float.text), onChanged: (_) => set(() {})),
          const SizedBox(height: 12),
          Field(
            label: tr('Argent compté dans le tiroir'),
            controller: counted,
            unit: currency,
            hint: '0,000',
            decimal: true,
            autofocus: true,
            error: moneyError(counted.text),
            onChanged: (_) => set(() {}),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: moneyError(float.text) == null && moneyError(counted.text) == null && parseDt(counted.text) != null && (before == null || parseDt(float.text) != null) ? () => Navigator.pop(c, true) : null,
            child: Text(tr('Enregistrer le tiroir')),
          ),
        ],
      ),
    ),
  );
  final body = {'countedCash': parseDt(counted.text), 'openingFloat': ?parseDt(float.text)};
  // La feuille se ferme encore : ses champs servent jusqu'à la fin de l'animation
  Future<void>.delayed(const Duration(seconds: 1), () {
    float.dispose();
    counted.dispose();
  });
  if (ok != true || !context.mounted) return false;
  try {
    final queued = await SessionScope.api(context).postOrQueue('/api/closures/$closureId/cash-count', body, label: tr('Tiroir : {0}', [dt(body['countedCash'])])) == null;
    if (context.mounted) showDone(context, queued ? tr('Gardé ici, envoi au retour du réseau') : tr('Tiroir enregistré'));
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

/// La suite du soir, après un enregistrement : l'étape suivante, la clôture, ou le retour à « Mon service ».
class NextButton extends StatelessWidget {
  const NextButton(this.day, {super.key});

  final DayView? day;

  @override
  Widget build(BuildContext context) {
    void open(Widget screen) => Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => screen));
    final d = day;
    if (SessionScope.of(context).me?.isEmployee ?? false) {
      final left = d?.missing.where((s) => s.kind == StepKind.leftovers).firstOrNull;
      if (left != null && (SessionScope.of(context).me?.canHandover ?? false)) return FilledButton(onPressed: () => open(const HandoverScreen()), child: Text(tr('Noter les restants')));
      return Navigator.canPop(context) ? FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Revenir à mon service'))) : const SizedBox.shrink();
    }
    if (d?.closed ?? false) return FilledButton(onPressed: () => open(const DayScreen()), child: Text(tr('Voir la journée')));
    final step = d?.next;
    final screen = step == null ? null : stepScreen(step);
    if (step != null && step.kind == StepKind.drawer) {
      return FilledButton(
        onPressed: () => open(FinishDayScreen(step: step.id)),
        child: Text(tr('Compter le tiroir')),
      );
    }
    if (screen == null) return FilledButton(onPressed: () => open(const FinishDayScreen()), child: Text(tr('Passer à la clôture')));
    return FilledButton(
      onPressed: () => open(screen),
      child: Text(step!.kind == StepKind.leftovers ? tr('Noter les restants') : (step.go == 'count' ? countSalesOf(step.service ?? '') : step.action)),
    );
  }
}
