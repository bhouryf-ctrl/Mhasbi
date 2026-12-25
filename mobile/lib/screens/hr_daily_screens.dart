import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'planning_screen.dart' show hours;

/// « Je commence / Je termine » : l'employé pointe son arrivée et son départ.
/// Le serveur note l'heure (à Tunis) et marque d'office « en retard » au-delà de 5 minutes.
class ClockCard extends StatefulWidget {
  const ClockCard({super.key});

  @override
  State<ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends State<ClockCard> {
  Json? _clock;
  String _check = 'none';
  bool _loaded = false;
  bool _busy = false;
  String? _message;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) _load();
  }

  Future<void> _load() async {
    _loaded = true;
    try {
      final w = await SessionScope.api(context).get('/api/my-planning') as Json;
      if (mounted) {
        setState(() {
          _clock = w['clock'] as Json?;
          _check = w['clockCheck'] as String? ?? 'none';
        });
      }
    } catch (_) {}
  }

  /// Position du téléphone, pour prouver qu'on est au café (elle n'est pas enregistrée)
  Future<Json> _position() async {
    if (!await Geolocator.isLocationServiceEnabled()) throw tr('La localisation est coupée sur ce téléphone : activez-la, ou tapez le code affiché au café.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw tr('Position refusée : autorisez-la pour Mhasbi, ou tapez le code affiché au café.');
    }
    final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)));
    return {'latitude': pos.latitude, 'longitude': pos.longitude, 'accuracy': pos.accuracy};
  }

  /// Le code à 6 chiffres affiché au café (il change chaque minute)
  Future<String?> _askCode({String? reason}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Code de pointage')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (reason != null) ...[Notice(reason, tone: Tone.warn, icon: Symbols.location_off_rounded), const SizedBox(height: Space.s)],
            Text(tr('Tapez le code affiché sur l\'écran du café. Il change chaque minute.')),
            const SizedBox(height: Space.s),
            TextField(
              controller: c,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: 8),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('Pointer'))),
        ],
      ),
    );
  }

  /// La preuve demandée par le propriétaire : rien, le code, la position, ou l'un ou l'autre
  Future<Json?> _proof() async {
    switch (_check) {
      case 'code':
        final code = await _askCode();
        return code == null || code.isEmpty ? null : {'code': code};
      case 'position':
        return _position();
      case 'any':
        try {
          return await _position();
        } catch (e) {
          if (!mounted) return null;
          final code = await _askCode(reason: e.toString());
          return code == null || code.isEmpty ? null : {'code': code};
        }
      default:
        return {};
    }
  }

  Future<void> _press(String action) async {
    setState(() => _busy = true);
    try {
      final proof = await _proof();
      if (proof == null || !mounted) return;
      final r = await SessionScope.api(context).post('/api/my-planning/clock', {'action': action, ...proof}) as Json;
      if (!mounted) return;
      setState(() => _message = r['message'] as String?);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _clock;
    if (c == null && _message == null) return const SizedBox.shrink();
    final p = Palette.current;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_message != null) ...[Notice(_message!, tone: Tone.ok, icon: Symbols.check_circle_rounded), const SizedBox(height: Space.s)],
            if (c != null) ...[
              Text(
                c['action'] == 'in' ? tr('Service de {0} à {1}', [c['start'], c['end']]) : tr('Arrivé à {0} · fin prévue à {1}', [c['clockIn'], c['end']]),
                style: TypeScale.plex(15, weight: FontWeight.w600),
              ),
              if (c['action'] == 'out' && (c['lateMinutes'] as int? ?? 0) > 5) Text(tr('{0} min de retard', [c['lateMinutes']]), style: TypeScale.small.copyWith(color: p.warning)),
              if (_check != 'none')
                Text(
                  switch (_check) {
                    'code' => tr('Pointage avec le code affiché au café.'),
                    'position' => tr('Pointage sur place : la position du téléphone est vérifiée, sans être enregistrée.'),
                    _ => tr('Pointage sur place : position du téléphone ou code affiché au café.'),
                  },
                  style: TypeScale.small,
                ),
              const SizedBox(height: Space.s),
              SizedBox(
                height: 56,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: c['action'] == 'in' ? p.success : p.primary),
                  onPressed: _busy ? null : () => _press(c['action'] as String),
                  icon: Icon(c['action'] == 'in' ? Symbols.login_rounded : Symbols.logout_rounded),
                  label: Text(c['action'] == 'in' ? tr('Je commence') : tr('Je termine'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Mes pourboires du mois.
class MyTipsScreen extends StatefulWidget {
  const MyTipsScreen({super.key});

  @override
  State<MyTipsScreen> createState() => _MyTipsScreenState();
}

class _MyTipsScreenState extends State<MyTipsScreen> {
  String _month = currentMonth();
  var _loader = GlobalKey<LoaderState<Json>>();

  void _shift(int d) => setState(() {
    _month = shiftMonth(_month, d);
    _loader = GlobalKey();
  });

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: HeroBar(title: Text(tr('Mes pourboires'))),
      body: Column(
        children: [
          _MonthBar(month: _month, onShift: _shift),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/my-tips', {'month': _month}) as Json,
              builder: (context, m, _) {
                final lines = (m['lines'] as List).cast<Json>();
                return ScreenList(
                  children: [
                    if (m['linked'] != true)
                      Notice(tr('Votre compte n\'est pas encore relié à l\'équipe. Demandez au propriétaire.'), tone: Tone.info, icon: Symbols.link_off_rounded)
                    else ...[
                      StatCard(label: tr('Mes pourboires en {0}', [monthLabel(_month)]), value: dt(m['total'] as int)),
                      const SizedBox(height: 8),
                      RowsCard(
                        empty: tr('Pas encore de pourboires ce mois-ci.'),
                        children: [
                          for (final l in lines)
                            InfoRow(
                              label: date(l['date'] as String, weekday: true),
                              sub: [
                                tr('pot de {0} pour {1} personne(s)', [dt(l['pool'] as int), l['people']]),
                                if (l['method'] == 'hours' && (l['minutes'] as int) > 0) tr('selon vos heures ({0})', [hours(l['minutes'] as int)]),
                                if (l['note'] != null) l['note'] as String,
                              ].join(' · '),
                              value: dt(l['amount'] as int),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      InfoHint(tr('Les pourboires sont à vous : ils ne sont pas sur le bulletin de paie.'), icon: Symbols.info_rounded),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthBar extends StatelessWidget {
  const _MonthBar({required this.month, required this.onShift});

  final String month;
  final ValueChanged<int> onShift;

  @override
  Widget build(BuildContext context) => PeriodBar(
    children: [
      IconButton(tooltip: tr('Mois précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => onShift(-1)),
      Expanded(
        child: Text(
          monthLabel(month),
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
      ),
      IconButton(tooltip: tr('Mois suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: month == currentMonth() ? null : () => onShift(1)),
    ],
  );
}

/// Pourboires de l'équipe : noter le pot du jour, voir le partage, et le total de chacun sur le mois.
class TipsScreen extends StatefulWidget {
  const TipsScreen({super.key});

  @override
  State<TipsScreen> createState() => _TipsScreenState();
}

class _TipsScreenState extends State<TipsScreen> {
  String _month = currentMonth();
  var _loader = GlobalKey<LoaderState<Json>>();

  void _shift(int d) => setState(() {
    _month = shiftMonth(_month, d);
    _loader = GlobalKey();
  });

  Future<void> _add() async {
    final api = SessionScope.api(context);
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _NewTips(api: api),
    );
    if (saved == true) setState(() => _loader = GlobalKey());
  }

  Future<void> _delete(Json pool) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Supprimer ces pourboires ?')),
        content: Text(tr('Le partage du {0} ({1}) sera effacé.', [date(pool['date'] as String), dt(pool['amount'] as int)])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Supprimer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await SessionScope.api(context).delete('/api/tips/${pool['id']}');
    if (mounted) setState(() => _loader = GlobalKey());
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: Navigator.canPop(context) ? HeroBar(title: Text(tr('Pourboires'))) : null,
      floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Symbols.add_rounded), label: Text(tr('Noter des pourboires'))),
      body: Column(
        children: [
          _MonthBar(month: _month, onShift: _shift),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/tips', {'month': _month}) as Json,
              builder: (context, m, _) {
                final pools = (m['pools'] as List).cast<Json>();
                final people = (m['people'] as List).cast<Json>();
                return ScreenList(
                  children: [
                    StatCard(label: tr('Pourboires en {0}', [monthLabel(_month)]), value: dt(m['total'] as int)),
                    const SizedBox(height: 8),
                    InfoHint(
                      tr(
                        'Mhasbi partage le pot entre les personnes au planning ce jour-là (sans les absents), selon les heures ou à parts égales. Les pourboires ne passent ni dans la caisse ni sur le bulletin.',
                      ),
                      icon: Symbols.info_rounded,
                    ),
                    if (people.isNotEmpty) ...[
                      SectionTitle(tr('Total de chacun')),
                      RowsCard(
                        children: [
                          for (final p in people) InfoRow(label: p['name'] as String, sub: tr('{0} jour(s)', [p['days']]), value: dt(p['amount'] as int)),
                        ],
                      ),
                    ],
                    SectionTitle(tr('Jour par jour')),
                    RowsCard(
                      empty: tr('Aucun pourboire noté ce mois-ci. Touchez « Noter des pourboires ».'),
                      children: [
                        for (final pool in pools)
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: Text('${date(pool['date'] as String, weekday: true)} · ${dt(pool['amount'] as int)}', style: TypeScale.plex(15, weight: FontWeight.w600)),
                            subtitle: Text(
                              [pool['method'] == 'hours' ? tr('selon les heures') : tr('à parts égales'), if (pool['note'] != null) pool['note'] as String].join(' · '),
                              style: TypeScale.small,
                            ),
                            children: [
                              for (final s in (pool['shares'] as List).cast<Json>())
                                InfoRow(label: s['name'] as String, sub: (s['minutes'] as int) > 0 ? hours(s['minutes'] as int) : null, value: dt(s['amount'] as int)),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TextButton.icon(onPressed: () => _delete(pool), icon: const Icon(Symbols.delete_rounded, size: 18), label: Text(tr('Supprimer'))),
                              ),
                            ],
                          ),
                      ],
                    ),
                    const SizedBox(height: 72),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _NewTips extends StatefulWidget {
  const _NewTips({required this.api});

  final Api api;

  @override
  State<_NewTips> createState() => _NewTipsState();
}

class _NewTipsState extends State<_NewTips> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _date = isoDate(DateTime.now());
  String _method = 'hours';
  List<Json>? _present;
  List<Json>? _employees;
  Set<int>? _chosen;
  List<Json> _shares = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    widget.api.get('/api/employees').then((e) {
      if (mounted) setState(() => _employees = (e as List).cast<Json>().where((x) => x['active'] == true).toList());
    }).ignore();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  double get _value => double.tryParse(_amount.text.trim().replaceAll(',', '.')) ?? 0;

  /// Aperçu du partage
  Future<void> _refresh() async {
    try {
      final r = await widget.api.get('/api/tips/preview', {'date': _date, 'amount': '${_value > 0 ? _value : 1}', 'method': _method, if (_chosen != null) 'employeeIds': _chosen!.join(',')}) as Json;
      if (!mounted) return;
      setState(() {
        _present = (r['present'] as List).cast<Json>();
        _shares = _value > 0 ? (r['shares'] as List).cast<Json>() : const [];
      });
    } catch (_) {}
  }

  Future<void> _pickDay() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final d = await showDatePicker(context: context, firstDate: today.subtract(const Duration(days: 60)), lastDate: today, initialDate: parseDate(_date) ?? today);
    if (d == null) return;
    setState(() {
      _date = isoDate(d);
      _chosen = null;
    });
    await _refresh();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await widget.api.post('/api/tips', {
        'date': _date,
        'amount': _value,
        'method': _method,
        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
        if (_chosen != null) 'employeeIds': _chosen!.toList(),
      });
      if (!mounted) return;
      showDone(context, tr('Pourboires partagés.'));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final present = _present ?? const <Json>[];
    final chosen = _chosen ?? present.map((p) => p['employeeId'] as int).toSet();
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Noter des pourboires'), style: AppText.h2),
            const SizedBox(height: 8),
            Surface(
              onTap: _pickDay,
              child: Row(
                children: [
                  const Icon(Symbols.event_rounded),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(date(_date, long: true, weekday: true), style: TypeScale.plex(15, weight: FontWeight.w600)),
                  ),
                  Text(tr('Changer'), style: TypeScale.small),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => _refresh(),
              decoration: InputDecoration(labelText: tr('Montant total du pot'), suffixText: 'DT'),
            ),
            const SizedBox(height: 12),
            Text(tr('Comment partager ?'), style: TypeScale.plex(14, weight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                ChoiceChip(
                  label: Text(tr('Selon les heures')),
                  selected: _method == 'hours',
                  onSelected: (_) {
                    setState(() => _method = 'hours');
                    _refresh();
                  },
                ),
                ChoiceChip(
                  label: Text(tr('À parts égales')),
                  selected: _method == 'equal',
                  onSelected: (_) {
                    setState(() => _method = 'equal');
                    _refresh();
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(tr('Qui se partage le pot ?'), style: TypeScale.plex(14, weight: FontWeight.w600)),
            Text(tr('Par défaut : les personnes au planning ce jour-là, sans les absents.'), style: TypeScale.small),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in _employees ?? const <Json>[])
                  FilterChip(
                    label: Text(e['name'] as String),
                    selected: chosen.contains(e['id']),
                    onSelected: (on) {
                      final next = {...chosen};
                      on ? next.add(e['id'] as int) : next.remove(e['id']);
                      setState(() => _chosen = next);
                      _refresh();
                    },
                  ),
              ],
            ),
            if (_shares.isNotEmpty) ...[
              const SizedBox(height: 12),
              RowsCard(
                children: [for (final s in _shares) InfoRow(label: s['name'] as String, sub: (s['minutes'] as int) > 0 ? hours(s['minutes'] as int) : null, value: dt(s['amount'] as int))],
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              maxLength: 120,
              decoration: InputDecoration(labelText: tr('Note (facultatif), ex. : soirée, terrasse')),
            ),
            ActionButton(label: tr('Partager les pourboires'), icon: Symbols.done_rounded, onPressed: _busy || _value <= 0 || chosen.isEmpty ? null : _save),
          ],
        ),
      ),
    );
  }
}

/// Retards, départs avant l'heure et heures en plus, à partir du pointage des employés.
class LatenessScreen extends StatefulWidget {
  const LatenessScreen({super.key});

  @override
  State<LatenessScreen> createState() => _LatenessScreenState();
}

class _LatenessScreenState extends State<LatenessScreen> {
  String _month = currentMonth();
  var _loader = GlobalKey<LoaderState<Json>>();

  void _shift(int d) => setState(() {
    _month = shiftMonth(_month, d);
    _loader = GlobalKey();
  });

  String get _from => '$_month-01';

  String get _to {
    final start = parseDate(_from)!;
    return isoDate(DateTime(start.year, start.month + 1, 0));
  }

  /// Corriger un oubli de pointage
  Future<void> _correct(Json incident) async {
    final inCtrl = TextEditingController();
    final outCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Corriger le pointage de {0}', [incident['name']])),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(date(incident['date'] as String, weekday: true)),
            const SizedBox(height: 8),
            TextField(
              controller: inCtrl,
              decoration: InputDecoration(labelText: tr('Arrivée (HH:MM)')),
            ),
            TextField(
              controller: outCtrl,
              decoration: InputDecoration(labelText: tr('Départ (HH:MM), facultatif')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await SessionScope.api(context).put('/api/shifts/${incident['shiftId']}/clock', {'in': inCtrl.text.trim(), 'out': outCtrl.text.trim()});
      if (!mounted) return;
      showDone(context, tr('Pointage corrigé.'));
      setState(() => _loader = GlobalKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Le propriétaire reporte les heures en plus du mois sur le bulletin (heures supplémentaires).
  Future<void> _toPayslip(Json person) async {
    final api = SessionScope.api(context);
    final minutes = person['extraMinutes'] as int;
    try {
      final slip = await api.get('/api/payroll/${person['employeeId']}/payslip', {'month': _month}) as Json;
      final extra = slip['extra'] as Json? ?? const {};
      await api.put('/api/payroll/${person['employeeId']}/extras', {
        'month': _month,
        'overtimeHours': minutes / 60,
        'bonus': (extra['bonus'] as int? ?? 0) / 1000,
        'bonusLabel': extra['bonusLabel'] as String? ?? '',
      });
      if (mounted) showDone(context, tr('{0} d\'heures en plus reportées sur le bulletin de {1}.', [hours(minutes), person['name']]));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final p = Palette.current;
    return Scaffold(
      appBar: Navigator.canPop(context) ? HeroBar(title: Text(tr('Retards et heures en plus'))) : null,
      body: Column(
        children: [
          _MonthBar(month: _month, onShift: _shift),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/attendance', {'from': _from, 'to': _to}) as Json,
              builder: (context, r, _) {
                final people = (r['people'] as List).cast<Json>();
                final incidents = (r['incidents'] as List).cast<Json>();
                final totals = r['totals'] as Json;
                return ScreenList(
                  children: [
                    KpiStrip(
                      items: [
                        Kpi(
                          label: tr('Retards'),
                          value: '${totals['lates']}',
                          icon: Symbols.schedule_rounded,
                          tone: (totals['lates'] as int) > 0 ? PillTone.warning : PillTone.success,
                          note: hours(totals['lateMinutes'] as int),
                        ),
                        Kpi(label: tr('Heures en plus'), value: hours(totals['extraMinutes'] as int), icon: Symbols.more_time_rounded, tone: PillTone.neutral, note: tr('après la fin prévue')),
                        Kpi(
                          label: tr('Oublis de pointage'),
                          value: '${totals['notClocked']}',
                          icon: Symbols.help_rounded,
                          tone: (totals['notClocked'] as int) > 0 ? PillTone.warning : PillTone.success,
                          note: tr('à corriger'),
                        ),
                      ],
                    ),
                    InfoHint(
                      tr(
                        'Les employés touchent « Je commence » et « Je termine » dans leur appli. Au-delà de {0} min, l\'arrivée est notée en retard. Rien n\'est retiré du salaire automatiquement.',
                        [r['tolerance']],
                      ),
                      icon: Symbols.info_rounded,
                    ),
                    SectionTitle(tr('Par personne')),
                    RowsCard(
                      empty: tr('Aucun service au planning ce mois-ci.'),
                      children: [
                        for (final x in people)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(x['name'] as String, style: TypeScale.plex(15, weight: FontWeight.w600)),
                            subtitle: Text(
                              [
                                tr('{0} service(s), {1} pointé(s)', [x['shifts'], x['clocked']]),
                                if ((x['lates'] as int) > 0) tr('{0} retard(s), {1}', [x['lates'], hours(x['lateMinutes'] as int)]),
                                if ((x['earlyMinutes'] as int) > 0) tr('parti avant l\'heure : {0}', [hours(x['earlyMinutes'] as int)]),
                                if ((x['absences'] as int) > 0) tr('{0} absence(s)', [x['absences']]),
                                if ((x['notClocked'] as int) + (x['missingOut'] as int) > 0) tr('{0} oubli(s)', [(x['notClocked'] as int) + (x['missingOut'] as int)]),
                              ].join(' · '),
                              style: TypeScale.small,
                            ),
                            trailing: (x['extraMinutes'] as int) > 0
                                ? (r['canPay'] == true
                                      ? TextButton(onPressed: () => _toPayslip(x), child: Text(tr('+{0} sur le bulletin', [hours(x['extraMinutes'] as int)])))
                                      : Text(tr('+{0}', [hours(x['extraMinutes'] as int)]), style: TypeScale.plex(14, weight: FontWeight.w600)))
                                : null,
                          ),
                      ],
                    ),
                    SectionTitle(tr('Détail')),
                    RowsCard(
                      empty: tr('Rien à signaler.'),
                      children: [
                        for (final i in incidents)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(switch (i['kind']) {
                              'late' => Symbols.schedule_rounded,
                              'early' => Symbols.directions_walk_rounded,
                              'extra' => Symbols.more_time_rounded,
                              'absent' => Symbols.person_off_rounded,
                              _ => Symbols.help_rounded,
                            }, color: i['kind'] == 'extra' ? p.success : p.warning),
                            title: Text('${i['name']} · ${date(i['date'] as String, weekday: true)}', style: TypeScale.plex(14, weight: FontWeight.w600)),
                            subtitle: Text(i['text'] as String, style: TypeScale.small),
                            trailing: i['kind'] == 'absent' ? null : IconButton(tooltip: tr('Corriger'), icon: const Icon(Symbols.edit_rounded), onPressed: () => _correct(i)),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Après la clôture : à qui vont les pourboires (espèces à donner maintenant, ou ajoutés à la paie).
String? tipsMessage(Object? tips) {
  if (tips is! Map || (tips['shares'] as List).isEmpty) return null;
  final shares = (tips['shares'] as List).cast<Map>();
  final who = shares.map((s) => '${s['name']} ${dt(s['amount'] as int)}').join(', ');
  return tips['payout'] == 'payslip' ? tr('Pourboires ajoutés à la paie : {0}.', [who]) : tr('Pourboires à donner maintenant en espèces : {0}.', [who]);
}
