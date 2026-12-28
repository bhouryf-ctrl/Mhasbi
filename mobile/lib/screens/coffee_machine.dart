import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart' show showError;
import 'service_kit.dart';

/// Relevé du compteur de la machine à café, fait en comptant les ventes d'un service.
class MachineReading {
  const MachineReading({this.byDay = false, required this.start, required this.end, this.offered = 0, this.wasted = 0, this.staff = 0, this.filled = false, this.ticked = 0});

  MachineReading.fromJson(Json j)
    : byDay = j['mode'] == 'day',
      start = j['start'] as int,
      end = j['end'] as int,
      offered = j['offered'] as int? ?? 0,
      wasted = j['wasted'] as int? ?? 0,
      staff = j['staff'] as int? ?? 0,
      filled = j['filled'] == true,
      ticked = j['ticked'] as int? ?? 0;

  /// Le compteur repart à zéro chaque jour
  final bool byDay;
  final int start;
  final int end;
  final int offered;
  final int wasted;
  final int staff;

  /// Express mis d'après la machine ; [ticked] : ceux qui étaient cochés avant
  final bool filled;
  final int ticked;

  int get made => end - start;
  int get given => offered + wasted + staff;

  MachineReading byHand() => MachineReading(byDay: byDay, start: start, end: end, offered: offered, wasted: wasted, staff: staff);

  Json toJson() => {'mode': byDay ? 'day' : 'total', 'start': start, 'end': end, 'offered': offered, 'wasted': wasted, 'staff': staff, 'filled': filled, 'ticked': ticked};
}

/// Articles que la machine compte, et celui qui reçoit le reste.
class MachineSetup {
  MachineSetup.fromJson(Json j)
    : express = j['express'] as int?,
      cups = {for (final a in (j['articles'] as List).cast<Json>()) a['id'] as int: a['cups'] as int},
      readings = (j['readings'] as List).cast<Json>();

  final int? express;
  final Map<int, int> cups;
  final List<Json> readings;

  /// Cafés déjà vendus dans les autres articles : cappuccinos, directs, doubles…
  int others(Map<int, int> counts) => counts.entries.fold(0, (a, e) => e.key == express ? a : a + e.value * (cups[e.key] ?? 0));

  /// Ce qui reste à la machine une fois les autres retirés, en nombre d'express ; négatif : plus de vendus que de sortis.
  int left(MachineReading r, Map<int, int> counts) {
    final rest = r.made - r.given - others(counts);
    return rest < 0 ? rest : rest ~/ (cups[express] ?? 1);
  }

  /// Compteur d'où part ce service : là où le relevé précédent s'est arrêté.
  int? startOf({required bool byDay, required String day, int? except}) {
    for (final r in readings) {
      final d = r['day'] as String;
      if (r['closureId'] != except && (r['mode'] == 'day') == byDay && (byDay ? d == day : d.compareTo(day) <= 0)) return r['end'] as int;
    }
    return byDay ? 0 : null;
  }
}

/// Ouvre le relevé. Rend le relevé enregistré, ou null si rien n'a changé.
Future<MachineReading?> askMachine(
  BuildContext context, {
  required MachineSetup setup,
  required String express,
  required Map<int, int> counts,
  required String day,
  MachineReading? old,
  int? closureId,
}) => openSheet<MachineReading>(
  context,
  title: tr('Machine à café'),
  builder: (_) => _MachineForm(setup: setup, express: express, counts: counts, day: day, old: old, closureId: closureId),
);

class _MachineForm extends StatefulWidget {
  const _MachineForm({required this.setup, required this.express, required this.counts, required this.day, this.old, this.closureId});

  final MachineSetup setup;
  final String express;
  final Map<int, int> counts;
  final String day;
  final MachineReading? old;
  final int? closureId;

  @override
  State<_MachineForm> createState() => _MachineFormState();
}

class _MachineFormState extends State<_MachineForm> {
  late bool _byDay = widget.old?.byDay ?? (widget.setup.readings.isNotEmpty && widget.setup.readings.first['mode'] == 'day');
  late final _start = TextEditingController(text: _text(widget.old?.start ?? _from));
  late final _end = TextEditingController(text: _text(widget.old?.end));
  late final _offered = TextEditingController(text: _some(widget.old?.offered));
  late final _wasted = TextEditingController(text: _some(widget.old?.wasted));
  late final _staff = TextEditingController(text: _some(widget.old?.staff));

  int? get _from => widget.setup.startOf(byDay: _byDay, day: widget.day, except: widget.closureId);
  /// Tout premier relevé : aucun compteur à reprendre, on commence par lui
  late final _first = widget.old == null && _from == null;

