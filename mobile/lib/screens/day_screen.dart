import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/xlsx.dart';
import '../ui/article_image.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'closure_screen.dart';
import 'evening_summary.dart';
import 'finish_day_screen.dart';
import 'leak_screen.dart';
import 'service_kit.dart';
import 'summary_screen.dart';

/// Suivi de la journée : les sept derniers jours, puis le relevé du jour choisi (ventes par service, dépenses, tiroir).
class DayScreen extends StatefulWidget {
  const DayScreen({super.key, this.initialDay});

  /// AAAA-MM-JJ ; aujourd'hui par défaut.
  final String? initialDay;

  @override
  State<DayScreen> createState() => _DayScreenState();
}

class _DayScreenState extends State<DayScreen> {
  late String _day = widget.initialDay ?? isoDate(businessToday());
  Json? _data;

  /// Étapes du soir (aujourd'hui seulement)
  DayView? _view;
  Object? _error;

  bool get _today => _day == isoDate(businessToday());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted || (SessionScope.of(context).me?.isEmployee ?? false)) return;
    final day = _day;
    try {
      final data = await SessionScope.api(context).get('/api/day', {'date': day}) as Json;
      if (!mounted) return;
      final view = _today ? await loadDay(context) : null;
      if (!mounted || day != _day) return;
      setState(() {
        _data = data;
        _view = view;
        _error = null;
      });
    } catch (e) {
      if (mounted && day == _day) setState(() => _error = e);
    }
  }

  void _go(String day) {
    if (day == _day || day.compareTo(isoDate(businessToday())) > 0) return;
    setState(() => _day = day);
    _load();
  }

  Future<void> _pick() async {
    final now = businessToday();
    final picked = await showDatePicker(context: context, initialDate: DateTime.parse(_day), firstDate: DateTime(now.year - 3), lastDate: now);
    if (picked != null && mounted) _go(isoDate(picked));
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    await _load();
  }

  static String? _word(String iso) {
    final now = businessToday();
    if (iso == isoDate(now)) return tr('Aujourd\'hui');
    return iso == isoDate(DateTime(now.year, now.month, now.day - 1)) ? tr('Hier') : null;
  }

  static String _full(String iso) => date(iso, long: true, weekday: true);

  @override
  Widget build(BuildContext context) {
    if (SessionScope.of(context).me?.isEmployee ?? false) return BandPage(title: tr('Suivi de la journée'), children: const [ManagersOnly()]);
    final data = _data;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final money = data == null ? null : _statement(data);
    final top = data == null ? null : _best(data);
    return BandPage(
      title: tr('Suivi de la journée'),
      actions: [
        if (data != null) BandAction(icon: Symbols.share_rounded, label: tr('Partager'), guideId: 'day.summary', onTap: _share),
        BandAction(icon: Symbols.calendar_month_rounded, label: tr('Autre jour'), onTap: _pick),
      ],
      onRefresh: _load,
      children: [
        if (_error != null) FailNote(tr('Les ventes de la semaine ne se chargent pas.'), onRetry: _load),
        if (data == null)
          if (_error == null) const SizedBox(height: 320, child: PageSkeleton()) else const SizedBox.shrink()
        else ...[
          _Week(days: (data['recent'] as List).cast<Json>(), selected: _day, onDay: _go),
          if (((data['pendingRevenue'] as int?) ?? 0) > 0) Note(tr('{0} à vérifier, pas encore dans les ventes.', [dt(data['pendingRevenue'] as int)]), mood: Mood.warn),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 27, child: money!),
                const SizedBox(width: 18),
                Expanded(flex: 20, child: top!),
              ],
            )
          else ...[
            money!,
            top!,
          ],
          Fold(title: tr('Plus de détails'), builder: (_) => _more(data)),
        ],
      ],
    );
  }

  // ----- relevé -----

  Widget _button(String label, VoidCallback onTap, {String? guide}) {
    final b = OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size(104, 44), padding: const EdgeInsets.symmetric(horizontal: 14), textStyle: Txt.h3),
      onPressed: onTap,
      child: Text(label),
    );
    return guide == null ? b : GuideTarget(guide, child: b);
  }

  Future<void> _step(DayStep s, {bool correct = false}) => whenDayOpen(context, () async {
    if (mounted) await _push(stepScreen(s, correct: correct) ?? FinishDayScreen(step: s.id));
  });

  Widget _statement(Json data) {
    final closing = data['closing'] as Json? ?? const {};
    final drawers = (data['drawers'] as List? ?? const []).cast<Json>();
    final sum = {
      for (final k in const ['card', 'credit', 'open']) k: drawers.fold<int>(0, (a, d) => a + (d[k] as int? ?? 0)),
    };
    final paid = (data['expenses'] as List).cast<Json>().where((e) => e['type'] == 'expense');
    final word = _word(_day);
    final sales = _view?.steps.where((s) => s.kind == StepKind.sales).toList();
    final past = (data['services'] as List? ?? const []).cast<Json>().where((s) => s['done'] == true);
    Widget amount(int v) => Text(dt(v), style: Txt.strong);
    return Panel(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text([?word, _full(_day)].join(', '), style: Txt.h2),
            const SizedBox(height: 4),
            Text(dt(data['revenue'] as int), style: Txt.big),
            Text(
              [
                articles(data['itemsSold'] as num),
                if (closing['closed'] == true) tr('clôturée à {0}', [clock(closing['at'] as String?)]),
              ].join(' · '),
              style: Txt.muted,
            ),
          ],
        ),
        Lines(
          children: [
            if (sales != null)
              for (final s in sales)
                Line(
                  title: s.title,
                  sub: s.done ? articles(s.data?['items'] as num? ?? 0) : s.sub,
                  subWidget: s.pending ? Tag(tr('À envoyer'), mood: Mood.warn) : null,
                  trailing: Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (s.done) amount(s.data!['total'] as int? ?? 0),
                      if (s.done && s.go == 'count' && !s.pending)
                        _button(tr('Corriger'), () => _step(s, correct: true))
                      else if (!s.done || s.go == 'photo')
                        _button(s.done ? tr('Voir') : s.action, () => _step(s)),
                    ],
                  ),
                )
            else
              for (final s in past)
                Line(
                  title: DayView.serviceTitle(s),
                  sub: articles(s['items'] as num? ?? 0),
                  value: dt(s['total'] as int?),
                  onTap: () => _push(ClosureScreen(closureId: s['closureId'] as int)),
                ),
            if (sum['card'] != 0) Line(title: tr('Payé par carte ou D17'), trailing: amount(-sum['card']!)),
            if (sum['credit'] != 0) Line(title: tr('Crédit client'), trailing: amount(-sum['credit']!)),
            if (sum['open'] != 0) Line(title: tr('Additions pas encore réglées'), trailing: amount(-sum['open']!)),
            for (final e in paid) Line(title: trServer(e['label'] as String), sub: trServer(e['category'] as String), trailing: amount(-(e['amount'] as int))),
            if (_view != null)
              for (final s in _view!.steps.where((s) => s.kind == StepKind.drawer)) _drawer(s.title, s.gap, s.done, s.sub, s.pending ? null : () => _step(s), guide: 'day.close')
            else
              for (final d in drawers)
                _drawer(
                  drawers.length == 1 ? tr('Tiroir') : tr('Tiroir : {0}', [trServer(d['label'] as String)]),
                  d['gap'] as int?,
                  d['counted'] != null,
                  d['counted'] == null ? tr('Pas compté') : null,
                  () => _push(ClosureScreen(closureId: d['closureId'] as int)),
                ),
          ],
        ),
      ],
    );
  }

  Widget _drawer(String title, int? gap, bool counted, String? sub, VoidCallback? onTap, {String? guide}) => Line(
    title: title,
    subWidget: Text(gap == null ? (sub ?? '') : gapText(gap), style: Txt.muted.copyWith(color: gap == null ? null : gapColor(gap))),
    trailing: onTap == null ? Tag(tr('À envoyer'), mood: Mood.warn) : _button(counted ? tr('Corriger') : tr('Compter'), onTap, guide: guide),
  );

  Widget _best(Json data) {
    final sold = [
      for (final a in (data['articles'] as List).cast<Json>()) (a['name'] as String, a['quantity'] as num),
      for (final u in (data['unmatched'] as List).cast<Json>()) (u['label'] as String, u['quantity'] as num),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final p = Palette.current;
    return Panel(
      title: tr('Les plus vendus'),
      children: [
        if (sold.isEmpty) Text(tr('Aucune vente comptée'), style: Txt.muted),
        for (final (name, n) in sold.take(12))
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text(name, style: Txt.body)),
                  const SizedBox(width: 12),
                  Text(decimal(n), style: Txt.strong),
                ],
              ),
              const SizedBox(height: 5),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FractionallySizedBox(
                  widthFactor: (n / sold.first.$2).clamp(.01, 1).toDouble(),
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(color: p.primary.withValues(alpha: .45), borderRadius: BorderRadius.circular(2)),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  // ----- le reste, sous le repli -----

  Widget _more(Json data) {
    final articles = (data['articles'] as List).cast<Json>();
    final unmatched = (data['unmatched'] as List).cast<Json>();
    final expenses = (data['expenses'] as List).cast<Json>();
    final byCategory = (data['expensesByCategory'] as List).cast<Json>();
    int n(String k) => data[k] as int? ?? 0;
    final figures = Panel(
      title: tr('Argent du jour'),
      children: [
        SumList([
          SumRow(tr('Ventes'), dt(n('revenue'))),
          if (n('tableOrders') > 0) SumRow(tr('Dont commandes des tables'), dt(n('tableOrders'))),
          if (n('partnerDiscounts') > 0) SumRow(tr('Remises partenaires, déjà retirées'), dt(n('partnerDiscounts'))),
          SumRow(tr('Dépenses payées'), dt(-(data['cashOut'] as int? ?? n('spent')))),
          SumRow(tr('Ventes moins dépenses'), dt(n('balance')), total: true),
          if (n('purchases') > 0) SumRow(tr('Achats reçus sur facture'), dt(n('purchases'))),
          if (n('pendingSpent') > 0) SumRow(tr('Factures à vérifier'), dt(n('pendingSpent'))),
          if (data['covers'] != null) ...[SumRow(tr('Couverts'), '${data['covers']}'), SumRow(tr('Ticket moyen'), dt(data['averageTicket'] as int?))],
        ]),
        LeakDayLine(data['leak'] as Json?),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(onPressed: () => _push(const SummaryScreen()), icon: const Icon(Symbols.summarize_rounded, size: 20), label: Text(tr('Résumé complet'))),
            if (articles.isNotEmpty || unmatched.isNotEmpty)
              OutlinedButton.icon(onPressed: () => exportDay(context, data), icon: const Icon(Symbols.table_view_rounded, size: 20), label: Text(tr('Export Excel'))),
          ],
        ),
      ],
    );
    final spending = Panel(
      title: tr('Dépenses et achats'),
      children: [
        if (expenses.isEmpty)
          Text(tr('Aucune dépense ce jour-là.'), style: Txt.muted)
        else ...[
          if (byCategory.length > 1) _CategoryBars(rows: byCategory, total: data['spent'] as int),
          Lines(
            children: [
              for (final e in expenses)
                Line(
                  title: trServer(e['label'] as String),
                  sub: [
                    trServer(e['category'] as String),
                    if (e['number'] != null) tr('Facture {0}', [e['number']]),
                    if (e['toVerify'] == true) tr('à vérifier'),
                  ].join(' · '),
                  value: dt(e['amount'] as int),
                ),
            ],
          ),
        ],
      ],
    );
    final sold = Panel(
      title: tr('Articles vendus'),
      children: [
        if (articles.isEmpty && unmatched.isEmpty) Text(tr('Aucune vente ce jour-là.'), style: Txt.muted),
        if (articles.isNotEmpty) SoldProductsGrid(articles: articles, onPhotoChanged: _load),
        if (unmatched.isNotEmpty) ...[Text(tr('Lignes de ticket non reliées à un article'), style: Txt.h3), SoldLines(unmatched)],
      ],
    );
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: figures),
              const SizedBox(width: 18),
              Expanded(child: spending),
            ],
          )
        else ...[
          figures,
          const SizedBox(height: 14),
          spending,
        ],
        const SizedBox(height: 14),
        sold,
        const SizedBox(height: 14),
        EveningSummaryCard(day: _day),
      ],
    );
  }

  // ----- partage -----

  String _message() {
    final data = _data!;
    final cafe = SessionScope.of(context).me?.cafe ?? '';
    final lines = <String>['$cafe, ${_full(_day)}'];
    final sales = _view?.steps.where((s) => s.kind == StepKind.sales);
    if (sales != null) {
      for (final s in sales) {
        lines.add('${s.title} : ${s.done ? dt(s.data!['total'] as int?) : tr('pas encore compté')}');
      }
    } else {
      for (final s in (data['services'] as List? ?? const []).cast<Json>().where((s) => s['done'] == true)) {
        lines.add('${DayView.serviceTitle(s)} : ${dt(s['total'] as int?)}');
      }
    }
    lines.add('${tr('Total')} : ${dt(data['revenue'] as int)} (${articles(data['itemsSold'] as num)})');
    final drawers = (data['drawers'] as List? ?? const []).cast<Json>();
    final gap = drawers.isEmpty || drawers.any((d) => d['gap'] == null) ? null : drawers.fold<int>(0, (a, d) => a + (d['gap'] as int));
    lines.add(gap == null ? tr('Tiroir : pas encore compté') : gapText(gap));
    return lines.join('\n');
  }

  void _share() {
    final text = _message();
    openSheet<void>(
      context,
      title: tr('Partager la journée'),
      builder: (c) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(color: Palette.current.primarySoft, borderRadius: BorderRadius.circular(Radii.card)),
            child: SelectableText(text, style: Txt.body.copyWith(height: 1.7)),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (c.mounted) Navigator.pop(c);
                    if (mounted) showDone(context, tr('Message copié'));
                  },
                  icon: const Icon(Symbols.content_copy_rounded, size: 20),
                  label: Text(tr('Copier')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(c);
                    shareOnWhatsApp(context, 'https://wa.me/?text=${Uri.encodeComponent(text)}');
                  },
                  icon: const Icon(Symbols.send_rounded, size: 20),
                  label: Text(tr('WhatsApp')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Les sept derniers jours en colonnes ; toucher un jour l'ouvre dessous.
class _Week extends StatelessWidget {
  const _Week({required this.days, required this.selected, required this.onDay});

  final List<Json> days;
  final String selected;
  final ValueChanged<String> onDay;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final top = days.fold<int>(1, (m, d) => (d['revenue'] as int) > m ? d['revenue'] as int : m);
    final tall = wide ? 72.0 : 64.0;
    Widget day(Json d) {
      final iso = d['date'] as String;
      final when = DateTime.parse(iso);
      final on = iso == selected;
      final revenue = d['revenue'] as int;
      final word = iso == isoDate(businessToday()) ? tr('Auj.') : (_DayScreenState._word(iso) ?? shortDays()[when.weekday - 1].replaceAll('.', ''));
      final ink = on ? (p.isDark ? p.ink : p.primary) : p.inkSecondary;
      return Semantics(
        button: true,
        selected: on,
        label: '${_DayScreenState._full(iso)} : ${dt(revenue)}',
        excludeSemantics: true,
        child: Material(
          color: on ? p.surface : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: on ? p.primary : Colors.transparent),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onDay(iso),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
              child: Column(
                children: [
                  SizedBox(
                    height: tall,
                    width: wide ? 36 : 22,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        height: tall * (revenue / top).clamp(.03, 1),
                        decoration: BoxDecoration(
                          color: on ? p.primary : p.primary.withValues(alpha: .4),
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      word,
                      style: Txt.muted.copyWith(color: ink, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text('${when.day}', style: Txt.muted.copyWith(color: ink)),
                  if (width >= 768)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        dt(revenue),
                        style: Txt.muted.copyWith(color: p.ink, fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        for (final (i, d) in days.indexed) ...[if (i > 0) SizedBox(width: width >= 768 ? 8 : 4), Expanded(child: day(d))],
      ],
    );
  }
}

/// Grille des produits vendus : image, quantité, montant et part des ventes
/// (« Ma journée » et clôture de caisse). Chaque élément : articleId, name, category,
/// salePrice, hasPhoto, quantity, amount, share.
class SoldProductsGrid extends StatelessWidget {
  const SoldProductsGrid({super.key, required this.articles, required this.onPhotoChanged});

  final List<Json> articles;
  final Future<void> Function() onPhotoChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Cartes compactes : le plus de produits possible dans une seule vue
      final columns = (box.maxWidth / 168).floor().clamp(2, 6);
      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: articles.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisSpacing: 8, crossAxisSpacing: 8, mainAxisExtent: 184),
        itemBuilder: (context, i) => _ProductCard(article: articles[i], rank: i + 1, onPhotoChanged: onPhotoChanged),
      );
    },
  );
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({required this.article, required this.rank, required this.onPhotoChanged});

  final Json article;
  final int rank;
  final Future<void> Function() onPhotoChanged;

  @override
  Widget build(BuildContext context) {
    final share = (article['share'] as num).toDouble();
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () => _ArticleSheet.show(context, article, onPhotoChanged),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 76,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ArticleImage(articleId: article['articleId'] as int, name: article['name'] as String, category: article['category'] as String?, hasPhoto: article['hasPhoto'] == true, iconSize: 34),
                  PositionedDirectional(
                    top: 6,
                    start: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(Radii.card)),
                      child: Text(
                        '× ${article['quantity']}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    article['name'] as String,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    tr('{0} l\'unité', [dt(article['salePrice'] as int)]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppColors.muted, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    dt(article['amount'] as int),
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(value: share, minHeight: 5, backgroundColor: AppColors.accentSoft, color: AppColors.accent),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(percent(share * 100), style: TextStyle(fontSize: 13, color: AppColors.muted)),
                    ],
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

/// Fiche d'un article vendu : grande image, chiffres du jour, ajout ou changement de la photo.
class _ArticleSheet extends StatefulWidget {
  const _ArticleSheet({required this.article});

  final Json article;

  static Future<void> show(BuildContext context, Json article, Future<void> Function() onPhotoChanged) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ArticleSheet(article: article),
    );
    if (changed == true) await onPhotoChanged();
  }

  @override
  State<_ArticleSheet> createState() => _ArticleSheetState();
}

class _ArticleSheetState extends State<_ArticleSheet> {
  int get _id => widget.article['articleId'] as int;

  @override
  Widget build(BuildContext context) {
    final a = widget.article;
    final hasPhoto = a['hasPhoto'] == true;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.card),
              child: SizedBox(
                height: 200,
                child: ArticleImage(articleId: _id, name: a['name'] as String, category: a['category'] as String?, hasPhoto: hasPhoto, iconSize: 72),
              ),
            ),
            const SizedBox(height: 12),
            Text(a['name'] as String, style: AppText.h2.copyWith(fontSize: 22)),
            if (a['category'] != null) Text(trServer(a['category'] as String), style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 8),
            RowsCard(
              children: [
                InfoRow(label: tr('Quantité vendue'), value: '${a['quantity']}'),
                InfoRow(label: tr('Prix de vente'), value: dt(a['salePrice'] as int)),
                InfoRow(label: tr('Total du jour'), value: dt(a['amount'] as int), bold: true),
                InfoRow(label: tr('Part des ventes'), value: percent((a['share'] as num) * 100)),
              ],
            ),
            const SizedBox(height: 12),
            ArticlePhotoActions(articleId: _id, hasPhoto: hasPhoto, onChanged: () => Navigator.pop(context, true)),
          ],
        ),
      ),
    );
  }
}

