import 'models.dart';

/// Règle de prix en cours pour cet article (« Happy hour ») ; null : prix de la carte.
/// Calculée sur l'appareil : le prix change à l'heure dite, même sans réseau. Le serveur applique la même règle.
Json? timedRule(Json article, {DateTime? at}) {
  final now = at ?? DateTime.now();
  final clock = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  final before = now.weekday == 1 ? 7 : now.weekday - 1;
  for (final r in ((article['timedPrices'] as List?) ?? const []).cast<Json>()) {
    final days = (r['days'] as List).cast<int>();
    final from = r['from'] as String, to = r['to'] as String;
    final started = clock.compareTo(from) >= 0, over = clock.compareTo(to) >= 0;
    // Passe minuit : après minuit, c'est encore la soirée de la veille
    final on = from.compareTo(to) < 0 ? days.contains(now.weekday) && started && !over : (days.contains(now.weekday) && started) || (days.contains(before) && !over);
    if (on) return r;
  }
  return null;
}

/// Prix de vente de l'article en ce moment, en millimes (au kilo s'il se vend au poids).
int priceNow(Json? article, {DateTime? at}) => article == null ? 0 : timedRule(article, at: at)?['price'] as int? ?? article['salePrice'] as int? ?? 0;
