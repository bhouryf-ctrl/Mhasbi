import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/location_dialog.dart';
import '../ui/widgets.dart';
import 'planning_screen.dart';

/// Feuille de présence : pour chaque service du jour, le gérant coche présent, en retard ou absent.
/// Les absences et retards du mois apparaissent ensuite dans la paie.
class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  DateTime _day = DateTime.now();
  var _loader = GlobalKey<LoaderState<Json>>();

  bool get _isToday => isoDate(_day) == isoDate(DateTime.now());

  void _shift(int delta) => setState(() {
    _day = DateTime(_day.year, _day.month, _day.day + delta);
    _loader = GlobalKey();
  });

  Future<void> _addReplacement(Json week) async {
    final employees = (week['employees'] as List).cast<Json>().where((e) => e['active'] == true).toList();
    final editor = ShiftEditor(employees: employees, day: isoDate(_day), api: SessionScope.api(context), posts: postsOf(week));
    final saved = isWide(context)
        ? await showDialog<bool>(
            context: context,
            builder: (_) => Dialog(
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: editor),
            ),
          )
        : await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => editor);
    if (saved == true) await _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final day = isoDate(_day);
    final label = date(day, weekday: true);
    final header = HeaderBlock(
      header: PageHeader(title: tr('Pointage'), subtitle: tr('Présents, retards et absents')),
      children: [
        PeriodSwitcher(
          label: label[0].toUpperCase() + label.substring(1),
          prevLabel: tr('Jour précédent'),
          nextLabel: tr('Jour suivant'),
          onPrev: () => _shift(-1),
          onNext: _isToday ? null : () => _shift(1),
          current: _isToday,
          currentLabel: tr('Aujourd\'hui'),
          backLabel: tr('Revenir à aujourd\'hui'),
          onCurrent: () => setState(() {
            _day = DateTime.now();
            _loader = GlobalKey();
          }),
        ),
        const SizedBox(height: Space.s),
        const ClockControlCard(),
        const SizedBox(height: Space.s),
      ],
    );
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async {
          final week = await api.get('/api/planning', {'week': day}) as Json;
          final rules = await api.get('/api/planning/rules') as Json;
          return {...week, 'rules': rules, 'shifts': (week['shifts'] as List).cast<Json>().where((s) => s['date'] == day).toList()};
        },
        builder: (context, week, reload) => _Sheet(week: week, api: api, header: header, onAdd: () => _addReplacement(week)),
      ),
    );
  }
}

class _Sheet extends StatefulWidget {
  const _Sheet({required this.week, required this.api, required this.header, required this.onAdd});

  final Json week;
  final Api api;
  final Widget header;
  final Future<void> Function() onAdd;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  late final List<Json> _shifts = (widget.week['shifts'] as List).cast<Json>();

  Future<void> _set(Json shift, String? status) async {
    final previous = shift['attendance'];
    setState(() => shift['attendance'] = status);
    try {
      await widget.api.put('/api/shifts/${shift['id']}/attendance', {'status': status});
    } catch (e) {
      setState(() => shift['attendance'] = previous);
      if (mounted) showError(context, e);
    }
  }

