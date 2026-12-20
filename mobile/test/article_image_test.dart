import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/ui/article_image.dart';

void main() {
  test('illustration selon le produit', () {
    IconData icon(String name, [String? category]) => ArticleImage.illustration(name, category).$1;
    expect(icon('Expresso', 'Boissons chaudes'), Symbols.coffee_rounded);
    expect(icon('Spaghetti bolognaise', 'Plats'), Symbols.ramen_dining_rounded);
    expect(icon('Escalope de poulet', 'Plats'), Symbols.kebab_dining_rounded);
    expect(icon('Salade tunisienne', 'Entrées'), Symbols.eco_rounded);
    expect(icon('Sandwich poulet', 'Sandwichs'), Symbols.lunch_dining_rounded);
    expect(icon('Eau minérale', 'Boissons'), Symbols.water_drop_rounded);
    expect(icon('Gâteau au chocolat (part)', 'Pâtisseries'), Symbols.cake_rounded);
    expect(icon('Pain au chocolat', 'Viennoiseries'), Symbols.bakery_dining_rounded);
    expect(icon('Chocolat chaud', 'Boissons chaudes'), Symbols.local_cafe_rounded);
    expect(icon('Baguette', 'Pains'), Symbols.lunch_dining_rounded);
    expect(icon('Tarte aux pommes', 'Pâtisseries'), Symbols.cake_rounded);
  });
}