/// Résumé des dépenses par catégorie, en barres.
class _CategoryBars extends StatelessWidget {
  const _CategoryBars({required this.rows, required this.total});

  final List<Json> rows;
  final int total;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final r in rows) ...[
        Row(
          children: [
            Expanded(child: Text(trServer(r['category'] as String), maxLines: 1, overflow: TextOverflow.ellipsis)),
            Text(
              dt(r['amount'] as int),
              style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(value: total > 0 ? (r['amount'] as int) / total : 0, minHeight: 6, backgroundColor: AppColors.warnSoft, color: AppColors.warn),
        ),
        if (r != rows.last) const SizedBox(height: 12),
      ],
    ],
  );
}

/// Enregistre (navigateur) ou partage (téléphone) le classeur Excel de la journée.
Future<void> exportDay(BuildContext context, Json data) async {
  final day = data['date'] as String;
  final bytes = dayWorkbook(data, SessionScope.of(context).me?.cafe ?? 'Mhasbi');
  final name = 'mhasbi-journee-$day.xlsx';
  const type = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  if (downloadFile(bytes, name, type)) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{0} enregistré dans vos téléchargements.', [name]))));
    return;
  }
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: type, name: name)],
      fileNameOverrides: [name],
      subject: tr('Ventes du {0}', [date(day, long: true)]),
    ),
  );
}