  static String _text(int? n) => n == null ? '' : '$n';
  static String _some(int? n) => n == null || n == 0 ? '' : '$n';

  List<TextEditingController> get _all => [_start, _end, _offered, _wasted, _staff];

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  int _n(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;

  /// Express cochés à la main, avant que la machine ne les remplace
  int get _ticked => widget.old?.filled ?? false ? widget.old!.ticked : widget.counts[widget.setup.express] ?? 0;

  MachineReading _reading({required bool filled}) =>
      MachineReading(byDay: _byDay, start: _n(_start), end: _n(_end), offered: _n(_offered), wasted: _n(_wasted), staff: _n(_staff), filled: filled, ticked: filled ? _ticked : 0);

  @override
  Widget build(BuildContext context) {
    final bad = _all.any((c) => wholeError(c.text) != null);
    final ready = !bad && _start.text.trim().isNotEmpty && _end.text.trim().isNotEmpty;
    final r = _reading(filled: false);
    final endError = wholeError(_end.text) ?? (ready && r.made < 0 ? tr('Plus petit que le départ, {0}', [r.start]) : null);
    final givenError = ready && r.made >= 0 && r.given > r.made;
    final left = ready && r.made >= 0 && !givenError ? widget.setup.left(r, widget.counts) : null;
    void again(String _) => setState(() {});
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Seg<bool>(
          options: [(false, tr('Compteur total')), (true, tr('Cafés du jour'))],
          value: _byDay,
          onPick: (v) => setState(() {
            _byDay = v;
            _start.text = _text(_from);
          }),
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Field(
                label: tr('Au départ'),
                controller: _start,
                whole: true,
                hint: '0',
                autofocus: _first,
                help: _from != null && _from != 0 ? tr('Dernier relevé : {0}', [_from]) : null,
                error: wholeError(_start.text),
                onChanged: again,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Field(label: tr('Maintenant'), controller: _end, whole: true, hint: '0', autofocus: !_first, error: endError, onChanged: again)),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, (label, c)) in [(tr('Offerts'), _offered), (tr('Ratés'), _wasted), (tr('Équipe'), _staff)].indexed) ...[
              if (i > 0) const SizedBox(width: 12),
              Expanded(child: Field(label: label, controller: c, whole: true, hint: '0', error: wholeError(c.text), onChanged: again)),
            ],
          ],
        ),
        const SizedBox(height: 14),
        if (givenError) Note(tr('Plus de cafés offerts, ratés ou bus par l\'équipe que de cafés sortis.'), mood: Mood.bad),
        if (left != null) ...[
          MachineSums(made: r.made, given: r.given, others: widget.setup.others(widget.counts), left: left, express: widget.express),
          const SizedBox(height: 12),
          _verdict(left),
          const SizedBox(height: 14),
          if (left >= 0 && left != _ticked)
            FilledButton(onPressed: () => Navigator.pop(context, _reading(filled: true)), child: Text(tr('Mettre {0} {1}', [left, widget.express])))
          else
            FilledButton(onPressed: () => Navigator.pop(context, _reading(filled: false)), child: Text(tr('Enregistrer'))),
          if (left >= 0 && left != _ticked && _ticked > 0) ...[
            const SizedBox(height: 8),
            OutlinedButton(onPressed: () => Navigator.pop(context, _reading(filled: false)), child: Text(tr('Garder les {0} cochés', [_ticked]))),
          ],
        ],
      ],
    );
  }

  Widget _verdict(int left) {
    if (left < 0) return Note(tr('Plus de cafés vendus que de cafés sortis. Vérifiez le compteur ou les coches.'), mood: Mood.bad);
    if (_ticked == 0) return Note(tr('Rien de coché pour « {0} » : ce chiffre vient seulement de la machine. Vérifiez-le avec l\'argent du serveur.', [widget.express]));
    if (_ticked == left) return Note(tr('La machine et les coches sont d\'accord.'), mood: Mood.ok);
    return left > _ticked
        ? Note(tr('{0} cochés, {1} d\'après la machine : {2} cafés sortis sans être cochés.', [_ticked, left, left - _ticked]), mood: Mood.warn)
        : Note(tr('{0} cochés, {1} d\'après la machine : {2} cochés en trop.', [_ticked, left, _ticked - left]), mood: Mood.warn);
  }
}

/// Le calcul, ligne par ligne : ce qui est sorti, ce qu'on retire, ce qui reste.
class MachineSums extends StatelessWidget {
  const MachineSums({super.key, required this.made, required this.given, required this.others, required this.left, required this.express});

