import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/widgets.dart';
import 'hr_screen.dart' show openStaffList;
import 'planning_rules_screen.dart';
import 'team_cost.dart';

/// « 450 » minutes → « 7 h 30 ».
String hours(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  final unit = tr('h');
  return m == 0 ? '$h $unit' : '$h $unit ${m.toString().padLeft(2, '0')}';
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

  /// Vue « par poste » : la grille de la feuille papier (services × postes × jours).
  /// Vue : 'person' (une ligne par personne), 'team' (équipe du matin, du soir…), 'post' (feuille par poste)
  String _view = 'person';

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
      replace =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(tr('Remplacer le planning ?')),
              content: Text(tr('Les services déjà prévus cette semaine seront remplacés par ceux de la semaine précédente.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
                FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Remplacer'))),
              ],
            ),
          ) ??
          false;
      if (!replace) return;
    }
    final result = await api.post('/api/planning/copy', {'from': from, 'to': _week, 'replace': replace}) as Json;
    await _reload();
    if (mounted) showDone(context, result['copied'] == 0 ? tr('La semaine précédente était vide.') : tr('{0} services recopiés.', [result['copied']]));
  }

  /// Texte prêt à envoyer sur le groupe WhatsApp de l'équipe.
  Future<void> _share(Json week) async {
    final me = SessionScope.of(context).me;
    final shifts = (week['shifts'] as List).cast<Json>();
    if (shifts.any((s) => s['post'] != null)) return _shareByPost(week);
    final buffer = StringBuffer(tr('📅 Planning {0} – semaine du {1} au {2}\n', [me?.cafe ?? '', date(week['weekStart'] as String), date(week['weekEnd'] as String)]));
    for (var i = 0; i < 7; i++) {
      final day = isoDate(DateTime(_monday.year, _monday.month, _monday.day + i));
      final today = shifts.where((s) => s['date'] == day).toList();
      buffer.write('\n${date(day, weekday: true)[0].toUpperCase()}${date(day, weekday: true).substring(1)}\n');
      if (today.isEmpty) buffer.write(tr('  Fermé / personne\n'));
      for (final s in today) {
        buffer.write(tr('  {0}–{1} : {2}{3}\n', [s['start'], s['end'], s['employee'], s['note'] == null ? '' : ' (${s['note']})']));
      }
    }
    await SharePlus.instance.share(ShareParams(text: buffer.toString(), subject: tr('Planning de la semaine')));
  }

  /// Partage poste par poste, comme la feuille affichée au comptoir.
  Future<void> _shareByPost(Json week) async {
    final me = SessionScope.of(context).me;
    final groups = serviceGroups(week);
    final buffer = StringBuffer(tr('📅 Planning {0} – semaine du {1} au {2}\n', [me?.cafe ?? '', date(week['weekStart'] as String), date(week['weekEnd'] as String)]));
    for (var i = 0; i < 7; i++) {
      final day = isoDate(DateTime(_monday.year, _monday.month, _monday.day + i));
      final label = date(day, weekday: true);
      buffer.write('\n${label[0].toUpperCase()}${label.substring(1)}\n');
      for (final g in groups) {
        final parts = [
          for (final post in g.posts)
            if (g.on(day, post).isNotEmpty)
              '${post == null ? tr('Sans poste') : trServer(post)} ${g.on(day, post).map((s) => s['start'] == g.start && s['end'] == g.end ? s['employee'] : '${s['employee']} (${s['start']}–${s['end']})').join(', ')}',
        ];
        if (parts.isNotEmpty) buffer.write('  ${trServer(g.label)} : ${parts.join(' · ')}\n');
      }
      final off = restingOn(week, day);
      if (off.isNotEmpty) buffer.write(tr('  Repos : {0}\n', [off.join(', ')]));
    }
    await SharePlus.instance.share(ShareParams(text: buffer.toString(), subject: tr('Planning de la semaine')));
  }

  Future<void> _edit(Json week, {Json? shift, String? day, int? employeeId, ({String start, String end, String? post})? preset}) async {
    final employees = (week['employees'] as List).cast<Json>().where((e) => e['active'] == true || e['id'] == shift?['employeeId']).toList();
    if (employees.isEmpty) {
      await _openHiring();
      return;
    }
    final editor = ShiftEditor(employees: employees, shift: shift, day: day ?? _week, employeeId: employeeId, api: SessionScope.api(context), posts: postsOf(week), preset: preset);
    // Sur ordinateur, une fenêtre au centre plutôt qu'un panneau en bas d'écran
    final saved = isWide(context)
        ? await showDialog<bool>(
            context: context,
            builder: (_) => Dialog(
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: editor),
            ),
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

  /// L'embauche se fait dans les Ressources humaines ; le planning reprend l'équipe au retour.
  Future<void> _openHiring() async {
    await openStaffList(context);
    if (mounted) await _reload();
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
      body: Loader<Json>(
        key: _loader,
        load: () async {
          final week = await api.get('/api/planning', {'week': _week}) as Json;
          final rules = await api.get('/api/planning/rules') as Json;
          // Coût de l'équipe et ventes prévues : un plus, le planning s'affiche même sans
          Json? cost;
          try {
            cost = await api.get('/api/planning/cost', {'week': _week}) as Json;
          } on ApiException {
            cost = null;
          }
          return {...week, 'rules': rules, 'cost': cost};
        },
        builder: (context, week, reload) {
          final shifts = (week['shifts'] as List).cast<Json>();
          final employees = (week['employees'] as List).cast<Json>();
          final working = employees.where((e) => (e['plannedMinutes'] as int) > 0).length;
          final over = employees.where((e) => e['weeklyHours'] != null && (e['plannedMinutes'] as int) > (e['weeklyHours'] as int) * 60).toList();
          final warnings = (week['warnings'] as List).cast<String>().map(trServer).toList();
          return PageBody(
            children: [
              PageHeader(
                title: tr('Planning'),
                subtitle: tr('Qui travaille, à quel poste et à quelle heure'),
                actions: [
                  GuideTarget(
                    'planning.share',
                    child: FilledButton.icon(onPressed: shifts.isEmpty ? null : () => _share(week), icon: const Icon(Symbols.share_rounded, size: 20), label: Text(tr('Partager à l\'équipe'))),
                  ),
                  MoreMenu(
                    items: [
                      MoreItem(Symbols.auto_awesome_rounded, tr('Générer le mois selon les règles'), _generate),
                      MoreItem(Symbols.content_copy_rounded, tr('Recopier la semaine précédente'), () async {
                        try {
                          await _copyPrevious(week);
                        } catch (e) {
                          if (context.mounted) showError(context, e);
                        }
                      }),
                      MoreItem(Symbols.tune_rounded, tr('Règles du planning'), _openRules),
                      MoreItem(Symbols.groups_rounded, tr('Mon équipe'), _openTeam),
                    ],
                  ),
                ],
              ),
              PeriodSwitcher(
                label: tr('Semaine du {0} au {1}', [date(_week), date(isoDate(sunday))]),
                prevLabel: tr('Semaine précédente'),
                nextLabel: tr('Semaine suivante'),
                onPrev: () => _shiftWeek(-1),
                onNext: () => _shiftWeek(1),
                current: isCurrent,
                currentLabel: tr('Cette semaine'),
                backLabel: tr('Revenir à cette semaine'),
                onCurrent: () => setState(() {
                  _monday = mondayOf(DateTime.now());
                  _loader = GlobalKey();
                }),
              ),
              if (shifts.isEmpty && employees.isNotEmpty)
                ActionGrid(
                  children: [
                    ActionCard(icon: Symbols.auto_awesome_rounded, title: tr('Générer le mois'), sub: tr('Selon vos règles et l\'équipe'), tone: PillTone.accent, onTap: _generate),
                    ActionCard(icon: Symbols.content_copy_rounded, title: tr('Recopier la semaine précédente'), sub: tr('Les mêmes services'), onTap: () => _copyPrevious(week)),
                    ActionCard(icon: Symbols.tune_rounded, title: tr('Règles du planning'), sub: tr('Postes, horaires, repos'), onTap: _openRules),
                  ],
                ),
              if (employees.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Wrap(
                    spacing: Space.xs,
                    children: [
                      FilterPill(label: tr('Par personne'), icon: Symbols.person_rounded, selected: _view == 'person', onTap: () => setState(() => _view = 'person')),
                      FilterPill(label: tr('Par équipe'), icon: Symbols.groups_rounded, selected: _view == 'team', onTap: () => setState(() => _view = 'team')),
                      FilterPill(label: tr('Par poste'), icon: Symbols.grid_view_rounded, selected: _view == 'post', onTap: () => setState(() => _view = 'post')),
                    ],
                  ),
                ),
              if (_view != 'person' && employees.isNotEmpty)
                _PostGrid(
                  byTeam: _view == 'team',
                  week: week,
                  monday: _monday,
                  onAdd: (day, preset) => _edit(week, day: day, preset: preset),
                  onEdit: (shift) => _edit(week, shift: shift),
                  onShare: () => _share(week),
                )
              else
                _Week(
                  week: week,
                  monday: _monday,
                  onAdd: (day, [employeeId]) => _edit(week, day: day, employeeId: employeeId),
                  onEdit: (shift) => _edit(week, shift: shift),
                  onCopy: () => _copyPrevious(week),
                  onShare: () => _share(week),
                  onTeam: _openHiring,
                  onGenerate: _generate,
                ),
              const SizedBox(height: Space.l),
              const SizedBox(height: Space.s),
              for (final w in warnings) InfoHint(w, icon: Symbols.schedule_rounded),
              for (final h in ((week['holidays'] as List?) ?? const []).cast<Json>())
                InfoHint(
                  tr('{0} : jour férié ({1}). Payé même sans travailler ; un service ce jour-là est payé en plus sur le bulletin.', [date(h['date'] as String), trServer(h['name'] as String?)]),
                  icon: Symbols.celebration_rounded,
                ),
              KpiStrip(
                items: [
                  Kpi(label: tr('Heures prévues'), value: hours(week['totalMinutes'] as int), icon: Symbols.schedule_rounded, big: true, note: tr('sur la semaine')),
                  Kpi(label: tr('Services'), value: ltr('${shifts.length}'), icon: Symbols.event_rounded, note: tr('créneaux placés')),
                  Kpi(
                    label: tr('Équipe au planning'),
                    value: ltr('$working / ${employees.where((e) => e['active'] == true).length}'),
                    icon: Symbols.groups_rounded,
                    tone: PillTone.primary,
                    note: tr('personnes qui travaillent'),
                  ),
                  Kpi(
                    label: tr('Au-delà du contrat'),
                    value: ltr('${over.length}'),
                    icon: Symbols.warning_amber_rounded,
                    tone: over.isEmpty ? PillTone.success : PillTone.warning,
                    note: over.isEmpty ? tr('Tout le monde dans ses heures') : over.map((e) => e['name']).join(', '),
                  ),
                ],
              ),
              if (week['cost'] is Json && TeamCostCard.useful(week['cost'] as Json)) TeamCostCard(data: week['cost'] as Json, onTeam: _openTeam),
            ],
          );
        },
      ),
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
      return EmptyState(
        title: tr('Pas encore d\'équipe'),
        message: tr('Ajoutez d\'abord vos salariés dans les Ressources humaines, puis placez leurs services dans la semaine.'),
        art: EmptyArt.notebook,
        action: tr('Ouvrir la liste des salariés'),
        onAction: onTeam,
      );
    }

    if (isWide(context)) return _WeekGrid(week: week, monday: monday, onAdd: onAdd, onEdit: onEdit, onCopy: onCopy, onShare: onShare, onGenerate: onGenerate);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < 7; i++)
          ...() {
            final day = isoDate(DateTime(monday.year, monday.month, monday.day + i));
            final ofDay = shifts.where((s) => s['date'] == day).toList();
            return [
              SectionTitle(
                '${date(day, weekday: true)}${day == today ? ' · ${tr('aujourd\'hui')}' : ''}',
                trailing: IconButton(
                  tooltip: tr('Ajouter un service'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Symbols.add_circle_rounded, color: AppColors.accent),
                  onPressed: () => onAdd(day),
                ),
              ),
              RowsCard(
                empty: tr('Personne de prévu.'),
                children: [
                  for (final s in ofDay)
                    InfoRow(
                      label: s['employee'] as String,
                      sub: s['post'] == null && s['note'] == null ? null : [if (s['post'] != null) trServer(s['post'] as String), if (s['note'] != null) s['note'] as String].join(' · '),
                      value: ltr('${s['start']} – ${s['end']}'),
                      valueSub: '${hours(s['minutes'] as int)}${s['overnight'] == true ? ' · ${tr('fin le lendemain')}' : ''}',
                      onTap: () => onEdit(s),
                    ),
                ],
              ),
            ];
          }(),
        SectionTitle(tr('Heures par personne')),
        RowsCard(
          children: [
            for (final e in employees)
              InfoRow(
                label: e['name'] as String,
                sub: e['role'] == null ? null : trServer(e['role'] as String),
                value: hours(e['plannedMinutes'] as int),
                valueSub: e['weeklyHours'] == null ? null : tr('contrat {0} h', [e['weeklyHours']]),
                valueColor: e['weeklyHours'] != null && (e['plannedMinutes'] as int) > (e['weeklyHours'] as int) * 60 ? AppColors.warn : null,
              ),
          ],
        ),
      ],
    );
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
    final border = BorderSide(color: Palette.current.border);

    Widget cell(Widget child, {Color? color, bool first = false}) => Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: color,
        border: Border(top: border, left: first ? BorderSide.none : border),
      ),
      child: child,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: Table(
            columnWidths: const {0: FixedColumnWidth(170)},
            defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
            children: [
              TableRow(
                children: [
                  cell(
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(tr('Équipe'), style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                    first: true,
                  ),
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
                ],
              ),
              for (final e in employees)
                TableRow(
                  children: [
                    cell(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(e['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                          if (e['active'] != true) Text(tr('ne fait plus partie de l\'équipe'), style: TextStyle(fontSize: 13, color: AppColors.muted)),
                          Text(
                            '${hours(e['plannedMinutes'] as int)}${e['weeklyHours'] == null ? '' : ' / ${tr('{0} h', ['${e['weeklyHours']}'])}'}',
                            style: TextStyle(fontSize: 13, color: e['weeklyHours'] != null && (e['plannedMinutes'] as int) > (e['weeklyHours'] as int) * 60 ? AppColors.warn : AppColors.muted),
                          ),
                        ],
                      ),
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
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(tr('Cliquez sur une case vide pour ajouter un service, sur un service pour le modifier.'), style: TextStyle(color: AppColors.muted, fontSize: 13)),
      ],
    );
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
        label: tr('Ajouter un service : {0}', [label]),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.tag),
          onTap: onAdd,
          child: onAdd == null ? const SizedBox(height: 40) : Center(child: Icon(Symbols.add_rounded, size: 20, color: Palette.current.data)),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in shifts)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Material(
              color: AppColors.accent.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(Radii.tag),
              child: InkWell(
                borderRadius: BorderRadius.circular(Radii.tag),
                onTap: () => onEdit(s),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(ltr('${s['start']}–${s['end']}'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        if (s['post'] != null)
                          Text(
                            trServer(s['post'] as String),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.navySoft),
                          ),
                        if (s['note'] != null)
                          Text(
                            s['note'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: AppColors.muted),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Ajout ou modification d'un service.
class ShiftEditor extends StatefulWidget {
  const ShiftEditor({super.key, required this.employees, required this.day, required this.api, this.shift, this.employeeId, this.posts = const [], this.preset});

  /// Postes connus (règles du planning, postes de l'équipe).
  final List<String> posts;

  /// Service et poste présélectionnés (clic sur une case de la vue par poste).
  final ({String start, String end, String? post})? preset;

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
  late String _start = widget.shift?['start'] as String? ?? widget.preset?.start ?? '08:00';
  late String _end = widget.shift?['end'] as String? ?? widget.preset?.end ?? '16:00';
  late final _post = TextEditingController(text: widget.shift?['post'] as String? ?? widget.preset?.post);
  late final _note = TextEditingController(text: widget.shift?['note'] as String?);

  /// Horaires habituels, en un geste.
  /// Horaires habituels selon l'activité : services du midi et du soir pour un restaurant.
  static List<(String, String, String)> presetsFor(String? businessType) => businessType == 'restaurant'
      ? [(tr('Midi'), '11:00', '15:00'), (tr('Soir'), '18:00', '23:00'), (tr('Journée'), '10:00', '18:00'), (tr('Fermeture'), '15:00', '23:30')]
      : [(tr('Matin'), '07:00', '15:00'), (tr('Après-midi'), '15:00', '23:00'), (tr('Journée'), '09:00', '18:00'), (tr('Soirée'), '18:00', '02:00')];

  @override
  void dispose() {
    _note.dispose();
    _post.dispose();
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
    if (_employee == null) throw ApiException(0, [tr('Choisissez la personne.')]);
    final body = {'employeeId': _employee, 'date': _date, 'start': _start, 'end': _end, 'note': _note.text.trim(), 'post': _post.text.trim()};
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
          decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Symbols.schedule_rounded, size: 20)),
          child: Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.shift == null ? tr('Nouveau service') : tr('Modifier le service'), style: AppText.h2),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _employee,
              decoration: InputDecoration(labelText: tr('Salarié'), prefixIcon: Icon(Symbols.person_rounded)),
              items: [for (final e in widget.employees) DropdownMenuItem(value: e['id'] as int, child: Text(e['role'] == null ? e['name'] as String : '${e['name']} · ${trServer(e['role'] as String)}'))],
              onChanged: (v) => setState(() => _employee = v),
            ),
            const SizedBox(height: 12),
            DateField(label: tr('Jour'), value: _date, onChanged: (v) => setState(() => _date = v ?? _date)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final (label, start, end) in presetsFor(SessionScope.of(context).me?.businessType))
                  ChoiceChip(label: Text('$label $start–$end'), selected: _start == start && _end == end, onSelected: (_) => setState(() => (_start = start, _end = end))),
              ],
            ),
            const SizedBox(height: 12),
            Row(children: [timeBox(tr('Début'), _start, true), const SizedBox(width: 12), timeBox(tr('Fin'), _end, false)]),
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(tr('Durée : {0}{1}', [hours(_minutes), _end.compareTo(_start) <= 0 ? tr(' · se termine le lendemain') : '']), style: TextStyle(color: AppColors.muted)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _post,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: tr('Poste (facultatif)'), prefixIcon: const Icon(Symbols.badge_rounded)),
            ),
            if (widget.posts.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [for (final p in widget.posts) ChoiceChip(label: Text(trServer(p)), selected: _post.text.trim().toLowerCase() == p.toLowerCase(), onSelected: (_) => setState(() => _post.text = p))],
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              decoration: InputDecoration(labelText: tr('Remarque (facultatif)'), hintText: tr('Ex. : terrasse, livraison')),
            ),
            const SizedBox(height: 20),
            ActionButton(label: tr('Enregistrer'), onPressed: _save),
            if (widget.shift != null) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _delete,
                icon: Icon(Symbols.delete_rounded, color: AppColors.danger),
                label: Text(tr('Supprimer ce service'), style: TextStyle(color: AppColors.danger)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Map<String, String> get _shiftKinds => {'morning': tr('matin'), 'afternoon': tr('après-midi'), 'evening': tr('soir')};
List<String> get _dayNames => ['', ...shortDays()];

/// « 2 enfants · habite loin · préfère le matin · repos dim. »
List<String> situation(Json e) => [
  if ((e['children'] as int? ?? 0) > 0) tr('{0} enfant{1}', [e['children'], (e['children'] as int) > 1 ? 's' : '']),
  if (e['livesFar'] == true) tr('habite loin'),
  if (_shiftKinds[e['preferredShift']] != null) tr('préfère {0}', [_shiftKinds[e['preferredShift']]]),
  if ((e['restDays'] as List? ?? const []).isNotEmpty) tr('repos {0}', [(e['restDays'] as List).map((d) => _dayNames[d as int]).join(' ')]),
];

/// Ouvre la fiche d'un salarié pour modifier ses informations (nom, poste, salaire, enfants, n° CNSS…).
Future<bool> showEmployeeEditor(BuildContext context, int employeeId) async {
  final api = SessionScope.api(context);
  final all = (await api.get('/api/employees') as List).cast<Json>();
  final employee = all.firstWhere((e) => e['id'] == employeeId);
  if (!context.mounted) return false;
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _EmployeeEditor(employee: employee, api: api),
  );
  return saved == true;
}

