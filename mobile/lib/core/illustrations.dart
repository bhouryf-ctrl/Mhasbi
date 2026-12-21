// Fichier généré à partir de design/illustrations/rules.json : mêmes règles que le serveur (MenuIllustrations.php).

/// Photo d'illustration d'un article ou d'un produit (servie par le serveur sous /img/menu/{clé}.webp).
abstract final class Illustrations {
  static const _articles = [
    ('chicha', ['chicha', 'narguil', 'شيشة']),
    ('bambalouni', ['bambalouni', 'beignet', 'ftayer', 'donut', 'بمبالوني']),
    ('croissant', ['croissant', 'viennoiserie', 'pain au', 'brioche', 'chausson']),
    ('crepe', ['crêpe', 'crepe', 'gaufre', 'pancake']),
    ('gateau', ['gâteau', 'gateau', 'cake', 'tarte', 'pâtisserie', 'patisserie', 'dessert', 'fondant', 'tiramisu', 'cheesecake', 'baklawa', 'makroudh', 'mille-feuille']),
    ('glace', ['glace', 'sorbet', 'ice cream']),
    ('the-pignons', ['pignon', 'amande', 'بندق']),
    ('the-menthe', ['thé', 'infusion', 'tisane', 'verveine', 'menthe', 'شاي', 'تاي']),
    ('chocolat', ['chocolat', 'cacao', 'شكلاطة']),
    ('cappuccino', ['cappuccino', 'capucin', 'capussin', 'latte', 'crème', 'creme', 'direct', 'noisette', 'macchiato', 'كابوسان']),
    ('expresso', ['café', 'cafe', 'expresso', 'espresso', 'turc', 'قهوة']),
    ('citronnade', ['citronnade', 'citron', 'limonade', 'mojito', 'قازوز']),
    ('smoothie', ['smoothie', 'fraise', 'milkshake', 'frappé', 'frappe', 'fruits rouges']),
    ('jus-orange', ['jus', 'orange', 'cocktail', 'ananas', 'mangue', 'عصير']),
    ('soda', ['soda', 'canette', 'cola', 'boga', 'fanta', 'schweppes', 'sprite', 'gazeuse', 'apla']),
    ('citronnade', ['sirop']),
    ('eau', ['eau', 'water', 'safia', 'sabrine', 'ماء']),
    ('pizza', ['pizza']),
    ('sandwich', ['sandwich', 'panini', 'burger', 'chapati', 'baguette', 'mlawi', 'tacos', 'makloub', 'libanais', 'kafteji', 'fricassé', 'fricasse']),
    ('salade', ['salade', 'entrée']),
    ('omelette', ['omelette', 'oeuf', 'œuf', 'petit-déj', 'petit déj', 'ojja', 'brik', 'chakchouka']),
    (
      'plat',
      [
        'escalope',
        'poulet',
        'viande',
        'grillade',
        'brochette',
        'steak',
        'kebab',
        'côtelette',
        'merguez',
        'plat',
        'couscous',
        'poisson',
        'spaghetti',
        'pâtes',
        'pates',
        'lasagne',
        'riz',
        'kamounia',
        'lablabi',
      ],
    ),
  ];

  static const _products = [
    ('chicha', ['tabac', 'jirak', 'mo3assel', 'معسل', 'chicha']),
    ('grains-cafe', ['café', 'cafe', 'grain', 'moulu', 'expresso']),
    ('chocolat', ['chocolat', 'cacao']),
    ('lait', ['lait', 'crème', 'creme', 'chantilly']),
    ('soda', ['soda', 'canette', 'cola', 'boga', 'fanta', 'schweppes', 'apla']),
    ('eau', ['eau', 'safia']),
    ('the-menthe', ['thé', 'menthe', 'verveine']),
    ('jus-orange', ['orange', 'jus', 'citron']),
    ('croissant', ['croissant', 'viennoiserie']),
    ('gateau', ['gâteau', 'gateau', 'cake']),
  ];

  static String? _match(List<(String, List<String>)> rules, String text) {
    final t = text.toLowerCase();
    final tokens = t.split(RegExp(r"[\s,.'’()/+-]+")).where((s) => s.isNotEmpty).toList();
    for (final (key, words) in rules) {
      for (final w in words) {
        final hit = w.contains(' ') || w.runes.length > 4 ? t.contains(w) : tokens.any((tok) => tok == w || (tok.startsWith(w) && tok.runes.length <= w.runes.length + 2));
        if (hit) return key;
      }
    }
    return null;
  }

  /// Clé de l'illustration d'un article de la carte (toujours une : « defaut » sinon).
  static String article(String name, [String? category]) => _match(_articles, name) ?? _match(_articles, category ?? '') ?? 'defaut';

  /// Clé de l'illustration d'un produit du stock, ou null si aucune ne lui va.
  static String? product(String name) => _match(_products, name);

  static String url(String baseUrl, String key) => '$baseUrl/img/menu/$key.webp';
}
