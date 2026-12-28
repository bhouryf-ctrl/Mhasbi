import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'hr_daily_screens.dart' show tipsMessage;

import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/pieces.dart' show confirmSheet;
import 'catalog_screen.dart';
import '../ui/widgets.dart';
import 'coffee_machine.dart';
import 'day_screen.dart';
import 'ticket_check_screen.dart';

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

  /// Corriger la lecture d'un ticket qui vérifie un comptage
  bool _fix = false;

  final _form = GlobalKey<FormState>();
  final _register = TextEditingController();
  final _total = TextEditingController();
  final _cash = TextEditingController();
  final _card = TextEditingController();
  final _covers = TextEditingController();
  final _counted = TextEditingController();
  final _tips = TextEditingController();
  final _float = TextEditingController();
  final _outs = <({String label, int amount})>[];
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
    for (final c in [_register, _total, _cash, _card, _counted, _tips, _covers, _float, _search]) {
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
      _covers.text = closure.covers?.toString() ?? '';
      _counted.text = dtInput(closure.countedCash);
      final usual = SessionScope.of(context).me?.cashFloat ?? 0;
      _float.text = closure.openingFloat != null ? dtInput(closure.openingFloat) : (usual > 0 && closure.drawerBefore == null ? dtInput(usual) : '');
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
    'covers': int.tryParse(_covers.text.trim()),
    'countedCash': parseDt(_counted.text),
    'lines': _lines.map((l) => l.toJson()).toList(),
  };

  /// Vente comptée à la main : le total suit les lignes, et ce qui n'est pas payé par carte est en espèces.
  void _totalFromLines() {
    final total = _lines.fold(0, (sum, l) => sum + (l.amount ?? 0));
    _total.text = dtInput(total);
    _cash.text = dtInput(math.max(0, total - (parseDt(_card.text) ?? 0)));
  }

  Future<void> _readAgain() async => _apply(Closure.fromJson(await _api.post('$_path/read') as Json));

  /// Morceau du ticket qui manquait : la photo s'ajoute aux autres et tout est relu.
  Future<void> _addPhoto() async {
    final source = MediaQuery.sizeOf(context).width >= Breakpoints.desktop ? ImageSource.gallery : ImageSource.camera;
    final file = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 2400);
    if (file == null || !mounted) return;
    // Depuis l'écran de correction : la nouvelle lecture remplace ce qui a été écrit à la main
    if (_closure?.check == null || _fix) {
      final ok = await confirmSheet(context, title: tr('Relire tout le ticket ?'), text: tr('Vos corrections sur ce ticket seront remplacées par la nouvelle lecture.'), ok: tr('Relire'));
      if (!ok || !mounted) return;
    }
    _fix = false;
    _apply(Closure.fromJson(await _api.upload('$_path/pages', [UploadPage(file.name, await file.readAsBytes(), file.mimeType ?? 'image/jpeg')]) as Json));
  }

  /// Au-delà, les lignes se cherchent : un ticket de 150 lignes ne se relit pas en entier sur un téléphone.
  static const _many = 25;
  final _search = TextEditingController();
  bool _everyLine = false;
  int _limit = _many;

  /// Lecture incertaine ou nom inconnu ; un article sans recette n'est pas une erreur de lecture.
  Set<int> get _flagged => {
    for (final i in _closure?.issues ?? const <Issue>[])
      if (i.line case final n? when n < _lines.length && !(i.field.endsWith('.article') && _lines[n].articleId != null)) n,
  };

  /// Lignes affichées : toutes sur un ticket court ; sinon celles à vérifier, ou celles qu'on cherche.
  List<int> get _visible {
    final all = [for (var i = 0; i < _lines.length; i++) i];
    if (_lines.length <= _many) return all;
    final words = _search.text.trim().toLowerCase();
    if (words.isNotEmpty) return all.where((i) => _lines[i].label.toLowerCase().contains(words)).toList();
    return _everyLine ? all : all.where((i) => _flagged.contains(i) || _lines[i].label.isEmpty).toList();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) throw ApiException(0, [tr('Corrigez les champs signalés en rouge.')]);
    _apply(Closure.fromJson(await _api.put(_path, _draft()) as Json));
  }

  Future<void> _validate() async {
    await _save();
    // Totaux qui ne se recoupent pas : le stock sortirait pour un autre chiffre que celui encaissé
    final mismatch = _closure?.doubts ?? const <Issue>[];
    if (mismatch.isNotEmpty) {
      if (!mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Vérifiez avant de valider')),
          content: Text([...mismatch.map((i) => trServer(i.message)), tr('Le stock sortira selon les ventes du ticket. Valider quand même ?')].join('\n\n')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Corriger'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Valider quand même'))),
          ],
        ),
      );
      if (go != true) return;
    }
    final validated = await _api.post('$_path/validate', {if (mismatch.isNotEmpty) 'confirm': true}) as Json;
    _apply(Closure.fromJson(validated));
    if (!mounted) return;
    showDone(context, tr('Clôture validée : les ventes sont sorties du stock.'));
    await showStockWarnings(context, validated['stockWarnings']);
  }

  /// La lecture est corrigée : retour à la comparaison.
  Future<void> _compare() async {
    await _save();
    if (mounted) setState(() => _fix = false);
  }

  /// Le ticket ne porte aucune vente : l'enlever ne change pas le comptage.
  Future<void> _removeTicket(Closure closure) async {
    final ok = await confirmSheet(
      context,
      title: tr('Enlever ce ticket ?'),
      text: tr('Les photos sont supprimées. Le comptage et le stock ne changent pas.'),
      ok: tr('Enlever'),
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await _api.delete(_path);
      if (!mounted) return;
      showDone(context, tr('Ticket enlevé'));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  bool _flag(String field) => _closure?.issues.any((i) => i.field == field) ?? false;

  /// « + Nouvel article… » sur une ligne du ticket : crée l'article (nom lu, prix déduit de la ligne).
  Future<Article?> _createArticle(SaleLine line) async {
    final products = (await _api.get('/api/products') as List).cast<Json>().map(Product.fromJson).toList();
    if (!mounted) return null;
    final unitPrice = line.amount != null && line.quantity > 0 ? line.amount! ~/ line.quantity : null;
    final created = await Navigator.push<Article>(
      context,
      MaterialPageRoute(
        builder: (_) => ArticleEditor(
          products: products,
          categories: {
            for (final a in _articles)
              if (a.category != null) a.category!,
          }.toList()..sort(),
          initialName: _readable(line.label),
          initialPrice: unitPrice,
        ),
      ),
    );
    if (created != null) setState(() => _articles = [..._articles, created]);
    return created;
  }

  /// « SPAGH BOLO » → « Spagh bolo » : point de départ du nom, à corriger.
  static String _readable(String label) {
    final t = label.trim().toLowerCase();
    return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final closure = _closure;
    if (closure?.check != null && !closure!.reading && !_fix) {
      return TicketCheckView(
        closure: closure,
        articles: _articles,
        onChanged: (json) => _apply(Closure.fromJson(json)),
        onEdit: () => setState(() => _fix = true),
        onDelete: () => _removeTicket(closure),
        onCreate: _createArticle,
        onAddPhoto: _addPhoto,
        onReadAgain: _readAgain,
      );
    }
    final edited = closure != null && !closure.reading && !closure.validated;
    return Scaffold(
      bottomNavigationBar: !edited
          ? null
          : Material(
              color: Palette.current.surface,
              elevation: 8,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: closure.check != null
                      ? ActionButton(label: tr('Comparer au comptage'), icon: Symbols.compare_arrows_rounded, onPressed: _compare)
                      : ActionButton(label: tr('Valider et sortir du stock'), icon: Symbols.check_rounded, onPressed: _validate),
                ),
              ),
            ),
      appBar: PageBar(
        title: Text(closure?.check != null ? tr('Corriger la lecture') : (closure?.validated ?? false ? tr('Vente du jour') : tr('Vérifier la vente du jour'))),
        actions: [
          if (closure != null)
            DeleteDocumentButton(
              path: _path,
              validated: closure.validated,
              title: closure.validated ? tr('Annuler cette clôture ?') : tr('Supprimer cette clôture ?'),
              done: closure.validated ? tr('Clôture annulée : les ventes sont retirées et le stock remis à jour.') : tr('Clôture supprimée.'),
            ),
          if (closure != null && closure.validated) ReopenDocumentButton(path: _path, title: tr('Rouvrir cette clôture ?'), reopened: (json) => _apply(Closure.fromJson(json))),
        ],
      ),
      body: switch ((closure, _error)) {
        (null, null) => const Center(child: CircularProgressIndicator()),
        (null, final error?) => Center(child: Text(error is ApiException ? '$error' : tr('Clôture introuvable.'))),
        (final c?, _) when c.reading => Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 16), Text(tr('Lecture du ticket en cours…'))]),
        ),
        (final c?, _) when c.validated => WithPages(basePath: _path, count: c.pageCount, child: _validatedView(c)),
        (final c?, _) => WithPages(basePath: _path, count: c.pageCount, child: _editView(c)),
      },
    );
  }

  Widget _cashControl(Closure c) {
    final gap = c.cashGap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(tr('Contrôle de la caisse')),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (c.countedWith != null) ...[
                  Notice(tr('Tiroir déjà compté avec le service « {0} ».', [c.countedWith])),
                  const SizedBox(height: 8),
                ],
                Text(tr('Espèces attendues : {0}', [dt(c.expectedCash)]), style: const TextStyle(fontWeight: FontWeight.w600)),
                if (c.sharedCash > 0)
                  Text(tr('dont {0} des autres ventes du jour, dans le même tiroir', [dt(c.sharedCash)]), style: TextStyle(color: AppColors.muted, fontSize: 13)),
                if (c.paymentChanges.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Notice(
                    c.paymentChanges.any((p) => p['cashToOther'] == true)
                        ? tr('{0} paiement(s) changé(s) après la vente, dont des espèces passées en carte ou D17 : vérifiez avec le terminal de paiement.', [
                            c.paymentChanges.length,
                          ])
                        : tr('{0} paiement(s) changé(s) après la vente.', [c.paymentChanges.length]),
                    tone: c.paymentChanges.any((p) => p['cashToOther'] == true) ? Tone.warn : Tone.info,
                  ),
                  for (final p in c.paymentChanges)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${p['kind'] == 'table' ? tr('Table') : tr('Ticket')} ${p['number'] ?? ''} · ${dt(p['total'] as int?)}\n${(p['changes'] as List).join('\n')}',
                        style: TextStyle(color: AppColors.muted, fontSize: 13),
                      ),
                    ),
                ],
                const SizedBox(height: 4),
                Text(
                  tr('Comptez les espèces du tiroir et saisissez le montant : l\'écart éventuel est suivi en trésorerie.'),
                  style: TextStyle(color: AppColors.muted, fontSize: 13),
                ),
                const SizedBox(height: 10),
                if (c.drawerBefore != null) ...[
                  Text(tr('Tiroir déjà compté avec « {0} » : écrivez ce qui y est resté.', [trServer(c.drawerBefore!)]), style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                ],
                MoneyField(controller: _float, label: tr('Fond de caisse du matin (la monnaie laissée)'), required: false),
                const SizedBox(height: 10),
                Text(tr('Sorties payées avec l\'argent du tiroir (lait, pain, livreur…)'), style: const TextStyle(fontWeight: FontWeight.w600)),
                if (c.drawerOuts > 0) Text(tr('Déjà enregistrées : {0}', [dt(c.drawerOuts)]), style: TextStyle(color: AppColors.muted, fontSize: 13)),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final (i, o) in _outs.indexed) InputChip(label: Text('${o.label} · ${dt(o.amount)}'), onDeleted: () => setState(() => _outs.removeAt(i))),
                    ActionChip(avatar: const Icon(Symbols.add_rounded, size: 18), label: Text(tr('Ajouter une sortie')), onPressed: _addOut),
                  ],
                ),
                const SizedBox(height: 10),
                MoneyField(controller: _counted, label: tr('Espèces comptées (tout le tiroir)'), required: false),
                if (gap != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    gap == 0 ? tr('Caisse juste ✓') : (gap < 0 ? tr('Manque {0}', [dt(-gap)]) : tr('Excédent {0}', [dt(gap)])),
                    style: TextStyle(fontWeight: FontWeight.w600, color: gap == 0 ? AppColors.ok : AppColors.danger),
                  ),
                ],
                const SizedBox(height: 10),
                MoneyField(controller: _tips, label: tr('Pourboires (la boîte, à part de la caisse)'), required: false),
                const SizedBox(height: 10),
                ActionButton(
                  label: tr('Enregistrer le comptage et les pourboires'),
                  secondary: true,
                  onPressed: () async {
                    final counted = parseDt(_counted.text);
                    final tips = parseDt(_tips.text);
                    final float = parseDt(_float.text);
                    final res = await _api.post('$_path/cash-count', {
                      'countedCash': counted,
                      'tips': ?tips,
                      'openingFloat': ?float,
                      if (_outs.isNotEmpty)
                        'outs': [
                          for (final o in _outs) {'label': o.label, 'amount': o.amount},
                        ],
                    }) as Json;
                    setState(_outs.clear);
                    _apply(Closure.fromJson(res));
                    if (mounted) showDone(context, [tr('Comptage enregistré.'), ?tipsMessage(res['tips'])].join(' '));
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _addOut() async {
    final label = TextEditingController();
    final amount = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Sortie du tiroir')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: label,
              autofocus: true,
              decoration: InputDecoration(labelText: tr('Motif')),
            ),
            const SizedBox(height: 10),
            MoneyField(controller: amount, label: tr('Montant')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Ajouter'))),
        ],
      ),
    );
    final value = parseDt(amount.text);
    final text = label.text.trim();
    label.dispose();
    amount.dispose();
    if (ok == true && value != null && value > 0) setState(() => _outs.add((label: text.isEmpty ? tr('Achat') : text, amount: value)));
  }

  /// Clôture validée : même présentation que « Ma journée » (chiffres en cartes, produits en grille).
  Widget _validatedView(Closure c) {
    final byId = {for (final a in _articles) a.id: a};
    int amount(SaleLine l) => l.amount ?? (byId[l.articleId]?.salePrice ?? 0) * l.quantity;
    final total = c.lines.fold<int>(0, (s, l) => s + amount(l));
    final items = c.lines.fold<int>(0, (s, l) => s + l.quantity);
    // Plusieurs lignes du ticket pour un même article : regroupées
    final sold = <int, Json>{};
    final unmatched = <SaleLine>[];
    for (final l in c.lines) {
      final article = byId[l.articleId];
      if (article == null) {
        unmatched.add(l);
        continue;
      }
      final row = sold[article.id] ??= {
        'articleId': article.id,
        'name': article.name,
        'category': article.category,
        'salePrice': article.salePrice,
        'hasPhoto': article.hasPhoto,
        'quantity': 0,
        'amount': 0,
      };
      row['quantity'] = (row['quantity'] as int) + l.quantity;
      row['amount'] = (row['amount'] as int) + amount(l);
    }
    final products = sold.values.toList()..sort((x, y) => (y['amount'] as int).compareTo(x['amount'] as int));
    for (final p in products) {
      p['share'] = total > 0 ? (p['amount'] as int) / total : 0;
    }
    final gap = c.totalCollected == null ? 0 : c.totalCollected! - total;

    final cashGap = c.cashGap;
    final cashState = switch (cashGap) {
      null => (tr('Non comptée'), tr('Espèces à compter'), AppColors.muted),
      0 => (tr('Juste'), tr('Comptée : {0}', [dt(c.countedCash)]), AppColors.ok),
      final g when g < 0 => (tr('Manque {0}', [dt(-g)]), tr('Comptée : {0}', [dt(c.countedCash)]), AppColors.danger),
      final g => (tr('Excédent {0}', [dt(g)]), tr('Comptée : {0}', [dt(c.countedCash)]), AppColors.danger),
    };
    String share(int? part) => (c.totalCollected ?? 0) > 0 && part != null ? percent(part / c.totalCollected! * 100) : '—';
    final kpis = [
      StatCard(
        compact: true,
        label: tr('Total encaissé'),
        value: dt(c.totalCollected),
        note: c.covers == null ? tr('{0} articles vendus', [items]) : tr('{0} couverts · ticket moyen {1}', [c.covers, dt(c.averageTicket)]),
      ),
      StatCard(compact: true, label: tr('Espèces'), value: dt(c.cashAmount), note: share(c.cashAmount)),
      StatCard(compact: true, label: tr('Carte'), value: dt(c.cardAmount), note: share(c.cardAmount)),
      StatCard(compact: true, label: tr('Caisse'), value: cashState.$1, note: cashState.$2, noteColor: cashState.$3),
    ];
    final sales = <Widget>[
      if (c.machine != null) ...[const SizedBox(height: 12), MachinePanel(c.machine!)],
      SectionTitle(tr('Produits vendus · {0}', [products.length])),
      if (products.isEmpty && unmatched.isEmpty) RowsCard(empty: tr('Aucune ligne de vente.'), children: const []) else SoldProductsGrid(articles: products, onPhotoChanged: _load),
      if (unmatched.isNotEmpty) ...[
        SectionTitle(tr('Lignes de ticket non reliées à un article')),
        RowsCard(
          children: [
            for (final u in unmatched) InfoRow(label: u.label, sub: tr('{0} vendus', [u.quantity]), value: dt(amount(u))),
          ],
        ),
      ],
      if (gap != 0 && c.lines.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Notice(tr('Écart de {0} entre le total des lignes et le total encaissé.', [dt(gap.abs())]), tone: Tone.warn, icon: Symbols.info_rounded),
        ),
    ];

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 820;
        return ScreenList(
          children: [
            PagesStrip(basePath: _path, count: c.pageCount),
            if (c.pageCount > 0) const SizedBox(height: 12),
            Row(
              children: [
                Badge2(tr('Validée'), tone: Tone.ok),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${date(c.businessDate, long: true, weekday: true)} · ${tr('Caisse {0}', [c.register])}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Les quatre chiffres clés : sur une ligne à l'écran large, deux par deux sur téléphone
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < kpis.length; i++) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: kpis[i])],
                ],
              )
            else ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: kpis[0]),
                  const SizedBox(width: 8),
                  Expanded(child: kpis[3]),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: kpis[1]),
                  const SizedBox(width: 8),
                  Expanded(child: kpis[2]),
                ],
              ),
            ],
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 7,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: sales),
                  ),
                  const SizedBox(width: 16),
                  Expanded(flex: 3, child: _cashControl(c)),
                ],
              )
            else ...[
              ...sales,
              _cashControl(c),
            ],
          ],
        );
      },
    );
  }

  Widget _editView(Closure c) => Form(
    key: _form,
    child: ScreenList(
      bottom: 24,
      children: [
        PagesStrip(basePath: _path, count: c.pageCount),
        if (c.pageCount > 0) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ActionButton(label: tr('Ajouter une photo'), icon: Symbols.add_a_photo_rounded, secondary: true, onPressed: _addPhoto),
          ),
          const SizedBox(height: 12),
        ],
        ReadingFailedBox(error: c.readingError, onRetry: _readAgain),
        if (c.readingError == null) IssuesBox(issues: c.issues),
        Row(
          children: [
            SizedBox(
              width: 110,
              child: TextFormField(
                controller: _register,
                decoration: InputDecoration(labelText: tr('Caisse ou service')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DateField(label: tr('Journée'), value: _businessDate, highlight: _flag('businessDate'), onChanged: (v) => setState(() => _businessDate = v)),
            ),
          ],
        ),
        SectionTitle(tr('Encaissements')),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                MoneyField(controller: _total, label: tr('Total encaissé TTC'), highlight: _flag('totalCollected')),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: MoneyField(controller: _cash, label: tr('Espèces'), required: false, highlight: _flag('cashAmount')),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: MoneyField(controller: _card, label: tr('Carte'), required: false),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _covers,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(labelText: tr('Couverts (facultatif)'), helperText: tr('Nombre de clients servis : donne le ticket moyen.')),
                ),
              ],
            ),
          ),
        ),
        SectionTitle(
          tr('Ventes ({0})', [_lines.length]),
          trailing: TextButton.icon(
            icon: const Icon(Symbols.add_rounded, size: 20),
            label: Text(tr('Ajouter')),
            onPressed: () => setState(() => _lines = [..._lines, SaleLine(label: '')]),
          ),
        ),
        if (c.pageCount > 0 && _lines.isNotEmpty && _lines.every((l) => l.amount != null))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(tr('Somme des lignes {0} · Total du ticket {1}', [dt(_lines.fold<int>(0, (a, l) => a + l.amount!)), _total.text.isEmpty ? '–' : dt(parseDt(_total.text))])),
          ),
        if (_lines.length > _many) ...[
          TextField(
            controller: _search,
            decoration: InputDecoration(labelText: tr('Chercher une ligne'), prefixIcon: const Icon(Symbols.search_rounded)),
            onChanged: (_) => setState(() => _limit = _many),
          ),
          if (_search.text.trim().isEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => (_everyLine = !_everyLine, _limit = _many)),
                child: Text(_everyLine ? tr('Seulement les lignes à vérifier') : tr('Voir toutes les lignes')),
              ),
            ),
        ],
        for (final i in _visible.take(_limit))
          _SaleLineEditor(
            key: ObjectKey(_lines[i]),
            line: _lines[i],
            articles: _articles,
            issues: c.issues.where((issue) => issue.line == i).toList(),
            onRemove: () {
              setState(() => _lines = [..._lines]..removeAt(i));
              if (c.handCounted) _totalFromLines();
            },
            onCreateArticle: _createArticle,
            onAmount: c.handCounted ? _totalFromLines : null,
            onEdited: () => setState(() {}),
          ),
        if (_visible.length > _limit)
          TextButton(
            onPressed: () => setState(() => _limit += _many),
            child: Text(tr('Voir {0} lignes de plus', [math.min(_many, _visible.length - _limit)])),
          ),
        if (c.machine != null) ...[const SizedBox(height: 12), MachinePanel(c.machine!), const SizedBox(height: 12)],
        // Le tiroir se compte avec le comptage, pas avec le ticket qui le vérifie
        if (c.check == null) _cashControl(c),
        const SizedBox(height: 12),
        ActionButton(
          label: tr('Enregistrer le brouillon'),
          secondary: true,
          onPressed: () async {
            await _save();
            if (mounted) showDone(context, tr('Brouillon enregistré.'));
          },
        ),
      ],
    ),
  );
}

