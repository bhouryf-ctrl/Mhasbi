import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'planning_rules_screen.dart';

/// « 450 » minutes → « 7 h 30 ».
String hours(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}

DateTime mondayOf(DateTime d) => DateTime(d.year, d.month, d.day - (d.weekday - 1));

/// Planning de la semaine : qui travaille quand, heures par employé, partage à l'équipe.
class PlanningScreen extends StatefulWidget {
  const PlanningScreen({super.key});

  @override
  State<PlanningScreen> createState() => _PlanningScreenState();
}

class _PlanningScreenState extends State<PlanningScreen> {
  DateTime _monday = mondayOf(DateTime.now());
  var _loader = GlobalKey<LoaderState<Json>>();

  String get _week => isoDate(_monday);

  void _shiftWeek(int delta) => setState(() {
        _monday = DateTime(_monday.year, _monday.month, _monday.day + 7 * delta);
        _loader = GlobalKey(); // nouvel état : la semaine se recharge
      });

  Future<void> _reload() async => _loader.currentState?.reload();

  Future<void> _copyPrevious(Json week) async {
    final api = SessionScope.api(context);
    final from = isoDate(DateTime(_monday.year, _monday.month, _monday.day - 7));
    var replace = false;
    if ((week['shifts'] as List).isNotEmpty) {
      replace = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Remplacer le planning ?'),
              content: const Text('Les services déjà prévus cette semaine seront remplacés par ceux de la semaine précédente.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
                FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remplacer')),
              ],
            ),
          ) ??
          false;
      if (!replace) return;
    }
    final result = await api.post('/api/planning/copy', {'from': from, 'to': _week, 'replace': replace}) as Json;
    await _reload();
    if (mounted) showDone(context, result['copied'] == 0 ? 'La semaine précédente était vide.' : '${result['copied']} services recopiés.');
  }

  /// Texte prêt à envoyer sur le groupe WhatsApp de l'équipe.
  Future<void> _share(Json week) async {
    final me = SessionScope.of(context).me;
    final shifts = (week['shifts'] as List).cast<Json>();
    final buffer = StringBuffer('📅 Planning ${me?.cafe ?? ''} – semaine du ${date(week['weekStart'] as String)} au ${date(week['weekEnd'] as String)}\n');
    for (var i = 0; i < 7; i++) {
      final day = isoDate(DateTime(_monday.year, _monday.month, _monday.day + i));
      final today = shifts.where((s) => s['date'] == day).toList();
      buffer.write('\n${date(day, weekday: true)[0].toUpperCase()}${date(day, weekday: true).substring(1)}\n');
      if (today.isEmpty) buffer.write('  Fermé / personne\n');
      for (final s in today) {
        buffer.write('  ${s['start']}–${s['end']} : ${s['employee']}${s['note'] == null ? '' : ' (${s['note']})'}\n');
      }
    }
    await SharePlus.instance.share(ShareParams(text: buffer.toString(), subject: 'Planning de la semaine'));
  }

  Future<void> _edit(Json week, {Json? shift, String? day, int? employeeId}) async {
    final employees = (week['employees'] as List).cast<Json>().where((e) => e['active'] == true || e['id'] == shift?['employeeId']).toList();
    if (employees.isEmpty) {
      await _openTeam();
      return;
    }
    final editor = ShiftEditor(employees: employees, shift: shift, day: day ?? _week, employeeId: employeeId, api: SessionScope.api(context));
    // Sur ordinateur, une fenêtre au centre plutôt qu'un panneau en bas d'écran
    final saved = isWide(context)
        ? await showDialog<bool>(
            context: context,
            builder: (_) => Dialog(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: editor)),
          )
        : await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => editor);
    if (saved == true) await _reload();
  }

  Future<void> _openRules() async => Navigator.push(context, MaterialPageRoute(builder: (_) => const PlanningRulesScreen()));

  /// Propose le mois suivant à partir du 15, sinon le mois en cours.
  Future<void> _generate() async {
    final now = DateTime.now();
    final month = now.day >= 15 ? shiftMonth(currentMonth(), 1) : currentMonth();
    final saved = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => GenerateMonthScreen(month: month)));
    if (saved == null || !mounted) return;
    setState(() {
      _monday = mondayOf(DateTime.parse(saved));
      _loader = GlobalKey();
    });
  }

  Future<void> _openTeam() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamScreen()));
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final sunday = DateTime(_monday.year, _monday.month, _monday.day + 6);
    final isCurrent = _monday == mondayOf(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: const Text('Planning'), actions: [
        IconButton(tooltip: 'Générer le mois', icon: const Icon(Icons.auto_awesome_outlined), onPressed: _generate),
        IconButton(tooltip: 'Règles du planning', icon: const Icon(Icons.tune), onPressed: _openRules),
        IconButton(tooltip: 'Mon équipe', icon: const Icon(Icons.groups_outlined), onPressed: _openTeam),
      ]),
      body: Column(children: [
        Material(
          color: AppColors.card,
          child: Row(children: [
            IconButton(tooltip: 'Semaine précédente', icon: const Icon(Icons.chevron_left), onPressed: () => _shiftWeek(-1)),
            Expanded(
              child: Column(children: [
                Text('Du ${date(_week)} au ${date(isoDate(sunday))}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                if (isCurrent) const Text('Cette semaine', style: TextStyle(color: AppColors.muted, fontSize: 12)),
              ]),
            ),
            IconButton(tooltip: 'Semaine suivante', icon: const Icon(Icons.chevron_right), onPressed: () => _shiftWeek(1)),
          ]),
        ),
        const Divider(),
        Expanded(
          child: Loader<Json>(
            key: _loader,
            load: () async => await api.get('/api/planning', {'week': _week}) as Json,
            builder: (context, week, reload) => _Week(
                    week: week,
                    monday: _monday,
                    onAdd: (day, [employeeId]) => _edit(week, day: day, employeeId: employeeId),
                    onEdit: (shift) => _edit(week, shift: shift),
                    onCopy: () => _copyPrevious(week),
                    onShare: () => _share(week),
                    onTeam: _openTeam,
                    onGenerate: _generate,
                  ),
          ),
        ),
      ]),
    );
  }
}

