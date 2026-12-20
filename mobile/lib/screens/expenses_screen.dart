import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/widgets.dart';
import 'voice_screen.dart';

/// Charges hors factures fournisseurs : loyer, salaires, STEG, réparations…
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  String _month = currentMonth();
  final _loader = GlobalKey<LoaderState<(List<Expense>, List<RecurringExpense>, List<Category>)>>();

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Charges')),
        actions: [
          IconButton(
            tooltip: tr('Dire une dépense'),
            icon: const Icon(Symbols.mic_none_rounded),
            onPressed: () async {
              final done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const VoiceEntryScreen()));
              if (done == true) _loader.currentState?.reload();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Symbols.add_rounded),
        label: Text(tr('Ajouter')),
        onPressed: () async {
          final categories = (await api.get('/api/expense-categories') as List).cast<Json>().map(Category.fromJson).where((c) => !c.goods).toList();
          if (!context.mounted) return;
          final done = await showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            builder: (_) => _ExpenseForm(categories: categories),
          );
          if (done == true) _loader.currentState?.reload();
        },
      ),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Mois précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => setState(() => _month = shiftMonth(_month, -1))),
              Expanded(
                child: Text(
                  monthLabel(_month),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
              IconButton(tooltip: tr('Mois suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: _month == currentMonth() ? null : () => setState(() => _month = shiftMonth(_month, 1))),
            ],
          ),
          Expanded(
            child: Loader<(List<Expense>, List<RecurringExpense>, List<Category>)>(
              key: _loader,
              load: () async {
                final r = await Future.wait([
                  api.get('/api/expenses', {'month': _month}),
                  api.get('/api/recurring-expenses'),
                  api.get('/api/expense-categories'),
                ]);
                return (
                  (r[0] as List).cast<Json>().map(Expense.fromJson).toList(),
                  (r[1] as List).cast<Json>().map(RecurringExpense.fromJson).toList(),
                  (r[2] as List).cast<Json>().map(Category.fromJson).where((c) => !c.goods).toList(),
                );
              },
              builder: (context, data, reload) {
                final (expenses, recurring, categories) = data;
                final total = expenses.fold<int>(0, (s, e) => s + e.amountInclTax);
                return ScreenList(
                  bottom: 96,
                  children: [
                    StatCard(label: tr('Charges du mois TTC'), value: dt(total), note: tr('{0} charge{1}', [expenses.length, expenses.length > 1 ? 's' : ''])),
                    if (isWide(context))
                      SortableTable<Expense>(
                        rows: expenses,
                        empty: tr('Aucune charge ce mois-ci.'),
                        onTap: (e) async {
                          if (await _actions(context, e)) reload();
                        },
                        columns: [
                          TableCol(tr('Date'), cell: (e) => Text(date(e.date)), sortKey: (e) => e.date),
                          TableCol(tr('Libellé'), cell: (e) => Text(e.label), sortKey: (e) => e.label.toLowerCase()),
                          TableCol(tr('Catégorie'), cell: (e) => Text(e.category.name), sortKey: (e) => e.category.name),
                          TableCol(tr('Montant TTC'), numeric: true, cell: (e) => Text(dt(e.amountInclTax)), sortKey: (e) => e.amountInclTax),
                          TableCol(
                            tr('Paiement'),
                            cell: (e) => Text(e.paidOn != null ? tr('Payée') : (e.dueDate == null ? tr('À payer') : tr('Échéance {0}', [date(e.dueDate)]))),
                            sortKey: (e) => e.paidOn != null ? 1 : 0,
                          ),
                        ],
                      )
                    else
                      RowsCard(
                        empty: tr('Aucune charge ce mois-ci.'),
                        children: [
                          for (final e in expenses)
                            InfoRow(
                              label: e.label,
                              sub: '${e.category.name} · ${date(e.date)}${e.recurringId != null ? tr(' · récurrente') : ''}',
                              value: dt(e.amountInclTax),
                              valueSub: e.paidOn != null ? tr('Payée') : (e.dueDate == null ? tr('À payer') : tr('Échéance {0}', [date(e.dueDate)])),
                              onTap: () async {
                                if (await _actions(context, e)) reload();
                              },
                            ),
                        ],
                      ),
                    SectionTitle(
                      tr('Charges récurrentes'),
                      trailing: TextButton.icon(
                        icon: const Icon(Symbols.add_rounded, size: 20),
                        label: Text(tr('Nouvelle')),
                        onPressed: () async {
                          final done = await showModalBottomSheet<bool>(
                            context: context,
                            isScrollControlled: true,
                            builder: (_) => _ExpenseForm(categories: categories, recurring: true),
                          );
                          if (done == true) reload();
                        },
                      ),
                    ),
                    RowsCard(
                      empty: tr('Loyer, salaires, abonnements : créez-les une fois, ils s\'ajoutent chaque mois.'),
                      children: [
                        for (final r in recurring)
                          Row(
                            children: [
                              Expanded(
                                child: InfoRow(
                                  label: r.label,
                                  sub: tr('Le {0} du mois · {1}', [
                                    r.dayOfMonth,
                                    r.paidAutomatically ? tr('payée automatiquement ({0})', [paymentMethods[r.paymentMethod] ?? '']) : tr('à régler'),
                                  ]),
                                  value: dt(r.amountExclTax + r.vat),
                                ),
                              ),
                              Switch(
                                value: r.active,
                                onChanged: (active) async {
                                  try {
                                    await api.patch('/api/recurring-expenses/${r.id}', {'active': active});
                                    reload();
                                  } catch (e) {
                                    if (context.mounted) showError(context, e);
                                  }
                                },
                              ),
                            ],
                          ),
                      ],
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

  /// Payer, annuler le paiement ou supprimer une charge.
  Future<bool> _actions(BuildContext context, Expense e) async {
    final api = SessionScope.api(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(e.label, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${dt(e.amountInclTax)} · ${e.category.name}'),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Symbols.payments_rounded),
              title: Text(e.paidOn == null ? tr('Enregistrer le paiement') : tr('Payée le {0} · modifier', [date(e.paidOn)])),
              onTap: () => Navigator.pop(context, 'pay'),
            ),
            ListTile(
              leading: Icon(Symbols.delete_rounded, color: AppColors.danger),
              title: Text(tr('Supprimer'), style: TextStyle(color: AppColors.danger)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return false;
    try {
      if (choice == 'pay') {
        return await showPaymentSheet(context, title: e.label, amount: e.amountInclTax, paid: e.paidOn != null, send: (body) => api.patch('/api/expenses/${e.id}', body));
      }
      if (choice == 'delete') {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('Supprimer la charge ?')),
            content: Text(tr('« {0} » sera retirée des comptes.', [e.label])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.danger, minimumSize: const Size(0, 44)),
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr('Supprimer')),
              ),
            ],
          ),
        );
        if (confirmed == true) {
          await api.delete('/api/expenses/${e.id}');
          return true;
        }
      }
    } catch (err) {
      if (context.mounted) showError(context, err);
    }
    return false;
  }
}

/// Saisie d'une charge ponctuelle ou d'un modèle récurrent.
class _ExpenseForm extends StatefulWidget {
  const _ExpenseForm({required this.categories, this.recurring = false});

  final List<Category> categories;
  final bool recurring;

  @override
  State<_ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends State<_ExpenseForm> {
  final _form = GlobalKey<FormState>();
  final _label = TextEditingController();
  final _exclTax = TextEditingController();
  final _vat = TextEditingController();
  final _day = TextEditingController(text: '1');
  int? _categoryId;
  String _date = isoDate(DateTime.now());
  String? _dueDate;
  String? _method;
  String? _paidOn;
  bool _automatic = true;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) throw ApiException(0, [tr('Complétez les champs signalés.')]);
    final api = SessionScope.api(context);
    final common = {'categoryId': _categoryId, 'label': _label.text.trim(), 'amountExclTax': parseDt(_exclTax.text), 'vat': parseDt(_vat.text) ?? 0};
    if (widget.recurring) {
      await api.post('/api/recurring-expenses', {...common, 'dayOfMonth': int.parse(_day.text), 'paymentMethod': _method, 'paidAutomatically': _method != null && _automatic});
    } else {
      final sent = await api.postOrQueue('/api/expenses', {
        ...common,
        'date': _date,
        'dueDate': _method == null ? _dueDate : null,
        if (_method != null) ...{'paymentMethod': _method, 'paidOn': _paidOn},
      }, label: tr('Charge : {0}', [_label.text.trim()]));
      if (sent == null && mounted) showSavedOffline(context);
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.recurring ? tr('Nouvelle charge récurrente') : tr('Nouvelle charge'), style: AppText.h2),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              initialValue: _categoryId,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('Catégorie')),
              items: [for (final c in widget.categories) DropdownMenuItem(value: c.id, child: Text(c.name))],
              onChanged: (v) => setState(() => _categoryId = v),
              validator: (v) => v == null ? tr('Choisissez une catégorie') : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _label,
              decoration: InputDecoration(labelText: tr('Libellé'), hintText: tr('Ex. : Facture STEG novembre')),
              validator: (v) => (v ?? '').trim().isEmpty ? tr('Libellé obligatoire') : null,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: MoneyField(controller: _exclTax, label: tr('Montant HT')),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MoneyField(controller: _vat, label: 'TVA', required: false),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (widget.recurring)
              TextFormField(
                controller: _day,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: tr('Jour du mois (1 à 28)')),
                validator: (v) {
                  final d = int.tryParse(v ?? '');
                  return d != null && d >= 1 && d <= 28 ? null : tr('Entre 1 et 28');
                },
              )
            else
              DateField(label: tr('Date'), value: _date, onChanged: (v) => setState(() => _date = v!)),
            const SizedBox(height: 4),
            if (widget.recurring) ...[
              const SizedBox(height: 8),
              Text(tr('Mode de paiement'), style: TextStyle(color: AppColors.muted)),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(label: Text(tr('À régler')), selected: _method == null, onSelected: (_) => setState(() => _method = null)),
                  for (final entry in paymentMethods.entries) ChoiceChip(label: Text(entry.value), selected: _method == entry.key, onSelected: (_) => setState(() => _method = entry.key)),
                ],
              ),
              if (_method != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Prélevée automatiquement')),
                  subtitle: Text(tr('Marquée payée à sa date chaque mois')),
                  value: _automatic,
                  onChanged: (v) => setState(() => _automatic = v),
                ),
            ] else ...[
              PaymentEditor(method: _method, paidOn: _paidOn, onChanged: (m, d) => setState(() => (_method = m, _paidOn = d))),
              if (_method == null) DateField(label: tr('Échéance'), value: _dueDate, clearable: true, onChanged: (v) => setState(() => _dueDate = v)),
            ],
            const SizedBox(height: 16),
            ActionButton(label: tr('Enregistrer'), onPressed: _submit),
          ],
        ),
      ),
    ),
  );
}
