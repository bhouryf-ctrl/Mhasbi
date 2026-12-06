import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/article_image.dart';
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
    if (!_form.currentState!.validate()) throw ApiException(0, [tr('Corrigez les champs signalés en rouge.')]);
    _apply(Closure.fromJson(await _api.put(_path, _draft()) as Json));
  }

  Future<void> _validate() async {
    await _save();
    _apply(Closure.fromJson(await _api.post('$_path/validate') as Json));
    if (mounted) showDone(context, tr('Clôture validée : les ventes sont sorties du stock.'));
  }

  bool _flag(String field) => _closure?.issues.any((i) => i.field == field) ?? false;

  @override
  Widget build(BuildContext context) {
    final closure = _closure;
    return Scaffold(
      appBar: AppBar(title: Text(closure?.validated ?? false ? tr('Clôture de caisse') : tr('Vérifier la clôture'))),
      body: switch ((closure, _error)) {
        (null, null) => const Center(child: CircularProgressIndicator()),
        (null, final error?) => Center(child: Text(error is ApiException ? '$error' : tr('Clôture introuvable.'))),
        (final c?, _) when c.reading => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text(tr('Lecture du ticket en cours…')),
            ])),
        (final c?, _) when c.validated => WithPages(basePath: _path, count: c.pageCount, child: _validatedView(c)),
        (final c?, _) => WithPages(basePath: _path, count: c.pageCount, child: _editView(c)),
      },
    );
  }

  Widget _cashControl(Closure c) {
    final gap = c.cashGap;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(tr('Contrôle de la caisse')),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('Espèces attendues : {0}', [dt(c.expectedCash)]), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(tr('Comptez les espèces du tiroir et saisissez le montant : l\'écart éventuel est suivi en trésorerie.'),
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 10),
            MoneyField(controller: _counted, label: tr('Espèces comptées'), required: false),
            if (gap != null) ...[
              const SizedBox(height: 8),
              Text(
                gap == 0 ? tr('Caisse juste ✓') : (gap < 0 ? tr('Manque {0}', [dt(-gap)]) : tr('Excédent {0}', [dt(gap)])),
                style: TextStyle(fontWeight: FontWeight.w600, color: gap == 0 ? AppColors.ok : AppColors.danger),
              ),
            ],
            if (c.validated) ...[
              const SizedBox(height: 10),
              ActionButton(
                label: tr('Enregistrer le comptage'),
                secondary: true,
                onPressed: () async {
                  final counted = parseDt(_counted.text);
                  _apply(Closure.fromJson(await _api.post('$_path/cash-count', {'countedCash': counted}) as Json));
                  if (mounted) showDone(context, tr('Comptage enregistré.'));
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
          InfoRow(label: date(c.businessDate, long: true, weekday: true), sub: tr('Caisse {0}', [c.register]), leading: Badge2(tr('Validée'), tone: Tone.ok)),
          InfoRow(label: tr('Total encaissé'), value: dt(c.totalCollected), bold: true),
          InfoRow(label: tr('Espèces'), value: dt(c.cashAmount)),
          InfoRow(label: tr('Carte'), value: dt(c.cardAmount)),
        ]),
        _ClosureSales(lines: c.lines, articles: _articles, totalCollected: c.totalCollected),
        _cashControl(c),
      ]);

  Widget _editView(Closure c) => Form(
        key: _form,
        child: ScreenList(bottom: 120, children: [
          PagesStrip(basePath: _path, count: c.pageCount),
          if (c.pageCount > 0) const SizedBox(height: 12),
          IssuesBox(issues: c.issues),
          Row(children: [
            SizedBox(width: 110, child: TextFormField(controller: _register, decoration: InputDecoration(labelText: tr('Caisse n°')))),
            const SizedBox(width: 10),
            Expanded(child: DateField(label: tr('Journée'), value: _businessDate, highlight: _flag('businessDate'), onChanged: (v) => setState(() => _businessDate = v))),
          ]),
          SectionTitle(tr('Encaissements')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                MoneyField(controller: _total, label: tr('Total encaissé TTC'), highlight: _flag('totalCollected')),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: MoneyField(controller: _cash, label: tr('Espèces'), required: false, highlight: _flag('cashAmount'))),
                  const SizedBox(width: 10),
                  Expanded(child: MoneyField(controller: _card, label: tr('Carte'), required: false)),
                ]),
              ]),
            ),
          ),
          SectionTitle(tr('Ventes ({0})', [_lines.length]),
              trailing: TextButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: Text(tr('Ajouter')),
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
          ActionButton(label: tr('Enregistrer le brouillon'), secondary: true, onPressed: () async {
            await _save();
            if (mounted) showDone(context, tr('Brouillon enregistré.'));
          }),
          const SizedBox(height: 10),
          ActionButton(label: tr('Valider et sortir du stock'), icon: Icons.check, onPressed: _validate),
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
                decoration: InputDecoration(labelText: tr('Libellé du ticket'), filled: false, border: InputBorder.none),
                style: const TextStyle(fontWeight: FontWeight.w600),
                onChanged: (v) => line.label = v,
                validator: (v) => (v ?? '').trim().isEmpty ? tr('Libellé obligatoire') : null,
              ),
            ),
            IconButton(tooltip: tr('Supprimer la ligne'), icon: const Icon(Icons.delete_outline), onPressed: widget.onRemove),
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
                  decoration: InputDecoration(labelText: tr('Qté')),
                  onChanged: (v) => line.quantity = int.tryParse(v) ?? 0,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(width: 120, child: MoneyField(controller: _amount, label: tr('Montant'), required: false, onChanged: (v) => line.amount = parseDt(v))),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<int?>(
                  initialValue: line.articleId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('Article')),
                  items: [
                    DropdownMenuItem(value: null, child: Text(tr('Choisir…'))),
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

/// Ventes d'une clôture validée : un article par ligne avec son image, la quantité,
/// le prix unitaire, le montant en évidence et sa part ; le total en bas.
class _ClosureSales extends StatefulWidget {
  const _ClosureSales({required this.lines, required this.articles, required this.totalCollected});

  final List<SaleLine> lines;
  final List<Article> articles;
  final int? totalCollected;

  @override
  State<_ClosureSales> createState() => _ClosureSalesState();
}

enum _Order { amount, quantity, name }

class _ClosureSalesState extends State<_ClosureSales> {
  _Order _order = _Order.amount;

  /// « CAFE LATTE » et « Café latte » sont le même nom : le libellé du ticket n'est alors pas répété.
  static String _plain(String s) {
    const accents = {'à': 'a', 'â': 'a', 'ä': 'a', 'ç': 'c', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o', 'ù': 'u', 'û': 'u', 'ü': 'u'};
    return s.toLowerCase().split('').map((c) => accents[c] ?? c).join().replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final a in widget.articles) a.id: a};
    final lines = [...widget.lines];
    int amount(SaleLine l) => l.amount ?? (byId[l.articleId]?.salePrice ?? 0) * l.quantity;
    String name(SaleLine l) => byId[l.articleId]?.name ?? l.label;
    lines.sort(switch (_order) {
      _Order.amount => (a, b) => amount(b).compareTo(amount(a)),
      _Order.quantity => (a, b) => b.quantity.compareTo(a.quantity),
      _Order.name => (a, b) => name(a).toLowerCase().compareTo(name(b).toLowerCase()),
    });
    final total = lines.fold<int>(0, (s, l) => s + amount(l));
    final items = lines.fold<int>(0, (s, l) => s + l.quantity);
    final gap = widget.totalCollected == null ? 0 : widget.totalCollected! - total;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(
        tr('Ventes · {0}', [lines.length]),
        trailing: PopupMenuButton<_Order>(
          tooltip: tr('Trier'),
          initialValue: _order,
          onSelected: (o) => setState(() => _order = o),
          itemBuilder: (_) => [
            PopupMenuItem(value: _Order.amount, child: Text(tr('Par montant'))),
            PopupMenuItem(value: _Order.quantity, child: Text(tr('Par quantité'))),
            PopupMenuItem(value: _Order.name, child: Text(tr('Par nom'))),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.sort, size: 18, color: AppColors.accent),
              const SizedBox(width: 4),
              Text(switch (_order) { _Order.amount => tr('Par montant'), _Order.quantity => tr('Par quantité'), _Order.name => tr('Par nom') },
                  style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600, fontSize: 13)),
            ]),
          ),
        ),
      ),
      Card(
        child: Column(children: [
          if (lines.isEmpty)
            Padding(padding: const EdgeInsets.all(16), child: Text(tr('Aucune ligne de vente.'), style: const TextStyle(color: AppColors.muted)))
          else
            for (var i = 0; i < lines.length; i++) ...[
              if (i > 0) const Divider(height: 1, indent: 76),
              _saleRow(lines[i], byId[lines[i].articleId], amount(lines[i]), total),
            ],
          Container(
            decoration: const BoxDecoration(
              color: AppColors.accentSoft,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(12)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('Total des ventes'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(tr('{0} articles vendus', [items]), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                ]),
              ),
              Text(dt(total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, fontFeatures: [FontFeature.tabularFigures()])),
            ]),
          ),
        ]),
      ),
      if (gap != 0 && lines.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Notice(tr('Écart de {0} entre le total des lignes et le total encaissé.', [dt(gap.abs())]), tone: Tone.warn, icon: Icons.info_outline),
        ),
    ]);
  }

  Widget _saleRow(SaleLine l, Article? article, int amount, int total) {
    final share = total > 0 ? amount / total : 0.0;
    final unit = l.quantity > 0 ? amount ~/ l.quantity : null;
    final showTicket = article != null && _plain(article.name) != _plain(l.label);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox.square(
            dimension: 52,
            child: article == null
                ? const ColoredBox(color: AppColors.warnSoft, child: Icon(Icons.help_outline, color: AppColors.warn))
                : ArticleImage(articleId: article.id, name: article.name, category: article.category, hasPhoto: article.hasPhoto, iconSize: 26),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(article?.name ?? l.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              ),
              const SizedBox(width: 8),
              Text(dt(amount), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, fontFeatures: [FontFeature.tabularFigures()])),
            ]),
            const SizedBox(height: 2),
            Row(children: [
              Expanded(
                child: Text(
                  unit == null ? tr('× {0}', [l.quantity]) : tr('{0} × {1}', [l.quantity, dt(unit)]),
                  style: const TextStyle(color: AppColors.muted, fontSize: 13),
                ),
              ),
              Text(percent(share * 100), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            ]),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: share, minHeight: 4, backgroundColor: AppColors.line, color: AppColors.accent),
            ),
            if (article == null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(tr('Non relié à un article'), style: const TextStyle(color: AppColors.warn, fontSize: 12)),
              )
            else if (showTicket)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(tr('Sur le ticket : {0}', [l.label]), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
              ),
          ]),
        ),
      ]),
    );
  }
}