class _Week extends StatelessWidget {
  const _Week({required this.week, required this.monday, required this.onAdd, required this.onEdit, required this.onCopy, required this.onShare, required this.onTeam, required this.onGenerate});

  final Json week;
  final DateTime monday;
  final void Function(String day, [int? employeeId]) onAdd;
  final ValueChanged<Json> onEdit;
  final Future<void> Function() onCopy;
  final Future<void> Function() onShare;
  final VoidCallback onTeam;
  final Future<void> Function() onGenerate;

  @override
  Widget build(BuildContext context) {
    final shifts = (week['shifts'] as List).cast<Json>();
    final employees = (week['employees'] as List).cast<Json>();
    final today = isoDate(DateTime.now());

    if (employees.isEmpty) {
      return ScreenList(children: [
        const SizedBox(height: 8),
        const Notice('Ajoutez d\'abord les membres de votre équipe, puis placez leurs services dans la semaine.', tone: Tone.info, icon: Icons.groups_outlined),
        const SizedBox(height: 16),
        ActionButton(label: 'Ajouter mon équipe', icon: Icons.person_add_alt, onPressed: () async => onTeam()),
      ]);
    }

    if (isWide(context)) return _WeekGrid(week: week, monday: monday, onAdd: onAdd, onEdit: onEdit, onCopy: onCopy, onShare: onShare, onGenerate: onGenerate);

    return ScreenList(children: [
      for (final w in (week['warnings'] as List).cast<String>()) ...[
        Notice(w, icon: Icons.schedule),
        const SizedBox(height: 8),
      ],
      Row(children: [
        Expanded(child: StatCard(label: 'Heures prévues', value: hours(week['totalMinutes'] as int), compact: true)),
        const SizedBox(width: 10),
        Expanded(child: StatCard(label: 'Services', value: '${shifts.length}', compact: true)),
      ]),
      for (var i = 0; i < 7; i++) ...() {
        final day = isoDate(DateTime(monday.year, monday.month, monday.day + i));
        final ofDay = shifts.where((s) => s['date'] == day).toList();
        return [
          SectionTitle(
            '${date(day, weekday: true)}${day == today ? ' · aujourd\'hui' : ''}',
            trailing: IconButton(tooltip: 'Ajouter un service', visualDensity: VisualDensity.compact, icon: const Icon(Icons.add_circle_outline, color: AppColors.accent), onPressed: () => onAdd(day)),
          ),
          RowsCard(empty: 'Personne de prévu.', children: [
            for (final s in ofDay)
              InfoRow(
                label: s['employee'] as String,
                sub: s['note'] as String?,
                value: '${s['start']} – ${s['end']}',
                valueSub: '${hours(s['minutes'] as int)}${s['overnight'] == true ? ' · fin le lendemain' : ''}',
                onTap: () => onEdit(s),
              ),
          ]),
        ];
      }(),
      const SectionTitle('Heures par personne'),
      RowsCard(children: [
        for (final e in employees)
          InfoRow(
            label: e['name'] as String,
            sub: e['role'] as String?,
            value: hours(e['plannedMinutes'] as int),
            valueSub: e['weeklyHours'] == null ? null : 'contrat ${e['weeklyHours']} h',
            valueColor: e['weeklyHours'] != null && (e['plannedMinutes'] as int) > (e['weeklyHours'] as int) * 60 ? AppColors.warn : null,
          ),
      ]),
      const SizedBox(height: 16),
      ActionButton(label: 'Partager à l\'équipe', icon: Icons.share_outlined, onPressed: shifts.isEmpty ? null : onShare),
      const SizedBox(height: 10),
      ActionButton(label: 'Recopier la semaine précédente', icon: Icons.content_copy, secondary: true, onPressed: onCopy),
      const SizedBox(height: 10),
      ActionButton(label: 'Générer le mois selon les règles', icon: Icons.auto_awesome_outlined, secondary: true, onPressed: onGenerate),
    ]);
  }
}

