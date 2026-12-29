/// Qui prépare une commande : le bar, la cuisine ou les deux, et les mots du bouton qui la leur passe.
library;

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/trade.dart';
import 'dish_options.dart';

/// Postes concernés par des articles ; ceux choisis dans un menu comptent aussi. [all] : toute la carte.
Set<String> stationsOf(List<Json> articles, List<Json> options, List<Json> all) {
  final linked = {for (final o in options) ?o['articleId']};
  return {
    for (final a in articles) ?a['station'] as String?,
    if (linked.isNotEmpty)
      for (final a in all)
        if (linked.contains(a['id'])) ?a['station'] as String?,
  }..remove('none');
}

Set<String> cartStations(List<DishLine> cart, List<Json> all) => stationsOf([for (final l in cart) l.article], [for (final l in cart) ...l.options], all);

/// « Passer au bar », « Passer en cuisine », « Passer au bar et en cuisine » ; « Envoyer la commande » quand on ne sait pas.
String passLabel(Set<String> stations) => trade[switch ((stations.contains('bar'), stations.contains('kitchen'))) {
  (true, true) => 'toBoth',
  (true, false) => 'toBar',
  (false, true) => 'toKitchen',
  _ => 'sendOrder',
}];

/// Lignes rangées par poste, le bar d'abord : c'est lui qui sert en premier. Sans poste connu : une seule liste, sans titre.
List<(String?, List<DishLine>)> byStation(List<DishLine> cart) {
  if (cart.every((l) => l.article['station'] == null)) return [(null, cart)];
  final groups = [
    for (final (key, label) in [('bar', trade['bar']), ('kitchen', trade['kitchen']), ('none', tr('Sans préparation'))]) (label, [for (final l in cart) if ((l.article['station'] ?? 'none') == key) l]),
  ];
  return [for (final g in groups) if (g.$2.isNotEmpty) g];
}
