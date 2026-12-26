import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'hr_screen.dart';
import 'payroll_screen.dart';

String _num(num v) {
  final text = v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  return text.replaceAll('.', ',');
}

/// À lire : milliers séparés, et les dinars à trois décimales s'ils ont des millimes.
String _shown(num v, {bool money = false}) {
  final parts = (money && v != v.roundToDouble() ? v.toStringAsFixed(3).replaceAll('.', ',') : _num(v)).split(',');
  final whole = parts[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}\u00A0');
  return ltr([whole, ...parts.skip(1)].join(','));
}

String _withUnit(num v, String unit) => unit == '%' ? '${_shown(v)}\u00A0%' : '${_shown(v, money: true)}\u00A0${tr('DT')}';

/// Le mois qui suit « AAAA-MM ».
String _next(String month) => shiftMonth(month, 1);

/// Couleurs de cette page : un fond gris neutre, des tableaux blancs, et une couleur par cotisation pour les reconnaître.
abstract final class _Tint {
  static const _light = {
    'cnss': (Color(0xFFCFEAEC), Color(0xFF0E4F59), Symbols.health_and_safety_rounded),
    'tfp': (Color(0xFFF9E4AE), Color(0xFF5E4405), Symbols.school_rounded),
    'foprolos': (Color(0xFFFADCC9), Color(0xFF7A3510), Symbols.home_rounded),
    'css': (Color(0xFFF3D2DD), Color(0xFF6B1F3A), Symbols.volunteer_activism_rounded),
    'irpp': (Color(0xFFE2DAF6), Color(0xFF43307C), Symbols.account_balance_rounded),
    'professional': (Color(0xFFD2EAD9), Color(0xFF16573A), Symbols.work_rounded),
    'family': (Color(0xFFE7ECC5), Color(0xFF4A530F), Symbols.family_restroom_rounded),
    'smig': (Color(0xFFDDE1E7), Color(0xFF333E4F), Symbols.payments_rounded),
  };

  static (Color, Color, IconData) of(String table) {
    final (back, ink, icon) = _light[table] ?? _light['smig']!;
    // Sombre : les deux mêmes couleurs, échangées
    return Palette.current.isDark ? (ink, back, icon) : (back, ink, icon);
  }

  static SheetTint sheet(String table) {
    final (back, ink, icon) = of(table);
    return (back: back, ink: ink, icon: icon);
  }

  static Color get page => Palette.current.isDark ? Palette.current.background : const Color(0xFFF1F1EF);
  static Color get card => Palette.current.isDark ? Palette.current.surface : const Color(0xFFFFFFFF);
  static Color get line => Palette.current.isDark ? Palette.current.border : const Color(0xFFDEDEDA);
}

/// Taux de paie : un tableau par cotisation, une ligne par date d'effet. Chaque tableau se modifie seul.
class PayrollRatesScreen extends StatelessWidget {
  const PayrollRatesScreen({super.key});

  /// Fond gris neutre de la page, repris sous le dock.
  static Color get background => _Tint.page;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: _Tint.page,
        bottomSheetTheme: theme.bottomSheetTheme.copyWith(backgroundColor: _Tint.page, modalBackgroundColor: _Tint.page),
        dialogTheme: theme.dialogTheme.copyWith(backgroundColor: _Tint.page),
      ),
      child: const _RatesPage(),
    );
  }
}

class _RatesPage extends StatefulWidget {
  const _RatesPage();

  @override
  State<_RatesPage> createState() => _RatesPageState();
}

class _RatesPageState extends State<_RatesPage> {
  final _loader = GlobalKey<LoaderState<Json>>();

  Future<void> _edit(Json page, Json table, [Json? row]) async {
    final done = await openSheet<bool>(
      context,
      title: trServer(table['label'] as String),
      tint: _Tint.sheet(table['key'] as String),
      builder: (_) => _RatesForm(page: page, table: table, row: row),
    );
    if (done == true && mounted) await _loader.currentState?.reload();
  }