/// Vue ordinateur : une ligne par personne, une colonne par jour ; un clic sur une case ajoute un service.
class _WeekGrid extends StatelessWidget {
  const _WeekGrid({required this.week, required this.monday, required this.onAdd, required this.onEdit, required this.onCopy, required this.onShare, required this.onGenerate});

  final Json week;
  final DateTime monday;
  final void Function(String day, [int? employeeId]) onAdd;
  final ValueChanged<Json> onEdit;
  final Future<void> Function() onGenerate;
  final Future<void> Function() onCopy;
  final Future<void> Function() onShare;

  @override
  Widget build(BuildContext context) {
    final shifts = (week['shifts'] as List).cast<Json>();
    final employees = (week['employees'] as List).cast<Json>().where((e) => e['active'] == true || shifts.any((s) => s['employeeId'] == e['id'])).toList();
    final today = isoDate(DateTime.now());
    final days = [for (var i = 0; i < 7; i++) isoDate(DateTime(monday.year, monday.month, monday.day + i))];
    const border = BorderSide(color: Color(0x1F000000));

    Widget cell(Widget child, {Color? color, bool first = false}) => Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: color, border: Border(top: border, left: first ? BorderSide.none : border)),
          child: child,
        );

    return ScreenList(maxWidth: 1400, children: [
      Row(children: [
        SizedBox(width: 200, child: StatCard(label: 'Heures prévues', value: hours(week['totalMinutes'] as int), compact: true)),
        const SizedBox(width: 10),
        SizedBox(width: 200, child: StatCard(label: 'Services', value: '${shifts.length}', compact: true)),
        const Spacer(),
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: onGenerate, icon: const Icon(Icons.auto_awesome_outlined), label: const Text('Générer le mois')),
        const SizedBox(width: 10),
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: onCopy, icon: const Icon(Icons.content_copy), label: const Text('Recopier la semaine précédente')),
        const SizedBox(width: 10),
        FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: shifts.isEmpty ? null : onShare, icon: const Icon(Icons.share_outlined), label: const Text('Partager à l\'équipe')),
      ]),
      const SizedBox(height: 12),
      for (final w in (week['warnings'] as List).cast<String>()) ...[
        Notice(w, icon: Icons.schedule),
        const SizedBox(height: 8),
      ],
      Card(
        clipBehavior: Clip.antiAlias,
        child: Table(
          columnWidths: const {0: FixedColumnWidth(170)},
          defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
          children: [
            TableRow(children: [
              cell(const Align(alignment: Alignment.centerLeft, child: Text('Équipe', style: TextStyle(fontWeight: FontWeight.w600))), first: true),
              for (final d in days)
                cell(
                  Center(
                    child: Text(
                      date(d, weekday: true),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontWeight: FontWeight.w600, color: d == today ? AppColors.accent : null),
                    ),
                  ),
                  color: d == today ? AppColors.accent.withValues(alpha: .06) : null,
                ),
            ]),
            for (final e in employees)
              TableRow(children: [
                cell(
                  Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(e['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      '${hours(e['plannedMinutes'] as int)}${e['weeklyHours'] == null ? '' : ' / ${e['weeklyHours']} h'}',
                      style: TextStyle(
                        fontSize: 12,
                        color: e['weeklyHours'] != null && (e['plannedMinutes'] as int) > (e['weeklyHours'] as int) * 60 ? AppColors.warn : AppColors.muted,
                      ),
                    ),
                  ]),
                  first: true,
                ),
                for (final d in days)
                  cell(
                    color: d == today ? AppColors.accent.withValues(alpha: .06) : null,
                    _GridCell(
                      shifts: shifts.where((s) => s['date'] == d && s['employeeId'] == e['id']).toList(),
                      label: '${e['name']}, ${date(d, weekday: true)}',
                      onAdd: e['active'] == true ? () => onAdd(d, e['id'] as int) : null,
                      onEdit: onEdit,
                    ),
                  ),
              ]),
          ],
        ),
      ),
      const SizedBox(height: 8),
      const Text('Cliquez sur une case vide pour ajouter un service, sur un service pour le modifier.', style: TextStyle(color: AppColors.muted, fontSize: 12)),
    ]);
  }
}

