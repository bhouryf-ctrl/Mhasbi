import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mhasbi/core/i18n.dart';
import 'package:mhasbi/core/msa.dart';
import 'package:mhasbi/core/msa_server.dart';

/// Contenu d'un texte Dart entre guillemets : « \' » → « ' », « \n » → retour à la ligne.
String _value(String body) => body.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1] == 'n' ? '\n' : m[1]!);

Set<String> _slots(String text) => {for (final m in RegExp(r'\{(\d+)!?\}').allMatches(text)) m[1]!};

void main() {
  setUp(() => lang.code = 'arb');
  tearDown(() => lang.code = 'fr');

  test('aucun texte de l\'application ne manque en arabe standard', () {
    final call = RegExp(r"\btr\(\s*'((?:[^'\\]|\\.)*)'");
    final missing = <String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in call.allMatches(f.readAsStringSync())) {
        final text = _value(m[1]!);
        // Un texte calculé (avec \$) n'est pas une clé
        if (!text.contains(r'$') && !standardArabic.containsKey(text) && !standardServer.containsKey(text)) missing.add('${f.path} : $text');
      }
    }
    expect(missing, isEmpty, reason: 'À ajouter dans lib/core/msa.dart :\n${missing.join('\n')}');
  });

  test('les mots de chaque activité ont leur traduction', () {
    final literal = RegExp(r"(?<==>|\[|, |\? |: )\s*'((?:[^'\\\n]|\\.)*)'");
    final lexicon = File('../backend/src/Service/Trade/Lexicon.php').readAsStringSync();
    final missing = {
      for (final m in literal.allMatches(lexicon))
        if (RegExp(r'^[^\n]*[ éèàÉÀ][^\n]*$').hasMatch(m[1]!) && !m[1]!.contains(r'\\') && trServer(_value(m[1]!)) == _value(m[1]!)) _value(m[1]!),
    };
    expect(missing, isEmpty);
  });

  test('une traduction n\'invente pas de valeur', () {
    for (final MapEntry(key: fr, value: ar) in {...standardArabic, ...standardServer}.entries) {
      expect(_slots(fr).containsAll(_slots(ar)), isTrue, reason: '$fr → $ar');
      expect(ar.trim(), isNotEmpty, reason: fr);
    }
  });

  test('messages du serveur avec des valeurs', () {
    expect(trServer('« Café crème » : stock insuffisant, le stock passe sous zéro. Vérifiez le comptage ou saisissez la facture d\'achat.'), startsWith('« Café crème »: المخزون غير كافٍ'));
    expect(trServer('Le tiroir contient 12,500 DT.'), contains('د.ت'));
    expect(trServer('« Paie » n\'est pas activé pour votre établissement. Contactez Mhasbi pour l\'ouvrir.'), contains('« ${tr('Paie')} »'));
    // Un nom inconnu reste tel quel, un texte inconnu aussi
    expect(trServer('Bonjour Amira !'), 'مرحبًا Amira!');
    expect(trServer('Expresso double'), 'Expresso double');
    expect(trServer('Mars'), 'Mars');
    expect(trServer('décembre 2026'), 'ديسمبر 2026');
  });

  test('un message du serveur sur plusieurs lignes est traduit ligne par ligne', () {
    final text = trServer('Sba7 el khir Amira ! Hedha el briefing mta3 lyoum :\n• Kol chay mrigel, nhar zin !');
    expect(text, 'صباح الخير Amira! هذا ملخّص اليوم:\n• كل شيء على ما يرام، يومًا سعيدًا!');
  });

  test('le nom compté s\'accorde avec le nombre', () {
    expect(standardCounts('5 صنف'), '5 أصناف');
    expect(standardCounts('348 أصناف'), '348 صنفًا');
    expect(standardCounts('1 440 وحدات'), '1 440 وحدة');
    expect(standardCounts('8 منتجات من 51'), '8 منتجات من 51');
    // Devant un adjectif, rien ne change
    expect(standardCounts('14 منتجات جديدة'), '14 منتجات جديدة');
    expect(standardCounts('10,5 أيام'), '10,5 أيام');
  });

  test('caisses et jours envoyés par le serveur', () {
    expect(trServer('Caisse Soir (espèces)'), 'صندوق المساء (نقدًا)');
    expect(tr('{0} derniers {1}', ['4', 'dimanches']), isNot(contains('dimanches')));
  });

  test('une longue phrase inconnue ne passe pas par un motif trop court', () {
    const text = 'Une phrase que personne n\'a encore traduite, avec une charge au milieu et beaucoup d\'autres mots autour pour la rendre longue.';
    expect(trServer(text), text);
  });

  test('le tounsi reste à part', () {
    final standard = tr('Enregistrer');
    lang.code = 'ar';
    expect(lang.isArabic, isTrue);
    expect(lang.isStandard, isFalse);
    expect(tr('Enregistrer'), isNot(standard));
  });
}
