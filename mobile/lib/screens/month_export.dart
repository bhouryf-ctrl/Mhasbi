import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/xlsx.dart';

/// Enregistre (navigateur) ou partage (téléphone) le classeur Excel du mois :
/// ventes par plat, ventes par jour, achats par fournisseur et résultat.
Future<void> exportMonth(BuildContext context, String month, Json report) async {
  final api = SessionScope.api(context);
  final cafe = SessionScope.of(context).me?.cafe ?? 'Mhasbi';
  final (y, m) = (int.parse(month.substring(0, 4)), int.parse(month.substring(5, 7)));
  final sales = await api.get('/api/dashboard', {'from': '$month-01', 'to': isoDate(DateTime(y, m + 1, 0))}) as Json;
  final bytes = monthWorkbook(month, report, sales, cafe);
  final name = 'mhasbi-mois-$month.xlsx';
  const type = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  if (!context.mounted) return;
  if (downloadFile(bytes, name, type)) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{0} enregistré dans vos téléchargements.', [name]))));
    return;
  }
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: type, name: name)],
      fileNameOverrides: [name],
      subject: tr('Activité de {0}', [monthLabel(month)]),
    ),
  );
}

Uint8List monthWorkbook(String month, Json report, Json sales, String cafe) {
  XCell head(String s) => XCell.text(s, bold: true);
  final label = monthLabel(month);

  final articles = (sales['salesByArticle'] as List).cast<Json>()..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
  final soldTotal = articles.fold<int>(0, (s, a) => s + (a['amount'] as int));
  final byArticle = XSheet(tr('Ventes par article'), widths: [34, 12, 16, 14])
    ..add([
      head('$cafe – ${tr('Ventes par article, {0}', [label])}'),
    ])
    ..blank()
    ..add([head(tr('Article')), head(tr('Quantité')), head(tr('Montant TTC (DT)')), head(tr('Part des ventes'))]);
  for (final a in articles) {
    byArticle.add([XCell.text(a['article'] as String), XCell.number(a['quantity'] as num), XCell.money(a['amount'] as int), XCell.percent(soldTotal > 0 ? (a['amount'] as int) / soldTotal : 0)]);
  }
  byArticle.add([head(tr('Total')), XCell.number(articles.fold<int>(0, (s, a) => s + (a['quantity'] as int)), bold: true), XCell.money(soldTotal, bold: true)]);

  final days = (sales['revenueByDay'] as List).cast<Json>();
  final byDay = XSheet(tr('Ventes par jour'), widths: [26, 16])
    ..add([
      head('$cafe – ${tr('Encaissements par jour, {0}', [label])}'),
    ])
    ..blank()
    ..add([head(tr('Jour')), head(tr('Encaissé TTC (DT)'))]);
  for (final d in days) {
    byDay.add([XCell.text(date(d['date'] as String, long: true, weekday: true)), XCell.money(d['revenue'] as int)]);
  }
  byDay.add([head(tr('Total')), XCell.money(days.fold<int>(0, (s, d) => s + (d['revenue'] as int)), bold: true)]);

  final suppliers = (report['purchasesBySupplier'] as List).cast<Json>();
  final bySupplier = XSheet(tr('Achats par fournisseur'), widths: [32, 12, 16])
    ..add([
      head('$cafe – ${tr('Achats par fournisseur, {0}', [label])}'),
    ])
    ..blank()
    ..add([head(tr('Fournisseur')), head(tr('Factures')), head(tr('Montant HT (DT)'))]);
  for (final s in suppliers) {
    bySupplier.add([XCell.text(s['supplier'] as String), XCell.number(s['count'] as num), XCell.money(s['amount'] as int)]);
  }
  bySupplier.add([
    head(tr('Total')),
    XCell.number(suppliers.fold<int>(0, (s, x) => s + (x['count'] as int)), bold: true),
    XCell.money(suppliers.fold<int>(0, (s, x) => s + (x['amount'] as int)), bold: true),
  ]);

  final statement = report['incomeStatement'] as Json;
  final cogs = statement['costOfGoodsSold'] as Json;
  final result = XSheet(tr('Résultat'), widths: [36, 16])
    ..add([
      head('$cafe – ${tr('Résultat de {0}', [label])}'),
    ])
    ..blank()
    ..add([XCell.text(tr('Chiffre d\'affaires HT')), XCell.money(statement['revenueExclTax'] as int, bold: true)])
    ..add([XCell.text(tr('Coût des marchandises vendues')), XCell.money(-(cogs['total'] as int))])
    ..add([XCell.text(tr('Marge brute')), XCell.money(statement['grossMargin'] as int, bold: true)]);
  for (final o in (statement['overhead'] as List).cast<Json>()) {
    result.add([XCell.text(trServer(o['category'] as String)), XCell.money(-(o['amount'] as int))]);
  }
  result
    ..add([head(tr('Résultat du mois')), XCell.money(statement['result'] as int, bold: true)])
    ..blank()
    ..add([XCell.text(report['notice'] as String)]);

  return buildXlsx([byArticle, byDay, bySupplier, result]);
}