  Future<void> _everyonePresent() async {
    for (final s in _shifts.where((s) => s['attendance'] == null).toList()) {
      await _set(s, 'present');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final add = OutlinedButton.icon(icon: const Icon(Symbols.person_add_alt_rounded, size: 18), label: Text(tr('Ajouter un remplaçant')), onPressed: widget.onAdd);
    if (_shifts.isEmpty) {
      return PageBody(
        children: [
          widget.header,
          EmptyState(
            title: tr('Personne n\'est prévu au planning ce jour-là.'),
            message: tr('Ajoutez une personne venue travailler pour la compter dans la paie.'),
            art: EmptyArt.notebook,
            action: tr('Ajouter une personne présente'),
            onAction: widget.onAdd,
          ),
        ],
      );
    }
    int count(String? status) => _shifts.where((s) => s['attendance'] == status).length;
    final total = _shifts.length;
    final todo = count(null);
    final groups = serviceGroups({...widget.week, 'shifts': _shifts});
    return PageBody(
      children: [
        widget.header,
        KpiStrip(
          items: [
            Kpi(label: tr('Présents'), value: '${count('present') + count('late')} / $total', icon: Symbols.how_to_reg_rounded, tone: PillTone.success, note: tr('personnes venues')),
            Kpi(label: tr('En retard'), value: '${count('late')}', icon: Symbols.schedule_rounded, tone: count('late') > 0 ? PillTone.warning : PillTone.neutral, note: tr('compté dans la paie')),
            Kpi(label: tr('Absents'), value: '${count('absent')}', icon: Symbols.person_off_rounded, tone: count('absent') > 0 ? PillTone.danger : PillTone.neutral, note: tr('compté dans la paie')),
            Kpi(
              label: tr('À pointer'),
              value: '$todo',
              icon: Symbols.pending_actions_rounded,
              tone: todo > 0 ? PillTone.warning : PillTone.success,
              note: todo > 0 ? tr('pas encore cochés') : tr('Tout le monde est pointé'),
            ),
          ],
        ),
        TwoPane(
          main: [
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr('{0} sur {1} pointés', [total - todo, total]), style: TypeScale.plex(14, weight: FontWeight.w600)),
                  const SizedBox(height: Space.s),
                  LevelGauge(value: total == 0 ? 0 : (total - todo) / total, color: todo == 0 ? p.success : p.primary, height: 8),
                  if (todo > 0) ...[
                    const SizedBox(height: Space.s),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FilledButton.icon(icon: const Icon(Symbols.done_all_rounded, size: 18), label: Text(tr('Tous les autres sont présents')), onPressed: _everyonePresent),
                    ),
                  ],
                ],
              ),
            ),
            for (final g in groups) ...[
              const SizedBox(height: Space.m),
              Row(
                children: [
                  Expanded(child: Text(trServer(g.label), style: TypeScale.h3)),
                  StatusPill(ltr('${g.start}–${g.end}'), icon: Symbols.schedule_rounded, dense: true),
                ],
              ),
              const SizedBox(height: Space.xs),
              Surface(
                padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xxs),
                child: Column(
                  children: [
                    for (var i = 0; i < g.shifts.length; i++) ...[if (i > 0) const Divider(height: 1), _AttendanceRow(shift: g.shifts[i], onSet: (status) => _set(g.shifts[i], status))],
                  ],
                ),
              ),
            ],
            const SizedBox(height: Space.m),
            Align(alignment: AlignmentDirectional.centerStart, child: add),
          ],
          side: [
            SideCard(
              title: tr('Comment pointer'),
              icon: Symbols.touch_app_rounded,
              children: [
                for (final (icon, color, text) in [
                  (Symbols.check_rounded, p.success, tr('Présent : la personne est venue à l\'heure.')),
                  (Symbols.schedule_rounded, p.warning, tr('En retard : venue, mais après l\'heure prévue.')),
                  (Symbols.close_rounded, p.danger, tr('Absence notée.')),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.xxs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 18, color: color),
                        const SizedBox(width: Space.s),
                        Expanded(child: Text(text, style: TypeScale.small)),
                      ],
                    ),
                  ),
                const SizedBox(height: Space.xs),
                Text(tr('Touchez à nouveau un choix pour l\'effacer.'), style: TypeScale.small),
              ],
            ),
            InfoHint(tr('Les absences et retards du mois sont repris dans la paie.'), icon: Symbols.payments_rounded),
          ],
        ),
      ],
    );
  }
}

class _AttendanceRow extends StatelessWidget {
  const _AttendanceRow({required this.shift, required this.onSet});

