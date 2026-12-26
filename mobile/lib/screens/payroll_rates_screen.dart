import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'payroll_campaign.dart';
import 'payroll_screen.dart';

String _num(num v) {
  final text = v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  return text.replaceAll('.', ',');
}

/// À lire : milliers séparés, et les dinars à trois décimales s'ils ont des millimes.
String _shownNum(num v, {bool money = false}) {
  final parts = (money && v != v.roundToDouble() ? v.toStringAsFixed(3).replaceAll('.', ',') : _num(v)).split(',');
  final whole = parts[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}\u00A0');
  return ltr([whole, ...parts.skip(1)].join(','));
}

/// Le mois qui suit « AAAA-MM ».
String _next(String month) {
  final (y, m) = (int.parse(month.substring(0, 4)), int.parse(month.substring(5, 7)));
  return m == 12 ? '${y + 1}-01' : '$y-${(m + 1).toString().padLeft(2, '0')}';
}

/// Taux de paie : ceux d'un mois, et ceux que le propriétaire saisit à partir du mois de son choix.
class PayrollRatesScreen extends StatefulWidget {
  const PayrollRatesScreen({super.key, this.month});

  /// null : le mois en cours.
  final String? month;

  @override
  State<PayrollRatesScreen> createState() => _PayrollRatesScreenState();
}

class _PayrollRatesScreenState extends State<PayrollRatesScreen> {
  late String _month = widget.month ?? currentMonth();
  final _loader = GlobalKey<LoaderState<Json>>();

  Future<void> _pick(Json r) async {
    final picked = await pickMonth(context, _month, title: tr('Mois à consulter'), first: r['firstMonth'] as String, last: r['lastMonth'] as String);
    if (picked == null || !mounted) return;
    setState(() => _month = picked);
    await _loader.currentState?.reload();
  }