class _GridCell extends StatelessWidget {
  const _GridCell({required this.shifts, required this.label, required this.onAdd, required this.onEdit});

  final List<Json> shifts;
  final String label;
  final VoidCallback? onAdd;
  final ValueChanged<Json> onEdit;

  @override
  Widget build(BuildContext context) {
    if (shifts.isEmpty) {
      return Semantics(
        button: onAdd != null,
        label: 'Ajouter un service : $label',
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onAdd,
          child: onAdd == null ? const SizedBox.expand() : const Center(child: Icon(Icons.add, size: 18, color: Color(0x33000000))),
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (final s in shifts)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Material(
            color: AppColors.accent.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(6),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => onEdit(s),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: SizedBox(
                  width: double.infinity,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${s['start']}–${s['end']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    if (s['note'] != null) Text(s['note'] as String, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                  ]),
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// Ajout ou modification d'un service.
class ShiftEditor extends StatefulWidget {
  const ShiftEditor({super.key, required this.employees, required this.day, required this.api, this.shift, this.employeeId});

  /// Personne présélectionnée (clic sur une case du tableau).
  final int? employeeId;

  final List<Json> employees;
  final Json? shift;
  final String day;
  final Api api;

  @override
  State<ShiftEditor> createState() => _ShiftEditorState();
}

class _ShiftEditorState extends State<ShiftEditor> {
  late int? _employee = widget.shift?['employeeId'] as int? ?? widget.employeeId ?? (widget.employees.length == 1 ? widget.employees.first['id'] as int : null);
  late String _date = widget.shift?['date'] as String? ?? widget.day;
  late String _start = widget.shift?['start'] as String? ?? '08:00';
  late String _end = widget.shift?['end'] as String? ?? '16:00';
  late final _note = TextEditingController(text: widget.shift?['note'] as String?);

  /// Horaires habituels, en un geste.
  static const presets = [('Matin', '07:00', '15:00'), ('Après-midi', '15:00', '23:00'), ('Journée', '09:00', '18:00'), ('Soirée', '18:00', '02:00')];

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick(bool start) async {
    final parts = (start ? _start : _end).split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked == null) return;
    final value = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    setState(() => start ? _start = value : _end = value);
  }

  int get _minutes {
    int m(String t) => int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3));
    final d = (m(_end) - m(_start)) % (24 * 60);
    return d == 0 ? 24 * 60 : d;
  }

  Future<void> _save() async {
    if (_employee == null) throw ApiException(0, ['Choisissez la personne.']);
    final body = {'employeeId': _employee, 'date': _date, 'start': _start, 'end': _end, 'note': _note.text.trim()};
    final shift = widget.shift;
    shift == null ? await widget.api.post('/api/shifts', body) : await widget.api.put('/api/shifts/${shift['id']}', body);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    try {
      await widget.api.delete('/api/shifts/${widget.shift!['id']}');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget timeBox(String label, String value, bool start) => Expanded(
          child: InkWell(
            onTap: () => _pick(start),
            child: InputDecorator(
              decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Icons.schedule, size: 20)),
              child: Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
          ),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.shift == null ? 'Nouveau service' : 'Modifier le service', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _employee,
            decoration: const InputDecoration(labelText: 'Qui ?', prefixIcon: Icon(Icons.person_outline)),
            items: [
              for (final e in widget.employees)
                DropdownMenuItem(value: e['id'] as int, child: Text(e['role'] == null ? e['name'] as String : '${e['name']} · ${e['role']}')),
            ],
            onChanged: (v) => setState(() => _employee = v),
          ),
          const SizedBox(height: 12),
          DateField(label: 'Jour', value: _date, onChanged: (v) => setState(() => _date = v ?? _date)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final (label, start, end) in presets)
              ChoiceChip(
                label: Text('$label $start–$end'),
                selected: _start == start && _end == end,
                onSelected: (_) => setState(() => (_start = start, _end = end)),
              ),
          ]),
          const SizedBox(height: 12),
          Row(children: [timeBox('Début', _start, true), const SizedBox(width: 12), timeBox('Fin', _end, false)]),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text('Durée : ${hours(_minutes)}${_end.compareTo(_start) <= 0 ? ' · se termine le lendemain' : ''}', style: const TextStyle(color: AppColors.muted)),
          ),
          const SizedBox(height: 12),
          TextField(controller: _note, decoration: const InputDecoration(labelText: 'Remarque (facultatif)', hintText: 'Ex. : caisse, terrasse, livraison')),
          const SizedBox(height: 20),
          ActionButton(label: 'Enregistrer', onPressed: _save),
          if (widget.shift != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline, color: AppColors.danger),
              label: const Text('Supprimer ce service', style: TextStyle(color: AppColors.danger)),
            ),
          ],
        ]),
      ),
    );
  }
}

