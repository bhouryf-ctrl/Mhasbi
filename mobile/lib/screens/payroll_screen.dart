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

  /// Une phrase simple par personne : comment elle est payée et ce qu'elle a déjà reçu.
  static String _sentence(Json r) {
    final parts = <String>[];
    if (r['salary'] == null && r['dailyRate'] == null) return tr('Salaire à indiquer dans sa fiche (Mon équipe)');
    if (r['dailyRate'] != null) {
      parts.add(tr('{0} jour(s) × {1}', [r['workedDays'] ?? 0, dt(r['dailyRate'] as int)]));
    } else {
      parts.add(tr('salaire {0}', [dt(r['salary'] as int)]));
    }
    if (r['payFrequency'] == 'week') parts.add(tr('payé chaque semaine'));
    if ((r['paid'] as int? ?? 0) > 0) parts.add(tr('déjà donné {0}', [dt(r['paid'] as int)]));
    return parts.join(' · ');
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
                final toPay = rows.fold<int>(0, (t, r) => t + (r['dueNow'] as int? ?? 0));
                return ScreenList(
                  children: [
                    StatCard(label: tr('À payer en tout'), value: dt(toPay), note: tr('déjà donné ce mois : {0}', [dt(p['totalPaid'] as int)])),
                    SectionTitle(tr('Touchez une personne pour la payer')),
                    RowsCard(
                      children: [
                        for (final r in rows)
                          InfoRow(
                            label: [r['name'] as String, if ((r['role'] as String?)?.isNotEmpty ?? false) r['role'] as String].join(' · '),
                            sub: _sentence(r),
                            value: r['dueNow'] == null ? '—' : ((r['dueNow'] as int) <= 0 ? tr('✓ Payé') : dt(r['dueNow'] as int)),
                            valueSub: r['dueNow'] == null || (r['dueNow'] as int) <= 0 ? null : tr('à payer'),
                            valueColor: r['dueNow'] != null && (r['dueNow'] as int) <= 0 ? AppColors.ok : null,
                            onTap: () => _open(r),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: ExpansionTile(
                        leading: const Icon(Symbols.calculate_rounded),
                        title: Text(tr('Pour le comptable')),
                        subtitle: Text(tr('Bulletins de paie, CNSS, impôt, fin du mois'), style: TypeScale.small),
                        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        children: [
                          if (closed)
                            Notice(tr('Paie de {0} clôturée : les bulletins sont figés. Une correction se fait sur le mois suivant.', [label]), tone: Tone.ok, icon: Symbols.lock_rounded)
                          else ...[
                            if (toConfirm > 0)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(tr('{0} salaire(s) pas encore vérifié(s) par le comptable.', [toConfirm]), style: TypeScale.small),
                              ),
                            ActionButton(label: tr('Calculer les bulletins de {0}', [label]), icon: Symbols.calculate_rounded, secondary: true, onPressed: _compute),
                            const SizedBox(height: 6),
                            Text(tr('Calcule la CNSS et l\'impôt de chacun. Le montant à payer peut alors changer un peu.'), style: TypeScale.small),
                            if (_month.compareTo(currentMonth()) <= 0)
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton.icon(onPressed: _close, icon: const Icon(Symbols.lock_rounded, size: 18), label: Text(tr('Clôturer le mois (figer les bulletins)'))),
                              ),
                          ],
                          const SizedBox(height: 6),
                          Text(tr('L\'argent donné (avances, semaines, salaires) est noté dans les dépenses « Salaires ».'), style: TypeScale.small),
                        ],
                      ),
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

  /// Payé chaque semaine : les semaines du mois (jours, gagné, donné, reste)
  List<Json>? _weeks;

  @override
  void initState() {
    super.initState();
    unawaited(_loadWeeks());
  }

  Future<void> _loadWeeks() async {
    if (_row['payFrequency'] != 'week') return;
    try {
      final w = await widget.api.get('/api/payroll/${_row['employeeId']}/weeks', {'month': widget.month}) as Json;
      if (mounted) setState(() => _weeks = (w['weeks'] as List).cast<Json>());
    } catch (_) {}
  }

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
    await _loadWeeks();
  }

  Future<void> _saveSalary() async {
    final salary = parseDt(_salary.text) ?? (throw ApiException(0, [tr('Salaire du mois : montant illisible.')]));
    final row = await widget.api.put('/api/payroll/${_row['employeeId']}', {'month': widget.month, 'salary': salary, 'note': _note.text.trim()}) as Json;
    setState(() => (_row = row, _changed = true));
    if (mounted) showDone(context, tr('Salaire du mois enregistré.'));
  }

  Future<void> _pay(String kind, {Json? week}) async {
    final payment = await showDialog<Json>(
      context: context,
      builder: (_) => _PaymentDialog(row: _row, month: widget.month, kind: kind, week: week, api: widget.api),
    );
    if (payment == null) return;
    await _reload();
    if (!mounted) return;
    final name = _row['name'];
    final left = _row['dueNow'] as int? ?? 0;
    final amount = dt(payment['amount'] as int);
    final how = paymentMethods[payment['paymentMethod']] ?? '';
    showDone(
      context,
      switch (kind) {
        'advance' => tr('✓ Avance de {0} donnée à {1} ({2}). Elle sera retirée de son salaire. Il lui reste {3} à toucher.', [amount, name, how.toLowerCase(), dt(left)]),
        'week' => tr('✓ {0} donnés à {1} ({2}) pour la semaine. La semaine est payée.', [amount, name, how.toLowerCase()]),
        _ => left <= 0 ? tr('✓ {0} est payé pour {1}. Il ne reste rien à lui donner.', [name, monthLabel(widget.month)]) : tr('✓ {0} donnés à {1}. Il reste {2}.', [amount, name, dt(left)]),
      },
      onUndo: () async {
        await widget.api.delete('/api/salary-payments/${payment['id']}');
        await _reload();
      },
    );
  }

  /// Toucher un paiement : ses détails, et un bouton rouge à part pour le supprimer.
  Future<void> _details(Json payment) async {
    final remove = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(trServer(payment['kindLabel'] as String?), style: AppText.h2),
            const SizedBox(height: 8),
            Text(tr('{0} donnés le {1} · {2}', [dt(payment['amount'] as int), date(payment['date'] as String), trServer(payment['paymentMethodLabel'] as String?)])),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Palette.current.danger),
              icon: const Icon(Symbols.delete_rounded),
              label: Text(tr('Supprimer ce paiement')),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (remove == true) await _cancel(payment);
  }

  Future<void> _cancel(Json payment) async {
    final ok =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('Vous êtes sûr ?')),
            content: Text(tr('Ce paiement de {0} du {1} sera effacé, comme si l\'argent n\'avait pas été donné.', [dt(payment['amount'] as int), date(payment['date'] as String)])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Non, garder'))),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Palette.current.danger),
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr('Oui, supprimer')),
              ),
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
    final due = _row['dueNow'] as int?;
    final paid = _row['paid'] as int? ?? 0;
    final weekly = _row['payFrequency'] == 'week';
    final nextWeek = _weeks?.where((w) => (w['due'] as int) > 0).firstOrNull;
    final explain = _row['dailyRate'] != null
        ? tr('{0} a travaillé {1} jour(s) × {2} ce mois-ci.', [_row['name'], _row['workedDays'] ?? 0, dt(_row['dailyRate'] as int)])
        : _row['salary'] == null
        ? tr('Pas de salaire sur sa fiche : indiquez-le dans « Mon équipe ».')
        : tr('Salaire du mois : {0}.', [dt(_row['salary'] as int)]);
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
              const SizedBox(height: 6),
              Text('$explain ${tr('Déjà donné : {0}.', [dt(paid)])}', style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: (due ?? 0) <= 0 ? AppColors.ok.withValues(alpha: .1) : Palette.current.surfaceAlt, borderRadius: BorderRadius.circular(12)),
                child: Column(
                  children: [
                    Text(due != null && due <= 0 ? tr('Tout est payé') : tr('Il reste à lui donner'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      due == null ? '—' : dt(due),
                      style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: due != null && due <= 0 ? AppColors.ok : null),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (weekly && nextWeek != null)
                ActionButton(
                  label: tr('Payer la semaine du {0} ({1})', [dayMonth(nextWeek['from'] as String), dt(nextWeek['due'] as int)]),
                  icon: Symbols.check_rounded,
                  onPressed: () async => unawaited(_pay('week', week: nextWeek)),
                )
              else if (!weekly && due != null && due > 0)
                ActionButton(
                  label: _row['dailyRate'] != null ? tr('Payer les jours travaillés ({0})', [dt(due)]) : tr('Payer le reste du mois ({0})', [dt(due)]),
                  icon: Symbols.check_rounded,
                  onPressed: () async => unawaited(_pay('balance')),
                ),
              const SizedBox(height: 10),
              ActionButton(label: tr('Donner une avance'), icon: Symbols.payments_rounded, secondary: true, onPressed: () async => unawaited(_pay('advance'))),
              if (weekly && _weeks != null) ...[
                SectionTitle(tr('Les semaines')),
                RowsCard(
                  children: [
                    for (final w in _weeks!)
                      InfoRow(
                        label: tr('Du {0} au {1}', [dayMonth(w['from'] as String), dayMonth(w['end'] as String)]),
                        sub: [
                          tr('{0} jour(s) travaillé(s)', [w['workedDays']]),
                          if ((w['advanceDeducted'] as int) > 0) tr('avance retirée {0}', [dt(w['advanceDeducted'] as int)]),
                        ].join(' · '),
                        value: (w['due'] as int) > 0 ? dt(w['due'] as int) : ((w['earned'] as int) > 0 ? tr('✓ payé') : '—'),
                        valueSub: (w['due'] as int) > 0 ? tr('à payer') : null,
                        valueColor: (w['due'] as int) <= 0 && (w['earned'] as int) > 0 ? AppColors.ok : null,
                        onTap: (w['due'] as int) > 0 ? () => _pay('week', week: w) : null,
                      ),
                  ],
                ),
              ],
              SectionTitle(tr('Argent déjà donné')),
              RowsCard(
                empty: tr('Rien de donné pour l\'instant ce mois-ci.'),
                children: [
                  for (final p in payments)
                    InfoRow(
                      label: '${trServer(p['kindLabel'] as String?)} · ${date(p['date'] as String)}',
                      sub: trServer(p['paymentMethodLabel'] as String?),
                      value: dt(p['amount'] as int),
                      onTap: () => _details(p),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Card(
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  title: Text(tr('Détails')),
                  subtitle: Text(tr('Changer le montant du mois, absences, bulletin de paie, historique'), style: TypeScale.small),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  children: [
                    if ((_row['absences'] as int? ?? 0) > 0 || (_row['lates'] as int? ?? 0) > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Notice(tr('{0} absence(s) et {1} retard(s) ce mois-ci.', [_row['absences'] ?? 0, _row['lates'] ?? 0]), tone: Tone.warn, icon: Symbols.event_busy_rounded),
                      ),
                    if (_row['dailyRate'] == null && (_row['absences'] as int? ?? 0) > 0 && _row['payslipNet'] != null)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          icon: const Icon(Symbols.remove_circle_rounded),
                          label: Text(tr('Retirer les jours d\'absence ({0})', [dt(_row['payslipNet'] as int)])),
                          onPressed: () => setState(() {
                            _salary.text = decimal((_row['payslipNet'] as int) / 1000, digits: 3);
                            _note.text = tr('Absences : {0} jour(s)', [_row['absences']]);
                          }),
                        ),
                      ),
                    MoneyField(controller: _salary, label: tr('Montant du mois')),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _note,
                      decoration: InputDecoration(labelText: tr('Pourquoi (heures en plus, absence, prime…)')),
                    ),
                    const SizedBox(height: 10),
                    ActionButton(label: tr('Changer le montant du mois'), secondary: true, onPressed: _saveSalary),
                    const SizedBox(height: 4),
                    TextButton.icon(
                      icon: const Icon(Symbols.request_page_rounded, size: 20),
                      label: Text(tr('Bulletin de paie')),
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
                      label: Text(tr('Les 12 derniers mois')),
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
            ],
          ),
        ),
      ),
    );
  }
}

