import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'payroll_campaign.dart';
import 'hr_screen.dart' show openStaffList;
import 'hr_extra_screens.dart' show capitalizeFirst;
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

  /// Calcule le bulletin de chaque salarié pour le mois choisi ; le net devient le salaire du mois.
  Future<void> _compute() async {
    final api = SessionScope.api(context);
    final res = await api.post('/api/payroll/compute', {'month': _month}) as Json;
    if (!mounted) return;
    setState(() => _loader = GlobalKey());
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
      parts.add(tr('salaire du contrat {0}', [dt((r['monthlySalary'] ?? r['salary']) as int)]));
      if (r['bulletinNet'] != null && r['salary'] != null && r['bulletinNet'] != r['salary']) parts.add(tr('retenu au dernier calcul {0}', [dt(r['salary'] as int)]));
    }
    if (r['payFrequency'] == 'week') parts.add(tr('payé chaque semaine'));
    if ((r['paid'] as int? ?? 0) > 0) parts.add(tr('déjà versé {0}', [dt(r['paid'] as int)]));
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
      appBar: PageBar(
        title: Text(tr('Préparation de la paie')),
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
          PayPeriodBar(
            month: _month,
            onChanged: (m) => setState(() {
              _month = m;
              _loader = GlobalKey();
            }),
          ),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async {
                final results = await Future.wait([
                  api.get('/api/payroll', {'month': _month}),
                  api.get('/api/payroll/campaign', {'month': _month}),
                ]);
                return {...(results[0] as Json), 'campaign': results[1]};
              },
              builder: (context, p, _) {
                final rows = (p['employees'] as List).cast<Json>();
                if (rows.isEmpty) {
                  return ScreenList(
                    children: [
                      Notice(
                        tr('Aucun salarié pour l\'instant. Touchez ici pour ouvrir la liste des salariés et faire une embauche.'),
                        tone: Tone.info,
                        icon: Symbols.person_add_rounded,
                        onTap: () async {
                          await openStaffList(context);
                          await _loader.currentState?.reload();
                        },
                      ),
                    ],
                  );
                }
                final toConfirm = p['toConfirm'] as int;
                final closed = p['closed'] == true;
                final toPay = rows.fold<int>(0, (t, r) => t + (r['dueNow'] as int? ?? 0));
                final total = rows.fold<int>(0, (t, r) => t + (r['bulletinNet'] as int? ?? r['salary'] as int? ?? 0));
                // Le salaire retenu au dernier calcul n'est plus celui du bulletin (absences, heures, augmentation…)
                final stale = closed ? 0 : rows.where((r) => r['bulletinNet'] != null && r['salary'] != null && r['bulletinNet'] != r['salary']).length;
                final paid = p['totalPaid'] as int;
                return ScreenList(
                  children: [
                    PageHeader(
                      section: true,
                      title: tr('Paie de {0}', [label]),
                      subtitle: closed ? tr('Période clôturée : les bulletins sont figés.') : tr('Préparez, calculez, contrôlez, validez, puis clôturez.'),
                    ),
                    // La campagne de paie du mois, en étapes toujours visibles
                    PayrollCampaignCard(
                      campaign: p['campaign'] as Json,
                      onCompute: _compute,
                      onClose: _close,
                      onChanged: () async => setState(() => _loader = GlobalKey()),
                      onPayslips: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PayslipsScreen(month: _month))),
                    ),
                    const SizedBox(height: Space.s),
                    const HrAlertsCard(cafeOnly: true),
                    if (!closed && toConfirm > 0) ...[
                      const SizedBox(height: Space.s),
                      Notice(tr('{0} salaire(s) pas encore calculé(s) avec le bulletin : lancez le calcul.', [toConfirm]), tone: Tone.warn, icon: Symbols.info_rounded),
                    ],
                    if (stale > 0) ...[
                      const SizedBox(height: Space.s),
                      Notice(
                        tr('{0} bulletin(s) ont changé depuis le dernier calcul (absences, heures, augmentation…). Touchez ici pour recalculer : le « Reste à payer » suivra le net du bulletin.', [
                          stale,
                        ]),
                        tone: Tone.warn,
                        icon: Symbols.refresh_rounded,
                        onTap: _compute,
                      ),
                    ],
                    const SizedBox(height: Space.m),
                    CardBox(
                      tone: BlockTone.sun,
                      child: ResponsiveGrid(
                        children: [
                          StatCard(label: tr('Net des bulletins'), value: dt(total), compact: true, note: tr('ce que touche l\'équipe pour le mois')),
                          StatCard(label: tr('Déjà versé'), value: dt(paid), compact: true, note: tr('avances, semaines, salaires')),
                          StatCard(label: tr('Reste à payer'), value: dt(toPay), compact: true, noteColor: AppColors.ok, note: toPay <= 0 ? tr('Tous les salaires sont versés') : null),
                        ],
                      ),
                    ),
                    SectionTitle(tr('Salariés de la période ({0})', [rows.length])),
                    PayTable(
                      columns: [tr('Salarié'), tr('Net du bulletin'), tr('Déjà versé'), tr('Reste à payer')],
                      rows: [
                        for (final r in rows)
                          PayTableRow(
                            title: r['name'] as String,
                            sub: _sentence(r),
                            cells: [
                              r['bulletinNet'] != null ? dt(r['bulletinNet'] as int) : (r['salary'] == null ? '—' : dt(r['salary'] as int)),
                              dt(r['paid'] as int? ?? 0),
                              r['dueNow'] == null ? '—' : ((r['dueNow'] as int) <= 0 ? tr('✓ Payé') : dt(r['dueNow'] as int)),
                            ],
                            done: r['dueNow'] != null && (r['dueNow'] as int) <= 0,
                            onTap: () => _open(r),
                          ),
                      ],
                      totals: [dt(total), dt(paid), dt(toPay)],
                    ),
                    const SizedBox(height: Space.s),
                    Text(tr('Touchez un salarié pour noter une avance ou un versement. Les versements sont notés dans les dépenses « Salaires ».'), style: TypeScale.small),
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

/// Une ligne du tableau de paie : nom, détail, montants (un par colonne après le nom).
class PayTableRow {
  const PayTableRow({required this.title, this.sub, required this.cells, this.onTap, this.done = false, this.badge});

  final String title;
  final String? sub;
  final List<String> cells;
  final VoidCallback? onTap;
  final bool done;
  final Widget? badge;
}

/// Tableau lisible : colonnes sur grand écran, carte par ligne sur téléphone ; ligne de total en bas.
class PayTable extends StatelessWidget {
  const PayTable({super.key, required this.columns, required this.rows, this.totals});

  /// Libellé de chaque colonne ; la première est celle du nom.
  final List<String> columns;
  final List<PayTableRow> rows;
  final List<String>? totals;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= 640;
      final head = TypeScale.label.copyWith(color: AppColors.muted);
      Widget money(String v, {bool bold = false, Color? color}) => Text(
        v,
        textAlign: TextAlign.right,
        style: TypeScale.plex(14, weight: bold ? FontWeight.w600 : FontWeight.w500).copyWith(color: color, fontFeatures: const [FontFeature.tabularFigures()]),
      );
      if (!wide) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: r.onTap,
                    child: Padding(
                      padding: const EdgeInsets.all(Space.m),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(r.title, style: TypeScale.plex(16, weight: FontWeight.w600)),
                              ),
                              ?r.badge,
                              if (r.onTap != null) const Icon(Symbols.chevron_right_rounded),
                            ],
                          ),
                          if (r.sub != null) Text(r.sub!, style: TypeScale.small),
                          const SizedBox(height: Space.s),
                          for (var i = 0; i < r.cells.length; i++)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  Expanded(child: Text(columns[i + 1], style: TypeScale.small)),
                                  money(r.cells[i], bold: i == r.cells.length - 1, color: i == r.cells.length - 1 && r.done ? AppColors.ok : null),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (totals != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(Space.m),
                  child: Column(
                    children: [
                      for (var i = 0; i < totals!.length; i++)
                        Row(
                          children: [
                            Expanded(child: Text(tr('Total · {0}', [columns[i + 1]]), style: TypeScale.small)),
                            money(totals![i], bold: true),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      }
      Widget line(Widget name, List<Widget> cells, {VoidCallback? onTap, Color? background}) => InkWell(
        onTap: onTap,
        child: Container(
          color: background,
          padding: const EdgeInsets.symmetric(horizontal: Space.xxs, vertical: Space.s),
          child: Row(
            children: [
              Expanded(flex: 3, child: name),
              for (final c in cells) Expanded(flex: 2, child: c),
              SizedBox(width: 28, child: onTap == null ? null : const Icon(Symbols.chevron_right_rounded, size: 20)),
            ],
          ),
        ),
      );
      return CardBox(
        rule: false,
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xxs),
        child: Column(
          children: [
            line(Text(columns.first, style: head), [for (final c in columns.skip(1)) Text(c, textAlign: TextAlign.right, style: head)]),
            for (final r in rows) ...[
              const Divider(height: 1),
              line(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(r.title, style: TypeScale.plex(15, weight: FontWeight.w600)),
                        ),
                        if (r.badge != null) ...[const SizedBox(width: 8), r.badge!],
                      ],
                    ),
                    if (r.sub != null) Text(r.sub!, style: TypeScale.small, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
                [for (var i = 0; i < r.cells.length; i++) money(r.cells[i], bold: i == r.cells.length - 1, color: i == r.cells.length - 1 && r.done ? AppColors.ok : null)],
                onTap: r.onTap,
              ),
            ],
            if (totals != null) ...[
              const Divider(height: 1),
              line(Text(tr('Total'), style: TypeScale.plex(15, weight: FontWeight.w600)), [for (final t in totals!) money(t, bold: true)], background: AppColors.surfaceAlt),
            ],
          ],
        ),
      );
    },
  );
}