/// Nouvelle embauche : la fiche du salarié ; rend le salarié créé, ou null si on ferme sans enregistrer.
Future<Json?> showNewHire(BuildContext context) async {
  final api = SessionScope.api(context);
  Json? created;
  await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _EmployeeEditor(api: api, onCreated: (e) => created = e),
  );
  return created;
}

/// L'équipe vue du planning : postes, horaires et préférences de chacun. L'embauche se fait dans les Ressources humaines.
class TeamScreen extends StatelessWidget {
  const TeamScreen({super.key});

  Future<void> _edit(BuildContext context, Future<void> Function() reload, Json employee) async {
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
      appBar: PageBar(
        title: Text(tr('Mon équipe')),
      ),
      body: Loader<List<Json>>(
        key: loader,
        load: () async => (await api.get('/api/employees') as List).cast<Json>(),
        builder: (context, team, reload) => ScreenList(
          bottom: 96,
          children: [
            Notice(
              tr('Pour ajouter un salarié, ouvrez la liste des salariés dans les Ressources humaines.'),
              tone: Tone.info,
              icon: Symbols.person_add_alt_rounded,
              onTap: () async {
                await openStaffList(context);
                await reload();
              },
            ),
            const SizedBox(height: Space.s),
            RowsCard(
              empty: tr('Aucun salarié pour l\'instant.'),
              children: [
                for (final e in team)
                  InfoRow(
                    leading: CircleAvatar(
                      backgroundColor: e['active'] == true ? AppColors.accentSoft : AppColors.line,
                      child: Text((e['name'] as String).substring(0, 1).toUpperCase(), style: TextStyle(color: e['active'] == true ? AppColors.accent : AppColors.muted)),
                    ),
                    label: e['name'] as String,
                    sub: [
                      (e['posts'] as List? ?? const []).isEmpty ? (e['role'] == null ? null : trServer(e['role'] as String)) : (e['posts'] as List).map((p) => trServer(p as String)).join(', '),
                      if (e['phone'] != null) ltr(e['phone'] as String),
                      ...situation(e),
                      if (e['active'] != true) tr('ne fait plus partie de l\'équipe'),
                    ].whereType<String>().join(' · '),
                    value: e['weeklyHours'] == null ? null : tr('{0} h', ['${e['weeklyHours']}']),
                    valueSub: [
                      if (e['weeklyHours'] != null) tr('par semaine'),
                      if (e['dailyRate'] != null) tr('{0} / jour', [dt(e['dailyRate'] as int)]) else if (e['monthlySalary'] != null) dt(e['monthlySalary'] as int),
                    ].join(' · '),
                    onTap: () => _edit(context, reload, e),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EmployeeEditor extends StatefulWidget {
  const _EmployeeEditor({required this.api, this.employee, this.onCreated});

  /// Reçoit le salarié tout juste créé.
  final ValueChanged<Json>? onCreated;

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
  late final _daily = TextEditingController(text: widget.employee?['dailyRate'] == null ? null : decimal((widget.employee!['dailyRate'] as int) / 1000, digits: 3));

  /// Nouvelle embauche : aujourd'hui, à changer pour quelqu'un qui était déjà là
  late String? _hiredOn = widget.employee == null ? isoDate(DateTime.now()) : widget.employee!['hiredOn'] as String?;

  /// Payé à la journée (l'usage dans les cafés) ou au mois
  late bool _byDay = widget.employee == null || widget.employee!['dailyRate'] != null;

  /// Payé chaque semaine (sinon en fin de mois)
  late bool _weekly = widget.employee?['payFrequency'] == 'week';
  late bool _active = widget.employee?['active'] as bool? ?? true;
  late int _children = widget.employee?['children'] as int? ?? 0;
  late String _basis = widget.employee?['salaryBasis'] as String? ?? 'net';
  late bool _headOfFamily = widget.employee?['headOfFamily'] as bool? ?? false;
  late final _cnss = TextEditingController(text: widget.employee?['cnssNumber'] as String?);
  late bool _livesFar = widget.employee?['livesFar'] as bool? ?? false;
  late String _preferred = widget.employee?['preferredShift'] as String? ?? 'any';
  late final Set<int> _restDays = {...(widget.employee?['restDays'] as List? ?? const []).cast<int>()};
  late final List<String> _posts = [...(widget.employee?['posts'] as List? ?? const []).cast<String>()];
  final _otherPost = TextEditingController();

  /// Postes proposés selon l'activité ; un poste déjà créé garde son nom.
  static List<String> get postChoices => trade.posts;

  bool _has(String p) => _posts.any((x) => x.toLowerCase() == p.toLowerCase());

  static List<String> get roles => {...trade.posts, lang.isStandard ? 'Livreur' : tr('Livreur')}.toList();

  @override
  void dispose() {
    for (final c in [_name, _role, _phone, _hours, _salary, _daily, _otherPost, _cnss]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final body = {
      'name': _name.text.trim(),
      'role': _role.text.trim(),
      'phone': _phone.text.trim(),
      'weeklyHours': _hours.text.trim().isEmpty ? null : int.tryParse(_hours.text.trim()) ?? (throw ApiException(0, [tr('Heures par semaine : nombre entier attendu.')])),
      'active': _active,
      'monthlySalary': _byDay || _salary.text.trim().isEmpty ? null : parseDt(_salary.text) ?? (throw ApiException(0, [tr('Salaire mensuel : montant illisible.')])),
      'payFrequency': _weekly ? 'week' : 'month',
      'dailyRate': !_byDay || _daily.text.trim().isEmpty ? null : parseDt(_daily.text) ?? (throw ApiException(0, [tr('Salaire à la journée : montant illisible.')])),
      'hiredOn': _hiredOn,
      'children': _children,
      'livesFar': _livesFar,
      'preferredShift': _preferred,
      'restDays': (_restDays.toList()..sort()),
      'posts': _posts,
      'salaryBasis': _basis,
      'headOfFamily': _headOfFamily,
      'cnssNumber': _cnss.text.trim(),
    };
    final e = widget.employee;
    if (e == null) {
      widget.onCreated?.call(await widget.api.post('/api/employees', body) as Json);
    } else {
      await widget.api.put('/api/employees/${e['id']}', body);
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.employee == null ? tr('Nouvelle embauche') : tr('Modifier'), style: AppText.h2),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: tr('Prénom et nom')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _role,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: tr('Poste')),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [for (final r in roles) ActionChip(label: Text(trServer(r)), onPressed: () => setState(() => _role.text = r))],
          ),
          const SizedBox(height: 14),
          Text(tr('Postes qu\'il ou elle peut tenir'), style: TextStyle(fontSize: 13, color: AppColors.muted)),
          Text(tr('Le planning généré ne le place qu\'à ces postes. Aucun coché : tous les postes.'), style: TextStyle(fontSize: 13, color: AppColors.muted)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final p in {...postChoices, ..._posts.where((x) => !postChoices.any((c) => c.toLowerCase() == x.toLowerCase()))})
                FilterChip(label: Text(trServer(p)), selected: _has(p), onSelected: (on) => setState(() => on ? _posts.add(p) : _posts.removeWhere((x) => x.toLowerCase() == p.toLowerCase()))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _otherPost,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: tr('Autre poste'),
              isDense: true,
              suffixIcon: IconButton(
                tooltip: tr('Ajouter ce poste'),
                icon: const Icon(Symbols.add_rounded),
                onPressed: () => setState(() {
                  final p = _otherPost.text.trim();
                  if (p.isNotEmpty && !_has(p)) _posts.add(p);
                  _otherPost.clear();
                }),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: tr('Téléphone (facultatif)'), prefixIcon: Icon(Symbols.phone_rounded)),
          ),
          const SizedBox(height: 12),
          DateField(label: tr('Date d\'entrée (facultatif)'), value: _hiredOn, onChanged: (v) => setState(() => _hiredOn = v), clearable: true, firstYear: 1970),
          const SizedBox(height: 12),
          TextField(
            controller: _hours,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('Heures par semaine au contrat (facultatif)'), helperText: tr('Pour être prévenu des dépassements')),
          ),
          if (SessionScope.of(context).me?.has('payroll') ?? true) const SizedBox(height: 12),
          if (SessionScope.of(context).me?.has('payroll') ?? true)
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, label: Text(tr('Payé à la journée'))),
                ButtonSegment(value: false, label: Text(tr('Payé au mois'))),
              ],
              selected: {_byDay},
              onSelectionChanged: (v) => setState(() => _byDay = v.first),
            ),
          if (SessionScope.of(context).me?.has('payroll') ?? true) const SizedBox(height: 10),
          if ((SessionScope.of(context).me?.has('payroll') ?? true) && _byDay)
            TextField(
              controller: _daily,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: tr('Salaire de la journée'),
                suffixText: tr('{0} / jour', [currency]),
                helperText: tr('Le mois = ce montant × les jours travaillés au planning.'),
                helperMaxLines: 3,
              ),
            ),
          if ((SessionScope.of(context).me?.has('payroll') ?? true) && !_byDay)
            TextField(
              controller: _salary,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Salaire mensuel convenu (facultatif)'), suffixText: currency, helperText: tr('Proposé chaque mois dans la paie, à confirmer ou ajuster')),
            ),
          if (SessionScope.of(context).me?.has('payroll') ?? true)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Payé chaque semaine')),
              subtitle: Text(_weekly ? tr('La paie est versée à la fin de chaque semaine.') : tr('La paie est versée à la fin du mois.')),
              value: _weekly,
              onChanged: (v) => setState(() => _weekly = v),
            ),
          if (SessionScope.of(context).me?.has('payroll') ?? true)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              title: Text(tr('Pour le comptable')),
              subtitle: Text(tr('Net ou brut, chef de famille, N° CNSS'), style: TextStyle(fontSize: 13, color: AppColors.muted)),
              children: [
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'net', label: Text(tr('Salaire en net'))),
                    ButtonSegment(value: 'gross', label: Text(tr('Salaire en brut'))),
                  ],
                  selected: {_basis},
                  onSelectionChanged: (v) => setState(() => _basis = v.first),
                ),
                Text(
                  _basis == 'net' ? tr('Le salaire convenu est ce que la personne touche : le brut est calculé.') : tr('Le salaire convenu est le brut : la CNSS et l\'impôt sont retirés.'),
                  style: TextStyle(fontSize: 13, color: AppColors.muted),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Chef de famille')),
                  subtitle: Text(tr('Déduction de 300 DT par an sur l\'impôt')),
                  value: _headOfFamily,
                  onChanged: (v) => setState(() => _headOfFamily = v),
                ),
                TextField(
                  controller: _cnss,
                  decoration: InputDecoration(labelText: tr('N° CNSS (facultatif)'), prefixIcon: const Icon(Symbols.badge_rounded)),
                ),
              ],
            ),
          SectionTitle(tr('Situation et préférences')),
          Text(tr('Prises en compte pour générer le planning du mois.'), style: TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text(tr('Enfants à charge'))),
              IconButton(tooltip: tr('Moins'), onPressed: _children == 0 ? null : () => setState(() => _children--), icon: const Icon(Symbols.remove_circle_rounded)),
              SizedBox(
                width: 28,
                child: Text(
                  '$_children',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(tooltip: tr('Plus'), onPressed: _children >= 20 ? null : () => setState(() => _children++), icon: const Icon(Symbols.add_circle_rounded)),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Habite loin')),
            subtitle: Text(tr('Évite les ouvertures avant 7 h et les fermetures après 22 h.')),
            value: _livesFar,
            onChanged: (v) => setState(() => _livesFar = v),
          ),
          const SizedBox(height: 4),
          Text(tr('Préfère travailler'), style: TextStyle(fontSize: 13, color: AppColors.muted)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            children: [
              for (final (value, label) in [('any', tr('Indifférent')), ('morning', tr('Le matin')), ('afternoon', tr('L\'après-midi')), ('evening', tr('Le soir'))])
                ChoiceChip(label: Text(label), selected: _preferred == value, onSelected: (_) => setState(() => _preferred = value)),
            ],
          ),
          const SizedBox(height: 10),
          Text(tr('Jours de repos souhaités'), style: TextStyle(fontSize: 13, color: AppColors.muted)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            children: [
              for (final (i, label) in dayInitials().indexed)
                FilterChip(
                  label: Text(label),
                  tooltip: longDays()[i],
                  showCheckmark: false,
                  selected: _restDays.contains(i + 1),
                  onSelected: (on) => setState(() => on ? _restDays.add(i + 1) : _restDays.remove(i + 1)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (widget.employee != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Fait partie de l\'équipe')),
              subtitle: Text(tr('Désactivez quand la personne part : ses anciens plannings sont conservés.')),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
          const SizedBox(height: 16),
          ActionButton(label: tr('Enregistrer'), onPressed: _save),
        ],
      ),
    ),
  );
}

