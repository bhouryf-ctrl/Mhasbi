/// Classeur Excel (.xlsx) minimal, construit sur l'appareil : texte, montants en dinars,
/// nombres et pourcentages, en-têtes en gras, largeurs de colonnes. Sans bibliothèque :
/// un .xlsx est une archive ZIP de quelques fichiers XML.
library;

import 'dart:convert';
import 'dart:typed_data';

enum _Kind { text, money, number, percent }

/// Une case du tableau.
class XCell {
  const XCell._(this._kind, this._value, this.bold);

  const XCell.text(String value, {bool bold = false}) : this._(_Kind.text, value, bold);

  /// Montant en millimes, affiché en dinars avec trois décimales.
  const XCell.money(int millimes, {bool bold = false}) : this._(_Kind.money, millimes, bold);

  const XCell.number(num value, {bool bold = false}) : this._(_Kind.number, value, bold);

  /// 0,335 → 33,5 %.
  const XCell.percent(num ratio, {bool bold = false}) : this._(_Kind.percent, ratio, bold);

  final _Kind _kind;
  final Object _value;
  final bool bold;

  /// Index du style dans styles.xml.
  int get _style => switch (_kind) {
    _Kind.text => bold ? 1 : 0,
    _Kind.money => bold ? 3 : 2,
    _Kind.number => bold ? 1 : 0,
    _Kind.percent => bold ? 5 : 4,
  };

  String _xml(String ref) {
    if (_kind == _Kind.text) return '<c r="$ref" t="inlineStr" s="$_style"><is><t xml:space="preserve">${_escape(_value as String)}</t></is></c>';
    final number = _kind == _Kind.money ? (_value as int) / 1000 : _value as num;
    return '<c r="$ref" s="$_style"><v>$number</v></c>';
  }
}

/// Une feuille : lignes de cases (null = case vide) et largeur des colonnes (en caractères).
class XSheet {
  XSheet(this.name, {this.widths = const [], List<List<XCell?>>? rows}) : rows = rows ?? [];

  final String name;
  final List<double> widths;
  final List<List<XCell?>> rows;

  void add(List<XCell?> row) => rows.add(row);

  void blank() => rows.add(const []);

  String _xml() {
    final out = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      // Impression : toutes les colonnes sur la largeur d'une page
      '<sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>',
    );
    if (widths.isNotEmpty) {
      out.write('<cols>');
      for (var i = 0; i < widths.length; i++) {
        out.write('<col min="${i + 1}" max="${i + 1}" width="${widths[i]}" customWidth="1"/>');
      }
      out.write('</cols>');
    }
    out.write('<sheetData>');
    for (var r = 0; r < rows.length; r++) {
      out.write('<row r="${r + 1}">');
      for (var c = 0; c < rows[r].length; c++) {
        final cell = rows[r][c];
        if (cell != null) out.write(cell._xml('${_column(c)}${r + 1}'));
      }
      out.write('</row>');
    }
    out.write(
      '</sheetData><pageMargins left="0.5" right="0.5" top="0.6" bottom="0.6" header="0.3" footer="0.3"/>'
      '<pageSetup paperSize="9" orientation="portrait" fitToWidth="1" fitToHeight="0"/></worksheet>',
    );
    return out.toString();
  }
}

/// Assemble les feuilles en un fichier .xlsx.
Uint8List buildXlsx(List<XSheet> sheets) {
  final files = <String, String>{
    '[Content_Types].xml':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
        '${[for (var i = 1; i <= sheets.length; i++) '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}'
        '</Types>',
    '_rels/.rels':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>',
    'xl/workbook.xml':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>'
        '${[for (var i = 0; i < sheets.length; i++) '<sheet name="${_escape(_sheetName(sheets[i].name))}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}'
        '</sheets></workbook>',
    'xl/_rels/workbook.xml.rels':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '${[for (var i = 1; i <= sheets.length; i++) '<Relationship Id="rId$i" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$i.xml"/>'].join()}'
        '<Relationship Id="rId${sheets.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '</Relationships>',
    // Styles : 0 normal, 1 gras, 2 dinars, 3 dinars gras, 4 pourcentage, 5 pourcentage gras
    'xl/styles.xml':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<numFmts count="2"><numFmt numFmtId="164" formatCode="#,##0.000"/><numFmt numFmtId="165" formatCode="0.0%"/></numFmts>'
        '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
        '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
        '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
        '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
        '<cellXfs count="6">'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
        '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
        '<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
        '<xf numFmtId="164" fontId="1" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/>'
        '<xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
        '<xf numFmtId="165" fontId="1" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/>'
        '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>',
    for (var i = 0; i < sheets.length; i++) 'xl/worksheets/sheet${i + 1}.xml': sheets[i]._xml(),
  };
  return zipStore({for (final e in files.entries) e.key: utf8.encode(e.value)});
}

/// Archive ZIP sans compression (suffisant pour quelques fichiers XML).
Uint8List zipStore(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  void u16(BytesBuilder b, int v) => b.add([v & 0xff, (v >> 8) & 0xff]);
  void u32(BytesBuilder b, int v) => b.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
  const time = 0, date = (2026 - 1980) << 9 | 1 << 5 | 1; // 1er janvier 2026, 00:00

  for (final MapEntry(key: name, value: data) in files.entries) {
    final nameBytes = utf8.encode(name);
    final crc = _crc32(data);
    final offset = out.length;
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0x0800); // noms en UTF-8
    u16(out, 0); // sans compression
    u16(out, time);
    u16(out, date);
    u32(out, crc);
    u32(out, data.length);
    u32(out, data.length);
    u16(out, nameBytes.length);
    u16(out, 0);
    out.add(nameBytes);
    out.add(data);

    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0x0800);
    u16(central, 0);
    u16(central, time);
    u16(central, date);
    u32(central, crc);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, nameBytes.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(nameBytes);
  }
  final centralOffset = out.length;
  final centralSize = central.length;
  out.add(central.takeBytes());
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, files.length);
  u16(out, files.length);
  u32(out, centralSize);
  u32(out, centralOffset);
  u16(out, 0);
  return out.takeBytes();
}

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
  }
  return c;
});

int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// 0 → A, 25 → Z, 26 → AA.
String _column(int index) {
  var n = index + 1;
  var name = '';
  while (n > 0) {
    final r = (n - 1) % 26;
    name = String.fromCharCode(65 + r) + name;
    n = (n - 1) ~/ 26;
  }
  return name;
}

/// Excel refuse certains caractères et plus de 31 caractères dans un nom de feuille.
String _sheetName(String name) {
  final clean = name.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ');
  return clean.length > 31 ? clean.substring(0, 31) : clean;
}

String _escape(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