/// Sélecteur de période de paie : mois précédent, mois choisi (touchez pour choisir), mois suivant.
class PayPeriodBar extends StatelessWidget {
  const PayPeriodBar({super.key, required this.month, required this.onChanged});

  final String month;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final label = monthLabel(month);
    return PeriodBar(
      children: [
        IconButton(tooltip: tr('Période précédente'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => onChanged(shiftMonth(month, -1))),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.field),
            onTap: () async {
              final picked = await pickMonth(context, month);
              if (picked != null && picked != month) onChanged(picked);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      tr('Période : {0}', [label[0].toUpperCase() + label.substring(1)]),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Symbols.calendar_month_rounded, size: 18),
                ],
              ),
            ),
          ),
        ),
        IconButton(tooltip: tr('Période suivante'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: month == currentMonth() ? null : () => onChanged(shiftMonth(month, 1))),
      ],
    );
  }
}

/// Bulletins de paie d'une période, en liste : brut, retenues, net et coût employeur de chacun, avec les totaux.
class PayslipsScreen extends StatefulWidget {
  const PayslipsScreen({super.key, this.month});

  final String? month;

  @override
  State<PayslipsScreen> createState() => _PayslipsScreenState();
}

class _PayslipsScreenState extends State<PayslipsScreen> {
  late String _month = widget.month ?? currentMonth();
  var _loader = GlobalKey<LoaderState<Json>>();
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _go(String month) => setState(() {
    _month = month;
    _loader = GlobalKey();
  });