/// Postes connus : ceux des règles, ceux de l'équipe, ceux déjà au planning.
List<String> postsOf(Json week) {
  final seen = <String>{};
  final posts = <String>[];
  void add(Object? p) {
    final name = (p as String? ?? '').trim();
    if (name.isNotEmpty && seen.add(name.toLowerCase())) posts.add(name);
  }

  for (final s in ((week['rules'] as Json?)?['shifts'] as List? ?? const []).cast<Json>()) {
    for (final p in (s['posts'] as List? ?? const []).cast<Json>()) {
      add(p['name']);
    }
  }
  for (final e in (week['employees'] as List).cast<Json>()) {
    for (final p in (e['posts'] as List? ?? const [])) {
      add(p);
    }
  }
  for (final s in (week['shifts'] as List).cast<Json>()) {
    add(s['post']);
  }
  return posts;
}

/// Un service de la journée (Matin, Soir…) et ses postes, pour la vue par poste.
class ServiceGroup {
  ServiceGroup(this.label, this.start, this.end, this.posts, this.shifts);

  final String label, start, end;

  /// Postes du service, dans l'ordre des règles ; null : services sans poste.
  final List<String?> posts;
  final List<Json> shifts;

  List<Json> on(String day, String? post) => shifts.where((s) => s['date'] == day && (s['post'] as String?)?.toLowerCase() == post?.toLowerCase()).toList();
}

