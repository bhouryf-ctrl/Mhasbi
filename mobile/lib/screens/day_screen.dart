import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/xlsx.dart';
import '../ui/article_image.dart';
import '../ui/widgets.dart';
import 'summary_screen.dart';
import 'home_shell.dart';
import 'scan_screen.dart';
import 'leak_screen.dart';

/// « Ma journée » : tout ce qui a été vendu (avec l'image de chaque article) et dépensé
/// un jour donné, avec les chiffres clés. On passe d'un jour à l'autre avec les flèches,
/// la bande de la semaine ou le calendrier.
class DayScreen extends StatefulWidget {
  const DayScreen({super.key, this.initialDay});

  /// AAAA-MM-JJ ; aujourd'hui par défaut.
  final String? initialDay;

  @override
  State<DayScreen> createState() => _DayScreenState();
}

class _DayScreenState extends State<DayScreen> {
  late String _day = widget.initialDay ?? isoDate(DateTime.now());

  String get _today => isoDate(DateTime.now());

  void _go(String day) {
    if (day.compareTo(_today) > 0) return;
    setState(() => _day = day);
  }

  void _shift(int days) {
    final d = DateTime.parse(_day);
    _go(isoDate(DateTime(d.year, d.month, d.day + days)));
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final picked = await showDatePicker(context: context, initialDate: DateTime.parse(_day), firstDate: DateTime(now.year - 3), lastDate: now);
    if (picked != null) _go(isoDate(picked));
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Ma journée')),
        actions: [
          if (_day != _today) TextButton(onPressed: () => _go(_today), child: Text(tr('Aujourd\'hui'))),
          IconButton(tooltip: tr('Choisir un jour'), icon: const Icon(Symbols.calendar_month_rounded), onPressed: _pick),
          // Résumé du jour, à envoyer au propriétaire (WhatsApp…)
          IconButton(
            tooltip: tr('Résumé à partager'),
            icon: const Icon(Symbols.share_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SummaryScreen())),
          ),
        ],
      ),
      body: Column(
        children: [
          _DayBar(day: _day, isToday: _day == _today, onPrevious: () => _shift(-1), onNext: _day == _today ? null : () => _shift(1), onPick: _pick),
          Expanded(
            child: Loader<Json>(
              key: ValueKey(_day),
              load: () async => await api.get('/api/day', {'date': _day}) as Json,
              builder: (context, data, reload) => _DayBody(data: data, today: _today, onDay: _go, onPhotoChanged: reload),
            ),
          ),
        ],
      ),
    );
  }
}

/// ◀  vendredi 5 décembre 2026  ▶
class _DayBar extends StatelessWidget {
  const _DayBar({required this.day, required this.isToday, required this.onPrevious, required this.onNext, required this.onPick});

