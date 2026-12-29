/// Les mots du métier : « comment s'appelle la liste de vente ici ? ».
///
/// Le lexique est écrit à un seul endroit, sur le serveur (App\\Service\\Trade\\Lexicon) ; les écrans
/// demandent un mot par son nom, sans condition sur l'activité. Sans compte ouvert : des mots neutres.
library;

import 'i18n.dart';

class Trade {
  const Trade(this._words);

  final Map<String, dynamic> _words;

  static const _neutral = {
    'place': 'l\'établissement',
    'listTitle': 'Articles et prix',
    'listSub': 'Vos articles, au bon prix, avec leur stock',
    'onlineList': 'Prix en ligne',
    'menuGroup': 'Articles et prix',
    'itemTitle': 'Article',
    'addItem': 'Nouvel article',
    'searchItem': 'Rechercher un article',
    'exampleName': 'Mon établissement',
    'exampleItem': '',
    'kitchen': 'Préparation',
    'bar': 'Comptoir',
    'stations': 'Comptoir et préparation',
    'stationsSub': 'Les commandes à préparer, à laisser ouvert sur une tablette',
    'sendOrder': 'Envoyer la commande',
    'orderSent': 'Commande envoyée',
    'toKitchen': 'Passer en préparation',
    'toBar': 'Passer au comptoir',
    'toBoth': 'Passer au comptoir et en préparation',
    'addIngredient': 'Ajouter un ingrédient',
    'breakage': 'Articles abîmés… à chaque fin de service',
    'food': 'À manger',
    'starter': '',
  };

  /// Le mot, dans la langue de l'interface.
  String operator [](String key) => trServer(_words[key] as String? ?? _neutral[key] ?? '');

  /// Postes proposés : en arabe standard, le nom français est gardé dans les données et traduit à l'affichage,
  /// pour qu'un poste ne soit pas enregistré deux fois selon la langue de chacun.
  List<String> get posts => lang.isStandard ? (_words['posts'] as List? ?? const []).cast<String>() : list('posts');

  /// Des suggestions (catégories, postes) : à toucher, jamais imposées.
  List<String> list(String key) => [for (final w in (_words[key] as List? ?? const []).cast<String>()) trServer(w)];

  /// Ventes réparties en deux familles (« À manger » et « Boissons »), ou seulement par catégorie.
  /// Le coût vient d'une recette ; ailleurs, du prix d'achat de l'article suivi en stock.
  bool get hasRecipes => _words['costFrom'] != 'stock';

  bool get splitsByFamily => _words['splitBy'] != 'category';

  /// Nom affiché d'une famille de vente ; la valeur utilisée par les calculs reste « Cuisine » ou « Boissons ».
  String family(String value) => value == 'Cuisine' ? this['food'] : tr(value);
}

/// Mots de l'établissement connecté.
Trade trade = const Trade({});
