/// Langue de l'interface : français (par défaut), arabe standard ou tounsi.
///
/// Les textes de l'application sont écrits en français et passent par [tr], qui renvoie
/// la traduction de `msa.dart` (arabe standard) ou de `ar.dart` (tounsi). En tounsi, le français
/// reste affiché si une traduction manque ; l'arabe standard est complet, un test le vérifie.
/// Les paramètres s'écrivent {0}, {1}… dans le texte.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'ar.dart';
import 'ar_server.dart';
import 'msa.dart';
import 'msa_server.dart';

class Lang extends ChangeNotifier {
  Lang._();

  static const _key = 'mhasbi_lang';

  /// Le tounsi garde le code « ar » : c'est celui déjà enregistré sur les appareils.
  static const supported = {'fr': 'Français', 'arb': 'العربية', 'ar': 'تونسي'};

  String code = 'fr';

  /// Tounsi ou arabe standard : écriture arabe, de droite à gauche.
  bool get isArabic => code != 'fr';

  /// Arabe standard (« العربية »).
  bool get isStandard => code == 'arb';
  Locale get locale => Locale(isArabic ? 'ar' : 'fr');

  /// Reprend la langue choisie sur cet appareil.
  Future<void> restore() async {
    try {
      final saved = await const FlutterSecureStorage().read(key: _key);
      if (saved != null && supported.containsKey(saved)) code = saved;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> set(String value) async {
    if (!supported.containsKey(value) || value == code) return;
    code = value;
    notifyListeners();
    try {
      await const FlutterSecureStorage().write(key: _key, value: value);
    } catch (_) {}
  }
}

final lang = Lang._();

/// Garde de gauche à droite un morceau latin (heures, montants signés) dans un texte arabe.
String ltr(String s) => lang.isArabic ? '\u200E$s\u200E' : s;

/// Quantité et nom (« 2 Ojja ») : gardés ensemble, de gauche à droite, si le nom est en lettres latines.
String countedName(String text) => RegExp(r'[a-zA-ZÀ-ÿ]').hasMatch(text) ? ltr(text) : text;

String _translate(String fr) => switch (lang.code) {
  'arb' => standardArabic[fr] ?? standardServer[fr] ?? arabic[fr] ?? fr,
  'ar' => arabic[fr] ?? fr,
  _ => fr,
};

/// Texte de l'interface dans la langue choisie.
String tr(String fr, [List<Object?> args = const []]) {
  var text = _translate(fr);
  for (var i = 0; i < args.length; i++) {
    var arg = args[i];
    // Une valeur venue du serveur (mois, jour, libellé connu) dans un texte arabe
    if (arg is String && lang.isStandard) arg = standardServer[arg] ?? _standardValue(arg);
    text = text.replaceAll('{$i}', arg is double ? '$arg'.replaceAll('.', ',') : '${arg ?? ''}');
  }
  return lang.isStandard && args.isNotEmpty ? standardCounts(text) : text;
}

/// Noms comptés : après 3 à 10 le pluriel, après 11 l'accusatif singulier (« 5 أصناف », « 12 صنفًا »).
const _counted = [
  ('صنف', 'أصناف', 'صنفًا'),
  ('منتج', 'منتجات', 'منتجًا'),
  ('وحدة', 'وحدات', 'وحدة'),
  ('يوم', 'أيام', 'يومًا'),
  ('شهر', 'أشهر', 'شهرًا'),
  ('أسبوع', 'أسابيع', 'أسبوعًا'),
  ('شخص', 'أشخاص', 'شخصًا'),
  ('أجير', 'أجراء', 'أجيرًا'),
  ('أجر', 'أجور', 'أجرًا'),
  ('تذكرة', 'تذاكر', 'تذكرة'),
  ('فاتورة', 'فواتير', 'فاتورة'),
  ('طلب', 'طلبات', 'طلبًا'),
  ('حصّة', 'حصص', 'حصّة'),
  ('حصة', 'حصص', 'حصة'),
  ('طاولة', 'طاولات', 'طاولة'),
  ('زبون', 'زبائن', 'زبونًا'),
  ('مقعد', 'مقاعد', 'مقعدًا'),
  ('حجز', 'حجوزات', 'حجزًا'),
  ('نقطة', 'نقاط', 'نقطة'),
  ('سطر', 'أسطر', 'سطرًا'),
  ('علبة', 'علب', 'علبة'),
  ('صورة', 'صور', 'صورة'),
];
final _countedForms = {
  for (final n in _counted)
    for (final form in {n.$1, n.$2, n.$3}) form: n,
};

/// Le mot doit finir le texte ou être suivi d'une ponctuation ou d'une préposition :
/// devant un adjectif, l'accord ne se fait pas mot à mot.
final _countPattern = RegExp(
  '(?<![\\d,.:/])(\\d{1,3}(?:[ \u00a0\u202f]?\\d{3})*)([\u200e\u200f\u2066-\u2069]*[ \u00a0])(${(_countedForms.keys.toList()..sort((a, b) => b.length.compareTo(a.length))).join('|')})'
  r'(?=$|[\n.،:؛!؟)·]| [·(—–/]| (?:من|في|على|إلى|منذ|عند|حتى|قبل|بعد|خلال|عبر|هذا|هذه|اليوم) )',
);

String standardCounts(String text) => text.replaceAllMapped(_countPattern, (m) {
  final n = int.parse(m[1]!.replaceAll(RegExp(r'\D'), ''));
  final (one, few, many) = _countedForms[m[3]]!;
  final rest = n % 100;
  return '${m[1]}${m[2]}${rest >= 3 && rest <= 10 ? few : (rest > 10 ? many : one)}';
});

/// Texte écrit à part pour chaque langue (Pastrami, qui parle derja en lettres latines quand l'application est en français).
String byLang({required String latin, required String tounsi, required String standard}) => switch (lang.code) {
  'arb' => standard,
  'ar' => tounsi,
  _ => latin,
};

/// Texte reçu du serveur (en français) : traduit s'il est connu, sinon affiché tel quel.
String trServer(String? fr) {
  if (fr == null || !lang.isArabic) return fr ?? '';
  if (lang.isStandard) return _standardServer(fr);
  final exact = serverArabic[fr] ?? arabic[fr];
  if (exact != null) return exact;
  for (final (pattern, translate) in serverPatterns) {
    final m = pattern.firstMatch(fr);
    if (m != null) return translate(m);
  }
  return fr;
}

final _slot = RegExp(r'\{(\d+)(!?)\}');

/// Textes du serveur avec des valeurs, comme motifs : le plus précis (le plus de texte fixe) d'abord.
/// Un texte presque sans mot (« le {0} ») ne sert que pour une valeur déjà reconnue dans un autre texte.
final List<({RegExp pattern, List<int> slots, String text, int fixed})> _standardPatterns = () {
  final list = [
    for (final MapEntry(key: fr, value: text) in {...standardServer, ...standardArabic}.entries)
      if (_slot.hasMatch(fr))
        (
          pattern: RegExp('^${RegExp.escape(fr).replaceAllMapped(RegExp(r'\\\{(\d+)\\\}'), (_) => fr.contains('\n') ? '(.*)' : r'([^\n]*)')}\$', dotAll: true),
          slots: [for (final m in _slot.allMatches(fr)) int.parse(m[1]!)],
          text: text,
          fixed: fr.replaceAll(_slot, '').replaceAll(RegExp(r'[^\p{L}]', unicode: true), '').length,
        ),
  ]..sort((a, b) => b.fixed == a.fixed ? b.pattern.pattern.length.compareTo(a.pattern.pattern.length) : b.fixed.compareTo(a.fixed));
  return list;
}();

final _standardCache = <String, String>{};

String _standardServer(String fr, {bool part = false}) {
  final exact = standardServer[fr] ?? standardArabic[fr];
  if (exact != null) return exact;
  if (fr.trim().isEmpty) return fr;
  if (_standardCache[fr] case final known? when !part) return known;
  var result = _standardValue(fr);
  if (result == fr) {
    for (final p in _standardPatterns) {
      if (p.fixed < 5 && (!part || !fr.contains(RegExp(r'\d')))) break;
      // Trop peu de mots communs pour une longue phrase : ce n'est pas le bon motif
      if (fr.length > p.fixed * 8 + 20) continue;
      final m = p.pattern.firstMatch(fr);
      if (m == null) continue;
      final values = {for (var i = 0; i < p.slots.length; i++) p.slots[i]: m[i + 1] ?? ''};
      result = p.text.replaceAllMapped(_slot, (s) {
        final value = values[int.parse(s[1]!)] ?? '';
        return s[2] == '!' ? _standardServer(value, part: true) : _standardValue(value);
      });
      break;
    }
  }
  // Message sur plusieurs lignes, composé par le serveur : chaque ligne à part
  // (« • » et « 1. » devant une ligne restent tels quels)
  if (result == fr && fr.contains('\n')) {
    result = fr
        .split('\n')
        .map((line) {
          final mark = RegExp(r'^(?:• |\d+\. )?').stringMatch(line)!;
          return '$mark${_standardServer(line.substring(mark.length))}';
        })
        .join('\n');
  }
  if (!part) {
    result = standardCounts(result);
    if (_standardCache.length > 500) _standardCache.clear();
    _standardCache[fr] = result;
  }
  return result;
}

const _frMonths = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
const _frShort = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
const _frDays = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
const _arMonths = ['جانفي', 'فيفري', 'مارس', 'أفريل', 'ماي', 'جوان', 'جويلية', 'أوت', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
const _arDays = ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];

const _arShortDays = ['إثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة', 'سبت', 'أحد'];

final _money = RegExp(r'^([+\-−]?[\d\s]+(?:,\d+)?) DT$');
final _hours = RegExp(r'^(\d+(?:,\d+)?) h(?: (\d+))?$');
final _dated = RegExp(r'^(?:([a-zé]+\.?) )?(?:(\d{1,2})(?:er)? )?([a-zéû]+\.?)(?: (\d{4}|\d{2}))?$', caseSensitive: false);
final _dayBefore = RegExp(r'^([a-z]+)\.? (\d[\d/]*)$', caseSensitive: false);

/// Valeur dans un texte du serveur : montant, durée, jour ou date. Un nom (client, article) reste tel quel.
String _standardValue(String fr) {
  if (_money.firstMatch(fr) case final m?) return '${ltr(m[1]!)} د.ت';
  if (_hours.firstMatch(fr) case final m?) return m[2] == null ? '${m[1]} س' : '${m[1]} س ${m[2]} دق';
  String? named(List<String> from, List<String> to, String? word) {
    final i = from.indexOf((word ?? '').toLowerCase());
    return i < 0 ? null : to[i];
  }

  final shortDays = [for (final d in _frDays) d.substring(0, 3)];
  if ((named(_frDays, _arDays, fr) ?? named(shortDays, _arDays, fr)) case final day?) return day;
  // « Dim 6 » (colonne d'un tableau), « Samedi 26/12/2026 »
  if (_dayBefore.firstMatch(fr) case final m?) {
    if ((named(_frDays, _arDays, m[1]) ?? named(shortDays, _arShortDays, m[1])) case final day?) return '$day ${m[2]!.contains('/') ? ltr(m[2]!) : m[2]}';
  }
  // Un mois seul : en minuscules seulement (« Mars » peut être un nom)
  if (fr == fr.toLowerCase()) {
    if ((named(_frMonths, _arMonths, fr) ?? named(_frShort, _arMonths, fr)) case final month?) return month;
  }
  if (_dated.firstMatch(fr) case final m?) {
    final month = named(_frMonths, _arMonths, m[3]) ?? named(_frShort, _arMonths, m[3]);
    final day = named(_frDays, _arDays, m[1]) ?? named([for (final d in _frDays) '${d.substring(0, 3)}.'], _arDays, m[1]);
    // « Mars » seul peut être un nom : il faut un jour ou une année à côté
    if (month != null && (m[2] != null || m[4] != null) && (m[1] == null || day != null)) {
      return [?day, ?m[2], month, ?m[4]].join(' ');
    }
  }
  return fr;
}