const _shiftKinds = {'morning': 'matin', 'afternoon': 'après-midi', 'evening': 'soir'};
const _dayNames = ['', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];

/// « 2 enfants · habite loin · préfère le matin · repos dim. »
List<String> situation(Json e) => [
      if ((e['children'] as int? ?? 0) > 0) '${e['children']} enfant${(e['children'] as int) > 1 ? 's' : ''}',
      if (e['livesFar'] == true) 'habite loin',
      if (_shiftKinds[e['preferredShift']] != null) 'préfère ${_shiftKinds[e['preferredShift']]}',
      if ((e['restDays'] as List? ?? const []).isNotEmpty) 'repos ${(e['restDays'] as List).map((d) => _dayNames[d as int]).join(' ')}',
    ];

/// Membres de l'équipe.
class TeamScreen extends StatelessWidget {
  const TeamScreen({super.key});

  Future<void> _edit(BuildContext context, Future<void> Function() reload, [Json? employee]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EmployeeEditor(employee: employee, api: SessionScope.api(context)),
    );
    if (saved == true) await reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final loader = GlobalKey<LoaderState<List<Json>>>();
    return Scaffold(
      appBar: AppBar(title: const Text('Mon équipe')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context, () async => loader.currentState?.reload()),
        icon: const Icon(Icons.person_add_alt),
        label: const Text('Ajouter'),
      ),
      body: Loader<List<Json>>(
        key: loader,
        load: () async => (await api.get('/api/employees') as List).cast<Json>(),
        builder: (context, team, reload) => ScreenList(bottom: 96, children: [
          RowsCard(empty: 'Personne pour l\'instant. Ajoutez vos serveurs, caissiers, cuisiniers…', children: [
            for (final e in team)
              InfoRow(
                leading: CircleAvatar(
                  backgroundColor: e['active'] == true ? AppColors.accentSoft : AppColors.line,
                  child: Text((e['name'] as String).substring(0, 1).toUpperCase(), style: TextStyle(color: e['active'] == true ? AppColors.accent : AppColors.muted)),
                ),
                label: e['name'] as String,
                sub: [e['role'], e['phone'], ...situation(e), if (e['active'] != true) 'ne fait plus partie de l\'équipe'].whereType<String>().join(' · '),
                value: e['weeklyHours'] == null ? null : '${e['weeklyHours']} h',
                valueSub: [if (e['weeklyHours'] != null) 'par semaine', if (e['monthlySalary'] != null) dt(e['monthlySalary'] as int)].join(' · '),
                onTap: () => _edit(context, reload, e),
              ),
          ]),
        ]),
      ),
    );
  }
}