class _SaleLineEditor extends StatefulWidget {
  const _SaleLineEditor({super.key, required this.line, required this.articles, required this.issues, required this.onRemove, required this.onCreateArticle, required this.onEdited, this.onAmount});

  final SaleLine line;
  final List<Article> articles;
  final List<Issue> issues;
  final VoidCallback onRemove;
  final Future<Article?> Function(SaleLine line) onCreateArticle;

  /// Vente comptée à la main : la quantité change le montant, puis le total. Null pour un ticket photographié,
  /// où le montant imprimé fait foi.
  final VoidCallback? onAmount;

  /// Un montant a changé : la somme affichée suit
  final VoidCallback onEdited;

  /// Valeur de la liste qui ouvre la création d'un article.
  static const newArticle = -1;

  @override
  State<_SaleLineEditor> createState() => _SaleLineEditorState();
}

class _SaleLineEditorState extends State<_SaleLineEditor> {
  late final _label = TextEditingController(text: widget.line.label);
  late final _quantity = TextEditingController(text: '${widget.line.quantity}');
  late final _amount = TextEditingController(text: dtInput(widget.line.amount));
  int _resets = 0;

  /// Prix d'une unité, gardé quand la quantité passe par zéro pendant la saisie
  double? _unitPrice;

  @override
  void initState() {
    super.initState();
    _unitPrice = _price();
  }

