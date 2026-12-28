import 'package:flutter_test/flutter_test.dart';
import 'package:mhasbi/core/timed_price.dart';

/// L'application change de prix à la même minute que le serveur (voir TimedPricesTest.php).
void main() {
  Map<String, dynamic> article(List<int> days, String from, String to, int price) => {
    'salePrice': 4500,
    'timedPrices': [
      {'name': 'Règle', 'days': days, 'from': from, 'to': to, 'price': price},
    ],
  };
  int at(Map<String, dynamic> a, String when) => priceNow(a, at: DateTime.parse(when));

  test('le prix baisse seulement pendant ses heures et ses jours', () {
    final a = article([1, 2, 3, 4, 5], '16:00', '19:00', 3600);
    expect(at(a, '2026-12-28 15:59'), 4500);
    expect(at(a, '2026-12-28 16:00'), 3600);
    expect(at(a, '2026-12-28 19:00'), 4500);
    expect(at(a, '2026-12-27 17:00'), 4500);
  });

  test('une soirée passe minuit, dimanche soir compris', () {
    final a = article([7], '22:00', '02:00', 5200);
    expect(at(a, '2026-12-27 23:00'), 5200);
    expect(at(a, '2026-12-28 01:59'), 5200);
    expect(at(a, '2026-12-28 02:00'), 4500);
    expect(at(a, '2026-12-27 01:00'), 4500);
  });

  test('sans règle, le prix de la carte', () => expect(at({'salePrice': 1500}, '2026-12-28 17:00'), 1500));
}