  Future<void> _workAccident() async {
    await showEmployerSheet(context);
    if (mounted) await _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async => await api.get('/api/payroll/rates') as Json,
        builder: (context, page, _) {
          final tables = {for (final t in (page['tables'] as List).cast<Json>()) t['key'] as String: t};
          Widget card(String key) => Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: _RateTable(table: tables[key]!, onEdit: ([row]) => _edit(page, tables[key]!, row)),
          );
          final accident = _WorkAccident(page: page, onTap: _workAccident);
          return ScreenList(
            children: [
              PageHeader(title: tr('Taux de paie'), subtitle: tr('Un tableau par cotisation, avec ses dates d\'effet')),
              Padding(
                padding: const EdgeInsets.only(bottom: Space.m),
                child: Text(tr('Chaque bulletin prend les taux de son mois. Un mois clôturé ne change plus. Faites valider vos taux par votre comptable.'), style: TypeScale.small),
              ),
              LayoutBuilder(
                builder: (context, box) {
                  if (box.maxWidth < 860) return Column(children: [for (final key in tables.keys) card(key), accident]);
                  const left = ['cnss', 'tfp', 'foprolos', 'smig'];
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            for (final key in tables.keys)
                              if (left.contains(key)) card(key),
                            accident,
                          ],
                        ),
                      ),
                      const SizedBox(width: Space.m),
                      Expanded(
                        child: Column(
                          children: [
                            for (final key in tables.keys)
                              if (!left.contains(key)) card(key),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Le cadre d'un tableau : titre sur sa couleur, contenu sur fond blanc.
class _Frame extends StatelessWidget {
  const _Frame({required this.table, required this.title, required this.child, this.action});

  final String table;
  final String title;
  final Widget? action;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final (back, ink, icon) = _Tint.of(table);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _Tint.card,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: _Tint.line),
        boxShadow: Shadows.sm,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: back,
              padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 6, 6),
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(
                children: [
                  Icon(icon, size: 22, color: ink),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: TypeScale.plex(16, weight: FontWeight.w600).copyWith(color: ink),
                      ),
                    ),
                  ),
                  ?action,
                ],
              ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

/// Une ligne de tableau : la date (ou le libellé), puis les valeurs alignées à droite, puis l'action.
class _Line extends StatelessWidget {
  const _Line({required this.first, required this.values, this.trailing, this.color, this.onTap, this.top = true});

  final Widget first;
  final List<Widget> values;

  /// null : pas de colonne d'action.
  final Widget? trailing;
  final Color? color;
  final VoidCallback? onTap;
  final bool top;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: EdgeInsetsDirectional.fromSTEB(14, 6, trailing == null ? 14 : 4, 6),
      decoration: BoxDecoration(
        color: color,
        border: top ? Border(top: BorderSide(color: _Tint.line)) : null,
      ),
      child: Row(
        children: [
          Expanded(flex: 5, child: first),
          for (final v in values)
            Expanded(
              flex: 4,
              child: Align(alignment: AlignmentDirectional.centerEnd, child: v),
            ),
          if (trailing != null) SizedBox(width: 44, child: Center(child: trailing)),
        ],
      ),
    ),
  );
}

class _RateTable extends StatefulWidget {
  const _RateTable({required this.table, required this.onEdit});

  final Json table;
  final void Function([Json? row]) onEdit;

  @override
  State<_RateTable> createState() => _RateTableState();
}

class _RateTableState extends State<_RateTable> {
  /// Barème de l'impôt affiché en détail ; null : celui en vigueur.
  String? _open;