/// Services de la semaine regroupés par horaire : ceux des règles d'abord, puis les horaires faits à la main.
List<ServiceGroup> serviceGroups(Json week) {
  final shifts = (week['shifts'] as List).cast<Json>();
  final rules = ((week['rules'] as Json?)?['shifts'] as List? ?? const []).cast<Json>();
  final groups = <ServiceGroup>[];
  final used = <Json>{};
  List<String?> postsFor(List<Json> of, List<String> preset) {
    final posts = <String?>[...preset];
    for (final s in of) {
      final p = s['post'] as String?;
      if (!posts.any((x) => x?.toLowerCase() == p?.toLowerCase())) posts.add(p);
    }
    return posts.isEmpty ? [null] : posts;
  }

  // Un service décalé (08:00 au lieu de 07:00) va avec le service le plus proche, à 3 h près
  int minutes(String hhmm) => int.parse(hhmm.substring(0, 2)) * 60 + int.parse(hhmm.substring(3, 5));
  int distance(Json s, Json r) {
    final d = (minutes(s['start'] as String) - minutes(r['start'] as String)).abs();
    return d > 720 ? 1440 - d : d;
  }

  Json? nearest(Json s) {
    Json? best;
    for (final r in rules) {
      if (distance(s, r) <= 180 && (best == null || distance(s, r) < distance(s, best))) best = r;
    }
    return best;
  }

  for (final r in rules) {
    final of = shifts.where((s) => (s['start'] == r['start'] && s['end'] == r['end']) || (!rules.any((x) => s['start'] == x['start'] && s['end'] == x['end']) && identical(nearest(s), r))).toList();
    used.addAll(of);
    final preset = [for (final p in (r['posts'] as List? ?? const []).cast<Json>()) p['name'] as String];
    groups.add(ServiceGroup(r['label'] as String, r['start'] as String, r['end'] as String, postsFor(of, preset), of));
  }
  final rest = shifts.where((s) => !used.contains(s)).toList();
  final hoursSeen = <String>{};
  for (final s in rest) {
    final key = '${s['start']}–${s['end']}';
    if (!hoursSeen.add(key)) continue;
    final of = rest.where((x) => '${x['start']}–${x['end']}' == key).toList();
    groups.add(ServiceGroup(tr('Autre horaire'), s['start'] as String, s['end'] as String, postsFor(of, const []), of));
  }
  return groups;
}

