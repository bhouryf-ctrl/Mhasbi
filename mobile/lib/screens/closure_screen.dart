import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/widgets.dart';

/// Vérification d'un bordereau de clôture (ticket Z), puis validation : les ventes sortent du stock.
class ClosureScreen extends StatefulWidget {
  const ClosureScreen({super.key, required this.closureId});

  final int closureId;

  @override
  State<ClosureScreen> createState() => _ClosureScreenState();
}

class _ClosureScreenState extends State<ClosureScreen> {
  Closure? _closure;
  List<Article> _articles = [];
  Object? _error;
  Timer? _poll;

  final _form = GlobalKey<FormState>();
  final _register = TextEditingController();
  final _total = TextEditingController();
  final _cash = TextEditingController();
  final _card = TextEditingController();
  final _counted = TextEditingController();
  String? _businessDate;
  List<SaleLine> _lines = [];

  Api get _api => SessionScope.api(context);
  String get _path => '/api/closures/${widget.closureId}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final c in [_register, _total, _cash, _card, _counted]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([_api.get(_path), _api.get('/api/articles')]);
      _articles = (results[1] as List).cast<Json>().map(Article.fromJson).toList();
      _apply(Closure.fromJson(results[0] as Json));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _apply(Closure closure) {
    if (!mounted) return;
    setState(() {
      _closure = closure;
      _register.text = closure.register;
      _businessDate = closure.businessDate;
      _total.text = dtInput(closure.totalCollected);
      _cash.text = dtInput(closure.cashAmount);
      _card.text = dtInput(closure.cardAmount);
      _counted.text = dtInput(closure.countedCash);
      _lines = closure.lines;
    });
    _poll?.cancel();
    if (closure.reading) {
      _poll = Timer(const Duration(seconds: 3), () async {
        try {
          _apply(Closure.fromJson(await _api.get(_path) as Json));
        } catch (_) {}
      });
    }
  }

  Json _draft() => {
        'register': _register.text.trim().isEmpty ? '1' : _register.text.trim(),
        'businessDate': _businessDate,
        'totalCollected': parseDt(_total.text),
        'cashAmount': parseDt(_cash.text),
        'cardAmount': parseDt(_card.text),
        'countedCash': parseDt(_counted.text),
        'lines': _lines.map((l) => l.toJson()).toList(),
      };

  Future<void> _save() async {
    if (!_form.currentState!.validate()) throw ApiException(0, ['Corrigez les champs signalés en rouge.']);
    _apply(Closure.fromJson(await _api.put(_path, _draft()) as Json));
  }

  Future<void> _validate() async {
    await _save();
    _apply(Closure.fromJson(await _api.post('$_path/validate') as Json));
    if (mounted) showDone(context, 'Clôture validée : les ventes sont sorties du stock.');
  }

  bool _flag(String field) => _closure?.issues.any((i) => i.field == field) ?? false;