  @override
  Widget build(BuildContext context) {
    final key = widget.table['key'] as String;
    final (back, ink, _) = _Tint.of(key);
    final rows = (widget.table['rows'] as List).cast<Json>();
    final columns = (widget.table['columns'] as List).cast<Json>();
    final tax = key == 'irpp';
    final shown = !tax ? null : rows.firstWhere((r) => r['since'] == _open, orElse: () => rows.firstWhere((r) => r['status'] == 'current', orElse: () => rows.first));
    final head = TypeScale.small.copyWith(fontWeight: FontWeight.w600);
    Text title(String text) => Text(text, style: head, textAlign: TextAlign.end);
    final number = TypeScale.number.copyWith(fontWeight: FontWeight.w600);

    Widget line(Json r) {
      final since = monthLabel(r['since'] as String);
      final brackets = tax ? (r['brackets'] as List).cast<Json>() : const <Json>[];
      final locked = r['locked'] == true;
      return _Line(
        color: r['status'] == 'current' ? back.withValues(alpha: 0.35) : null,
        onTap: tax
            ? () => setState(() => _open = r['since'] as String)
            : locked
            ? null
            : () => widget.onEdit(r),
        first: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(since, style: TypeScale.plex(15, weight: FontWeight.w600)),
            Text(switch (r['status']) {
              'current' => tr('En vigueur'),
              'future' => tr('À venir'),
              _ => tr('Terminé'),
            }, style: TypeScale.small.copyWith(color: r['status'] == 'current' ? ink : null, fontWeight: r['status'] == 'current' ? FontWeight.w600 : null)),
            Text(trServer(r['label'] as String), style: TypeScale.small),
          ],
        ),
        values: tax
            ? [
                Text('${brackets.length}', style: number),
                Text(tr('{0} à {1}', [_shown(brackets.first['rate'] as num), _withUnit(brackets.last['rate'] as num, '%')]), style: number, textAlign: TextAlign.end),
              ]
            : [for (final (i, c) in columns.indexed) Text(_withUnit((r['values'] as List)[i] as num, c['unit'] as String), style: number, textAlign: TextAlign.end)],
        trailing: locked
            ? Tooltip(
                message: tr('Paie clôturée : ces taux ne changent plus.'),
                child: Icon(Symbols.lock_rounded, size: 18, color: Palette.current.inkSecondary),
              )
            : IconButton(
                tooltip: tr('Modifier les taux de {0}', [since]),
                icon: Icon(Symbols.edit_rounded, size: 20, color: ink),
                onPressed: () => widget.onEdit(r),
              ),
      );
    }

    return _Frame(
      table: key,
      title: trServer(widget.table['label'] as String),
      action: TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: ink),
        onPressed: () => widget.onEdit(),
        icon: const Icon(Symbols.add_rounded, size: 20),
        label: Text(tr('Ajouter')),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Line(
            top: false,
            first: Text(tr('Date d\'effet'), style: head),
            values: tax ? [title(tr('Tranches')), title(tr('Taux'))] : [for (final c in columns) title(trServer(c['label'] as String))],
            trailing: const SizedBox.shrink(),
          ),
          for (final r in rows) line(r),
          if (shown != null) ...[
            Container(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 14, 14, 6),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: _Tint.line)),
              ),
              child: Text(
                tr('Barème de {0}', [monthLabel(shown['since'] as String)]),
                style: TypeScale.plex(15, weight: FontWeight.w600).copyWith(color: ink),
              ),
            ),
            _Line(
              top: false,
              first: Text(tr('Revenu annuel'), style: head),
              values: [title(tr('Taux'))],
            ),
            for (final b in (shown['brackets'] as List).cast<Json>())
              _Line(
                first: Text(b['to'] == null ? tr('Au-delà de {0} DT', [_shown(b['from'] as num)]) : tr('De {0} à {1} DT', [_shown(b['from'] as num), _shown(b['to'] as num)]), style: TypeScale.table),
                values: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(Radii.tag)),
                    child: Text(_withUnit(b['rate'] as num, '%'), style: number.copyWith(color: ink)),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

/// Accident du travail : il dépend de l'activité, il se règle avec les informations employeur.
class _WorkAccident extends StatelessWidget {
  const _WorkAccident({required this.page, required this.onTap});

  final Json page;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _Frame(
    table: 'smig',
    title: tr('Accident du travail'),
    child: _Line(
      top: false,
      onTap: onTap,
      first: Text(page['workAccidentCustom'] == true ? tr('Taux de votre établissement') : tr('Taux moyen, à remplacer par le vôtre'), style: TypeScale.table),
      values: [Text(_withUnit(page['workAccident'] as num, '%'), style: TypeScale.number.copyWith(fontWeight: FontWeight.w600))],
      trailing: IconButton(tooltip: tr('Modifier'), icon: const Icon(Symbols.edit_rounded, size: 20), onPressed: onTap),
    ),
  );
}

