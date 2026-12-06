import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/ui/article_image.dart';

void main() {
  test('illustration selon le produit', () {
    IconData icon(String name, [String? category]) => ArticleImage.illustration(name, category).$1;
    expect(icon('Expresso', 'Boissons chaudes'), Icons.coffee);
    expect(icon('Spaghetti bolognaise', 'Plats'), Icons.ramen_dining);
    expect(icon('Escalope de poulet', 'Plats'), Icons.kebab_dining);
    expect(icon('Salade tunisienne', 'Entrées'), Icons.eco);
    expect(icon('Sandwich poulet', 'Sandwichs'), Icons.lunch_dining);
    expect(icon('Eau minérale', 'Boissons'), Icons.water_drop);
    expect(icon('Gâteau au chocolat (part)', 'Pâtisseries'), Icons.cake);
    expect(icon('Pain au chocolat', 'Viennoiseries'), Icons.bakery_dining);
    expect(icon('Chocolat chaud', 'Boissons chaudes'), Icons.local_cafe);
    expect(icon('Baguette', 'Pains'), Icons.lunch_dining);
    expect(icon('Tarte aux pommes', 'Pâtisseries'), Icons.cake);
  });
}
