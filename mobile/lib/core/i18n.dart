/// Langue de l'interface : français (par défaut) ou arabe.
///
/// Les textes de l'application sont écrits en français et passent par [tr] ;
/// en arabe, [tr] renvoie la traduction de `ar.dart` (le français reste affiché
/// si une traduction manque). Les paramètres s'écrivent {0}, {1}… dans le texte.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'ar.dart';
import 'ar_server.dart';

class Lang extends ChangeNotifier {
  Lang._();

  static const _key = 'mhasbi_lang';
  static const supported = {'fr': 'Français', 'ar': 'تونسي'};

  String code = 'fr';

  bool get isArabic => code == 'ar';
  Locale get locale => Locale(code);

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

/// Texte de l'interface dans la langue choisie.
String tr(String fr, [List<Object?> args = const []]) {
  var text = lang.isArabic ? (arabic[fr] ?? fr) : fr;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    text = text.replaceAll('{$i}', arg is double ? '$arg'.replaceAll('.', ',') : '${arg ?? ''}');
  }
  return text;
}

/// Texte reçu du serveur (en français) : traduit s'il est connu, sinon affiché tel quel.
String trServer(String? fr) {
  if (fr == null || !lang.isArabic) return fr ?? '';
  final exact = serverArabic[fr] ?? arabic[fr];
  if (exact != null) return exact;
  for (final (pattern, translate) in serverPatterns) {
    final m = pattern.firstMatch(fr);
    if (m != null) return translate(m);
  }
  return fr;
}
