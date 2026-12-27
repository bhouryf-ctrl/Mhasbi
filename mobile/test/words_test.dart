import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Les mots d'un métier ne s'écrivent pas dans les écrans : ils viennent du lexique du serveur (Lexicon.php).
/// Ce test bloque un « plat » ou « le café » écrit en dur, que verraient aussi une épicerie ou une boutique.
void main() {
  /// Termes officiels, familles reconnues par les calculs et pages réservées aux activités avec tables.
  const allowed = {
    'Cuisine', // famille enregistrée (jamais affichée telle quelle : trade.family)
    'Convention des cafés et restaurants : souvent 36,112 DT',
    'la grille des salaires annexée à la convention collective des cafés',
    // Pages des tables : elles n'existent que pour les activités avec un service en salle
    'Affecter les serveurs',
    'serveur : {0}',
    'Serveur de la table',
    'Sans serveur',
    'Serveurs',
    'Ventes par serveur',
    'Chiffre d\'affaires de chaque serveur',
    'Affectez les tables à vos serveurs, puis voyez le chiffre d\'affaires de chacun.',
    'Mhasbi · le comptable de poche des cafés, restaurants et commerces',
  };

  /// Écrans entiers réservés aux activités avec tables
  const roomOnly = ['table_servers_screen.dart', 'server_sales_view.dart'];

  test('aucun mot de métier écrit en dur dans les écrans', () {
    final literal = RegExp(r"\btr\(\s*'((?:[^'\\]|\\.)*)'");
    final trade = RegExp(
      r"\b(plats?|cuisine|cuisinier|fournil|serveurs?|serveuse|barman|chichas?|verres?|desserts?)\b|\b(le|du|au|un|votre|ce|mon) (café|restaurant|bar)(?![\wà-ÿ])|\bla (boulangerie|boutique|cuisine)\b|l['’]épicerie|de le |le épicerie",
      caseSensitive: false,
      unicode: true,
    );
    // Le serveur informatique n'est pas une personne
    final computer = RegExp(r'(du|Le|le|sur le) serveur( ne répond|\s*\(|\.|\s*:| :)|Serveur injoignable|introuvable sur le serveur|réglé sur le serveur|branché sur le serveur|Démarrage du serveur');
    final flat = RegExp(r'à plat');
    final found = <String>[];
    for (final f in [Directory('lib/screens'), Directory('lib/ui')].expand((d) => d.listSync(recursive: true)).whereType<File>()) {
      if (!f.path.endsWith('.dart') || roomOnly.any(f.path.endsWith)) continue;
      for (final m in literal.allMatches(f.readAsStringSync())) {
        final text = m[1]!.replaceAll(r"\'", "'");
        final read = text.replaceAll(computer, '').replaceAll(flat, '');
        if (!allowed.contains(text) && trade.hasMatch(read)) found.add('${f.path} : $text');
      }
    }
    expect(found, isEmpty, reason: found.join('\n'));
  });
}
