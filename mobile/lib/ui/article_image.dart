import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import 'widgets.dart';

/// Image d'un article : sa photo si elle existe, sinon une illustration selon le produit.
class ArticleImage extends StatefulWidget {
  const ArticleImage({super.key, required this.articleId, required this.name, this.category, this.hasPhoto = false, this.iconSize = 44});

  final int articleId;
  final String name;
  final String? category;
  final bool hasPhoto;
  final double iconSize;

  static final _cache = <int, Future<Uint8List>>{};

  /// Oublie la photo gardée en mémoire (après un changement).
  static void forget(int articleId) => _cache.remove(articleId);

  /// Icône et couleur selon le nom ou la catégorie de l'article.
  static (IconData, Color) illustration(String name, String? category) {
    final text = '${name.toLowerCase()} ${(category ?? '').toLowerCase()}';
    bool has(List<String> words) => words.any(text.contains);
    if (has(['thé', 'the ', 'infusion', 'tisane', 'شاي'])) return (Icons.emoji_food_beverage, const Color(0xFF2E7D32));
    if (has(['chocolat', 'cacao'])) return (Icons.local_cafe, const Color(0xFF6D4C41));
    if (has(['cappuccino', 'latte', 'crème', 'creme', 'noisette', 'direct'])) return (Icons.coffee, const Color(0xFFA1887F));
    if (has(['café', 'cafe', 'expresso', 'espresso', 'قهوة'])) return (Icons.coffee, const Color(0xFF4E342E));
    if (has(['soda', 'canette', 'cola', 'boisson gazeuse'])) return (Icons.local_drink, const Color(0xFFC62828));
    if (has(['jus', 'citronnade', 'orange', 'smoothie', 'cocktail'])) return (Icons.local_bar, const Color(0xFFEF6C00));
    if (has(['sirop'])) return (Icons.local_bar, const Color(0xFFD81B60));
    if (has(['eau', 'water'])) return (Icons.water_drop, const Color(0xFF0277BD));
    if (has(['croissant', 'viennoiserie', 'pain', 'brioche'])) return (Icons.bakery_dining, const Color(0xFFF9A825));
    if (has(['gâteau', 'gateau', 'cake', 'tarte', 'patisserie', 'pâtisserie', 'dessert'])) return (Icons.cake, const Color(0xFFAD1457));
    if (has(['sandwich', 'panini', 'burger', 'chapati', 'baguette', 'mlawi'])) return (Icons.lunch_dining, const Color(0xFFE65100));
    if (has(['pizza'])) return (Icons.local_pizza, const Color(0xFFD84315));
    if (has(['glace', 'ice'])) return (Icons.icecream, const Color(0xFF8E24AA));
    if (has(['chicha', 'narguilé'])) return (Icons.smoking_rooms, const Color(0xFF546E7A));
    if (has(['omelette', 'oeuf', 'œuf', 'petit-déjeuner', 'petit déjeuner'])) return (Icons.egg_alt, const Color(0xFFF57F17));
    return (Icons.shopping_bag_outlined, AppColors.accent);
  }

  @override
  State<ArticleImage> createState() => _ArticleImageState();
}

class _ArticleImageState extends State<ArticleImage> {
  Future<Uint8List>? _photo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(ArticleImage old) {
    super.didUpdateWidget(old);
    if (old.articleId != widget.articleId || old.hasPhoto != widget.hasPhoto) _resolve();
  }

  void _resolve() {
    if (!widget.hasPhoto) {
      _photo = null;
      return;
    }
    final api = SessionScope.api(context);
    _photo = ArticleImage._cache.putIfAbsent(widget.articleId, () => api.bytes('/api/articles/${widget.articleId}/photo'));
  }

  Widget _drawing() {
    final (icon, color) = ArticleImage.illustration(widget.name, widget.category);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withValues(alpha: .10), color.withValues(alpha: .26)],
        ),
      ),
      child: Center(child: Icon(icon, size: widget.iconSize, color: color)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_photo == null) return _drawing();
    return FutureBuilder<Uint8List>(
      future: _photo,
      builder: (context, snap) {
        if (snap.hasData && snap.data!.isNotEmpty) {
          return Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => _drawing());
        }
        if (snap.hasError) {
          ArticleImage.forget(widget.articleId);
          return _drawing();
        }
        return ColoredBox(color: AppColors.line.withValues(alpha: .4));
      },
    );
  }
}
