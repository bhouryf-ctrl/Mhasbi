import 'package:flutter_test/flutter_test.dart';
import 'package:mhasbi/core/models.dart';
import 'package:mhasbi/core/voice_parser.dart';

Product product(int id, String name, String unit, {int? container}) => Product.fromJson({'id': id, 'name': name, 'unit': unit, 'quantity': 0, 'display': '', 'value': 0, 'containerSize': container});

Category category(int id, String name) => Category.fromJson({'id': id, 'name': name});

void main() {
  final parser = VoiceParser(
    products: [
      product(1, 'Lait demi-écrémé', 'ml'),
      product(2, 'Lait concentré sucré', 'g'),
      product(3, 'Sirop de fraise', 'ml', container: 700),
      product(4, 'Canette de soda', 'u'),
      product(5, 'Café grain', 'g'),
      product(6, 'Croissant', 'u'),
    ],
    categories: [category(10, 'Électricité, eau, gaz'), category(11, 'Fournitures et emballages'), category(12, 'Autres charges'), category(13, 'Internet et téléphone')],
  );

  VoiceLoss loss(String s) => parser.parse(s) as VoiceLoss;
  VoiceExpense expense(String s) => parser.parse(s) as VoiceExpense;

  test('pertes : produit, quantité en unité de base, motif', () {
    final milk = loss('2 litres de lait renversés');
    expect(milk.product!.id, 1);
    expect(milk.quantity, 2000);
    expect(milk.reason, 'Renversé');

    expect(loss('une bouteille de sirop de fraise cassée').quantity, 700);
    expect(loss('une bouteille de sirop de fraise cassée').reason, 'Casse');
    expect(loss('trois canettes de soda offertes'), isA<VoiceLoss>().having((l) => l.quantity, 'quantité', 3).having((l) => l.reason, 'motif', 'Offert'));
    expect(loss('500 g de café grain périmé').quantity, 500);
    expect(loss('un litre et demi de lait tourné').quantity, 1500);
    expect(loss('deux kilos de lait concentré périmés').product!.id, 2);
    expect(loss('4 croissants jetés').quantity, 4);
  });

  test('perte sans produit connu : le motif est gardé', () {
    final l = loss('trois verres cassés');
    expect(l.product, isNull);
    expect(l.reason, 'Casse');
  });

  test('dépenses : montant en millimes, libellé, catégorie', () {
    final gas = expense('payé la bouteille de gaz 25 dinars');
    expect(gas.amount, 25000);
    expect(gas.category!.id, 10);
    expect(gas.label, 'Bouteille de gaz');

    expect(expense('gobelets 12,500 dt').amount, 12500);
    expect(expense('gobelets 12,500 dt').category!.id, 11);
    expect(expense('recharge Ooredoo 15 dinars 500').amount, 15500);
    expect(expense('recharge Ooredoo 15 dinars 500').category!.id, 13);
    expect(expense('acheté du papier 800 millimes').amount, 800);
    expect(expense('acheté une serrure 40').category!.id, 12);
    expect(expense('acheté une serrure 40').amount, 40000);
  });

  test('phrase incomprise', () {
    expect(parser.parse('bonjour'), isA<VoiceUnknown>());
  });
}
