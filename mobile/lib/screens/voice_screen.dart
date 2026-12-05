import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/voice_parser.dart';
import '../ui/widgets.dart';

/// Saisie vocale d'une perte ou d'une petite dépense : on parle (ou on écrit la phrase),
/// l'application propose la saisie, on vérifie puis on enregistre.
class VoiceEntryScreen extends StatefulWidget {
  const VoiceEntryScreen({super.key});

  @override
  State<VoiceEntryScreen> createState() => _VoiceEntryScreenState();
}

enum _Kind { loss, expense }

class _VoiceEntryScreenState extends State<VoiceEntryScreen> {
  final _speech = SpeechToText();
  final _text = TextEditingController();
  final _form = GlobalKey<FormState>();

  bool? _speechReady;
  bool _listening = false;
  List<Product> _products = [];
  List<Category> _categories = [];
  bool _loading = true;

  // Proposition à vérifier
  VoiceEntry? _entry;
  _Kind _kind = _Kind.loss;
  Product? _product;
  final _quantity = TextEditingController();
  final _reason = TextEditingController();
  final _label = TextEditingController();
  final _amount = TextEditingController();
  Category? _category;
  bool _paidCash = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = SessionScope.api(context);
    try {
      final stock = await api.get('/api/stock') as Json;
      final categories = await api.get('/api/expense-categories') as List;
      _products = (stock['products'] as List).cast<Json>().map(Product.fromJson).toList();
      _categories = categories.cast<Json>().map(Category.fromJson).where((c) => !c.goods).toList();
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _speech.cancel();
    super.dispose();
  }

