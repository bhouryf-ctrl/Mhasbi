import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'planning_screen.dart' show hours;

List<String> get _days => dayInitials();
List<(String, String)> get _kinds => [('morning', tr('Matin')), ('afternoon', tr('Après-midi')), ('evening', tr('Soir'))];

/// Règles de gestion du planning : services types, effectif par jour, repos, heures maximales.
class PlanningRulesScreen extends StatelessWidget {
  const PlanningRulesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: PageBar(title: Text(tr('Règles du planning'))),
      body: Loader<Json>(
        load: () async => await api.get('/api/planning/rules') as Json,
        builder: (context, rules, _) => _RulesForm(rules: rules, api: api),
      ),
    );
  }
}

class _RulesForm extends StatefulWidget {
  const _RulesForm({required this.rules, required this.api});

  final Json rules;
  final Api api;

  @override
  State<_RulesForm> createState() => _RulesFormState();
}

class _RulesFormState extends State<_RulesForm> {
  late final List<Json> _shifts = [
    for (final s in (widget.rules['shifts'] as List).cast<Json>())
      {
        ...s,
        'staff': [...(s['staff'] as List).cast<int>()],
        'posts': [
          for (final p in (s['posts'] as List? ?? const []).cast<Json>())
            {
              'name': p['name'],
              'staff': [...(p['staff'] as List).cast<int>()],
            },
        ],
      },
  ];

  List<Json> _posts(Json s) => (s['posts'] as List).cast<Json>();

  /// Avec des postes, l'effectif du jour est la somme des postes.
  List<int> _staff(Json s) => _posts(s).isEmpty ? s['staff'] as List<int> : [for (var d = 0; d < 7; d++) _posts(s).fold<int>(0, (sum, p) => sum + (p['staff'] as List<int>)[d])];

  static List<String> get commonPosts => [tr('Caissier'), tr('Comptoiriste'), tr('Serveur'), tr('Chicha'), tr('Barman'), tr('Cuisinier'), tr('Plongeur')];

  /// Horaires spéciaux (Ramadan…) : mêmes services et effectifs, autres heures, entre deux dates.
  late final List<Json> _periods = [
    for (final p in (widget.rules['periods'] as List? ?? const []).cast<Json>())
      {
        'label': p['label'],
        'from': p['from'],
        'to': p['to'],
        'hours': [
          for (final h in (p['hours'] as List).cast<Json>()) {'start': h['start'], 'end': h['end']},
        ],
      },
  ];

  /// Heures de la période alignées sur les services (un service ajouté reçoit ses heures habituelles).
  List<Json> _hoursOf(Json p) {
    final hours = (p['hours'] as List).cast<Json>();
    while (hours.length < _shifts.length) {
      final s = _shifts[hours.length];
      hours.add({'start': s['start'], 'end': s['end']});
    }
    if (hours.length > _shifts.length) hours.removeRange(_shifts.length, hours.length);
    return hours;
  }