  Future<void> _compute() async {
    await SessionScope.api(context).post('/api/payroll/compute', {'month': _month});
    if (!mounted) return;
    showDone(context, tr('Bulletins de {0} calculés.', [monthLabel(_month)]));
    setState(() => _loader = GlobalKey());
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final label = monthLabel(_month);
    return Scaffold(
      appBar: PageBar(title: Text(tr('Bulletins de paie'))),
      body: Column(
        children: [
          PayPeriodBar(month: _month, onChanged: _go),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/payroll/payslips', {'month': _month}) as Json,
              builder: (context, data, _) {
                final all = (data['payslips'] as List).cast<Json>();
                final closed = data['closed'] == true;
                final t = data['totals'] as Json;
                final q = _search.text.trim().toLowerCase();
                final shown = q.isEmpty ? all : all.where((r) => '${r['name']} ${r['role'] ?? ''}'.toLowerCase().contains(q)).toList();
                return ScreenList(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: PageHeader(section: true, title: tr('Bulletins de {0}', [label]), subtitle: tr('{0} bulletin(s)', [all.length])),
                        ),
                        Badge2(closed ? tr('Clôturée') : tr('En cours'), tone: closed ? Tone.ok : Tone.warn),
                      ],
                    ),
                    Notice(
                      closed
                          ? tr('Période clôturée : ces bulletins sont figés, ce sont ceux remis aux salariés.')
                          : tr(
                              'Période en cours : les montants sont calculés aujourd\'hui et peuvent encore changer (absences, congés, primes). Clôturez la période dans « Préparation de la paie » pour les figer.',
                            ),
                      tone: closed ? Tone.ok : Tone.info,
                      icon: closed ? Symbols.lock_rounded : Symbols.info_rounded,
                    ),
                    const SizedBox(height: Space.m),
                    if (all.isEmpty)
                      Notice(tr('Aucun salarié payé sur cette période.'), tone: Tone.info, icon: Symbols.receipt_long_rounded)
                    else ...[
                      CardBox(
                        tone: BlockTone.sun,
                        child: ResponsiveGrid(
                          children: [
                            StatCard(label: tr('Brut'), value: dt(t['gross'] as int), compact: true, note: tr('coût total employeur : {0}', [dt(t['employerCost'] as int)])),
                            StatCard(label: tr('Retenues CNSS'), value: dt(t['cnss'] as int), compact: true),
                            StatCard(label: tr('Impôt (IRPP + CSS)'), value: dt(t['tax'] as int), compact: true),
                            StatCard(label: tr('Net à payer'), value: dt(t['net'] as int), compact: true),
                          ],
                        ),
                      ),
                      const SizedBox(height: Space.m),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _search,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                hintText: tr('Chercher un salarié'),
                                prefixIcon: const Icon(Symbols.search_rounded),
                                suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: tr('Effacer'), icon: const Icon(Symbols.close_rounded), onPressed: () => setState(_search.clear)),
                              ),
                            ),
                          ),
                          if (!closed) ...[
                            const SizedBox(width: Space.s),
                            OutlinedButton.icon(onPressed: _compute, icon: const Icon(Symbols.refresh_rounded, size: 20), label: Text(tr('Recalculer'))),
                          ],
                        ],
                      ),
                      const SizedBox(height: Space.m),
                      PayTable(
                        columns: [tr('Salarié'), tr('Brut'), tr('CNSS'), tr('Impôt'), tr('Net')],
                        rows: [
                          for (final r in shown)
                            PayTableRow(
                              title: r['name'] as String,
                              sub: [
                                if (r['role'] != null) trServer(r['role'] as String),
                                if (r['contractLabel'] != null) r['contractLabel'] as String,
                                if ((r['unpaidDays'] as int) > 0) tr('{0} jour(s) non payé(s)', [r['unpaidDays']]),
                              ].join(' · '),
                              badge: r['exit'] == true ? Badge2(tr('Sortie'), tone: Tone.danger) : null,
                              cells: [dt(r['gross'] as int), dt(r['cnss'] as int), dt(r['tax'] as int), dt(r['net'] as int)],
                              onTap: () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => PayslipScreen(employeeId: r['employeeId'] as int, name: r['name'] as String, month: _month),
                                  ),
                                );
                                if (mounted && !closed) setState(() => _loader = GlobalKey());
                              },
                            ),
                        ],
                        totals: q.isEmpty ? [dt(t['gross'] as int), dt(t['cnss'] as int), dt(t['tax'] as int), dt(t['net'] as int)] : null,
                      ),
                      const SizedBox(height: Space.s),
                      Text(tr('Touchez un salarié pour ouvrir son bulletin complet et l\'imprimer.'), style: TypeScale.small),
                    ],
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
        'advance' when payment['months'] != null => tr('✓ Avance de {0} versée à {1} ({2}). Elle sera déduite sur {3} salaires.', [amount, name, how.toLowerCase(), payment['months']]),
        'advance' => tr('✓ Avance de {0} versée à {1} ({2}). Elle sera déduite de son salaire. Reste à verser : {3}.', [amount, name, how.toLowerCase(), dt(left)]),
        'week' => tr('✓ {0} versés à {1} ({2}) pour la semaine. La semaine est payée.', [amount, name, how.toLowerCase()]),
        _ => left <= 0 ? tr('✓ {0} est payé pour {1}. Il ne reste rien à verser.', [name, monthLabel(widget.month)]) : tr('✓ {0} versés à {1}. Reste à verser : {2}.', [amount, name, dt(left)]),
      },
      onUndo: () async {
        for (final p in (payment['parts'] as List?)?.cast<Json>() ?? [payment]) {
          await widget.api.delete('/api/salary-payments/${p['id']}');
        }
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
            Text(tr('{0} versés le {1} · {2}', [dt(payment['amount'] as int), date(payment['date'] as String), trServer(payment['paymentMethodLabel'] as String?)])),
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
            content: Text(tr('Ce versement de {0} du {1} sera effacé, comme s\'il n\'avait pas eu lieu.', [dt(payment['amount'] as int), date(payment['date'] as String)])),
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
              Text('$explain ${tr('Déjà versé : {0}.', [dt(paid)])}', style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: (due ?? 0) <= 0 ? AppColors.ok.withValues(alpha: .1) : Palette.current.surfaceAlt, borderRadius: BorderRadius.circular(Radii.card)),
                child: Column(
                  children: [
                    Text(due != null && due <= 0 ? tr('Tout est payé') : tr('Reste à verser'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      due == null ? '—' : dt(due),
                      style: TextStyle(fontSize: 30, fontWeight: FontWeight.w600, color: due != null && due <= 0 ? AppColors.ok : null),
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
              ActionButton(label: tr('Verser une avance'), icon: Symbols.payments_rounded, secondary: true, onPressed: () async => unawaited(_pay('advance'))),
              if (weekly && _weeks != null) ...[
                SectionTitle(tr('Les semaines')),
                RowsCard(
                  children: [
                    for (final w in _weeks!)
                      InfoRow(
                        label: tr('Du {0} au {1}', [dayMonth(w['from'] as String), dayMonth(w['end'] as String)]),
                        sub: [
                          tr('{0} jour(s) travaillé(s)', [w['workedDays']]),
                          if ((w['advanceDeducted'] as int) > 0) tr('avance déduite {0}', [dt(w['advanceDeducted'] as int)]),
                        ].join(' · '),
                        value: (w['due'] as int) > 0 ? dt(w['due'] as int) : ((w['earned'] as int) > 0 ? tr('✓ payé') : '—'),
                        valueSub: (w['due'] as int) > 0 ? tr('à payer') : null,
                        valueColor: (w['due'] as int) <= 0 && (w['earned'] as int) > 0 ? AppColors.ok : null,
                        onTap: (w['due'] as int) > 0 ? () => _pay('week', week: w) : null,
                      ),
                  ],
                ),
              ],
              SectionTitle(tr('Versements effectués')),
              RowsCard(
                empty: tr('Aucun versement ce mois-ci.'),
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
                      decoration: InputDecoration(labelText: tr('Motif (heures supplémentaires, absence, prime…)')),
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

  /// Avance retirée en une fois (1) ou étalée sur plusieurs salaires (2 à 6)
  int _months = 1;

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
        if (widget.kind == 'advance' && _months > 1) 'months': _months,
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
            if ((widget.week!['advanceDeducted'] as int) > 0) Text(tr('Avance déjà versée, déduite : {0}', [dt(widget.week!['advanceDeducted'] as int)]), style: TypeScale.small),
            const SizedBox(height: 8),
            Text(
              dt(_max ?? 0),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600),
            ),
          ] else ...[
            MoneyField(controller: _amount, label: tr('Montant')),
            if (widget.kind == 'advance') ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final v in [20, 50, 100]) ActionChip(label: Text('$v'), onPressed: () => setState(() => _amount.text = '$v')),
                ],
              ),
              if (_max != null && _months == 1)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(tr('Maximum : {0} (salaire déjà acquis).', [dt(_max)]), style: TypeScale.small),
                ),
              const SizedBox(height: 10),
              Text(tr('Retirée du salaire'), style: TypeScale.small),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  for (final m in const [1, 2, 3, 4, 6])
                    ChoiceChip(label: Text(m == 1 ? tr('en une fois') : tr('sur {0} mois', [m])), selected: _months == m, onSelected: (_) => setState(() => _months = m)),
                ],
              ),
              if (_months > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    tr('L\'avance est versée aujourd\'hui, puis déduite en {0} parts égales sur les salaires de {1} et des mois suivants.', [_months, monthLabel(widget.month)]),
                    style: TypeScale.small,
                  ),
                ),
            ],
          ],
          const SizedBox(height: 14),
          Text(tr('Mode de versement'), style: TypeScale.small),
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
      appBar: PageBar(title: Text(tr('Historique de paie'))),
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
                    label: capitalizeFirst(trServer(m['label'] as String)),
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

/// Choisir un mois de paie : l'année, puis le mois (sans [last], les mois à venir ne sont pas proposés).
Future<String?> pickMonth(BuildContext context, String current, {String? title, String? first, String? last}) {
  var year = int.parse(current.substring(0, 4));
  final now = last ?? currentMonth();
  final maxYear = int.parse(now.substring(0, 4));
  const names = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title ?? tr('Mois de paie')),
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
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18),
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
                        final future = value.compareTo(now) > 0 || (first != null && value.compareTo(first) < 0);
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
            Text(tr('Paie de {0} calculée', [trServer(result['monthLabel'] as String?)]), style: AppText.h2),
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