  final int made;
  final int given;
  final int others;
  final int left;
  final String express;

  @override
  Widget build(BuildContext context) => SumList([
    SumRow(tr('Cafés sortis de la machine'), '$made'),
    if (given > 0) SumRow(tr('Offerts, ratés, équipe'), ltr('−$given')),
    SumRow(tr('Cappuccinos, directs et autres'), ltr('−$others')),
    SumRow(express, ltr(left < 0 ? '−${-left}' : '$left'), total: true),
  ]);
}

/// Ce que dit la machine pour des ventes enregistrées ([m] : calcul du serveur).
class MachinePanel extends StatelessWidget {
  const MachinePanel(this.m, {super.key});

  final Json m;

  @override
  Widget build(BuildContext context) {
    final gap = m['gap'] as int?;
    final skipped = m['skipped'] as int? ?? 0;
    return Panel(
      title: tr('Machine à café'),
      children: [
        MachineSums(made: m['made'] as int, given: (m['offered'] as int) + (m['wasted'] as int) + (m['staff'] as int), others: m['others'] as int, left: m['left'] as int, express: tr('Reste pour les express')),
        switch (m['state']) {
          'ok' => Note(tr('La machine et les coches sont d\'accord.'), mood: Mood.ok),
          'gap' => Note(tr('{0} cafés sortis sans être cochés.', [gap]), mood: Mood.warn),
          'over' => Note(tr('Plus de cafés vendus que de cafés sortis. Vérifiez le compteur ou les coches.'), mood: Mood.bad),
          _ => Note(tr('Express trouvés d\'après la machine, sans coches pour les contrôler.')),
        },
        if (skipped > 0) Note(tr('{0} cafés sont sortis entre le relevé d\'avant et celui-ci.', [skipped]), mood: Mood.warn),
        if (skipped < 0) Note(tr('Le compteur de départ est plus bas que le relevé d\'avant ({0}).', [(m['start'] as int) - skipped]), mood: Mood.warn),
      ],
    );
  }
}

/// Réglage : combien de cafés la machine compte pour chaque article, et l'article qui reçoit le reste.
Future<Json?> setupMachine(BuildContext context, {required MachineSetup setup, required List<Json> articles}) => openSheet<Json>(
  context,
  title: tr('Articles faits à la machine'),
  builder: (_) => _SetupForm(setup: setup, articles: articles),
);

class _SetupForm extends StatefulWidget {
  const _SetupForm({required this.setup, required this.articles});

  final MachineSetup setup;
  final List<Json> articles;

  @override
  State<_SetupForm> createState() => _SetupFormState();
}

class _SetupFormState extends State<_SetupForm> {
  late final _cups = Map.of(widget.setup.cups);
  late int? _express = widget.setup.express;
  bool _busy = false;

  /// Les articles déjà choisis d'abord : la carte d'un café est longue
  late final List<Json> _sorted = [
    ...widget.articles.where((a) => _cups.containsKey(a['id'])),
    ...widget.articles.where((a) => !_cups.containsKey(a['id'])),
  ];

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final saved = await SessionScope.api(context).put('/api/closures/machine', {
        'express': _express,
        'articles': [
          for (final e in _cups.entries) {'id': e.key, 'cups': e.value},
        ],
      });
      if (mounted) Navigator.pop(context, saved as Json);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final used = [
      for (final a in widget.articles)
        if (_cups.containsKey(a['id'])) a,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Combien de cafés la machine compte pour un article vendu ? Un double compte souvent pour 2.'), style: Txt.muted),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          key: ValueKey(used.length),
          initialValue: _cups.containsKey(_express) ? _express : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('Le reste va à')),
          items: [for (final a in used) DropdownMenuItem(value: a['id'] as int, child: Text(a['name'] as String, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => _express = v),
        ),
        const SizedBox(height: 12),
        Lines(
          children: [
            for (final a in _sorted)
              ItemLine(
                name: a['name'] as String,
                count: _cups[a['id']] ?? 0,
                onChanged: (d) => setState(() {
                  final id = a['id'] as int;
                  final n = math.max(0, math.min(4, (_cups[id] ?? 0) + d));
                  n == 0 ? _cups.remove(id) : _cups[id] = n;
                }),
              ),
          ],
        ),
        const SizedBox(height: 14),
        FilledButton(onPressed: _busy || !_cups.containsKey(_express) ? null : _save, child: Text(tr('Enregistrer'))),
      ],
    );
  }
}
