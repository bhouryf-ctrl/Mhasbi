/// Mise en forme à la française des montants (millimes), quantités et dates.
library;

const _months = [
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];
const _shortMonths = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/// Groupe les milliers avec une espace insécable fine, comme en français.
String _group(int n) {
  final s = n.abs().toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(' ');
    out.write(s[i]);
  }
  return out.toString();
}

/// 1500 millimes → « 1,500 DT » ; null → « — ».
String dt(int? millimes, {bool sign = false}) {
  if (millimes == null) return '—';
  final abs = millimes.abs();
  final prefix = millimes < 0 ? '−' : (sign && millimes > 0 ? '+' : '');
  return '$prefix${_group(abs ~/ 1000)},${(abs % 1000).toString().padLeft(3, '0')} DT';
}

/// Montant saisi (« 12,5 » ou « 12.500 » ou « 1 200 ») → millimes ; null si illisible.
int? parseDt(String input) {
  final cleaned = input.replaceAll(RegExp(r'[\s  ]|DT', caseSensitive: false), '').replaceAll(',', '.');
  if (cleaned.isEmpty) return null;
  final value = double.tryParse(cleaned);
  return value == null ? null : (value * 1000).round();
}

/// Millimes → texte éditable « 12,500 ».
String dtInput(int? millimes) {
  if (millimes == null) return '';
  return '${millimes ~/ 1000},${(millimes.abs() % 1000).toString().padLeft(3, '0')}';
}

String decimal(num value, {int digits = 1}) {
  final fixed = value.toStringAsFixed(digits);
  final trimmed = fixed.contains('.') ? fixed.replaceFirst(RegExp(r'\.?0+$'), '') : fixed;
  final parts = trimmed.split('.');
  final whole = int.parse(parts[0]);
  return '${whole < 0 || trimmed.startsWith('-') ? '−' : ''}${_group(whole)}${parts.length > 1 ? ',${parts[1]}' : ''}';
}

String percent(num? value) => value == null ? '—' : '${decimal(value)} %';

const unitLabels = {'g': 'g', 'ml': 'ml', 'u': 'unités'};

/// Quantité en unité de base → « 2,21 kg », « 750 ml », « 12 unités ».
String quantity(num q, String unit) {
  if (unit == 'g' && q.abs() >= 1000) return '${decimal(q / 1000, digits: 2)} kg';
  if (unit == 'ml' && q.abs() >= 1000) return '${decimal(q / 1000, digits: 2)} l';
  return '${decimal(q, digits: 2)} ${unitLabels[unit] ?? unit}';
}

DateTime? parseDate(String? iso) => iso == null ? null : DateTime.tryParse(iso);

String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// « 2026-12-05 » → « 5 déc. » (ou « 5 décembre 2026 » en version longue).
String date(String? iso, {bool long = false, bool weekday = false}) {
  final d = parseDate(iso);
  if (d == null) return '—';
  final month = _months[d.month - 1];
  final day = weekday ? '${_days[d.weekday - 1]} ' : '';
  if (long) return '$day${d.day} $month ${d.year}';
  return '$day${d.day} ${_shortMonths[d.month - 1]}';
}

/// « 2026-12 » → « décembre 2026 ».
String monthLabel(String period) {
  final parts = period.split('-');
  return '${_months[int.parse(parts[1]) - 1]} ${parts[0]}';
}

String shiftMonth(String period, int delta) {
  final parts = period.split('-');
  final d = DateTime(int.parse(parts[0]), int.parse(parts[1]) + delta);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}';
}

String currentMonth() => isoDate(DateTime.now()).substring(0, 7);