/// Donner de l'argent : montant déjà rempli, espèces par défaut, date du jour ; un seul appui sur « Valider ».
class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.row, required this.month, required this.kind, required this.api, this.week});

  final Json row;
  final String month;
  final String kind;
  final Json? week;
  final Api api;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late final int? _max = widget.kind == 'week' ? widget.week!['due'] as int : widget.row['dueNow'] as int?;
  late final _amount = TextEditingController(text: widget.kind != 'advance' && _max != null ? decimal(_max / 1000, digits: 3) : '');
  String _date = isoDate(DateTime.now());
  String _method = 'cash';
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final amount = widget.kind == 'week' ? null : parseDt(_amount.text) ?? (throw ApiException(0, [tr('Montant illisible.')]));
      final payment = await widget.api.post('/api/salary-payments', {
        'employeeId': widget.row['employeeId'],
        'kind': widget.kind,
        'month': widget.month,
        'amount': ?amount,
        if (widget.week != null) 'weekStart': widget.week!['start'],
        'date': _date,
        'paymentMethod': _method,
      }) as Json;
      if (mounted) Navigator.pop(context, payment);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(switch (widget.kind) {
      'advance' => tr('Avance à {0}', [widget.row['name']]),
      'week' => tr('Semaine de {0}', [widget.row['name']]),
      _ => tr('Payer {0}', [widget.row['name']]),
    }),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.kind == 'week') ...[
            Text(tr('Du {0} au {1} : {2} jour(s) travaillé(s).', [dayMonth(widget.week!['from'] as String), dayMonth(widget.week!['end'] as String), widget.week!['workedDays']])),
            if ((widget.week!['advanceDeducted'] as int) > 0) Text(tr('Avance déjà donnée, retirée : {0}', [dt(widget.week!['advanceDeducted'] as int)]), style: TypeScale.small),
            const SizedBox(height: 8),
            Text(
              dt(_max ?? 0),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
            ),
          ] else ...[
            MoneyField(controller: _amount, label: tr('Combien ?')),
            if (widget.kind == 'advance') ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final v in [20, 50, 100]) ActionChip(label: Text('$v'), onPressed: () => setState(() => _amount.text = '$v')),
                ],
              ),
              if (_max != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(tr('Au plus {0} (ce qu\'il a déjà gagné).', [dt(_max)]), style: TypeScale.small),
                ),
            ],
          ],
          const SizedBox(height: 14),
          Text(tr('Donné en'), style: TypeScale.small),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [for (final m in paymentMethods.entries) ChoiceChip(label: Text(m.value), selected: _method == m.key, onSelected: (_) => setState(() => _method = m.key))],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              icon: const Icon(Symbols.calendar_today_rounded, size: 18),
              label: Text(_date == isoDate(DateTime.now()) ? tr('Aujourd\'hui (changer)') : date(_date)),
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: DateTime.parse(_date), firstDate: DateTime(2020), lastDate: DateTime.now());
                if (d != null) setState(() => _date = isoDate(d));
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Retour'))),
      FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Valider'))),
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

/// « 8 déc. » à partir de AAAA-MM-JJ
String dayMonth(String iso) {
  final d = DateTime.parse(iso);
  const months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
  return '${d.day} ${tr(months[d.month - 1])}';
}
