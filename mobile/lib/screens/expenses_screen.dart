import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/charts.dart';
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

  String _filter = 'all';
  String _query = '';

  Future<void> _add({bool recurring = false}) async {
    final api = SessionScope.api(context);
    try {
      final categories = (await api.get('/api/expense-categories') as List).cast<Json>().map(Category.fromJson).where((c) => !c.goods).toList();
      if (!mounted) return;
      final done = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _ExpenseForm(categories: categories, recurring: recurring),
      );
      if (done == true) _loader.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _setMonth(int delta) {
    setState(() => _month = shiftMonth(_month, delta));
    _loader.currentState?.reload();
  }

  Future<void> _voice() async {
    final done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const VoiceEntryScreen()));
    if (done == true) _loader.currentState?.reload();
  }

  /// Couleurs des catégories, dans l'ordre des montants.
  static List<Color> _colors(Palette p) => [...Charts.series, p.inkMuted];

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      body: Loader<(List<Expense>, List<RecurringExpense>, List<Category>)>(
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
          final p = Palette.current;
          final total = expenses.fold<int>(0, (s, e) => s + e.amountInclTax);
          final paid = expenses.where((e) => e.paidOn != null).toList();
          final unpaid = expenses.where((e) => e.paidOn == null).toList();
          final unpaidTotal = unpaid.fold<int>(0, (s, e) => s + e.amountInclTax);
          final active = recurring.where((r) => r.active).toList();
          final monthly = active.fold<int>(0, (s, r) => s + r.amountExclTax + r.vat);
          // Par catégorie, du plus gros au plus petit
          final byCat = <String, int>{};
          for (final e in expenses) {
            byCat.update(e.category.name, (v) => v + e.amountInclTax, ifAbsent: () => e.amountInclTax);
          }
          final cats = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
          final palette = _colors(p);
          final colorOf = {for (var i = 0; i < cats.length; i++) cats[i].key: palette[i % palette.length]};
          final q = _query.toLowerCase();
          final shown = expenses.where((e) {
            if (q.isNotEmpty && !e.label.toLowerCase().contains(q) && !e.category.name.toLowerCase().contains(q)) return false;
            return switch (_filter) {
              'unpaid' => e.paidOn == null,
              'paid' => e.paidOn != null,
              'recurring' => e.recurringId != null,
              _ => true,
            };
          }).toList()..sort((a, b) => b.date.compareTo(a.date));
          final current = _month == currentMonth();

          Widget expenseRow(Expense e) => InkWell(
            borderRadius: BorderRadius.circular(Radii.field),
            onTap: () async {
              if (await _actions(context, e)) reload();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: colorOf[e.category.name], shape: BoxShape.circle),
                  ),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.label,
                          style: TypeScale.plex(15, weight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text('${e.category.name} · ${date(e.date)}${e.recurringId != null ? tr(' · récurrente') : ''}', style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                        if (e.vat > 0 && e.deductibleVat < e.vat)
                          Text(tr('TVA non déduite : ajoutez la photo de la facture et le matricule du fournisseur'), style: TypeScale.small.copyWith(color: AppColors.warn), maxLines: 2),
                        if (e.withholding > 0)
                          Text(
                            tr('Retenue à la source {0} : versez {1}', [dt(e.withholding), dt(e.amountInclTax - e.withholding)]),
                            style: TypeScale.small,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.s),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Amount(e.amountInclTax, size: 15),
                      const SizedBox(height: 2),
                      e.paidOn != null
                          ? StatusPill(tr('Payée'), tone: PillTone.success, dense: true)
                          : StatusPill(e.dueDate == null ? tr('À payer') : tr('Échéance {0}', [date(e.dueDate)]), tone: PillTone.warning, dense: true),
                    ],
                  ),
                ],
              ),
            ),
          );

          return PageBody(
            children: [
              PageHeader(
                title: tr('Dépenses'),
                subtitle: tr('Loyer, frais fixes, achats payés'),
                actions: [
                  FilledButton.icon(onPressed: _add, icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Ajouter'))),
                  MoreMenu(
                    items: [
                      MoreItem(Symbols.mic_rounded, tr('Saisie vocale'), _voice),
                      MoreItem(Symbols.event_repeat_rounded, tr('Nouvelle charge récurrente'), () => _add(recurring: true)),
                      MoreItem(Symbols.refresh_rounded, tr('Actualiser'), () => _loader.currentState?.reload()),
                    ],
                  ),
                ],
              ),
              PeriodSwitcher(
                label: monthLabel(_month)[0].toUpperCase() + monthLabel(_month).substring(1),
                prevLabel: tr('Mois précédent'),
                nextLabel: tr('Mois suivant'),
                onPrev: () => _setMonth(-1),
                onNext: current ? null : () => _setMonth(1),
                current: current,
                currentLabel: tr('Mois en cours'),
              ),
              KpiStrip(
                items: [
                  Kpi(label: tr('Total du mois'), money: total, icon: Symbols.payments_rounded, big: true, note: tr('{0} charge{1}', [expenses.length, expenses.length > 1 ? 's' : ''])),
                  Kpi(
                    label: tr('À payer'),
                    money: unpaidTotal,
                    icon: Symbols.schedule_rounded,
                    tone: unpaid.isEmpty ? PillTone.success : PillTone.warning,
                    note: unpaid.isEmpty ? tr('Tout est réglé') : tr('{0} en attente · touchez pour voir', [unpaid.length]),
                    selected: _filter == 'unpaid',
                    onTap: () => setState(() => _filter = _filter == 'unpaid' ? 'all' : 'unpaid'),
                  ),
                  Kpi(
                    label: tr('Déjà payé'),
                    money: total - unpaidTotal,
                    icon: Symbols.check_circle_rounded,
                    tone: PillTone.success,
                    note: tr('{0} charge{1}', [paid.length, paid.length > 1 ? 's' : '']),
                  ),
                  Kpi(label: tr('Frais fixes / mois'), money: monthly, icon: Symbols.event_repeat_rounded, note: tr('{0} charge(s) récurrente(s)', [active.length])),
                ],
              ),
              ActionGrid(
                children: [
                  ActionCard(guideId: 'expenses.add', icon: Symbols.add_card_rounded, title: tr('Ajouter une dépense'), sub: tr('Montant, catégorie, paiement'), onTap: _add),
                  ActionCard(guideId: 'expenses.voice', icon: Symbols.mic_rounded, title: tr('Saisie vocale'), sub: tr('Dites-le, on l\'écrit'), voice: true, onTap: _voice),
                  ActionCard(
                    guideId: 'expenses.recurring',
                    icon: Symbols.event_repeat_rounded,
                    title: tr('Charge récurrente'),
                    sub: tr('Loyer, salaires, abonnements'),
                    tone: PillTone.accent,
                    onTap: () => _add(recurring: true),
                  ),
                ],
              ),
              const SizedBox(height: Space.l),
              TwoPane(
                main: [
                  Text(tr('Dépenses du mois'), style: TypeScale.h2),
                  const SizedBox(height: Space.s),
                  ListToolbar(
                    hint: tr('Rechercher une dépense'),
                    onSearch: (v) => setState(() => _query = v.trim()),
                    filters: [
                      FilterPill(label: tr('Toutes'), count: expenses.length, selected: _filter == 'all', onTap: () => setState(() => _filter = 'all')),
                      FilterPill(label: tr('À payer'), icon: Symbols.schedule_rounded, count: unpaid.length, selected: _filter == 'unpaid', onTap: () => setState(() => _filter = 'unpaid')),
                      FilterPill(label: tr('Payées'), icon: Symbols.check_rounded, count: paid.length, selected: _filter == 'paid', onTap: () => setState(() => _filter = 'paid')),
                      FilterPill(
                        label: tr('Récurrentes'),
                        icon: Symbols.event_repeat_rounded,
                        count: expenses.where((e) => e.recurringId != null).length,
                        selected: _filter == 'recurring',
                        onTap: () => setState(() => _filter = 'recurring'),
                      ),
                    ],
                  ),
                  if (shown.isEmpty)
                    EmptyState(title: expenses.isEmpty ? tr('Aucune charge ce mois-ci.') : tr('Aucune dépense ne correspond.'), art: EmptyArt.notebook, compact: true)
                  else
                    Surface(
                      padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xxs),
                      child: Column(
                        children: [
                          for (var i = 0; i < shown.length; i++) ...[if (i > 0) const Divider(height: 1), expenseRow(shown[i])],
                        ],
                      ),
                    ),
                ],
                side: [
                  SideCard(
                    title: tr('Par catégorie'),
                    icon: Symbols.donut_large_rounded,
                    children: [
                      if (cats.isEmpty)
                        Text(tr('Rien ce mois-ci.'), style: TypeScale.small)
                      else
                        DonutChart(
                          slices: [for (final c in cats) Slice(c.key, c.value, colorOf[c.key]!)],
                          center: amountShort(total),
                          centerLabel: currency,
                          format: (v) => dt(v.round()),
                          semantics: tr('Par catégorie'),
                        ),
                    ],
                  ),
                  SideCard(
                    title: tr('Charges récurrentes'),
                    icon: Symbols.event_repeat_rounded,
                    tone: PillTone.accent,
                    action: OutlinedButton.icon(onPressed: () => _add(recurring: true), icon: const Icon(Symbols.add_rounded, size: 18), label: Text(tr('Nouvelle'))),
                    children: [
                      if (recurring.isEmpty) Text(tr('Loyer, salaires, abonnements : créez-les une fois, ils s\'ajoutent chaque mois.'), style: TypeScale.small),
                      for (final r in recurring)
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.label,
                                    style: TypeScale.plex(14, weight: FontWeight.w600),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    '${dt(r.amountExclTax + r.vat)} · ${tr('Le {0} du mois · {1}', [
                                      r.dayOfMonth,
                                      r.paidAutomatically ? tr('payée automatiquement ({0})', [paymentMethods[r.paymentMethod] ?? '']) : tr('à régler'),
                                    ])}',
                                    style: TypeScale.small,
                                    maxLines: 2,
                                  ),
                                ],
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
              ),
            ],
          );
        },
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
              leading: Icon(e.hasReceipt ? Symbols.receipt_long_rounded : Symbols.add_a_photo_rounded),
              title: Text(e.hasReceipt ? tr('Photo de la facture · changer') : tr('Ajouter la photo de la facture')),
              subtitle: e.vat > 0 && !e.hasReceipt ? Text(tr('Nécessaire pour déduire la TVA')) : null,
              onTap: () => Navigator.pop(context, 'receipt'),
            ),
            ListTile(
              leading: const Icon(Symbols.storefront_rounded),
              title: Text(e.supplierTaxId == null ? tr('Fournisseur et matricule fiscal') : '${e.supplierName ?? ''} · ${e.supplierTaxId}'),
              onTap: () => Navigator.pop(context, 'supplier'),
            ),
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
      if (choice == 'receipt') {
        final source = await showModalBottomSheet<ImageSource>(
          context: context,
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(leading: const Icon(Symbols.photo_camera_rounded), title: Text(tr('Prendre la photo')), onTap: () => Navigator.pop(ctx, ImageSource.camera)),
                ListTile(leading: const Icon(Symbols.image_rounded), title: Text(tr('Choisir une photo déjà prise')), onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
              ],
            ),
          ),
        );
        if (source == null) return false;
        final f = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 2400);
        if (f == null) return false;
        final name = f.name.toLowerCase();
        final type = f.mimeType ?? (name.endsWith('.png') ? 'image/png' : (name.endsWith('.webp') ? 'image/webp' : 'image/jpeg'));
        await api.upload('/api/expenses/${e.id}/receipt', [UploadPage(f.name, await f.readAsBytes(), type)], const {}, 'receipt');
        return true;
      }
      if (choice == 'supplier') {
        final n = TextEditingController(text: e.supplierName ?? '');
        final t = TextEditingController(text: e.supplierTaxId ?? '');
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('Fournisseur')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: n,
                  decoration: InputDecoration(labelText: tr('Nom du fournisseur')),
                ),
                TextField(
                  controller: t,
                  decoration: InputDecoration(labelText: tr('Matricule fiscal'), hintText: '1234567/A/M/000'),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Enregistrer'))),
            ],
          ),
        );
        if (ok != true) return false;
        await api.patch('/api/expenses/${e.id}', {'supplierName': n.text.trim(), 'supplierTaxId': t.text.trim()});
        return true;
      }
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
  final _supplier = TextEditingController();
  final _taxId = TextEditingController();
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
        if (_supplier.text.trim().isNotEmpty) 'supplierName': _supplier.text.trim(),
        if (_taxId.text.trim().isNotEmpty) 'supplierTaxId': _taxId.text.trim(),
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
            if (!widget.recurring) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _supplier,
                      decoration: InputDecoration(labelText: tr('Fournisseur (facultatif)')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _taxId,
                      decoration: InputDecoration(labelText: tr('Matricule fiscal')),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(tr('Pour déduire la TVA : le matricule du fournisseur, puis la photo de la facture (touchez la dépense après l\'avoir enregistrée).'), style: TypeScale.small),
              ),
            ],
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