  final String day;
  final bool isToday;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    final tag = isToday ? tr('Aujourd\'hui') : (day == isoDate(yesterday) ? tr('Hier') : null);
    return Material(
      color: AppColors.bg,
      child: PeriodBar(
        children: [
          IconButton(tooltip: tr('Jour précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: onPrevious),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onPick,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    Text(
                      date(day, long: true, weekday: true),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                    if (tag != null)
                      Text(
                        tag,
                        style: TextStyle(color: AppColors.accent, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(tooltip: tr('Jour suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: onNext),
        ],
      ),
    );
  }
}

class _DayBody extends StatelessWidget {
  const _DayBody({required this.data, required this.today, required this.onDay, required this.onPhotoChanged});

  final Json data;
  final String today;
  final ValueChanged<String> onDay;
  final Future<void> Function() onPhotoChanged;

  @override
  Widget build(BuildContext context) {
    final day = data['date'] as String;
    final articles = (data['articles'] as List).cast<Json>();
    final unmatched = (data['unmatched'] as List).cast<Json>();
    final expenses = (data['expenses'] as List).cast<Json>();
    final byCategory = (data['expensesByCategory'] as List).cast<Json>();
    final closures = data['closures'] as int;
    final toVerify = data['closuresToVerify'] as int;
    final balance = data['balance'] as int;
    final pending = (data['pendingSpent'] as int?) ?? 0;
    final wide = isWide(context);

    final summary = <Widget>[
      _WeekStrip(days: (data['week'] as List).cast<Json>(), selected: day, today: today, onDay: onDay),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: StatCard(
              compact: true,
              label: tr('Ventes'),
              value: dt(data['revenue'] as int),
              note: data['covers'] == null ? tr('{0} articles vendus', [data['itemsSold']]) : tr('{0} couverts · ticket moyen {1}', [data['covers'], dt(data['averageTicket'] as int?)]),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: StatCard(
              compact: true,
              label: tr('Sorties d\'argent'),
              value: dt((data['cashOut'] ?? data['spent']) as int),
              note: tr('{0} dépense(s) payée(s)', [data['cashOutCount'] ?? expenses.length]),
            ),
          ),
        ],
      ),
      const SizedBox(height: 4),
      StatCard(label: tr('Solde de la journée'), value: dt(balance, sign: true), note: tr('Ventes moins sorties d\'argent'), noteColor: balance >= 0 ? AppColors.ok : AppColors.danger),
      LeakDayLine(data['leak'] as Json?),
      if (((data['purchases'] as int?) ?? 0) > 0)
        Notice(
          tr('Achats reçus sur facture : {0}. Pas comptés dans le solde : ils se paient souvent plus tard (voir « Banque et caisse »).', [dt(data['purchases'] as int)]),
          tone: Tone.info,
          icon: Symbols.local_shipping_rounded,
        ),
      if (((data['tableOrders'] as int?) ?? 0) > 0) Notice(tr('Dont commandes à table : {0}.', [dt(data['tableOrders'] as int)]), tone: Tone.info, icon: Symbols.table_restaurant_rounded),
      if (closures == 0)
        Notice(
          day == today ? tr('Caisse pas encore fermée aujourd\'hui : touchez ici pour la fermer et envoyer le ticket de caisse.') : tr('Caisse pas fermée ce jour-là.'),
          tone: Tone.info,
          icon: Symbols.point_of_sale_rounded,
          // L'accueil ouvre alors l'envoi d'une clôture
          onTap: () => Navigator.of(context).canPop() ? Navigator.pop(context, DocKind.closure) : HomeShell.goTo(context, HomeShell.scan, argument: DocKind.closure),
        )
      else if (toVerify > 0)
        Notice(tr('Clôture à vérifier : les chiffres peuvent encore changer.'), tone: Tone.warn, icon: Symbols.fact_check_rounded),
      if (pending > 0) Notice(tr('{0} de factures à vérifier, pas encore comptés dans les dépenses.', [dt(pending)]), tone: Tone.warn, icon: Symbols.receipt_long_rounded),
    ];

    final sales = <Widget>[
      SectionTitle(
        tr('Produits vendus · {0}', [articles.length]),
        trailing: articles.isEmpty && unmatched.isEmpty
            ? null
            : TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => exportDay(context, data),
                icon: const Icon(Symbols.table_view_rounded, size: 20),
                label: Text(tr('Export Excel')),
              ),
      ),
      if (articles.isEmpty && unmatched.isEmpty) RowsCard(empty: tr('Aucune vente ce jour-là.'), children: const []) else SoldProductsGrid(articles: articles, onPhotoChanged: onPhotoChanged),
      if (unmatched.isNotEmpty) ...[
        SectionTitle(tr('Lignes de ticket non reliées à un article')),
        RowsCard(
          children: [
            for (final u in unmatched) InfoRow(label: u['label'] as String, sub: tr('{0} vendus', [u['quantity']]), value: dt(u['amount'] as int)),
          ],
        ),
      ],
    ];

    final spending = <Widget>[
      SectionTitle(tr('Dépenses et achats')),
      if (expenses.isEmpty)
        RowsCard(empty: tr('Aucune dépense ce jour-là.'), children: const [])
      else ...[
        if (byCategory.isNotEmpty) ...[_CategoryBars(rows: byCategory, total: data['spent'] as int), const SizedBox(height: 8)],
        RowsCard(
          children: [
            for (final e in expenses)
              InfoRow(
                leading: CircleAvatar(
                  radius: 18,
                  backgroundColor: AppColors.accentSoft,
                  child: Icon(e['type'] == 'invoice' ? Symbols.receipt_long_rounded : Symbols.payments_rounded, size: 20, color: AppColors.accent),
                ),
                label: e['label'] as String,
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
    ];

    if (wide) {
      return ScreenList(
        children: [
          ...summary,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: sales),
              ),
              const SizedBox(width: 20),
              Expanded(
                flex: 2,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spending),
              ),
            ],
          ),
        ],
      );
    }
    return ScreenList(children: [...summary, ...sales, ...spending]);
  }
}

/// Les sept jours de la semaine : ventes de chaque jour, touchez pour y aller.
class _WeekStrip extends StatelessWidget {
  const _WeekStrip({required this.days, required this.selected, required this.today, required this.onDay});

  final List<Json> days;
  final String selected;
  final String today;
  final ValueChanged<String> onDay;

  @override
  Widget build(BuildContext context) {
    final max = days.fold<int>(1, (m, d) => (d['revenue'] as int) > m ? d['revenue'] as int : m);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Row(children: [for (final d in days) Expanded(child: _weekDay(d, max))]),
      ),
    );
  }

  Widget _weekDay(Json d, int max) {
    final iso = d['date'] as String;
    final when = DateTime.parse(iso);
    final future = iso.compareTo(today) > 0;
    final isSelected = iso == selected;
    final revenue = d['revenue'] as int;
    final fg = isSelected ? Colors.white : (future ? AppColors.line : AppColors.text);
    return Semantics(
      button: !future,
      selected: isSelected,
      label: '${date(iso, weekday: true)} : ${dt(revenue)}',
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: future ? null : () => onDay(iso),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(color: isSelected ? AppColors.navy : null, borderRadius: BorderRadius.circular(16)),
          child: Column(
            children: [
              Text(
                shortDays()[when.weekday - 1].replaceAll('.', ''),
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: TextStyle(fontSize: 11, color: isSelected ? Colors.white70 : AppColors.muted),
              ),
              Text(
                '${when.day}',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: fg),
              ),
              const SizedBox(height: 4),
              Container(
                height: 4 + 18 * revenue / max,
                width: 6,
                decoration: BoxDecoration(color: isSelected ? AppColors.gold : (revenue > 0 ? AppColors.accent.withValues(alpha: .45) : AppColors.line), borderRadius: BorderRadius.circular(3)),
              ),
              const SizedBox(height: 4),
              Text(
                revenue > 0 ? decimal(revenue / 1000, digits: 0) : '–',
                style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : AppColors.muted, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
        ),
      ),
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
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(20)),
                      child: Text(
                        '× ${article['quantity']}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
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
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    dt(article['amount'] as int),
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, fontFeatures: [FontFeature.tabularFigures()]),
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
                      Text(percent(share * 100), style: TextStyle(fontSize: 12, color: AppColors.muted)),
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
              borderRadius: BorderRadius.circular(12),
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
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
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
      ),
    ),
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
