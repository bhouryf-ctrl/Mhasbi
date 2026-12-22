import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'planning_screen.dart';
import 'staff_screen.dart';

/// Paie du mois : salaire de chacun (à confirmer chaque mois), avances, solde et reste à payer.
class PayrollScreen extends StatefulWidget {
  const PayrollScreen({super.key});

  @override
  State<PayrollScreen> createState() => _PayrollScreenState();
}

class _PayrollScreenState extends State<PayrollScreen> {
  String _month = currentMonth();
  var _loader = GlobalKey<LoaderState<Json>>();

  void _shift(int delta) => setState(() {
    _month = shiftMonth(_month, delta);
    _loader = GlobalKey();
  });

  Future<void> _pickMonth() async {
    final picked = await pickMonth(context, _month);
    if (picked == null || picked == _month) return;
    setState(() {
      _month = picked;
      _loader = GlobalKey();
    });
  }

  /// Calcule le bulletin de chaque salarié pour le mois choisi ; le net devient le salaire du mois.
  Future<void> _compute() async {
    final api = SessionScope.api(context);
    final res = await api.post('/api/payroll/compute', {'month': _month}) as Json;
    if (!mounted) return;
    await _loader.currentState?.reload();
    if (!mounted) return;
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => _ComputeResult(result: res, month: _month),
      ),
    );
  }

  /// Clôture du mois : les bulletins sont figés et ne changent plus.
  Future<void> _close() async {
    final label = monthLabel(_month);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Clôturer la paie de {0} ?', [label])),
        content: Text(
          tr(
            'Les bulletins du mois sont figés tels quels : c\'est la preuve en cas de contrôle ou de litige. Ensuite, plus rien ne change pour ce mois ; une correction se fait sur le mois suivant. Calculez la paie et vérifiez les bulletins avant.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Clôturer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final res = await SessionScope.api(context).post('/api/payroll/close', {'month': _month}) as Json;
    if (!mounted) return;
    showDone(context, tr('Paie de {0} clôturée : {1} bulletin(s) figé(s).', [label, (res['closed'] as List).length]));
    setState(() => _loader = GlobalKey());
  }

  Future<void> _open(Json row) async {
    final api = SessionScope.api(context);
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EmployeePay(row: row, month: _month, api: api),
    );
    if (changed == true) await _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final label = monthLabel(_month);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Paie')),
        actions: [
          IconButton(
            tooltip: tr('Mon équipe (salaires convenus)'),
            icon: const Icon(Symbols.groups_rounded),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamScreen()));
              await _loader.currentState?.reload();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Mois précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => _shift(-1)),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _pickMonth,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            label[0].toUpperCase() + label.substring(1),
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Symbols.calendar_month_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(tooltip: tr('Mois suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: _month == currentMonth() ? null : () => _shift(1)),
            ],
          ),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/payroll', {'month': _month}) as Json,
              builder: (context, p, _) {
                final rows = (p['employees'] as List).cast<Json>();
                if (rows.isEmpty) {
                  return ScreenList(
                    children: [Notice(tr('Ajoutez votre équipe et le salaire convenu de chacun (bouton en haut à droite).'), tone: Tone.info, icon: Symbols.groups_rounded)],
                  );
                }
                final toConfirm = p['toConfirm'] as int;
                final closed = p['closed'] == true;
                return ScreenList(
                  children: [
                    if (closed)
                      Notice(tr('Paie de {0} clôturée : les bulletins sont figés. Une correction se fait sur le mois suivant.', [label]), tone: Tone.ok, icon: Symbols.lock_rounded)
                    else ...[
                      ActionButton(label: tr('Calculer la paie de {0}', [label]), icon: Symbols.calculate_rounded, onPressed: _compute),
                      if (_month.compareTo(currentMonth()) <= 0)
                        Align(
                          child: TextButton.icon(onPressed: _close, icon: const Icon(Symbols.lock_rounded, size: 18), label: Text(tr('Clôturer le mois (figer les bulletins)'))),
                        ),
                    ],
                    Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 10),
                      child: Text(
                        tr('Mhasbi calcule le bulletin de chacun (jours non payés, CNSS, IRPP, CSS) et met le net comme salaire du mois. Touchez le mois pour en choisir un autre.'),
                        style: TypeScale.small,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: StatCard(label: tr('Salaires du mois'), value: dt(p['totalSalary'] as int), note: tr('{0} personne{1}', [rows.length, rows.length > 1 ? 's' : '']), compact: true),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: StatCard(label: tr('Reste à payer'), value: dt(p['totalRemaining'] as int), note: tr('déjà versé {0}', [dt(p['totalPaid'] as int)]), compact: true),
                        ),
                      ],
                    ),
                    if (toConfirm > 0) ...[
                      const SizedBox(height: 10),
                      Notice(tr('{0} salaire{1} à confirmer pour ce mois : touchez une personne pour vérifier son salaire.', [toConfirm, toConfirm > 1 ? 's' : '']), icon: Symbols.edit_note_rounded),
                    ],
                    SectionTitle(tr('Équipe')),
                    RowsCard(
                      children: [
                        for (final r in rows)
                          InfoRow(
                            label: r['name'] as String,
                            sub: [
                              if (r['salary'] == null)
                                tr('salaire à renseigner')
                              else
                                (r['confirmed'] == true ? tr('salaire {0}', [dt(r['salary'] as int)]) : tr('à confirmer : {0}', [dt(r['salary'] as int)])),
                              if ((r['advances'] as int) > 0) tr('avances {0}', [dt(r['advances'] as int)]),
                              if ((r['plannedMinutes'] as int) > 0) tr('{0} au planning', [hours(r['plannedMinutes'] as int)]),
                              if ((r['absences'] as int? ?? 0) > 0) tr('{0} absence(s)', [r['absences']]),
                              if ((r['lates'] as int? ?? 0) > 0) tr('{0} retard(s)', [r['lates']]),
                            ].join(' · '),
                            value: r['remaining'] == null ? '—' : dt(r['remaining'] as int),
                            valueSub: r['remaining'] == null ? null : ((r['remaining'] as int) <= 0 ? tr('payé') : tr('reste à payer')),
                            valueColor: r['remaining'] != null && (r['remaining'] as int) <= 0 ? AppColors.ok : null,
                            onTap: () => _open(r),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr('Les avances et les salaires versés sont enregistrés dans les charges (catégorie Salaires) et sortent de la caisse ou de la banque à leur date.'),
                      style: TextStyle(color: AppColors.muted, fontSize: 12),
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

/// Fiche de paie d'une personne pour le mois : salaire, versements, avance, solde.
class _EmployeePay extends StatefulWidget {
  const _EmployeePay({required this.row, required this.month, required this.api});

  final Json row;
  final String month;
  final Api api;

  @override
  State<_EmployeePay> createState() => _EmployeePayState();
}

class _EmployeePayState extends State<_EmployeePay> {
  late Json _row = widget.row;
  late final _salary = TextEditingController(text: _row['salary'] == null ? '' : decimal((_row['salary'] as int) / 1000, digits: 3));
  late final _note = TextEditingController(text: _row['note'] as String?);
  bool _changed = false;

  @override
  void dispose() {
    _salary.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final p = await widget.api.get('/api/payroll', {'month': widget.month}) as Json;
    final row = (p['employees'] as List).cast<Json>().firstWhere((r) => r['employeeId'] == _row['employeeId']);
    setState(() => (_row = row, _changed = true));
  }

  Future<void> _saveSalary() async {
    final salary = parseDt(_salary.text) ?? (throw ApiException(0, [tr('Salaire du mois : montant illisible.')]));
    final row = await widget.api.put('/api/payroll/${_row['employeeId']}', {'month': widget.month, 'salary': salary, 'note': _note.text.trim()}) as Json;
    setState(() => (_row = row, _changed = true));
    if (mounted) showDone(context, tr('Salaire du mois enregistré.'));
  }

  Future<void> _pay(String kind) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _PaymentDialog(row: _row, month: widget.month, kind: kind, api: widget.api),
    );
    if (done == true) await _reload();
  }

  Future<void> _cancel(Json payment) async {
    final ok =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('Annuler {0} ?', [payment['kindLabel'].toString().toLowerCase() == 'avance' ? tr('cette avance') : tr('ce versement')])),
            content: Text(tr('{0} du {1}. La charge correspondante sera supprimée.', [dt(payment['amount'] as int), date(payment['date'] as String)])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Garder'))),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Annuler le versement'))),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    try {
      await widget.api.delete('/api/salary-payments/${payment['id']}');
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final payments = (_row['payments'] as List).cast<Json>();
    final remaining = _row['remaining'] as int?;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${_row['name']} · ${monthLabel(widget.month)}', style: AppText.h2),
              const SizedBox(height: 4),
              Text(
                _row['dailyRate'] != null
                    ? tr('Payé à la journée : {0} / jour × {1} jour(s) travaillé(s) au planning ce mois-ci.', [dt(_row['dailyRate'] as int), _row['workedDays'] ?? 0])
                    : _row['monthlySalary'] == null
                    ? tr('Pas de salaire convenu sur sa fiche.')
                    : tr('Salaire convenu : {0}', [dt(_row['monthlySalary'] as int)]),
                style: TextStyle(color: AppColors.muted),
              ),
              if (_row['dailyRate'] == null && ((_row['absences'] as int? ?? 0) > 0 || (_row['lates'] as int? ?? 0) > 0)) ...[
                const SizedBox(height: 10),
                Notice(
                  [
                    tr('Feuille de présence : {0} absence(s), {1} retard(s) ce mois-ci.', [_row['absences'] ?? 0, _row['lates'] ?? 0]),
                    if (_row['payslipNet'] != null) tr('Net du bulletin, absences retenues : {0} (un jour = salaire brut / 26, comme sur le bulletin).', [dt(_row['payslipNet'] as int)]),
                  ].join(' '),
                  tone: Tone.warn,
                  icon: Symbols.event_busy_rounded,
                ),
                if (_row['payslipNet'] != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      icon: const Icon(Symbols.remove_circle_rounded),
                      label: Text(tr('Appliquer la retenue')),
                      onPressed: () => setState(() {
                        _salary.text = decimal((_row['payslipNet'] as int) / 1000, digits: 3);
                        _note.text = tr('Absences : {0} jour(s)', [_row['absences']]);
                      }),
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              MoneyField(controller: _salary, label: tr('Salaire du mois'), highlight: _row['confirmed'] != true),
              const SizedBox(height: 8),
              TextField(
                controller: _note,
                decoration: InputDecoration(labelText: tr('Motif (heures en plus, absence, prime…)')),
              ),
              const SizedBox(height: 10),
              ActionButton(label: _row['confirmed'] == true ? tr('Modifier le salaire du mois') : tr('Confirmer le salaire du mois'), secondary: _row['confirmed'] == true, onPressed: _saveSalary),
              SectionTitle(tr('Versements du mois')),
              RowsCard(
                empty: tr('Aucun versement ce mois-ci.'),
                children: [
                  for (final p in payments)
                    InfoRow(
                      label: '${trServer(p['kindLabel'] as String?)} · ${date(p['date'] as String)}',
                      sub: trServer(p['paymentMethodLabel'] as String?),
                      value: dt(p['amount'] as int),
                      onTap: () => _cancel(p),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(tr('Reste à payer'), style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  Text(remaining == null ? '—' : dt(remaining), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: ActionButton(label: tr('Avance'), icon: Symbols.payments_rounded, secondary: true, onPressed: () async => unawaited(_pay('advance'))),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ActionButton(label: tr('Payer le solde'), icon: Symbols.check_rounded, onPressed: remaining == null || remaining <= 0 ? null : () async => unawaited(_pay('balance'))),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                icon: const Icon(Symbols.request_page_rounded, size: 20),
                label: Text(tr('Bulletin de paie (CNSS, impôt, congés, maladie)')),
                onPressed: _row['monthlySalary'] == null
                    ? null
                    : () async {
                        final changed = await Navigator.push<bool>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PayslipScreen(employeeId: _row['employeeId'] as int, name: _row['name'] as String, month: widget.month),
                          ),
                        );
                        if (changed == true) {
                          await _reload();
                          _salary.text = _row['salary'] == null ? '' : decimal((_row['salary'] as int) / 1000, digits: 3);
                        }
                      },
              ),
              TextButton.icon(
                icon: const Icon(Symbols.history_rounded, size: 20),
                label: Text(tr('Historique des 12 derniers mois')),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PayHistoryScreen(employeeId: _row['employeeId'] as int, month: widget.month),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.row, required this.month, required this.kind, required this.api});

  final Json row;
  final String month;
  final String kind;
  final Api api;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late final _amount = TextEditingController(text: widget.kind == 'balance' && widget.row['remaining'] != null ? decimal((widget.row['remaining'] as int) / 1000, digits: 3) : '');
  String _date = isoDate(DateTime.now());
  late String _method = widget.kind == 'advance' ? 'cash' : 'transfer';
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final amount = parseDt(_amount.text) ?? (throw ApiException(0, [tr('Montant illisible.')]));
      await widget.api.post('/api/salary-payments', {'employeeId': widget.row['employeeId'], 'kind': widget.kind, 'month': widget.month, 'amount': amount, 'date': _date, 'paymentMethod': _method});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.kind == 'advance' ? tr('Avance à {0}', [widget.row['name']]) : tr('Solde de {0}', [widget.row['name']])),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoneyField(controller: _amount, label: tr('Montant')),
          const SizedBox(height: 12),
          DateField(label: tr('Date du versement'), value: _date, onChanged: (v) => setState(() => _date = v ?? _date)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _method,
            decoration: InputDecoration(labelText: tr('Payé par')),
            items: [for (final m in paymentMethods.entries) DropdownMenuItem(value: m.key, child: Text(m.value))],
            onChanged: (v) => setState(() => _method = v ?? _method),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
      FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Enregistrer'))),
    ],
  );
}

/// Historique de paie d'une personne, mois par mois.
class PayHistoryScreen extends StatelessWidget {
  const PayHistoryScreen({super.key, required this.employeeId, required this.month});

  final int employeeId;
  final String month;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Historique de paie'))),
      body: Loader<Json>(
        load: () async => await api.get('/api/employees/$employeeId/payroll', {'month': month}) as Json,
        builder: (context, h, _) => ScreenList(
          children: [
            Text(h['employee'] as String, style: AppText.h2),
            const SizedBox(height: 12),
            RowsCard(
              empty: tr('Aucune paie enregistrée.'),
              children: [
                for (final m in (h['months'] as List).cast<Json>())
                  InfoRow(
                    label: (m['label'] as String)[0].toUpperCase() + (m['label'] as String).substring(1),
                    sub: [
                      tr('salaire {0}', [dt(m['salary'] as int?)]),
                      if ((m['advances'] as int) > 0) tr('avances {0}', [dt(m['advances'] as int)]),
                      if (m['note'] != null) m['note'] as String,
                    ].join(' · '),
                    value: dt(m['paid'] as int),
                    valueSub: m['remaining'] == null ? null : ((m['remaining'] as int) <= 0 ? tr('payé') : tr('reste {0}', [dt(m['remaining'] as int)])),
                    valueColor: m['remaining'] != null && (m['remaining'] as int) > 0 ? AppColors.warn : null,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Choisir un mois de paie : l'année, puis le mois (les mois à venir ne sont pas proposés).
Future<String?> pickMonth(BuildContext context, String current) {
  var year = int.parse(current.substring(0, 4));
  final now = currentMonth();
  final maxYear = int.parse(now.substring(0, 4));
  const names = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(tr('Mois de paie')),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton(tooltip: tr('Année précédente'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => setState(() => year--)),
                  Expanded(
                    child: Text(
                      '$year',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                    ),
                  ),
                  IconButton(tooltip: tr('Année suivante'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: year >= maxYear ? null : () => setState(() => year++)),
                ],
              ),
              const SizedBox(height: 8),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                childAspectRatio: 2.2,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (var m = 1; m <= 12; m++)
                    Builder(
                      builder: (context) {
                        final value = '$year-${m.toString().padLeft(2, '0')}';
                        final future = value.compareTo(now) > 0;
                        final selected = value == current;
                        return selected
                            ? FilledButton(onPressed: () => Navigator.pop(context, value), child: Text(tr(names[m - 1])))
                            : OutlinedButton(onPressed: future ? null : () => Navigator.pop(context, value), child: Text(tr(names[m - 1])));
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler')))],
      ),
    ),
  );
}

/// Résultat du calcul de la paie : net de chacun, et ceux dont le salaire manque.
class _ComputeResult extends StatelessWidget {
  const _ComputeResult({required this.result, required this.month});

  final Json result;
  final String month;

  @override
  Widget build(BuildContext context) {
    final rows = (result['employees'] as List).cast<Json>();
    final missing = (result['missing'] as List).cast<Json>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Paie de {0} calculée', [result['monthLabel']]), style: AppText.h2),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: StatCard(label: tr('Nets à payer'), value: dt(result['totalNet'] as int), compact: true),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: StatCard(label: tr('Coût employeur'), value: dt(result['totalEmployerCost'] as int), compact: true),
                ),
              ],
            ),
            if (rows.isNotEmpty) ...[
              SectionTitle(tr('Bulletins')),
              RowsCard(
                children: [
                  for (final r in rows)
                    InfoRow(
                      label: r['name'] as String,
                      sub: [
                        tr('brut {0}', [dt(r['gross'] as int)]),
                        if ((r['unpaidDays'] as int) > 0) tr('{0} j non payé(s)', [r['unpaidDays']]),
                        if (r['saved'] != true) tr('déjà versé {0} : salaire non changé', [dt(r['paid'] as int)]),
                      ].join(' · '),
                      value: dt(r['net'] as int),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PayslipScreen(employeeId: r['employeeId'] as int, name: r['name'] as String, month: month),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(tr('Touchez une personne pour voir, imprimer ou partager son bulletin.'), style: TypeScale.small),
            ],
            if (missing.isNotEmpty) ...[
              const SizedBox(height: 10),
              Notice(tr('Salaire convenu à renseigner (bouton Équipe en haut) pour : {0}.', [missing.map((m) => m['name']).join(', ')]), icon: Symbols.edit_note_rounded),
            ],
          ],
        ),
      ),
    );
  }
}