  final Json shift;
  final ValueChanged<String?> onSet;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final wide = MediaQuery.sizeOf(context).width >= Breakpoints.tablet;
    final current = shift['attendance'] as String?;
    final name = shift['employee'] as String;
    Widget choice(String status, String label, IconData icon, Color color, Color soft) {
      final on = current == status;
      return Padding(
        padding: const EdgeInsetsDirectional.only(start: 6),
        child: Tooltip(
          message: label,
          child: Semantics(
            button: true,
            selected: on,
            label: label,
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.pill),
              // Toucher à nouveau le choix fait l'efface
              onTap: () => onSet(on ? null : status),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                height: 38,
                padding: EdgeInsets.symmetric(horizontal: wide ? 12 : 9),
                decoration: BoxDecoration(
                  color: on ? color : soft.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(Radii.pill),
                  border: Border.all(color: on ? color : p.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 20, color: on ? Colors.white : color),
                    if (wide) ...[
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: on ? Colors.white : p.ink),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: p.primarySoft,
            child: Text(
              name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: p.primary),
            ),
          ),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TypeScale.plex(15, weight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                // Sur téléphone : le poste puis l'horaire sur deux lignes
                if (wide)
                  Text([if (shift['post'] != null) trServer(shift['post'] as String), ltr('${shift['start']}–${shift['end']}')].join(' · '), style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis)
                else ...[
                  if (shift['post'] != null) Text(trServer(shift['post'] as String), style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(ltr('${shift['start']}–${shift['end']}'), style: TypeScale.small),
                ],
                if (shift['clockIn'] != null)
                  Text(
                    [
                      tr('pointé à {0}', [shift['clockIn']]) + proofLabel(shift['clockInProof'] as String?),
                      if (shift['clockOut'] != null) tr('parti à {0}', [shift['clockOut']]) + proofLabel(shift['clockOutProof'] as String?),
                    ].join(' · '),
                    style: TypeScale.small.copyWith(color: (shift['lateMinutes'] as int? ?? 0) > 5 ? p.warning : p.success),
                  ),
              ],
            ),
          ),
          choice('present', tr('Présent'), Symbols.check_rounded, p.success, p.successSoft),
          choice('late', tr('En retard'), Symbols.schedule_rounded, p.warning, p.warningSoft),
          choice('absent', tr('Absent'), Symbols.close_rounded, p.danger, p.dangerSoft),
        ],
      ),
    );
  }
}

/// Comment un pointage a été vérifié, en quelques mots (vide si pointé sans contrôle)
String proofLabel(String? proof) => switch (proof) {
  'code' => tr(' (code)'),
  'position' => tr(' (sur place)'),
  'manager' => tr(' (corrigé)'),
  _ => '',
};

/// Contrôle du pointage : réglage du propriétaire et code à afficher au café.
class ClockControlCard extends StatefulWidget {
  const ClockControlCard({super.key});

  @override
  State<ClockControlCard> createState() => _ClockControlCardState();
}