/// Classeur de la journée : feuille « Ventes » (produits, quantités, montants) et feuille « Dépenses ».
Uint8List dayWorkbook(Json data, String cafe) {
  final day = data['date'] as String;
  final articles = (data['articles'] as List).cast<Json>();
  final unmatched = (data['unmatched'] as List).cast<Json>();
  final expenses = (data['expenses'] as List).cast<Json>();
  final byCategory = (data['expensesByCategory'] as List).cast<Json>();
  String plain(String s) => s.replaceAll(RegExp('[\u200E\u200F\u202A-\u202E\u2066-\u2069]'), '');
  final when = plain(date(day, long: true, weekday: true));
  XCell head(String s) => XCell.text(s, bold: true);

  final sales = XSheet(tr('Ventes'), widths: [24, 18, 15, 9, 14, 12])
    ..add([
      head('$cafe – ${tr('Ventes du {0}', [when])}'),
    ])
    ..blank()
    ..add([head(tr('Produit')), head(tr('Catégorie')), head(tr('Prix unitaire (DT)')), head(tr('Quantité')), head(tr('Montant (DT)')), head(tr('Part des ventes'))]);
  for (final a in articles) {
    sales.add([
      XCell.text(a['name'] as String),
      a['category'] == null ? null : XCell.text(trServer(a['category'] as String)),
      XCell.money(a['salePrice'] as int),
      XCell.number(a['quantity'] as num),
      XCell.money(a['amount'] as int),
      XCell.percent(a['share'] as num),
    ]);
  }
  final soldTotal = [...articles, ...unmatched].fold<int>(0, (s, a) => s + (a['amount'] as int));
  for (final u in unmatched) {
    sales.add([
      XCell.text(u['label'] as String),
      XCell.text(tr('Non relié à un article')),
      null,
      XCell.number(u['quantity'] as num),
      XCell.money(u['amount'] as int),
      XCell.percent(soldTotal > 0 ? (u['amount'] as int) / soldTotal : 0),
    ]);
  }
  sales
    ..add([head(tr('Total')), null, null, XCell.number(data['itemsSold'] as num, bold: true), XCell.money(soldTotal, bold: true), if (soldTotal > 0) XCell.percent(1, bold: true)])
    ..blank()
    ..add([XCell.text(tr('Encaissé (clôtures de caisse)')), null, null, null, XCell.money(data['revenue'] as int, bold: true)])
    ..add([
      if (((data['partnerDiscounts'] as int?) ?? 0) > 0) ...[XCell.text(tr('Dont remises partenaires déduites')), null, null, null, XCell.money(data['partnerDiscounts'] as int)],
    ])
    ..add([XCell.text(tr('Dépenses')), null, null, null, XCell.money(data['spent'] as int, bold: true)])
    ..add([XCell.text(tr('Solde de la journée')), null, null, null, XCell.money(data['balance'] as int, bold: true)]);
  if (data['covers'] != null) {
    sales
      ..add([XCell.text(tr('Couverts')), null, null, XCell.number(data['covers'] as num)])
      ..add([XCell.text(tr('Ticket moyen')), null, null, null, XCell.money(data['averageTicket'] as int)]);
  }
  if ((data['closuresToVerify'] as int) > 0) sales.add([XCell.text(tr('Clôture à vérifier : les chiffres peuvent encore changer.'))]);

  final spending = XSheet(tr('Dépenses'), widths: [32, 24, 10, 12, 14])
    ..add([
      head('$cafe – ${tr('Dépenses du {0}', [when])}'),
    ])
    ..blank()
    ..add([head(tr('Libellé')), head(tr('Catégorie')), head(tr('Type')), head(tr('N° facture')), head(tr('Montant (DT)'))]);
  for (final e in expenses) {
    spending.add([
      XCell.text(e['label'] as String),
      XCell.text(trServer(e['category'] as String)),
      XCell.text(
        e['type'] != 'invoice'
            ? tr('Charge')
            : e['toVerify'] == true
            ? tr('Facture à vérifier')
            : tr('Facture'),
      ),
      e['number'] == null ? null : XCell.text('${e['number']}'),
      XCell.money(e['amount'] as int),
    ]);
  }
  spending.add([head(tr('Total')), null, null, null, XCell.money(data['spent'] as int, bold: true)]);
  final pending = (data['pendingSpent'] as int?) ?? 0;
  if (pending > 0) spending.add([XCell.text(tr('Factures à vérifier (hors total)')), null, null, null, XCell.money(pending)]);
  spending
    ..blank()
    ..add([head(tr('Par catégorie'))]);
  for (final c in byCategory) {
    spending.add([XCell.text(trServer(c['category'] as String)), null, null, null, XCell.money(c['amount'] as int)]);
  }
  return buildXlsx([sales, spending]);
}