/// Membres actifs de l'équipe sans service ce jour-là : repos ou congé.
List<String> restingOn(Json week, String day) {
  final working = (week['shifts'] as List).cast<Json>().where((s) => s['date'] == day).map((s) => s['employeeId']).toSet();
  return [
    for (final e in (week['employees'] as List).cast<Json>())
      if (e['active'] == true && !working.contains(e['id'])) e['name'] as String,
  ];
}

/// Vue par poste : un bloc par service (Matin, Soir…), une ligne par poste, une colonne par jour,
/// et la ligne des personnes au repos. Comme la feuille affichée au comptoir.
class _PostGrid extends StatelessWidget {
  const _PostGrid({required this.week, required this.monday, required this.onAdd, required this.onEdit, required this.onShare, this.byTeam = false});

  /// Vue par équipe : une ligne par service (équipe du matin, du soir…), tous postes confondus
  final bool byTeam;

  final Json week;
  final DateTime monday;
  final void Function(String day, ({String start, String end, String? post}) preset) onAdd;
  final ValueChanged<Json> onEdit;
  final Future<void> Function() onShare;

  @override
  Widget build(BuildContext context) {
    final groups = serviceGroups(week);
    final days = [for (var i = 0; i < 7; i++) isoDate(DateTime(monday.year, monday.month, monday.day + i))];
    final today = isoDate(DateTime.now());
    const labelWidth = 130.0;
    final wide = isWide(context);
    final cellWidth = wide ? 150.0 : 112.0;
    final line = BorderSide(color: Palette.current.border);

    Widget cell(Widget child, {bool first = false, Color? color, double? width}) => Container(
      width: width ?? (first ? labelWidth : cellWidth),
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: color,
        border: Border(right: line, bottom: line),
      ),
      child: child,
    );