  @override
  Widget build(BuildContext context) {
    final closure = _closure;
    return Scaffold(
      appBar: AppBar(title: Text(closure?.validated ?? false ? 'Clôture de caisse' : 'Vérifier la clôture')),
      body: switch ((closure, _error)) {
        (null, null) => const Center(child: CircularProgressIndicator()),
        (null, final error?) => Center(child: Text(error is ApiException ? '$error' : 'Clôture introuvable.')),
        (final c?, _) when c.reading => const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Lecture du ticket en cours…'),
            ])),
        (final c?, _) when c.validated => WithPages(basePath: _path, count: c.pageCount, child: _validatedView(c)),
        (final c?, _) => WithPages(basePath: _path, count: c.pageCount, child: _editView(c)),
      },
    );
  }

  Widget _cashControl(Closure c) {
    final gap = c.cashGap;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('Contrôle de la caisse'),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Espèces attendues : ${dt(c.expectedCash)}', style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            const Text('Comptez les espèces du tiroir et saisissez le montant : l\'écart éventuel est suivi en trésorerie.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 10),
            MoneyField(controller: _counted, label: 'Espèces comptées', required: false),
            if (gap != null) ...[
              const SizedBox(height: 8),
              Text(
                gap == 0 ? 'Caisse juste ✓' : (gap < 0 ? 'Manque ${dt(-gap)}' : 'Excédent ${dt(gap)}'),
                style: TextStyle(fontWeight: FontWeight.w600, color: gap == 0 ? AppColors.ok : AppColors.danger),
              ),
            ],
            if (c.validated) ...[
              const SizedBox(height: 10),
              ActionButton(
                label: 'Enregistrer le comptage',
                secondary: true,
                onPressed: () async {
                  final counted = parseDt(_counted.text);
                  _apply(Closure.fromJson(await _api.post('$_path/cash-count', {'countedCash': counted}) as Json));
                  if (mounted) showDone(context, 'Comptage enregistré.');
                },
              ),
            ],
          ]),
        ),
      ),
    ]);
  }

  Widget _validatedView(Closure c) => ScreenList(children: [
        PagesStrip(basePath: _path, count: c.pageCount),
        const SizedBox(height: 12),
        RowsCard(children: [
          InfoRow(label: date(c.businessDate, long: true, weekday: true), sub: 'Caisse ${c.register}', leading: const Badge2('Validée', tone: Tone.ok)),
          InfoRow(label: 'Total encaissé', value: dt(c.totalCollected), bold: true),
          InfoRow(label: 'Espèces', value: dt(c.cashAmount)),
          InfoRow(label: 'Carte', value: dt(c.cardAmount)),
        ]),
        _cashControl(c),
        const SectionTitle('Ventes'),
        RowsCard(children: [
          for (final l in c.lines)
            InfoRow(
              label: l.label,
              sub: _articles.where((a) => a.id == l.articleId).firstOrNull?.name,
              value: '× ${l.quantity}',
              valueSub: dt(l.amount),
            ),
        ]),
      ]);

  Widget _editView(Closure c) => Form(
        key: _form,
        child: ScreenList(bottom: 120, children: [
          PagesStrip(basePath: _path, count: c.pageCount),
          if (c.pageCount > 0) const SizedBox(height: 12),
          IssuesBox(issues: c.issues),
          Row(children: [
            SizedBox(width: 110, child: TextFormField(controller: _register, decoration: const InputDecoration(labelText: 'Caisse n°'))),
            const SizedBox(width: 10),
            Expanded(child: DateField(label: 'Journée', value: _businessDate, highlight: _flag('businessDate'), onChanged: (v) => setState(() => _businessDate = v))),
          ]),
          const SectionTitle('Encaissements'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                MoneyField(controller: _total, label: 'Total encaissé TTC', highlight: _flag('totalCollected')),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: MoneyField(controller: _cash, label: 'Espèces', required: false, highlight: _flag('cashAmount'))),
                  const SizedBox(width: 10),
                  Expanded(child: MoneyField(controller: _card, label: 'Carte', required: false)),
                ]),
              ]),
            ),
          ),
          SectionTitle('Ventes (${_lines.length})',
              trailing: TextButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Ajouter'),
                onPressed: () => setState(() => _lines = [..._lines, SaleLine(label: '')]),
              )),
          for (var i = 0; i < _lines.length; i++)
            _SaleLineEditor(
              key: ObjectKey(_lines[i]),
              line: _lines[i],
              articles: _articles,
              issues: c.issues.where((issue) => issue.line == i).toList(),
              onRemove: () => setState(() => _lines = [..._lines]..removeAt(i)),
            ),
          _cashControl(c),
          const SizedBox(height: 12),
          ActionButton(label: 'Enregistrer le brouillon', secondary: true, onPressed: () async {
            await _save();
            if (mounted) showDone(context, 'Brouillon enregistré.');
          }),
          const SizedBox(height: 10),
          ActionButton(label: 'Valider et sortir du stock', icon: Icons.check, onPressed: _validate),
        ]),
      );
}

class _SaleLineEditor extends StatefulWidget {
  const _SaleLineEditor({super.key, required this.line, required this.articles, required this.issues, required this.onRemove});

  final SaleLine line;
  final List<Article> articles;
  final List<Issue> issues;
  final VoidCallback onRemove;

  @override
  State<_SaleLineEditor> createState() => _SaleLineEditorState();
}

class _SaleLineEditorState extends State<_SaleLineEditor> {
  late final _label = TextEditingController(text: widget.line.label);
  late final _quantity = TextEditingController(text: '${widget.line.quantity}');
  late final _amount = TextEditingController(text: dtInput(widget.line.amount));

  @override
  void dispose() {
    for (final c in [_label, _quantity, _amount]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    return Card(
      color: widget.issues.isEmpty ? null : AppColors.warnSoft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: TextFormField(
                controller: _label,
                decoration: const InputDecoration(labelText: 'Libellé du ticket', filled: false, border: InputBorder.none),
                style: const TextStyle(fontWeight: FontWeight.w600),
                onChanged: (v) => line.label = v,
                validator: (v) => (v ?? '').trim().isEmpty ? 'Libellé obligatoire' : null,
              ),
            ),
            IconButton(tooltip: 'Supprimer la ligne', icon: const Icon(Icons.delete_outline), onPressed: widget.onRemove),
          ]),
          for (final issue in widget.issues)
            Padding(padding: const EdgeInsets.only(bottom: 6, right: 8), child: Text(issue.message, style: const TextStyle(color: AppColors.warn, fontSize: 13))),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(children: [
              SizedBox(
                width: 80,
                child: TextFormField(
                  controller: _quantity,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Qté'),
                  onChanged: (v) => line.quantity = int.tryParse(v) ?? 0,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(width: 120, child: MoneyField(controller: _amount, label: 'Montant', required: false, onChanged: (v) => line.amount = parseDt(v))),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<int?>(
                  initialValue: line.articleId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Article'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Choisir…')),
                    for (final a in widget.articles) DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => line.articleId = v),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