  Future<void> _edit(Json r, [Json? entry]) async {
    final saved = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _RatesForm(view: r, entry: entry),
      ),
    );
    if (saved == null || !mounted) return;
    // On montre le premier mois concerné : la personne voit ses taux appliqués
    setState(() => _month = saved);
    await _loader.currentState?.reload();
  }

  Future<void> _remove(Json entry) async {
    final ok = await confirmSheet(
      context,
      title: tr('Retirer les taux saisis à partir de {0}', [monthLabel(entry['since'] as String)]),
      text: tr('Les bulletins pas encore clôturés depuis ce mois seront recalculés sans ces taux.'),
      ok: tr('Retirer'),
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await SessionScope.api(context).delete('/api/payroll/rates/${entry['since']}');
      if (!mounted) return;
      showDone(context, tr('Taux retirés.'));
      await _loader.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async => await api.get('/api/payroll/rates', {'month': _month}) as Json,
        builder: (context, r, _) {
          final entries = (r['entries'] as List).cast<Json>();
          final custom = r['bracketsCustomSince'] != null;
          return ScreenList(
            children: [
              PageHeader(
                title: tr('Taux de paie'),
                subtitle: tr('CNSS, TFP, FOPROLOS, CSS, IRPP et SMIG, par date'),
                actions: [FilledButton.icon(onPressed: () => _edit(r), icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Nouveaux taux')))],
              ),
              Notice(
                tr('Chaque bulletin se calcule avec les taux de son mois. Un mois clôturé ne change plus. Faites valider vos taux par votre comptable.'),
                tone: Tone.info,
                icon: Symbols.info_rounded,
              ),
              SectionTitle(tr('Taux saisis')),
              if (entries.isEmpty) Notice(tr('Aucun taux saisi : la paie suit le barème de Mhasbi.'), tone: Tone.info, icon: Symbols.info_rounded),
              for (final e in entries) _Entry(entry: e, onEdit: () => _edit(r, e), onRemove: () => _remove(e)),
              SectionTitle(
                tr('Taux de {0}', [monthLabel(_month)]),
                trailing: TextButton.icon(onPressed: () => _pick(r), icon: const Icon(Symbols.calendar_month_rounded, size: 20), label: Text(tr('Changer de mois'))),
              ),
              PayTableLike(
                rows: [
                  for (final x in (r['rates'] as List).cast<Json>())
                    (
                      trServer(x['label'] as String),
                      '',
                      x['customSince'] == null ? tr('Barème Mhasbi') : tr('Saisi, depuis {0}', [monthLabel(x['customSince'] as String)]),
                      '${_shownNum(x['value'] as num, money: x['unit'] != '%')} ${x['unit'] == '%' ? '%' : tr('DT')}',
                    ),
                  (
                    tr('Accident du travail'),
                    '',
                    r['workAccidentCustom'] == true ? tr('Taux de votre établissement') : tr('Taux moyen. Le vôtre se règle dans Informations employeur.'),
                    '${_num(r['workAccident'] as num)} %',
                  ),
                ],
              ),
              SectionTitle(tr('Impôt sur le revenu (IRPP), barème annuel')),
              PayTableLike(
                rows: [
                  for (final b in (r['brackets'] as List).cast<Json>())
                    (
                      b['to'] == null ? tr('Au-delà de {0} DT', [_shownNum(b['from'] as num)]) : tr('De {0} à {1} DT', [_shownNum(b['from'] as num), _shownNum(b['to'] as num)]),
                      '',
                      custom ? tr('Saisi, depuis {0}', [monthLabel(r['bracketsCustomSince'] as String)]) : tr('Barème Mhasbi'),
                      '${_num(b['rate'] as num)} %',
                    ),
                ],
              ),
              SectionTitle(tr('Barèmes intégrés à Mhasbi')),
              PayTableLike(
                rows: [
                  for (final h in (r['history'] as List).cast<Json>()) (trServer(h['label'] as String), '', tr('depuis {0}', [monthLabel(h['since'] as String)]), ''),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Des taux saisis, avec leur mois de début : modifiables tant qu'aucun mois concerné n'est clôturé.
class _Entry extends StatelessWidget {
  const _Entry({required this.entry, required this.onEdit, required this.onRemove});

  final Json entry;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final locked = entry['locked'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Surface(
        framed: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('À partir de {0}', [monthLabel(entry['since'] as String)]), style: TypeScale.plex(16, weight: FontWeight.w600)),
            Text(
              [
                trServer(entry['label'] as String),
                if (entry['by'] != null) tr('saisi par {0}', [entry['by']]),
              ].join(' · '),
              style: TypeScale.small,
            ),
            const SizedBox(height: Space.s),
            for (final c in (entry['changes'] as List).cast<Json>()) Text('${trServer(c['label'] as String)} : ${trServer(c['value'] as String)}', style: TypeScale.plex(15)),
            const SizedBox(height: Space.s),
            if (locked)
              Text(tr('Paie clôturée : ces taux ne changent plus.'), style: TypeScale.small)
            else
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Symbols.edit_rounded, size: 18), label: Text(tr('Modifier'))),
                  TextButton.icon(onPressed: onRemove, icon: const Icon(Symbols.delete_rounded, size: 18), label: Text(tr('Retirer'))),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _Bracket {
  _Bracket([String to = '', String rate = '']) : to = TextEditingController(text: to), rate = TextEditingController(text: rate);

  final TextEditingController to, rate;

  void dispose() {
    to.dispose();
    rate.dispose();
  }
}

/// Saisie : le mois de début, puis les taux. Tout est déjà rempli avec les taux en vigueur : on ne change que ce qui change.
class _RatesForm extends StatefulWidget {
  const _RatesForm({required this.view, this.entry});

  final Json view;
  final Json? entry;

  @override
  State<_RatesForm> createState() => _RatesFormState();
}

class _RatesFormState extends State<_RatesForm> {
  late String _since;
  late final _label = TextEditingController(text: widget.entry?['label'] as String? ?? '');
  Json? _view;
  final _fields = <String, TextEditingController>{};

  /// Valeurs du barème affiché, pour savoir ce que la personne a changé elle-même.
  final _shown = <String, String>{};
  List<_Bracket> _brackets = [];
  String _shownBrackets = '';

  String get _writtenBrackets => [for (final b in _brackets) '${b.to.text.trim()}:${b.rate.text.trim()}'].join('|');

  @override
  void initState() {
    super.initState();
    final closed = widget.view['closedUntil'] as String?;
    final next = _next(currentMonth());
    _since = widget.entry?['since'] as String? ?? (closed != null && _next(closed).compareTo(next) > 0 ? _next(closed) : next);
    // Un mois qui a déjà sa saisie se modifie : pour une nouvelle, on propose le premier mois libre
    final taken = {for (final e in (widget.view['entries'] as List).cast<Json>()) e['since']};
    while (widget.entry == null && taken.contains(_since)) {
      _since = _next(_since);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_view == null) _load(first: true);
  }

  @override
  void dispose() {
    _label.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    for (final b in _brackets) {
      b.dispose();
    }
    super.dispose();
  }

  /// Les taux en vigueur au mois choisi remplissent le formulaire, sans écraser ce qui a été tapé.
  Future<void> _load({bool first = false}) async {
    final month = _since;
    try {
      final view = await SessionScope.api(context).get('/api/payroll/rates', {'month': month}) as Json;
      if (!mounted || month != _since) return;
      final own = first ? {for (final c in (widget.entry?['changes'] as List? ?? const []).cast<Json>()) c['key'] as String} : const <String>{};
      setState(() {
        for (final r in (view['rates'] as List).cast<Json>()) {
          final key = r['key'] as String;
          final value = _num(r['value'] as num);
          final field = _fields.putIfAbsent(key, () => TextEditingController(text: value));
          if (_shown[key] == field.text) field.text = value;
          // Un taux de la saisie modifiée compte comme tapé : il suit la saisie si son mois change
          _shown[key] = own.contains(key) ? '' : value;
        }
        if (_brackets.isEmpty || _writtenBrackets == _shownBrackets) {
          for (final b in _brackets) {
            b.dispose();
          }
          _brackets = [for (final b in (view['brackets'] as List).cast<Json>()) _Bracket(b['to'] == null ? '' : '${b['to']}', _num(b['rate'] as num))];
          _shownBrackets = own.contains('brackets') ? '' : _writtenBrackets;
        }
        _view = view;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _pick() async {
    final closed = widget.view['closedUntil'] as String?;
    final picked = await pickMonth(context, _since, title: tr('Mois de début'), first: closed == null ? widget.view['firstMonth'] as String : _next(closed), last: widget.view['lastMonth'] as String);
    if (picked == null || picked == _since || !mounted) return;
    setState(() => _since = picked);
    await _load();
  }

  void _addBracket() => setState(() {
    // Avant la dernière tranche, qui n'a pas de plafond
    _brackets.insert(_brackets.length - 1, _Bracket());
  });

  void _removeBracket(int i) => setState(() => _brackets.removeAt(i).dispose());

  Future<void> _save() async {
    final api = SessionScope.api(context);
    final body = {
      'since': _since,
      'label': _label.text.trim(),
      if (widget.entry != null) 'replaces': widget.entry!['since'],
      'rates': {for (final MapEntry(:key, :value) in _fields.entries) key: value.text.trim()},
      'brackets': [
        for (final (i, b) in _brackets.indexed) {'to': i == _brackets.length - 1 ? null : b.to.text.trim(), 'rate': b.rate.text.trim()},
      ],
    };
    try {
      final draft = await api.put('/api/payroll/rates', body) as Json;
      if (!mounted) return;
      final example = draft['example'] as Json;
      final ok = await confirmSheet(
        context,
        title: tr('Nouveaux taux à partir de {0}', [monthLabel(_since)]),
        ok: tr('Enregistrer'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final c in (draft['changes'] as List).cast<Json>())
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(trServer(c['label'] as String), style: TypeScale.plex(15, weight: FontWeight.w600)),
                    Text(tr('Avant : {0}', [trServer(c['before'] as String)])),
                    Text(tr('Après : {0}', [trServer(c['after'] as String)])),
                  ],
                ),
              ),
            Text(tr('Exemple : pour un brut de {0}, le net passe de {1} à {2}.', [dt(example['gross'] as int), dt(example['before'] as int), dt(example['after'] as int)])),
            if (draft['recalculates'] == true) ...[const SizedBox(height: 10), Notice(tr('Les bulletins pas encore clôturés depuis ce mois seront recalculés.'), tone: Tone.warn)],
          ],
        ),
      );
      if (!ok || !mounted) return;
      await api.put('/api/payroll/rates', {...body, 'confirmed': true});
      if (!mounted) return;
      showDone(context, tr('Taux enregistrés.'));
      Navigator.pop(context, _since);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final rates = view == null ? const <Json>[] : (view['rates'] as List).cast<Json>();
    return Scaffold(
      body: view == null
          ? const Center(child: CircularProgressIndicator())
          : ScreenList(
              maxWidth: 760,
              children: [
                PageHeader(title: widget.entry == null ? tr('Nouveaux taux') : tr('Modifier les taux'), subtitle: tr('Les taux en vigueur sont déjà remplis : changez seulement ceux qui changent.')),
                InfoRow(
                  leading: const Icon(Symbols.calendar_month_rounded),
                  label: tr('À partir de'),
                  sub: tr('Du premier jour de ce mois jusqu\'au prochain changement'),
                  value: monthLabel(_since),
                  onTap: _pick,
                ),
                const SizedBox(height: Space.s),
                Field(label: tr('Origine (facultatif)'), controller: _label, hint: tr('ex. loi de finances 2028')),
                SectionTitle(tr('Cotisations et déductions')),
                LayoutBuilder(
                  builder: (context, box) {
                    final width = box.maxWidth >= 560 ? (box.maxWidth - 16) / 2 : box.maxWidth;
                    return Wrap(
                      spacing: 16,
                      runSpacing: 14,
                      children: [
                        for (final r in rates)
                          SizedBox(
                            width: width,
                            child: Field(label: trServer(r['label'] as String), controller: _fields[r['key']], unit: r['unit'] == '%' ? '%' : tr('DT'), decimal: true),
                          ),
                      ],
                    );
                  },
                ),
                SectionTitle(tr('Impôt sur le revenu (IRPP), barème annuel')),
                Text(tr('Chaque tranche va jusqu\'à son plafond de revenu annuel, en dinars. La dernière n\'a pas de plafond.'), style: TypeScale.small),
                const SizedBox(height: Space.s),
                for (final (i, b) in _brackets.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          flex: 3,
                          child: i == _brackets.length - 1
                              ? Padding(
                                  padding: const EdgeInsets.only(bottom: 14),
                                  child: Text(tr('Au-delà'), style: TypeScale.plex(15, weight: FontWeight.w600)),
                                )
                              : Field(label: tr('Tranche {0}, jusqu\'à', [i + 1]), controller: b.to, unit: tr('DT'), whole: true),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: Field(label: tr('Taux'), controller: b.rate, unit: '%', decimal: true),
                        ),
                        SizedBox(
                          width: 48,
                          child: i == _brackets.length - 1
                              ? null
                              : IconButton(tooltip: tr('Retirer la tranche {0}', [i + 1]), icon: const Icon(Symbols.delete_rounded), onPressed: () => _removeBracket(i)),
                        ),
                      ],
                    ),
                  ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(onPressed: _addBracket, icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Ajouter une tranche'))),
                ),
                const SizedBox(height: Space.m),
                ActionButton(label: tr('Vérifier et enregistrer'), icon: Symbols.check_rounded, onPressed: _save),
              ],
            ),
    );
  }
}