class _ClockControlCardState extends State<ClockControlCard> {
  Json? _settings;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_settings == null) _load();
  }

  Future<void> _load() async {
    try {
      final s = await SessionScope.api(context).get('/api/attendance/settings') as Json;
      if (mounted) setState(() => _settings = s);
    } catch (_) {}
  }

  static String _label(String check) => switch (check) {
    'code' => tr('code affiché sur place'),
    'position' => tr('position du téléphone'),
    'any' => tr('position du téléphone ou code affiché sur place'),
    _ => tr('libre (aucun contrôle)'),
  };

  Future<void> _edit() async {
    final s = _settings!;
    var choice = s['check'] as String;
    final hasLocation = s['hasLocation'] == true;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          Widget option(String value, String title, String sub, {bool enabled = true}) => RadioListTile<String>(
            value: value,
            enabled: enabled,
            title: Text(title),
            subtitle: Text(sub, style: TypeScale.small),
            contentPadding: EdgeInsets.zero,
          );
          return AlertDialog(
            title: Text(tr('Contrôle du pointage')),
            content: SingleChildScrollView(
              child: RadioGroup<String>(
                groupValue: choice,
                onChanged: (v) => set(() => choice = v ?? choice),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    option('none', tr('Libre'), tr('L\'employé pointe de n\'importe où.')),
                    option(
                      'code',
                      tr('Code affiché sur place'),
                      tr('Un code à 6 chiffres, affiché sur une tablette ou un ordinateur sur place, change chaque minute. L\'employé le tape pour pointer.'),
                    ),
                    option(
                      'position',
                      tr('Position du téléphone'),
                      hasLocation
                          ? tr('Le téléphone doit être à {0} m au plus de l\'établissement. La position est vérifiée, jamais enregistrée.', [s['radius']])
                          : tr('Enregistrez d\'abord l\'emplacement de l\'établissement avec le bouton « Emplacement ».'),
                      enabled: hasLocation,
                    ),
                    option('any', tr('L\'un ou l\'autre'), tr('La position d\'abord ; si elle ne marche pas (pas de GPS, refusée), le code affiché sur place.')),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Annuler'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, choice), child: Text(tr('Enregistrer'))),
            ],
          );
        },
      ),
    );
    if (picked == null || !mounted) return;
    try {
      final saved = await SessionScope.api(context).put('/api/attendance/settings', {'check': picked}) as Json;
      if (!mounted) return;
      setState(() => _settings = saved);
      showDone(context, tr('Pointage : {0}.', [_label(picked)]));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Emplacement de l'établissement, nécessaire pour pointer avec la position du téléphone.
  Future<void> _location() async {
    final result = await askLocation(
      context,
      explain: tr('Placez-vous dans l\'établissement et autorisez la localisation : l\'emplacement est enregistré automatiquement. Il sert au pointage et à la commande sur place.'),
      saved: _settings?['hasLocation'] == true,
    );
    if (result == null || !mounted) return;
    try {
      await SessionScope.api(context).put('/api/location', {'location': result == false ? null : result});
      await _load();
      if (mounted) showDone(context, result == false ? tr('Emplacement retiré.') : tr('Emplacement enregistré.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    if (s == null) return const SizedBox.shrink();
    final check = s['check'] as String;
    final owner = SessionScope.of(context).me?.isOwner ?? false;
    return Surface(
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(check == 'none' ? Symbols.lock_open_rounded : Symbols.verified_user_rounded, color: check == 'none' ? AppColors.muted : AppColors.ok),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Contrôle du pointage'), style: TypeScale.plex(15, weight: FontWeight.w600)),
                      Text(_label(check), style: TypeScale.small),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (check == 'code' || check == 'any')
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ClockCodeScreen())),
                  icon: const Icon(Symbols.pin_rounded, size: 20),
                  label: Text(tr('Afficher le code')),
                ),
              if (owner) OutlinedButton.icon(onPressed: _edit, icon: const Icon(Symbols.tune_rounded, size: 20), label: Text(tr('Régler'))),
              if (owner) OutlinedButton.icon(onPressed: _location, icon: const Icon(Symbols.location_on_rounded, size: 20), label: Text(tr('Emplacement'))),
            ],
          ),
        ],
      ),
    );
  }
}

/// Écran à laisser ouvert sur la tablette ou l'ordinateur du café : le code de pointage, en grand.
class ClockCodeScreen extends StatefulWidget {
  const ClockCodeScreen({super.key});

  @override
  State<ClockCodeScreen> createState() => _ClockCodeScreenState();
}

class _ClockCodeScreenState extends State<ClockCodeScreen> {
  String? _code;
  int _left = 0;
  String? _error;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_left <= 1) {
        _fetch();
      } else {
        setState(() => _left--);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_code == null && _error == null) _fetch();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _fetch() async {
    try {
      final r = await SessionScope.api(context).get('/api/attendance/code') as Json;
      if (mounted) {
        setState(() {
          _code = r['code'] as String;
          _left = r['secondsLeft'] as int;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    return Scaffold(
      appBar: PageBar(title: Text(tr('Code de pointage'))),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null)
                Notice(_error!, tone: Tone.danger, icon: Symbols.error_rounded)
              else if (code == null)
                const CircularProgressIndicator()
              else ...[
                Text(tr('Pour pointer, tapez ce code dans Mhasbi'), style: TypeScale.h3, textAlign: TextAlign.center),
                const SizedBox(height: Space.l),
                FittedBox(
                  child: Text(
                    ltr('${code.substring(0, 3)} ${code.substring(3)}'),
                    style: TypeScale.bricolage(120, weight: 700).copyWith(color: AppColors.navy, letterSpacing: 6, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
                const SizedBox(height: Space.m),
                SizedBox(
                  width: 280,
                  child: LinearProgressIndicator(value: _left / 60, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                ),
                const SizedBox(height: Space.s),
                Text(tr('Nouveau code dans {0} s', [_left]), style: TypeScale.small),
                const SizedBox(height: Space.l),
                Text(tr('Laissez cet écran ouvert sur une tablette ou un ordinateur, sur place.'), style: TypeScale.small, textAlign: TextAlign.center),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