class _EmployeeEditor extends StatefulWidget {
  const _EmployeeEditor({required this.api, this.employee});

  final Api api;
  final Json? employee;

  @override
  State<_EmployeeEditor> createState() => _EmployeeEditorState();
}

class _EmployeeEditorState extends State<_EmployeeEditor> {
  late final _name = TextEditingController(text: widget.employee?['name'] as String?);
  late final _role = TextEditingController(text: widget.employee?['role'] as String?);
  late final _phone = TextEditingController(text: widget.employee?['phone'] as String?);
  late final _hours = TextEditingController(text: widget.employee?['weeklyHours']?.toString());
  late final _salary = TextEditingController(text: widget.employee?['monthlySalary'] == null ? null : decimal((widget.employee!['monthlySalary'] as int) / 1000, digits: 3));
  late bool _active = widget.employee?['active'] as bool? ?? true;
  late int _children = widget.employee?['children'] as int? ?? 0;
  late bool _livesFar = widget.employee?['livesFar'] as bool? ?? false;
  late String _preferred = widget.employee?['preferredShift'] as String? ?? 'any';
  late final Set<int> _restDays = {...(widget.employee?['restDays'] as List? ?? const []).cast<int>()};

  static const roles = ['Serveur', 'Barman', 'Caissier', 'Cuisinier', 'Plongeur', 'Vendeur', 'Livreur'];

