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
    return Scaffold(
      appBar: AppBar(title: Text(tr('Feuille de présence'))),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Jour précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => _shift(-1)),
              Expanded(
                child: Column(
                  children: [
                    Text(label[0].toUpperCase() + label.substring(1), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    if (_isToday) Text(tr('Aujourd\'hui'), style: TextStyle(color: AppColors.muted, fontSize: 12)),
                  ],
                ),
              ),
              IconButton(tooltip: tr('Jour suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: _isToday ? null : () => _shift(1)),
            ],
          ),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async {
                final week = await api.get('/api/planning', {'week': day}) as Json;
                final rules = await api.get('/api/planning/rules') as Json;
                return {...week, 'rules': rules, 'shifts': (week['shifts'] as List).cast<Json>().where((s) => s['date'] == day).toList()};
              },
              builder: (context, week, reload) => _Sheet(week: week, api: api, onAdd: () => _addReplacement(week)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Sheet extends StatefulWidget {
  const _Sheet({required this.week, required this.api, required this.onAdd});

  final Json week;
  final Api api;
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
    if (_shifts.isEmpty) {
      return ScreenList(
        children: [
          Notice(tr('Personne n\'est prévu au planning ce jour-là.'), tone: Tone.info, icon: Symbols.event_available_rounded),
          const SizedBox(height: 12),
          ActionButton(label: tr('Ajouter une personne présente'), icon: Symbols.person_add_alt_rounded, secondary: true, onPressed: widget.onAdd),
        ],
      );
    }
    int count(String? status) => _shifts.where((s) => s['attendance'] == status).length;
    final groups = serviceGroups({...widget.week, 'shifts': _shifts});
    return ScreenList(
      children: [
        Row(
          children: [
            Expanded(
              child: StatCard(label: tr('Présents'), value: '${count('present') + count('late')}', compact: true),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: StatCard(label: tr('Absents'), value: '${count('absent')}', compact: true),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: StatCard(label: tr('À pointer'), value: '${count(null)}', compact: true),
            ),
          ],
        ),
        for (final g in groups) ...[
          SectionTitle('${g.label} · ${ltr('${g.start}–${g.end}')}'),
          RowsCard(
            children: [for (final s in g.shifts) _AttendanceRow(shift: s, onSet: (status) => _set(s, status))],
          ),
        ],
        const SizedBox(height: 14),
        if (count(null) > 0) ...[ActionButton(label: tr('Tous les autres sont présents'), icon: Symbols.done_all_rounded, onPressed: _everyonePresent), const SizedBox(height: 10)],
        ActionButton(label: tr('Ajouter un remplaçant'), icon: Symbols.person_add_alt_rounded, secondary: true, onPressed: widget.onAdd),
        const SizedBox(height: 8),
        Text(tr('Les absences et retards du mois sont repris dans la paie.'), style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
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
    final current = shift['attendance'] as String?;
    Widget choice(String status, String label, IconData icon, Color color) {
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
              borderRadius: BorderRadius.circular(6),
              // Toucher à nouveau le choix fait l'efface
              onTap: () => onSet(on ? null : status),
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: on ? color : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: on ? color : AppColors.line),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 20, color: on ? Colors.white : color),
                    if (isWide(context)) ...[
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: TextStyle(color: on ? Colors.white : AppColors.text, fontWeight: FontWeight.w600, fontSize: 13),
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
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(shift['employee'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text([if (shift['post'] != null) shift['post'] as String, ltr('${shift['start']}–${shift['end']}')].join(' · '), style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
              ],
            ),
          ),
          choice('present', tr('Présent'), Symbols.check_rounded, AppColors.ok),
          choice('late', tr('En retard'), Symbols.schedule_rounded, AppColors.warn),
          choice('absent', tr('Absent'), Symbols.close_rounded, AppColors.danger),
        ],
      ),
    );
  }
}
