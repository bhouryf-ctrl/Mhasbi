/// Polices qui ne doivent pas retarder l'ouverture : sur le web, Flutter télécharge toutes les polices déclarées
/// dans pubspec.yaml avant d'afficher quoi que ce soit.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const _package = 'material_symbols_icons';

/// L'application ne dessine que les icônes « rounded ». Les deux autres familles du paquet, dont rien ne se sert,
/// resteraient entières (19 Mo) : en citer une seule icône suffit pour que la construction les réduise à presque rien.
const _outlined = IconData(0xe5ca, fontFamily: 'MaterialSymbolsOutlined', fontPackage: _package);
const _sharp = IconData(0xe5ca, fontFamily: 'MaterialSymbolsSharp', fontPackage: _package);

@pragma('dart2js:noInline')
@pragma('vm:never-inline')
List<IconData> _unusedFamilies() => [_outlined, _sharp];

/// À appeler au lancement, pour que la construction voie ces deux icônes.
void shrinkUnusedIconFonts() => debugUnusedIconFamilies = _unusedFamilies().length;

int debugUnusedIconFamilies = 0;

const _arabic = {
  'IBMPlexSansArabic': ['IBMPlexSansArabic-400', 'IBMPlexSansArabic-500', 'IBMPlexSansArabic-600', 'IBMPlexSansArabic-700'],
  'NotoSansArabic': ['NotoSansArabic-Regular', 'NotoSansArabic-SemiBold', 'NotoSansArabic-Bold'],
};

Future<void>? _arabicLoading;

/// Lettres arabes : avant le premier écran si l'interface est en arabe, juste après sinon (noms de produits, logo).
/// Les textes déjà affichés se redessinent tout seuls. Un échec (réseau coupé) n'empêche jamais d'ouvrir.
Future<void> loadArabicFonts() => _arabicLoading ??= () async {
  try {
    await Future.wait([
      for (final MapEntry(key: family, value: files) in _arabic.entries)
        () {
          final loader = FontLoader(family);
          for (final file in files) {
            loader.addFont(rootBundle.load('assets/fonts/$file.ttf'));
          }
          return loader.load();
        }(),
    ]);
  } catch (_) {
    _arabicLoading = null;
  }
}();