  @override
  void dispose() {
    for (final c in [_name, _role, _phone, _hours, _salary]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final body = {
      'name': _name.text.trim(),
      'role': _role.text.trim(),
      'phone': _phone.text.trim(),
      'weeklyHours': _hours.text.trim().isEmpty ? null : int.tryParse(_hours.text.trim()) ?? (throw ApiException(0, ['Heures par semaine : nombre entier attendu.'])),
      'active': _active,
      'monthlySalary': _salary.text.trim().isEmpty ? null : parseDt(_salary.text) ?? (throw ApiException(0, ['Salaire mensuel : montant illisible.'])),
      'hiredOn': widget.employee?['hiredOn'],
      'children': _children,
      'livesFar': _livesFar,
      'preferredShift': _preferred,
      'restDays': (_restDays.toList()..sort()),
    };
    final e = widget.employee;
    e == null ? await widget.api.post('/api/employees', body) : await widget.api.put('/api/employees/${e['id']}', body);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.employee == null ? 'Nouveau membre' : 'Modifier', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Prénom et nom')),
            const SizedBox(height: 12),
            TextField(controller: _role, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Poste')),
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              for (final r in roles) ActionChip(label: Text(r), onPressed: () => setState(() => _role.text = r)),
            ]),
            const SizedBox(height: 12),
            TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone (facultatif)', prefixIcon: Icon(Icons.phone_outlined))),
            const SizedBox(height: 12),
            TextField(controller: _hours, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Heures par semaine au contrat (facultatif)', helperText: 'Pour être prévenu des dépassements')),
            const SizedBox(height: 12),
            TextField(
              controller: _salary,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Salaire mensuel convenu (facultatif)', suffixText: 'DT', helperText: 'Proposé chaque mois dans la paie, à confirmer ou ajuster'),
            ),
            const SectionTitle('Situation et préférences'),
            const Text('Prises en compte pour générer le planning du mois.', style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 8),
            Row(children: [
              const Expanded(child: Text('Enfants à charge')),
              IconButton(tooltip: 'Moins', onPressed: _children == 0 ? null : () => setState(() => _children--), icon: const Icon(Icons.remove_circle_outline)),
              SizedBox(width: 28, child: Text('$_children', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
              IconButton(tooltip: 'Plus', onPressed: _children >= 20 ? null : () => setState(() => _children++), icon: const Icon(Icons.add_circle_outline)),
            ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Habite loin'),
              subtitle: const Text('Évite les ouvertures avant 7 h et les fermetures après 22 h.'),
              value: _livesFar,
              onChanged: (v) => setState(() => _livesFar = v),
            ),
            const SizedBox(height: 4),
            const Text('Préfère travailler', style: TextStyle(fontSize: 13, color: AppColors.muted)),
            const SizedBox(height: 4),
            Wrap(spacing: 6, children: [
              for (final (value, label) in const [('any', 'Indifférent'), ('morning', 'Le matin'), ('afternoon', 'L\'après-midi'), ('evening', 'Le soir')])
                ChoiceChip(label: Text(label), selected: _preferred == value, onSelected: (_) => setState(() => _preferred = value)),
            ]),
            const SizedBox(height: 10),
            const Text('Jours de repos souhaités', style: TextStyle(fontSize: 13, color: AppColors.muted)),
            const SizedBox(height: 4),
            Wrap(spacing: 6, children: [
              for (final (i, label) in const ['L', 'M', 'M', 'J', 'V', 'S', 'D'].indexed)
                FilterChip(
                  label: Text(label),
                  tooltip: const ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'][i],
                  showCheckmark: false,
                  selected: _restDays.contains(i + 1),
                  onSelected: (on) => setState(() => on ? _restDays.add(i + 1) : _restDays.remove(i + 1)),
                ),
            ]),
            const SizedBox(height: 8),
            if (widget.employee != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Fait partie de l\'équipe'),
                subtitle: const Text('Désactivez quand la personne part : ses anciens plannings sont conservés.'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
            const SizedBox(height: 16),
            ActionButton(label: 'Enregistrer', onPressed: _save),
          ]),
        ),
      );
}