    Widget names0(ServiceGroup g, List<Json> shifts, VoidCallback onEmpty) => shifts.isEmpty
        ? InkWell(
            onTap: onEmpty,
            child: SizedBox(
              height: 34,
              child: Center(child: Icon(Symbols.add_rounded, size: 16, color: Palette.current.data)),
            ),
          )
        : Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final s in shifts)
                Material(
                  color: AppColors.accent.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(Radii.tag),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(Radii.tag),
                    onTap: () => onEdit(s),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: s['employee'] as String,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            if (byTeam && (s['post'] as String? ?? '').isNotEmpty)
                              TextSpan(
                                text: '  ${trServer(s['post'] as String?)}',
                                style: TextStyle(fontSize: 13, color: AppColors.muted),
                              ),
                            // Horaire décalé par rapport au service : affiché à côté du nom
                            if (s['start'] != g.start || s['end'] != g.end)
                              TextSpan(
                                text: '  ${ltr('${s['start']}–${s['end']}')}',
                                style: TextStyle(fontSize: 13, color: AppColors.muted),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );

    final table = Container(
      decoration: BoxDecoration(
        color: Palette.current.surface,
        border: Border(left: line, top: line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              cell(
                Text(byTeam ? tr('Équipe') : tr('Poste'), style: const TextStyle(fontWeight: FontWeight.w600)),
                first: true,
                color: AppColors.bg,
              ),
              for (final d in days)
                cell(
                  Text(
                    date(d, weekday: true),
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: d == today ? AppColors.accent : null),
                  ),
                  color: d == today ? AppColors.accentSoft : AppColors.bg,
                ),
            ],
          ),
          for (final g in groups) ...[
            Row(
              children: [
                cell(
                  Text(
                    '${trServer(g.label)}  ${ltr('${g.start}–${g.end}')}',
                    style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.white, fontSize: 13),
                  ),
                  width: labelWidth + 7 * cellWidth,
                  color: AppColors.slate,
                ),
              ],
            ),
            if (byTeam)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    cell(Text(tr('Équipe'), style: const TextStyle(fontWeight: FontWeight.w600)), first: true),
                    for (final d in days) cell(names0(g, g.shifts.where((x) => x['date'] == d).toList(), () => onAdd(d, (start: g.start, end: g.end, post: null)))),
                  ],
                ),
              ),
            if (!byTeam)
              for (final post in g.posts)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      cell(
                        Text(
                          post == null ? tr('Sans poste') : trServer(post),
                          style: TextStyle(fontWeight: FontWeight.w600, color: post == null ? AppColors.muted : null),
                        ),
                        first: true,
                      ),
                      for (final d in days) cell(names0(g, g.on(d, post), () => onAdd(d, (start: g.start, end: g.end, post: post)))),
                    ],
                  ),
                ),
          ],
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                cell(
                  Text(tr('Repos'), style: const TextStyle(fontWeight: FontWeight.w600)),
                  first: true,
                  color: AppColors.warnSoft,
                ),
                for (final d in days)
                  cell(
                    Text(restingOn(week, d).join(', '), style: TextStyle(fontSize: 13, color: AppColors.muted)),
                    color: AppColors.warnSoft.withValues(alpha: .4),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: table),
        const SizedBox(height: 10),
        Text(
          byTeam
              ? tr('Une ligne par équipe (matin, soir…) avec tous ceux qui y travaillent. Touchez une case vide pour ajouter quelqu\'un, un nom pour le modifier.')
              : tr('Touchez une case vide pour placer quelqu\'un à ce poste, un nom pour le modifier.'),
          style: TypeScale.small,
        ),
      ],
    );
  }
}