  Future<void> _listen() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }
    _speechReady ??= await _speech.initialize(onStatus: (status) {
      if ((status == 'done' || status == 'notListening') && mounted && _listening) {
        setState(() => _listening = false);
        if (_text.text.trim().isNotEmpty) _understand();
      }
    }, onError: (_) {
      if (mounted) setState(() => _listening = false);
    }).catchError((_) => false);
    if (!mounted) return;
    if (_speechReady != true) {
      setState(() {});
      return;
    }
    setState(() {
      _listening = true;
      _entry = null;
      _text.clear();
    });
    await _speech.listen(
      listenOptions: SpeechListenOptions(localeId: lang.isArabic ? 'ar_TN' : 'fr_FR', partialResults: true, listenMode: ListenMode.dictation),
      onResult: (result) => setState(() => _text.text = result.recognizedWords),
    );
  }

  void _understand() {
    final said = _text.text.trim();
    if (said.isEmpty) return;
    final entry = VoiceParser(products: _products, categories: _categories).parse(said);
    setState(() {
      _entry = entry;
      switch (entry) {
        case VoiceLoss(:final product, :final quantity, :final reason):
          _kind = _Kind.loss;
          _product = product;
          _quantity.text = quantity?.toString() ?? '';
          _reason.text = tr(reason);
        case VoiceExpense(:final label, :final amount, :final category):
          _kind = _Kind.expense;
          _label.text = label;
          _amount.text = amount == null ? '' : dtInput(amount);
          _category = category;
        case VoiceUnknown():
          _kind = _Kind.loss;
          _product = null;
          _quantity.clear();
          _reason.text = tr('Perte');
          _label.text = said;
          _amount.clear();
      }
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) throw ApiException(0, [tr('Complétez les champs signalés.')]);
    final api = SessionScope.api(context);
    final Object? sent;
    if (_kind == _Kind.loss) {
      final p = _product!;
      sent = await api.postOrQueue('/api/stock/${p.id}/losses', {'quantity': int.parse(_quantity.text), 'reason': _reason.text.trim()},
          label: tr('Perte : {0}', [p.name]));
    } else {
      final today = isoDate(DateTime.now());
      sent = await api.postOrQueue('/api/expenses', {
        'categoryId': _category!.id,
        'label': _label.text.trim(),
        'amountExclTax': parseDt(_amount.text),
        'vat': 0,
        'date': today,
        if (_paidCash) ...{'paymentMethod': 'cash', 'paidOn': today} else 'dueDate': today,
      }, label: tr('Charge : {0}', [_label.text.trim()]));
    }
    if (!mounted) return;
    sent == null ? showSavedOffline(context) : showDone(context, _kind == _Kind.loss ? tr('Perte enregistrée.') : tr('Charge enregistrée.'));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Dire une perte ou une dépense'))),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Form(
                key: _form,
                child: ScreenList(children: [
                  Text(
                    tr('Exemples : « 2 litres de lait renversés », « une bouteille de sirop cassée », « payé la bouteille de gaz 25 dinars ».'),
                    style: const TextStyle(color: AppColors.muted),
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: SizedBox.square(
                      dimension: 96,
                      child: FilledButton(
                        style: FilledButton.styleFrom(shape: const CircleBorder(), backgroundColor: _listening ? AppColors.danger : null),
                        onPressed: _listen,
                        child: Icon(_listening ? Icons.stop : Icons.mic, size: 40),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      _listening ? tr('Je vous écoute… touchez pour arrêter') : tr('Touchez le micro et parlez'),
                      style: const TextStyle(color: AppColors.muted),
                    ),
                  ),
                  if (_speechReady == false) ...[
                    const SizedBox(height: 12),
                    Notice(tr('Dictée indisponible sur cet appareil : écrivez la phrase ci-dessous.'), tone: Tone.info, icon: Icons.keyboard_outlined),
                  ],
                  const SizedBox(height: 16),
                  TextField(
                    controller: _text,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _understand(),
                    decoration: InputDecoration(
                      labelText: tr('Phrase'),
                      suffixIcon: IconButton(tooltip: tr('Comprendre'), icon: const Icon(Icons.arrow_forward), onPressed: _understand),
                    ),
                  ),
                  if (_entry != null) ..._proposal(),
                ]),
              ),
      );

  List<Widget> _proposal() => [
        const SizedBox(height: 8),
        if (_entry is VoiceUnknown) Notice(tr('Phrase non comprise : complétez la saisie ci-dessous.'), tone: Tone.warn),
        SectionTitle(tr('À vérifier')),
        SegmentedButton<_Kind>(
          segments: [
            ButtonSegment(value: _Kind.loss, icon: const Icon(Icons.delete_outline), label: Text(tr('Perte'))),
            ButtonSegment(value: _Kind.expense, icon: const Icon(Icons.payments_outlined), label: Text(tr('Dépense'))),
          ],
          selected: {_kind},
          onSelectionChanged: (s) => setState(() => _kind = s.first),
        ),
        const SizedBox(height: 16),
        if (_kind == _Kind.loss) ..._lossFields() else ..._expenseFields(),
        const SizedBox(height: 16),
        ActionButton(label: tr('Enregistrer'), onPressed: _save),
      ];

  List<Widget> _lossFields() => [
        DropdownButtonFormField<Product>(
          initialValue: _product,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('Produit')),
          items: [for (final p in _products) DropdownMenuItem(value: p, child: Text(p.name, overflow: TextOverflow.ellipsis))],
          onChanged: (p) => setState(() => _product = p),
          validator: (p) => p == null ? tr('Choisissez le produit') : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _quantity,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: tr('Quantité perdue'),
            suffixText: _product == null ? null : unitLabels[_product!.unit],
            helperText: _product == null || (int.tryParse(_quantity.text) ?? 0) == 0 ? null : quantity(int.parse(_quantity.text), _product!.unit),
          ),
          onChanged: (_) => setState(() {}),
          validator: (v) => (int.tryParse(v ?? '') ?? 0) > 0 ? null : tr('Quantité positive attendue'),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          for (final r in [tr('Casse'), tr('Périmé'), tr('Renversé'), tr('Offert')])
            ChoiceChip(label: Text(r), selected: _reason.text == r, onSelected: (_) => setState(() => _reason.text = r)),
        ]),
        const SizedBox(height: 12),
        TextFormField(
          controller: _reason,
          decoration: InputDecoration(labelText: tr('Motif')),
          validator: (v) => (v ?? '').trim().isEmpty ? tr('Motif obligatoire') : null,
        ),
      ];

  List<Widget> _expenseFields() => [
        TextFormField(
          controller: _label,
          decoration: InputDecoration(labelText: tr('Libellé')),
          validator: (v) => (v ?? '').trim().isEmpty ? tr('Libellé obligatoire') : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: tr('Montant'), suffixText: currency),
          validator: (v) => (parseDt(v ?? '') ?? 0) > 0 ? null : tr('Montant positif attendu'),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<Category>(
          initialValue: _category,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('Catégorie')),
          items: [for (final c in _categories) DropdownMenuItem(value: c, child: Text(c.name, overflow: TextOverflow.ellipsis))],
          onChanged: (c) => setState(() => _category = c),
          validator: (c) => c == null ? tr('Choisissez la catégorie') : null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Payée en espèces aujourd\'hui')),
          value: _paidCash,
          onChanged: (v) => setState(() => _paidCash = v),
        ),
      ];
}
