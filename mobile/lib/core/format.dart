/// Mise en forme des montants (millimes), quantités et dates, en français ou en arabe.
/// Les chiffres restent latins, comme en Tunisie.
library;

import 'i18n.dart';

const _frMonths = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
const _frShortMonths = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
const _frDays = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
// Noms des mois en usage en Tunisie
const _arMonths = ['جانفي', 'فيفري', 'مارس', 'أفريل', 'ماي', 'جوان', 'جويلية', 'أوت', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
const _arDays = ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];

List<String> get _months => lang.isArabic ? _arMonths : _frMonths;
List<String> get _shortMonths => lang.isArabic ? _arMonths : _frShortMonths;
List<String> get _days => lang.isArabic ? _arDays : _frDays;

/// Lundi → dimanche, en toutes lettres (« Lundi »).
List<String> longDays() => [for (final d in _days) lang.isArabic ? d : d[0].toUpperCase() + d.substring(1)];

/// « lun. », « mar. »…
List<String> shortDays() => lang.isArabic ? const ['إثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة', 'سبت', 'أحد'] : [for (final d in _frDays) '${d.substring(0, 3)}.'];

/// Initiales des jours pour les cases à cocher (L M M J V S D).
List<String> dayInitials() => lang.isArabic ? const ['إث', 'ثل', 'أر', 'خم', 'جم', 'سب', 'أح'] : const ['L', 'M', 'M', 'J', 'V', 'S', 'D'];

/// Symbole du dinar.
String get currency => lang.isArabic ? 'د.ت' : 'DT';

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
  return '${ltr('$prefix${_group(abs ~/ 1000)},${(abs % 1000).toString().padLeft(3, '0')}')} $currency';
}

/// Montant sans « DT », pour les colonnes dont l'en-tête donne déjà l'unité.
String dtPlain(int millimes) => dt(millimes).replaceFirst(' $currency', '');

/// Montant saisi (« 12,5 » ou « 12.500 » ou « 1 200 ») → millimes ; null si illisible.
int? parseDt(String input) {
  final cleaned = input.replaceAll(RegExp(r'[\s  ]|DT|د\.ت', caseSensitive: false), '').replaceAll(',', '.');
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
  final text = '${_group(whole)}${parts.length > 1 ? ',${parts[1]}' : ''}';
  // Négatif : le signe reste collé à gauche du nombre, même dans un texte arabe.
  return whole < 0 || trimmed.startsWith('-') ? ltr('−$text') : text;
}

String percent(num? value) => value == null ? '—' : '${decimal(value)} %';

Map<String, String> get unitLabels => {'g': 'g', 'ml': 'ml', 'u': tr('unités')};

/// Quantité en unité de base → « 2,21 kg », « 750 ml », « 12 unités ».
String quantity(num q, String unit) {
  if (unit == 'g' && q.abs() >= 1000) return '${decimal(q / 1000, digits: 2)} ${tr('kg')}';
  if (unit == 'ml' && q.abs() >= 1000) return '${decimal(q / 1000, digits: 2)} ${tr('l')}';
  return '${decimal(q, digits: 2)} ${unitLabels[unit] ?? unit}';
}

DateTime? parseDate(String? iso) => iso == null ? null : DateTime.tryParse(iso);

/// Heure de fin de la journée de vente de l'établissement (réglée à la connexion) : avant elle, la nuit compte pour la veille.
int dayEndsAt = 4;

/// Journée de vente en cours : à 1 h 30 avec une fin de journée à 4 h, c'est encore hier.
DateTime businessToday() {
  final now = DateTime.now();
  final d = DateTime(now.year, now.month, now.day);
  return now.hour < dayEndsAt ? d.subtract(const Duration(days: 1)) : d;
}

String isoDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// « 2026-12-05 » → « 5 déc. » (ou « 5 décembre 2026 » en version longue).
String date(String? iso, {bool long = false, bool weekday = false}) {
  final d = parseDate(iso);
  if (d == null) return '—';
  final month = _months[d.month - 1];
  final day = weekday ? '${_days[d.weekday - 1]} ' : '';
  if (long) return '$day${d.day} $month ${d.year}';
  return '$day${d.day} ${_shortMonths[d.month - 1]}';
}

/// Jour de la semaine (1 = lundi) sur trois lettres ; entier en arabe, où trois lettres ne suffisent pas.
/// Jour envoyé par le serveur (« lundi »), en court pour l'axe d'un graphique : « Lun », « إثنين ».
String shortDayOf(String day) {
  final i = _frDays.indexOf(day.toLowerCase());
  if (lang.isArabic && i >= 0) return shortDays()[i];
  final short = day.length < 3 ? day : day.substring(0, 3);
  return short.isEmpty ? short : '${short[0].toUpperCase()}${short.substring(1)}';
}

String shortDay(int weekday) => lang.isArabic ? _days[weekday - 1] : _days[weekday - 1].substring(0, 3);

/// Date et heure d'un instant, à l'heure du téléphone : « 5 déc. 14:30 ».
String dateTime(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '—';
  return '${date(isoDate(d))} ${ltr('${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}')}';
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

/// Saisie des quantités comptées ou perdues : kg et l pour les produits suivis en g et ml.
String countUnit(String unit) => switch (unit) {
  'g' => tr('kg'),
  'ml' => tr('l'),
  _ => tr('unités'),
};

int _countFactor(String unit) => unit == 'u' ? 1 : 1000;

/// « 1,5 » kg → 1500 g. Null si la saisie est illisible ou négative.
int? parseCount(String text, String unit) {
  final value = double.tryParse(text.trim().replaceAll(',', '.'));
  if (value == null || value < 0) return null;
  return (value * _countFactor(unit)).round();
}

/// 1500 g → « 1,5 » (à afficher avec [countUnit]).
String countText(int base, String unit) {
  final v = base / _countFactor(unit);
  return (v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '')).replaceAll('.', ',');
}

/// Quantité décrite par le serveur (« 40 unités », « 4 pleins + entamé : 380 ml ») dans la langue choisie :
/// en arabe, les mots sont traduits et chaque nombre garde son unité du bon côté.
String localizeStock(String text) {
  if (!lang.isArabic) return text;
  const units = {'unités': 'unités', 'unité': 'unités', 'kg': 'kg', 'g': 'g', 'l': 'l', 'ml': 'ml'};
  return text
      .replaceAllMapped(RegExp(r'(-?[\d  ]+(?:,\d+)?) (unités|unité|kg|ml|g|l)\b'), (m) => '\u2066${m[1]}\u2069 ${tr(units[m[2]]!)}')
      .replaceAllMapped(RegExp(r'(\d+) pleins?'), (m) => '\u2066${m[1]}\u2069 ${tr('plein(s)')}')
      .replaceAll('entamé :', '${tr('entamé')} :');
}

/// Adresse e-mail qui peut passer à la ligne après « @ » ou un point, jamais au milieu d'un mot.
String breakableEmail(String email) => email.replaceAll('@', '@\u200B').replaceAll('.', '.\u200B');

/// Quantité vendue d'un produit : en kg s'il est vendu au poids (quantités en grammes), sinon en pièces
String qtyOf(Map<String, dynamic> article, num n) => article['weighed'] == true ? '${decimal(n / 1000)} kg' : (n == n.roundToDouble() ? '${n.round()}' : decimal(n));
