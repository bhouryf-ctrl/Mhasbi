import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'planning_screen.dart';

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
      appBar: AppBar(title: const Text('Paie'), actions: [
        IconButton(
          tooltip: 'Mon équipe (salaires convenus)',
          icon: const Icon(Icons.groups_outlined),
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamScreen()));
            await _loader.currentState?.reload();
          },
        ),
      ]),
      body: Column(children: [
        Material(
          color: AppColors.card,
          child: Row(children: [
            IconButton(tooltip: 'Mois précédent', icon: const Icon(Icons.chevron_left), onPressed: () => _shift(-1)),
            Expanded(child: Text(label[0].toUpperCase() + label.substring(1), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16))),
            IconButton(tooltip: 'Mois suivant', icon: const Icon(Icons.chevron_right), onPressed: _month == currentMonth() ? null : () => _shift(1)),
          ]),
        ),
        const Divider(),
        Expanded(
          child: Loader<Json>(
            key: _loader,
            load: () async => await api.get('/api/payroll', {'month': _month}) as Json,
            builder: (context, p, _) {
              final rows = (p['employees'] as List).cast<Json>();
              if (rows.isEmpty) {
                return ScreenList(children: const [
                  Notice('Ajoutez votre équipe et le salaire convenu de chacun (bouton en haut à droite).', tone: Tone.info, icon: Icons.groups_outlined),
                ]);
              }
              final toConfirm = p['toConfirm'] as int;
              return ScreenList(children: [
                Row(children: [
                  Expanded(child: StatCard(label: 'Salaires du mois', value: dt(p['totalSalary'] as int), note: '${rows.length} personne${rows.length > 1 ? 's' : ''}', compact: true)),
                  const SizedBox(width: 10),
                  Expanded(child: StatCard(label: 'Reste à payer', value: dt(p['totalRemaining'] as int), note: 'déjà versé ${dt(p['totalPaid'] as int)}', compact: true)),
                ]),
                if (toConfirm > 0) ...[
                  const SizedBox(height: 10),
                  Notice('$toConfirm salaire${toConfirm > 1 ? 's' : ''} à confirmer pour ce mois : touchez une personne pour vérifier son salaire.', icon: Icons.edit_note),
                ],
                const SectionTitle('Équipe'),
                RowsCard(children: [
                  for (final r in rows)
                    InfoRow(
                      label: r['name'] as String,
                      sub: [
                        if (r['salary'] == null) 'salaire à renseigner' else (r['confirmed'] == true ? 'salaire ${dt(r['salary'] as int)}' : 'à confirmer : ${dt(r['salary'] as int)}'),
                        if ((r['advances'] as int) > 0) 'avances ${dt(r['advances'] as int)}',
                        if ((r['plannedMinutes'] as int) > 0) '${hours(r['plannedMinutes'] as int)} au planning',
                      ].join(' · '),
                      value: r['remaining'] == null ? '—' : dt(r['remaining'] as int),
                      valueSub: r['remaining'] == null ? null : ((r['remaining'] as int) <= 0 ? 'payé' : 'reste à payer'),
                      valueColor: r['remaining'] != null && (r['remaining'] as int) <= 0 ? AppColors.ok : null,
                      onTap: () => _open(r),
                    ),
                ]),
                const SizedBox(height: 8),
                const Text(
                  'Les avances et les salaires versés sont enregistrés dans les charges (catégorie Salaires) et sortent de la caisse ou de la banque à leur date.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ]);
            },
          ),
        ),
      ]),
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
    final salary = parseDt(_salary.text) ?? (throw ApiException(0, ['Salaire du mois : montant illisible.']));
    final row = await widget.api.put('/api/payroll/${_row['employeeId']}', {'month': widget.month, 'salary': salary, 'note': _note.text.trim()}) as Json;
    setState(() => (_row = row, _changed = true));
    if (mounted) showDone(context, 'Salaire du mois enregistré.');
  }

  Future<void> _pay(String kind) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _PaymentDialog(row: _row, month: widget.month, kind: kind, api: widget.api),
    );
    if (done == true) await _reload();
  }

  Future<void> _cancel(Json payment) async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Annuler ${payment['kindLabel'].toString().toLowerCase() == 'avance' ? 'cette avance' : 'ce versement'} ?'),
            content: Text('${dt(payment['amount'] as int)} du ${date(payment['date'] as String)}. La charge correspondante sera supprimée.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Garder')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Annuler le versement')),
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
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${_row['name']} · ${monthLabel(widget.month)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              _row['monthlySalary'] == null ? 'Pas de salaire convenu sur sa fiche.' : 'Salaire convenu : ${dt(_row['monthlySalary'] as int)}',
              style: const TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 12),
            MoneyField(controller: _salary, label: 'Salaire du mois', highlight: _row['confirmed'] != true),
            const SizedBox(height: 8),
            TextField(controller: _note, decoration: const InputDecoration(labelText: 'Motif (heures en plus, absence, prime…)')),
            const SizedBox(height: 10),
            ActionButton(label: _row['confirmed'] == true ? 'Modifier le salaire du mois' : 'Confirmer le salaire du mois', secondary: _row['confirmed'] == true, onPressed: _saveSalary),
            const SectionTitle('Versements du mois'),
            RowsCard(empty: 'Aucun versement ce mois-ci.', children: [
              for (final p in payments)
                InfoRow(
                  label: '${p['kindLabel']} · ${date(p['date'] as String)}',
                  sub: p['paymentMethodLabel'] as String?,
                  value: dt(p['amount'] as int),
                  onTap: () => _cancel(p),
                ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              const Expanded(child: Text('Reste à payer', style: TextStyle(fontWeight: FontWeight.w600))),
              Text(remaining == null ? '—' : dt(remaining), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            ]),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: ActionButton(label: 'Avance', icon: Icons.payments_outlined, secondary: true, onPressed: () async => unawaited(_pay('advance')))),
              const SizedBox(width: 10),
              Expanded(
                child: ActionButton(
                  label: 'Payer le solde',
                  icon: Icons.check,
                  onPressed: remaining == null || remaining <= 0 ? null : () async => unawaited(_pay('balance')),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            TextButton.icon(
              icon: const Icon(Icons.history, size: 18),
              label: const Text('Historique des 12 derniers mois'),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PayHistoryScreen(employeeId: _row['employeeId'] as int, month: widget.month))),
            ),
          ]),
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
  late final _amount = TextEditingController(
      text: widget.kind == 'balance' && widget.row['remaining'] != null ? decimal((widget.row['remaining'] as int) / 1000, digits: 3) : '');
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
      final amount = parseDt(_amount.text) ?? (throw ApiException(0, ['Montant illisible.']));
      await widget.api.post('/api/salary-payments', {
        'employeeId': widget.row['employeeId'],
        'kind': widget.kind,
        'month': widget.month,
        'amount': amount,
        'date': _date,
        'paymentMethod': _method,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.kind == 'advance' ? 'Avance à ${widget.row['name']}' : 'Solde de ${widget.row['name']}'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MoneyField(controller: _amount, label: 'Montant'),
            const SizedBox(height: 12),
            DateField(label: 'Date du versement', value: _date, onChanged: (v) => setState(() => _date = v ?? _date)),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _method,
              decoration: const InputDecoration(labelText: 'Payé par'),
              items: [for (final m in paymentMethods.entries) DropdownMenuItem(value: m.key, child: Text(m.value))],
              onChanged: (v) => setState(() => _method = v ?? _method),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: _busy ? null : _save, child: const Text('Enregistrer')),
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
      appBar: AppBar(title: const Text('Historique de paie')),
      body: Loader<Json>(
        load: () async => await api.get('/api/employees/$employeeId/payroll', {'month': month}) as Json,
        builder: (context, h, _) => ScreenList(children: [
          Text(h['employee'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          RowsCard(empty: 'Aucune paie enregistrée.', children: [
            for (final m in (h['months'] as List).cast<Json>())
              InfoRow(
                label: (m['label'] as String)[0].toUpperCase() + (m['label'] as String).substring(1),
                sub: ['salaire ${dt(m['salary'] as int?)}', if ((m['advances'] as int) > 0) 'avances ${dt(m['advances'] as int)}', if (m['note'] != null) m['note'] as String].join(' · '),
                value: dt(m['paid'] as int),
                valueSub: m['remaining'] == null ? null : ((m['remaining'] as int) <= 0 ? 'payé' : 'reste ${dt(m['remaining'] as int)}'),
                valueColor: m['remaining'] != null && (m['remaining'] as int) > 0 ? AppColors.warn : null,
              ),
          ]),
        ]),
      ),
    );
  }
}
