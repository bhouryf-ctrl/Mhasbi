import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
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
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(title: tr('Pointage'), subtitle: tr('Qui est venu, qui est en retard, qui est absent')),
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
      ],
    );
    return Scaffold(
      appBar: Navigator.canPop(context) ? AppBar(toolbarHeight: 48) : null,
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
                  Expanded(child: Text(g.label, style: TypeScale.h3)),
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
                  (Symbols.close_rounded, p.danger, tr('Absent : pas venue.')),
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
              style: TypeScale.plex(14, weight: FontWeight.w700).copyWith(color: p.primary),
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
                  Text([if (shift['post'] != null) shift['post'] as String, ltr('${shift['start']}–${shift['end']}')].join(' · '), style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis)
                else ...[
                  if (shift['post'] != null) Text(shift['post'] as String, style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(ltr('${shift['start']}–${shift['end']}'), style: TypeScale.small),
                ],
                if (shift['clockIn'] != null)
                  Text(
                    [
                      tr('pointé à {0}', [shift['clockIn']]),
                      if (shift['clockOut'] != null) tr('parti à {0}', [shift['clockOut']]),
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