  /// Ramadan : chaque service garde son début et dure 6 h au plus.
  void _addRamadan() {
    String plus(String t, int minutes) {
      final m = (int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3)) + minutes) % 1440;
      return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    }

    final today = DateTime.now();
    setState(
      () => _periods.add({
        'label': tr('Ramadan'),
        'from': isoDate(today),
        'to': isoDate(today.add(const Duration(days: 29))),
        'hours': [
          for (final s in _shifts) {'start': s['start'], 'end': _minutes(s) > 360 ? plus(s['start'] as String, 360) : s['end']},
        ],
      }),
    );
  }

  late int _rest = widget.rules['minRestHours'] as int;
  late int _max = widget.rules['maxWeeklyHours'] as int;
  late int _restDays = widget.rules['restDaysPerWeek'] as int;

  Future<void> _pickTime(Json shift, String key) async {
    final parts = (shift[key] as String).split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked != null) setState(() => shift[key] = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}');
  }

  Future<void> _save() async {
    final shifts = [
      for (final s in _shifts) {...s, 'staff': _staff(s), 'posts': _posts(s).where((p) => (p['name'] as String).trim().isNotEmpty).toList()},
    ];
    final periods = [
      for (final p in _periods) {...p, 'hours': _hoursOf(p)},
    ];
    await widget.api.put('/api/planning/rules', {'shifts': shifts, 'minRestHours': _rest, 'maxWeeklyHours': _max, 'restDaysPerWeek': _restDays, 'periods': periods});
    if (mounted) {
      showDone(context, tr('Règles enregistrées'));
      Navigator.pop(context, true);
    }
  }

  int _minutes(Json s) {
    int m(String t) => int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3));
    final d = (m(s['end'] as String) - m(s['start'] as String)) % 1440;
    return d == 0 ? 1440 : d;
  }

  @override
  Widget build(BuildContext context) {
    final perWeek = _shifts.fold<int>(0, (sum, s) => sum + _staff(s).fold(0, (a, b) => a + b));
    final hoursPerWeek = _shifts.fold<int>(0, (sum, s) => sum + _minutes(s) * _staff(s).fold(0, (a, b) => a + b));
    return ScreenList(
      children: [
        Text(
          tr(
            'Décrivez les services de la journée et le nombre de personnes nécessaires chaque jour, au besoin poste par poste (caissier, serveur, chicha…). Le planning du mois est ensuite généré en respectant ces règles et la situation de chacun.',
          ),
          style: TextStyle(color: AppColors.muted),
        ),
        SectionTitle(
          tr('Services'),
          trailing: Text(tr('{0} services · {1} / semaine', [perWeek, hours(hoursPerWeek)]), style: TextStyle(color: AppColors.muted, fontSize: 13)),
        ),
        for (final (i, s) in _shifts.indexed)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          initialValue: s['label'] as String,
                          decoration: InputDecoration(labelText: tr('Nom du service'), isDense: true),
                          onChanged: (v) => s['label'] = v,
                        ),
                      ),
                      IconButton(
                        tooltip: tr('Supprimer ce service'),
                        icon: Icon(Symbols.delete_rounded, color: AppColors.danger),
                        onPressed: _shifts.length == 1 ? null : () => setState(() => _shifts.removeAt(i)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (final (key, label) in [('start', tr('Début')), ('end', tr('Fin'))]) ...[
                        Expanded(
                          child: InkWell(
                            onTap: () => _pickTime(s, key),
                            child: InputDecorator(
                              decoration: InputDecoration(labelText: label, isDense: true, suffixIcon: const Icon(Symbols.schedule_rounded, size: 20)),
                              child: Text(s[key] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Text(hours(_minutes(s)), style: TextStyle(color: AppColors.muted)),
                      const SizedBox(width: 8),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [for (final (kind, label) in _kinds) ChoiceChip(label: Text(label), selected: s['kind'] == kind, onSelected: (_) => setState(() => s['kind'] = kind))],
                  ),
                  const SizedBox(height: 8),
                  if (_posts(s).isEmpty) ...[
                    Text(tr('Personnes nécessaires (touchez un chiffre pour ajouter)'), style: TextStyle(fontSize: 13, color: AppColors.muted)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        for (var d = 0; d < 7; d++)
                          Expanded(
                            child: _StaffCounter(day: _days[d], value: (s['staff'] as List<int>)[d], onChanged: (v) => setState(() => (s['staff'] as List<int>)[d] = v)),
                          ),
                      ],
                    ),
                  ] else
                    for (final (j, p) in _posts(s).indexed) ...[
                      const Divider(height: 18),
                      Row(
                        children: [
                          Icon(Symbols.badge_rounded, size: 20, color: AppColors.muted),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextFormField(
                              key: ValueKey('post-$i-$j-${p.hashCode}'),
                              initialValue: p['name'] as String,
                              decoration: InputDecoration(labelText: tr('Poste'), isDense: true),
                              onChanged: (v) => p['name'] = v,
                            ),
                          ),
                          IconButton(tooltip: tr('Retirer ce poste'), icon: const Icon(Symbols.close_rounded, size: 20), onPressed: () => setState(() => _posts(s).removeAt(j))),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          for (var d = 0; d < 7; d++)
                            Expanded(
                              child: _StaffCounter(day: _days[d], value: (p['staff'] as List<int>)[d], onChanged: (v) => setState(() => (p['staff'] as List<int>)[d] = v)),
                            ),
                        ],
                      ),
                    ],
                  const SizedBox(height: 6),
                  Text(_posts(s).isEmpty ? tr('Répartir par poste (facultatif) :') : tr('Ajouter un poste :'), style: TextStyle(fontSize: 13, color: AppColors.muted)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final name in commonPosts.where((n) => !_posts(s).any((p) => (p['name'] as String).toLowerCase() == n.toLowerCase())))
                        ActionChip(
                          avatar: const Icon(Symbols.add_rounded, size: 16),
                          label: Text(name),
                          onPressed: () => setState(
                            () => _posts(s).add({
                              'name': name,
                              'staff': _posts(s).isEmpty ? [...(s['staff'] as List<int>)].map((v) => v == 0 ? 0 : 1).toList() : List<int>.filled(7, 1),
                            }),
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Symbols.edit_rounded, size: 16),
                        label: Text(tr('Autre poste')),
                        onPressed: () => setState(() => _posts(s).add({'name': '', 'staff': List<int>.filled(7, 1)})),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () => setState(
            () => _shifts.add({
              'label': tr('Service {0}', [_shifts.length + 1]),
              'start': '11:00',
              'end': '19:00',
              'kind': 'afternoon',
              'staff': List<int>.filled(7, 1),
              'posts': <Json>[],
            }),
          ),
          icon: const Icon(Symbols.add_rounded),
          label: Text(tr('Ajouter un service')),
        ),
        SectionTitle(tr('Horaires spéciaux (Ramadan)')),
        Text(
          tr('Pendant ces dates, le planning garde les mêmes services et le même nombre de personnes, avec des heures réduites. En dehors, les heures habituelles reviennent toutes seules.'),
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        const SizedBox(height: 8),
        for (final (i, p) in _periods.indexed)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Symbols.dark_mode_rounded, color: AppColors.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: ValueKey('period-$i-${p.hashCode}'),
                          initialValue: p['label'] as String,
                          decoration: InputDecoration(labelText: tr('Nom de la période'), isDense: true),
                          onChanged: (v) => p['label'] = v,
                        ),
                      ),
                      IconButton(
                        tooltip: tr('Supprimer cette période'),
                        icon: Icon(Symbols.delete_rounded, color: AppColors.danger),
                        onPressed: () => setState(() => _periods.removeAt(i)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DateField(label: tr('Du'), value: p['from'] as String?, onChanged: (v) => setState(() => p['from'] = v)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DateField(label: tr('Au'), value: p['to'] as String?, onChanged: (v) => setState(() => p['to'] = v)),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                  for (final (j, h) in _hoursOf(p).indexed) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        SizedBox(
                          width: 90,
                          child: Text(
                            _shifts[j]['label'] as String,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        for (final (key, label) in [('start', tr('Début')), ('end', tr('Fin'))]) ...[
                          Expanded(
                            child: InkWell(
                              onTap: () => _pickTime(h, key),
                              child: InputDecorator(
                                decoration: InputDecoration(labelText: label, isDense: true, suffixIcon: const Icon(Symbols.schedule_rounded, size: 20)),
                                child: Text(h[key] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Text(hours(_minutes(h)), style: TextStyle(color: AppColors.muted)),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed: _addRamadan,
          icon: const Icon(Symbols.dark_mode_rounded),
          label: Text(_periods.isEmpty ? tr('Ajouter les horaires du Ramadan') : tr('Ajouter une autre période')),
        ),
        SectionTitle(tr('Règles pour chacun')),
        RowsCard(
          children: [
            _Stepper(label: tr('Repos entre deux services'), unit: tr('h minimum'), value: _rest, min: 0, max: 24, onChanged: (v) => setState(() => _rest = v)),
            _Stepper(label: tr('Heures maximales'), unit: tr('h par semaine'), value: _max, min: 1, max: 84, onChanged: (v) => setState(() => _max = v)),
            if (_max > 48)
              Notice(tr('Plus de 48 h par semaine : les heures au-delà sont des heures supplémentaires majorées de 75 %. Vérifiez le plafond légal avec votre comptable.'), tone: Tone.warn),
            if (_rest < 11) Notice(tr('Moins de 11 h de repos entre deux services : un repos d\'au moins 11 h est conseillé (à confirmer selon la convention).'), tone: Tone.warn),
            _Stepper(label: tr('Jours de repos'), unit: tr('par semaine'), value: _restDays, min: 0, max: 6, onChanged: (v) => setState(() => _restDays = v)),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          tr(
            'Sont aussi pris en compte : les heures du contrat, les préférences (matin, soir), les jours de repos souhaités, les enfants à charge (moins de soirs et de dimanches) et l\'éloignement (pas d\'ouverture avant 7 h ni de fermeture après 22 h). Soirées et week-ends sont répartis équitablement.',
          ),
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        const SizedBox(height: 16),
        ActionButton(label: tr('Enregistrer les règles'), onPressed: _save),
      ],
    );
  }
}

class _StaffCounter extends StatelessWidget {
  const _StaffCounter({required this.day, required this.value, required this.onChanged});

  final String day;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(
        day,
        style: TextStyle(fontSize: 13, color: AppColors.muted, fontWeight: FontWeight.w600),
      ),
      InkWell(
        borderRadius: BorderRadius.circular(Radii.field),
        onTap: value >= 20 ? null : () => onChanged(value + 1),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: value == 0 ? AppColors.line.withValues(alpha: .4) : AppColors.accentSoft, borderRadius: BorderRadius.circular(Radii.field)),
          child: Text(
            '$value',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: value == 0 ? AppColors.muted : AppColors.accent),
          ),
        ),
      ),
      SizedBox(
        height: 28,
        child: IconButton(
          tooltip: tr('Une personne de moins'),
          padding: EdgeInsets.zero,
          iconSize: 18,
          onPressed: value == 0 ? null : () => onChanged(value - 1),
          icon: const Icon(Symbols.remove_rounded),
        ),
      ),
    ],
  );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.unit, required this.value, required this.min, required this.max, required this.onChanged});

  final String label, unit;
  final int value, min, max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label),
              Text(unit, style: TextStyle(color: AppColors.muted, fontSize: 13)),
            ],
          ),
        ),
        IconButton(tooltip: tr('Moins'), onPressed: value <= min ? null : () => onChanged(value - 1), icon: const Icon(Symbols.remove_circle_rounded)),
        SizedBox(
          width: 30,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(tooltip: tr('Plus'), onPressed: value >= max ? null : () => onChanged(value + 1), icon: const Icon(Symbols.add_circle_rounded)),
      ],
    ),
  );
}