class _Bracket {
  _Bracket([String to = '', String rate = '']) : to = TextEditingController(text: to), rate = TextEditingController(text: rate);

  final TextEditingController to, rate;

  void dispose() {
    to.dispose();
    rate.dispose();
  }
}

/// Saisie d'un tableau : la date d'effet, puis ses taux, déjà remplis avec ceux en vigueur à cette date.
class _RatesForm extends StatefulWidget {
  const _RatesForm({required this.page, required this.table, this.row});

  final Json page;
  final Json table;

  /// Ligne modifiée ; null : nouvelle date d'effet.
  final Json? row;

  @override
  State<_RatesForm> createState() => _RatesFormState();
}

class _RatesFormState extends State<_RatesForm> {
  late String _since;
  late final _label = TextEditingController(text: _custom && widget.row!['label'] != 'Taux saisis' ? widget.row!['label'] as String : '');
  final _fields = <String, TextEditingController>{};
  List<_Bracket> _brackets = [];

  /// Dernières valeurs remplies par la page : tant qu'elles n'ont pas été touchées, elles suivent la date choisie.
  String _filled = '';

  bool get _custom => widget.row?['custom'] == true;
  bool get _tax => widget.table['key'] == 'irpp';
  List<Json> get _columns => (widget.table['columns'] as List).cast<Json>();
  List<Json> get _rows => (widget.table['rows'] as List).cast<Json>();
  String get _written => [for (final c in _fields.values) c.text, for (final b in _brackets) '${b.to.text}:${b.rate.text}'].join('|');

