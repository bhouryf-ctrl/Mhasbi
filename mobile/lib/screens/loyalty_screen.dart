/// Carte de fidélité (Carte et salle) : le réglage, les cadeaux du mois et les clients.
library;

import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'loyalty_card.dart';
import 'service_kit.dart';

class LoyaltyScreen extends StatefulWidget {
  const LoyaltyScreen({super.key});

  @override
  State<LoyaltyScreen> createState() => _LoyaltyScreenState();
}

class _LoyaltyScreenState extends State<LoyaltyScreen> {
  Json? _data;
  Object? _error;
  final _search = TextEditingController();
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _wait?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final q = _search.text.trim();
    try {
      final data = await SessionScope.api(context).get('/api/loyalty', {if (q.isNotEmpty) 'q': q}) as Json;
      if (mounted && q == _search.text.trim()) setState(() => (_data = data, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _settings() async {
    final session = SessionScope.of(context);
    final saved = await openSheet<bool>(context, title: tr('Règle de fidélité'), builder: (_) => _ProgramForm(_data!['program'] as Json));
    if (saved != true || !mounted) return;
    showDone(context, tr('Règle enregistrée'));
    // L'encaissement montre la carte d'après le compte
    unawaited(session.refreshMe());
    await _load();
  }

  Future<void> _open(Json m) async {
    final gone = await openSheet<bool>(context, title: m['name'] as String? ?? m['phone'] as String, builder: (_) => _MemberView(m['id'] as int));
    if (gone != true || !mounted) return;
    showDone(context, tr('Client effacé'));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final program = data?['program'] as Json?;
    final on = program?['active'] == true;
    return BandPage(
      title: tr('Fidélité des clients'),
      sub: tr('Un article offert à vos clients réguliers'),
      actions: [if (program != null) BandAction(icon: Symbols.tune_rounded, label: on ? tr('Changer la règle') : tr('Ouvrir la fidélité'), primary: !on, onTap: _settings)],
      onRefresh: _load,
      maxWidth: 760,
      children: data == null || program == null
          ? [if (_error == null) const PageSkeleton() else FailNote(tr('La fidélité ne se charge pas.'), onRetry: _load)]
          : [
              Note(on ? _rule(program) : tr('La fidélité n\'est pas ouverte. Choisissez la règle : le bouton apparaît ensuite au moment d\'encaisser.'), mood: on ? Mood.ok : Mood.plain, icon: Symbols.loyalty_rounded),
              if ((data['members'] as int) > 0) ...[_figures(data), _members(data)] else if (on) Blank(icon: Symbols.loyalty_rounded, title: tr('Aucun client pour l\'instant'), text: tr('En encaissant, touchez « Fidélité » et écrivez le numéro du client.')),
            ],
    );
  }

  static String _rule(Json p) {
    final rule = p['mode'] == 'amount' ? tr('Un article offert tous les {0} dépensés.', [dt(p['goal'] as int)]) : tr('Un article offert toutes les {0} visites.', [p['goal']]);
    final max = p['maxPrice'] as int?;
    return [rule, if (max != null) tr('Son prix : {0} au plus.', [dt(max)])].join(' ');
  }

  Widget _figures(Json data) {
    final m = data['month'] as Json;
    return Panel(
      title: tr('Ce mois-ci'),
      children: [
        SumList([
          SumRow(tr('Clients inscrits'), '${data['members']}'),
          SumRow(tr('Leurs visites'), '${m['visits']}'),
          SumRow(tr('Leurs dépenses'), dt(m['amount'] as int)),
          SumRow(tr('Articles offerts : {0}', [m['gifts']]), dt(m['giftValue'] as int)),
        ]),
      ],
    );
  }

  Widget _members(Json data) {
    final list = (data['list'] as List).cast<Json>();
    return Panel(
      title: tr('Clients'),
      children: [
        Field(
          label: tr('Chercher par nom ou numéro'),
          controller: _search,
          icon: Symbols.search_rounded,
          onChanged: (_) {
            _wait?.cancel();
            _wait = Timer(const Duration(milliseconds: 350), _load);
          },
        ),
        if (list.isEmpty) Text(tr('Aucun client trouvé.'), style: Txt.muted),
        Lines(
          children: [
            for (final m in list)
              Line(
                title: m['name'] as String? ?? m['phone'] as String,
                sub: [if (m['name'] != null) m['phone'], loyaltyProgress(m), if (m['lastAt'] != null) tr('venu le {0}', [date((m['lastAt'] as String).substring(0, 10))])].join(' · '),
                trailing: (m['gifts'] as int) > 0 ? Tag((m['gifts'] as int) == 1 ? tr('1 cadeau à offrir') : tr('{0} cadeaux à offrir', [m['gifts']]), mood: Mood.ok) : null,
                onTap: () => _open(m),
              ),
          ],
        ),
      ],
    );
  }
}

/// Règle : visites ou montant, seuil, prix de l'article offert.
class _ProgramForm extends StatefulWidget {
  const _ProgramForm(this.program);

  final Json program;

  @override
  State<_ProgramForm> createState() => _ProgramFormState();
}

class _ProgramFormState extends State<_ProgramForm> {
  late final bool _was = widget.program['active'] == true;
  late String _mode = widget.program['mode'] as String;
  late final _visits = TextEditingController(text: _mode == 'visits' ? '${widget.program['goal']}' : '10');
  late final _amount = TextEditingController(text: _mode == 'amount' ? dtInput(widget.program['goal'] as int) : '');
  late final _max = TextEditingController(text: widget.program['maxPrice'] == null ? '' : dtInput(widget.program['maxPrice'] as int));
  bool _busy = false;
  Object? _failed;

  @override
  void dispose() {
    for (final c in [_visits, _amount, _max]) {
      c.dispose();
    }
    super.dispose();
  }

  int? get _goal => _mode == 'visits' ? int.tryParse(_visits.text.trim()) : parseDt(_amount.text);
  bool get _ok => (_goal ?? 0) >= (_mode == 'visits' ? 2 : 1000) && moneyError(_max.text) == null;

  Future<void> _save(bool active) async {
    setState(() => (_busy = true, _failed = null));
    try {
      await SessionScope.api(context).put('/api/loyalty/program', {
        'active': active,
        'mode': active ? _mode : widget.program['mode'],
        'goal': active ? _goal : widget.program['goal'],
        'maxPrice': active ? (_max.text.trim().isEmpty ? null : parseDt(_max.text)) : widget.program['maxPrice'],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _failed = e));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(tr('Un article offert au bout de :'), style: Txt.strong),
      const SizedBox(height: 8),
      Seg<String>(options: [('visits', tr('Plusieurs visites')), ('amount', tr('Un montant dépensé'))], value: _mode, onPick: (m) => setState(() => _mode = m)),
      const SizedBox(height: 14),
      if (_mode == 'visits')
        Field(label: tr('Nombre de visites'), controller: _visits, whole: true, help: tr('Une addition payée compte pour une visite.'), onChanged: (_) => setState(() {}))
      else
        Field(label: tr('Montant dépensé'), controller: _amount, unit: currency, decimal: true, hint: '100,000', error: moneyError(_amount.text), onChanged: (_) => setState(() {})),
      const SizedBox(height: 14),
      Field(
        label: tr('Prix de l\'article offert, au plus'),
        controller: _max,
        unit: currency,
        decimal: true,
        error: moneyError(_max.text),
        help: tr('Vide : n\'importe quel article.'),
        onChanged: (_) => setState(() {}),
      ),
      if (_was && (_mode != widget.program['mode'] || _goal != widget.program['goal']))
        Padding(padding: const EdgeInsets.only(top: 14), child: Note(tr('Ce que vos clients ont déjà cumulé sera compté avec la nouvelle règle.'), mood: Mood.warn)),
      if (_failed != null) Padding(padding: const EdgeInsets.only(top: 14), child: Note('$_failed', mood: Mood.bad)),
      const SizedBox(height: 14),
      FilledButton(onPressed: _ok && !_busy ? () => _save(true) : null, child: Text(_was ? tr('Enregistrer') : tr('Ouvrir la fidélité'))),
      if (_was) Center(child: QuietButton(label: tr('Fermer la fidélité'), onTap: _busy ? null : () => _save(false))),
    ],
  );
}

/// Un client : où il en est, ses derniers passages. true : sa carte a été effacée.
class _MemberView extends StatefulWidget {
  const _MemberView(this.id);

  final int id;

  @override
  State<_MemberView> createState() => _MemberViewState();
}

class _MemberViewState extends State<_MemberView> {
  late final Future<Json> _card = SessionScope.api(context).get('/api/loyalty/members/${widget.id}').then((v) => v as Json);

  Future<void> _erase() async {
    final sure = await confirmSheet(
      context,
      title: tr('Effacer ce client ?'),
      text: tr('Le nom, le numéro et les visites du client sont effacés. Les ventes restent.'),
      ok: tr('Effacer'),
      danger: true,
    );
    if (!sure || !mounted) return;
    try {
      await SessionScope.api(context).delete('/api/loyalty/members/${widget.id}');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(
    future: _card,
    builder: (context, s) {
      final c = s.data;
      if (c == null) return s.hasError ? Note('${s.error}', mood: Mood.bad) : const PageSkeleton();
      final gifts = c['gifts'] as int;
      final moves = (c['moves'] as List).cast<Json>();
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text([c['phone'], loyaltyProgress(c)].join(' · '), style: Txt.body),
          if (gifts > 0) ...[const SizedBox(height: 10), Note(gifts == 1 ? tr('1 cadeau à offrir') : tr('{0} cadeaux à offrir', [gifts]), mood: Mood.ok, icon: Symbols.redeem_rounded)],
          const SizedBox(height: 10),
          Lines(
            children: [
              for (final m in moves)
                Line(
                  title: m['kind'] == 'gift' ? tr('Offert : {0}', [m['gift']]) : tr('Achat'),
                  sub: [date((m['at'] as String).substring(0, 10)), clock(m['at'] as String), ?m['by']].join(' · '),
                  value: m['kind'] == 'gift' ? dt(m['giftValue'] as int) : dt(m['amount'] as int),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Center(child: QuietButton(icon: Symbols.delete_rounded, label: tr('Effacer ce client'), onTap: _erase)),
        ],
      );
    },
  );
}