/// Génération du planning d'un mois : aperçu, alertes, puis enregistrement.
class GenerateMonthScreen extends StatefulWidget {
  const GenerateMonthScreen({super.key, required this.month});

  final String month;

  @override
  State<GenerateMonthScreen> createState() => _GenerateMonthScreenState();
}

class _GenerateMonthScreenState extends State<GenerateMonthScreen> {
  late String _month = widget.month;
  Json? _preview;

  void _setMonth(int delta) => setState(() {
    _month = shiftMonth(_month, delta);
    _preview = null;
  });

  Future<void> _run() async {
    final api = SessionScope.api(context);
    final result = await api.post('/api/planning/generate', {'month': _month, 'dryRun': true}) as Json;
    setState(() => _preview = result);
  }

  Future<void> _save() async {
    final api = SessionScope.api(context);
    Json result;
    try {
      result = await api.post('/api/planning/generate', {'month': _month}) as Json;
    } on ApiException catch (e) {
      if (e.status != 422 || !e.raw.first.contains('Confirmez') || !mounted) rethrow;
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Remplacer le planning ?')),
          content: Text(tr('{0}\nIls seront remplacés par le planning généré.', [e.messages.first.replaceAll(' Confirmez pour les remplacer.', '').replaceAll(' أكّد لتعويضها.', '')])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Remplacer'))),
          ],
        ),
      );
      if (replace != true) return;
      result = await api.post('/api/planning/generate', {'month': _month, 'replace': true}) as Json;
    }
    if (!mounted) return;
    showDone(context, tr('{0} services ajoutés au planning de {1}', [result['created'], monthLabel(_month)]));
    Navigator.pop(context, result['from'] as String? ?? '$_month-01');
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return Scaffold(
      appBar: PageBar(title: Text(tr('Générer le planning'))),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Mois précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => _setMonth(-1)),
              Expanded(
                child: Text(
                  monthLabel(_month)[0].toUpperCase() + monthLabel(_month).substring(1),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                ),
              ),
              IconButton(tooltip: tr('Mois suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: () => _setMonth(1)),
            ],
          ),
          Expanded(
            child: ScreenList(
              children: [
                if (preview == null) ...[
                  Text(
                    tr(
                      'Le planning de tout le mois est préparé à partir des règles de gestion et de la situation de chaque salarié (préférences, jours de repos, enfants, éloignement, heures du contrat). Vous voyez le résultat avant de l\'enregistrer.',
                    ),
                    style: TextStyle(color: AppColors.muted),
                  ),
                  const SizedBox(height: 16),
                  ActionButton(label: tr('Préparer le planning'), icon: Symbols.auto_awesome_rounded, onPressed: _run),
                  const SizedBox(height: 10),
                  ActionButton(
                    label: tr('Voir les règles'),
                    icon: Symbols.tune_rounded,
                    secondary: true,
                    onPressed: () async => Navigator.push(context, MaterialPageRoute(builder: (_) => const PlanningRulesScreen())),
                  ),
                ] else
                  ..._result(preview),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _result(Json r) {
    final employees = (r['employees'] as List).cast<Json>();
    final warnings = (r['warnings'] as List).cast<String>();
    final unfilled = r['unfilled'] as int;
    final missing = warnings.where((w) => w.contains('il manque')).toList();
    final exceptions = warnings.where((w) => !w.contains('il manque')).toList();
    final from = r['from'] as String?;
    return [
      if (from != null && !from.endsWith('-01')) ...[
        Notice(tr('Mois en cours : planning préparé à partir du {0}, les jours passés ne changent pas.', [date(from, weekday: true)]), tone: Tone.info, icon: Symbols.info_rounded),
        const SizedBox(height: 10),
      ],
      Row(
        children: [
          Expanded(
            child: StatCard(
              label: tr('Services prévus'),
              value: '${r['created']}',
              note: unfilled == 0 ? tr('tout est couvert') : tr('sur {0} places', [(r['created'] as int) + unfilled]),
              noteColor: unfilled == 0 ? AppColors.ok : null,
              compact: true,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: StatCard(
              label: tr('Places non pourvues'),
              value: '$unfilled',
              note: unfilled == 0 ? tr('aucune') : tr('à compléter'),
              noteColor: unfilled == 0 ? AppColors.ok : AppColors.danger,
              compact: true,
            ),
          ),
        ],
      ),
      SectionTitle(tr('Répartition')),
      RowsCard(
        children: [
          for (final e in employees)
            InfoRow(
              label: e['name'] as String,
              sub: tr('{0} services · {1} soir{2} · {3} en week-end', [e['shifts'], e['evenings'], (e['evenings'] as int) > 1 ? 's' : '', e['weekends']]),
              value: hours(e['minutes'] as int),
              valueSub: (e['exceptions'] as int) == 0 ? tr('préférences respectées') : tr('{0} exception(s)', [e['exceptions']]),
              valueColor: null,
            ),
        ],
      ),
      if (missing.isNotEmpty) ...[
        SectionTitle(tr('Il manque du monde')),
        Notice(
          tr('Pas assez de personnes disponibles en respectant les règles. Ajoutez quelqu\'un à l\'équipe, réduisez l\'effectif demandé ou complétez à la main après l\'enregistrement.'),
          tone: Tone.danger,
        ),
        const SizedBox(height: 8),
        RowsCard(children: [for (final w in missing) InfoRow(label: trServer(w))]),
      ],
      if (exceptions.isNotEmpty) ...[
        SectionTitle(tr('Préférences non respectées')),
        RowsCard(
          children: [
            for (final name in {for (final w in exceptions) w.split(' : ').first})
              InfoRow(label: name, sub: exceptions.where((w) => w.startsWith('$name : ')).map((w) => trServer(w).substring(name.length).replaceFirst(RegExp(r'^\s*:\s*'), '')).join('\n')),
          ],
        ),
      ],
      const SizedBox(height: 16),
      ActionButton(label: tr('Enregistrer dans le planning'), icon: Symbols.check_rounded, onPressed: _save),
      const SizedBox(height: 10),
      ActionButton(label: tr('Recommencer'), icon: Symbols.refresh_rounded, secondary: true, onPressed: _run),
    ];
  }
}