  @override
  void initState() {
    super.initState();
    final row = widget.row;
    if (row != null) {
      _since = row['since'] as String;
    } else {
      final closed = widget.page['closedUntil'] as String?;
      _since = _next(currentMonth());
      if (closed != null && closed.compareTo(_since) >= 0) _since = _next(closed);
      // Une date qui a déjà sa saisie se modifie depuis sa ligne : ici, le premier mois libre
      final taken = {
        for (final r in _rows)
          if (r['custom'] == true) r['since'],
      };
      while (taken.contains(_since)) {
        _since = _next(_since);
      }
    }
    _fill();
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

  /// Remplit avec les taux en vigueur à la date choisie (lignes de la plus récente à la plus ancienne).
  void _fill() {
    final at = _rows.firstWhere((r) => (r['since'] as String).compareTo(_since) <= 0, orElse: () => _rows.last);
    if (_tax) {
      for (final b in _brackets) {
        b.dispose();
      }
      _brackets = [for (final b in (at['brackets'] as List).cast<Json>()) _Bracket(b['to'] == null ? '' : '${b['to']}', _num(b['rate'] as num))];
    } else {
      for (final (i, c) in _columns.indexed) {
        _fields.putIfAbsent(c['key'] as String, TextEditingController.new).text = _num((at['values'] as List)[i] as num);
      }
    }
    _filled = _written;
  }

  Future<void> _pick() async {
    final closed = widget.page['closedUntil'] as String?;
    final picked = await pickMonth(context, _since, title: tr('Date d\'effet'), first: closed == null ? widget.page['firstMonth'] as String : _next(closed), last: widget.page['lastMonth'] as String);
    if (picked == null || picked == _since || !mounted) return;
    setState(() {
      _since = picked;
      // Une saisie déplacée garde ses valeurs
      if (!_custom && _written == _filled) _fill();
    });
  }

  Future<void> _save() async {
    final api = SessionScope.api(context);
    final body = {
      'table': widget.table['key'],
      'since': _since,
      'label': _label.text.trim(),
      if (_custom) 'replaces': widget.row!['since'],
      if (_tax)
        'brackets': [
          for (final (i, b) in _brackets.indexed) {'to': i == _brackets.length - 1 ? null : b.to.text.trim(), 'rate': b.rate.text.trim()},
        ]
      else
        'rates': {for (final MapEntry(:key, :value) in _fields.entries) key: value.text.trim()},
    };
    final draft = await api.put('/api/payroll/rates', body) as Json;
    if (!mounted) return;
    final example = draft['example'] as Json;
    final ok = await confirmSheet(
      context,
      title: tr('Taux à partir de {0}', [monthLabel(_since)]),
      tint: _Tint.sheet(widget.table['key'] as String),
      ok: tr('Confirmer'),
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
          if (example['before'] != example['after'])
            Text(tr('Exemple : pour un brut de {0}, le net passe de {1} à {2}.', [dt(example['gross'] as int), dt(example['before'] as int), dt(example['after'] as int)])),
          if (draft['recalculates'] == true) ...[const SizedBox(height: 10), Notice(tr('Les bulletins pas encore clôturés depuis ce mois seront recalculés.'), tone: Tone.warn)],
        ],
      ),
    );
    if (!ok || !mounted) return;
    await api.put('/api/payroll/rates', {...body, 'confirmed': true});
    if (!mounted) return;
    showDone(context, tr('Taux enregistrés.'));
    Navigator.pop(context, true);
  }

  Future<void> _remove() async {
    final since = widget.row!['since'] as String;
    final ok = await confirmSheet(
      context,
      title: tr('Retirer les taux de {0}', [monthLabel(since)]),
      text: tr('Les taux d\'avant s\'appliquent de nouveau. Les bulletins pas encore clôturés depuis ce mois seront recalculés.'),
      tint: _Tint.sheet(widget.table['key'] as String),
      ok: tr('Retirer'),
      danger: true,
    );
    if (!ok || !mounted) return;
    await SessionScope.api(context).delete('/api/payroll/rates/${widget.table['key']}/$since');
    if (!mounted) return;
    showDone(context, tr('Taux retirés.'));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Date d\'effet'), style: TypeScale.label),
        const SizedBox(height: 5),
        OutlinedButton(
          onPressed: _pick,
          style: OutlinedButton.styleFrom(
            backgroundColor: Palette.current.field,
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field)),
          ),
          child: Row(
            children: [
              const Icon(Symbols.calendar_month_rounded, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(tr('1er {0}', [monthLabel(_since)]))),
              const Icon(Symbols.expand_more_rounded, size: 20),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_tax) ..._bracketFields() else _rateFields(),
        const SizedBox(height: 14),
        Field(label: tr('Origine (facultatif)'), controller: _label, hint: tr('ex. loi de finances 2028')),
        const SizedBox(height: Space.m),
        ActionButton(label: tr('Enregistrer'), icon: Symbols.check_rounded, onPressed: _save),
        if (_custom) ...[const SizedBox(height: Space.xs), ActionButton(label: tr('Retirer'), icon: Symbols.delete_rounded, secondary: true, onPressed: _remove)],
      ],
    );
  }

  Widget _rateFields() => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      for (final (i, c) in _columns.indexed) ...[
        if (i > 0) const SizedBox(width: 12),
        Expanded(
          child: Field(label: trServer(c['label'] as String), controller: _fields[c['key']], unit: c['unit'] == '%' ? '%' : tr('DT'), decimal: true),
        ),
      ],
    ],
  );

  List<Widget> _bracketFields() => [
    for (final (i, b) in _brackets.indexed)
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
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
                  : IconButton(tooltip: tr('Retirer la tranche {0}', [i + 1]), icon: const Icon(Symbols.delete_rounded), onPressed: () => setState(() => _brackets.removeAt(i).dispose())),
            ),
          ],
        ),
      ),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        // Avant la dernière tranche, qui n'a pas de plafond
        onPressed: () => setState(() => _brackets.insert(_brackets.length - 1, _Bracket())),
        icon: const Icon(Symbols.add_rounded, size: 20),
        label: Text(tr('Ajouter une tranche')),
      ),
    ),
  ];
}