  double? _price() => widget.line.amount == null || widget.line.quantity <= 0 ? null : widget.line.amount! / widget.line.quantity;

  void _setQuantity(String text) {
    final line = widget.line;
    line.quantity = int.tryParse(text) ?? 0;
    if (widget.onAmount == null || _unitPrice == null) return;
    line.amount = (_unitPrice! * line.quantity).round();
    _amount.text = dtInput(line.amount);
    widget.onAmount!();
  }

  void _setAmount(String text) {
    widget.line.amount = parseDt(text);
    _unitPrice = _price() ?? _unitPrice;
    widget.onAmount?.call();
    widget.onEdited();
  }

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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _label,
                    decoration: InputDecoration(labelText: tr('Libellé du ticket'), filled: false, border: InputBorder.none),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    onChanged: (v) => line.label = v,
                    validator: (v) => (v ?? '').trim().isEmpty ? tr('Libellé obligatoire') : null,
                  ),
                ),
                IconButton(tooltip: tr('Supprimer la ligne'), icon: const Icon(Symbols.delete_rounded), onPressed: widget.onRemove),
              ],
            ),
            for (final issue in widget.issues)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, right: 8),
                child: Text(trServer(issue.message), style: TextStyle(color: AppColors.warn, fontSize: 13)),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 80,
                    child: TextFormField(
                      controller: _quantity,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(labelText: tr('Qté')),
                      onChanged: _setQuantity,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 120,
                    child: MoneyField(controller: _amount, label: tr('Montant'), required: false, onChanged: _setAmount),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<int?>(
                      key: ValueKey(_resets),
                      initialValue: line.articleId,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('Article')),
                      items: [
                        DropdownMenuItem(value: null, child: Text(tr('Choisir…'))),
                        for (final a in widget.articles)
                          DropdownMenuItem(
                            value: a.id,
                            child: Text(a.name, overflow: TextOverflow.ellipsis),
                          ),
                        DropdownMenuItem(
                          value: _SaleLineEditor.newArticle,
                          child: Text(tr('+ Nouvel article…'), style: TextStyle(color: AppColors.accent)),
                        ),
                      ],
                      onChanged: (v) async {
                        if (v == _SaleLineEditor.newArticle) {
                          final created = await widget.onCreateArticle(line);
                          // Création annulée : la liste revient sur le choix précédent
                          if (mounted) setState(() => (line.articleId = created?.id ?? line.articleId, _resets++));
                        } else {
                          setState(() => line.articleId = v);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
