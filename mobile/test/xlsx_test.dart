import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mhasbi/core/xlsx.dart';
import 'package:mhasbi/screens/day_screen.dart';

void main() {
  final day = {
    'date': '2026-12-05',
    'revenue': 197300,
    'spent': 50000,
    'balance': 147300,
    'itemsSold': 47,
    'closures': 1,
    'closuresToVerify': 0,
    'articles': [
      {'articleId': 1, 'name': 'Expresso', 'category': 'Boissons chaudes', 'salePrice': 1500, 'hasPhoto': false, 'quantity': 44, 'amount': 66000, 'share': 0.943},
    ],
    'unmatched': [
      {'label': 'Gaufre <maison> & co', 'quantity': 3, 'amount': 4000},
    ],
    'expenses': [
      {'type': 'expense', 'id': 1, 'label': 'Avance sur salaire', 'category': 'Salaires', 'amount': 50000},
    ],
    'expensesByCategory': [
      {'category': 'Salaires', 'amount': 50000},
    ],
    'week': [],
  };

  test('le classeur de la journée est une archive xlsx lisible', () {
    final bytes = dayWorkbook(day, 'Café Démo');
    expect(bytes.sublist(0, 4), [0x50, 0x4B, 0x03, 0x04]);
    final text = latin1.decode(bytes);
    for (final part in ['[Content_Types].xml', 'xl/workbook.xml', 'xl/styles.xml', 'xl/worksheets/sheet1.xml', 'xl/worksheets/sheet2.xml']) {
      expect(text, contains(part));
    }
    final sheet = utf8.decode(bytes, allowMalformed: true);
    expect(sheet, contains('Expresso'));
    expect(sheet, contains('<c r="E4" s="2"><v>66'));
    expect(sheet, contains('Gaufre &lt;maison&gt; &amp; co'));
    final out = Platform.environment['XLSX_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });

  test('une archive vide reste valide', () {
    expect(zipStore({}).length, 22);
  });
}
