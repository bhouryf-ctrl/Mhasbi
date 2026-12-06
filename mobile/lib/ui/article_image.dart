import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/i18n.dart';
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
    if (has(['gâteau', 'gateau', 'cake', 'tarte', 'patisserie', 'pâtisserie', 'dessert'])) return (Icons.cake, const Color(0xFFAD1457));
    if (has(['croissant', 'viennoiserie', 'pain au', 'brioche'])) return (Icons.bakery_dining, const Color(0xFFF9A825));
    if (has(['thé', 'the ', 'infusion', 'tisane', 'شاي'])) return (Icons.emoji_food_beverage, const Color(0xFF2E7D32));
    if (has(['chocolat', 'cacao'])) return (Icons.local_cafe, const Color(0xFF6D4C41));
    if (has(['cappuccino', 'latte', 'crème', 'creme', 'noisette', 'direct'])) return (Icons.coffee, const Color(0xFFA1887F));
    if (has(['café', 'cafe', 'expresso', 'espresso', 'قهوة'])) return (Icons.coffee, const Color(0xFF4E342E));
    if (has(['soda', 'canette', 'cola', 'boisson gazeuse'])) return (Icons.local_drink, const Color(0xFFC62828));
    if (has(['jus', 'citronnade', 'orange', 'smoothie', 'cocktail'])) return (Icons.local_bar, const Color(0xFFEF6C00));
    if (has(['sirop'])) return (Icons.local_bar, const Color(0xFFD81B60));
    // « eau » seul (pas « gâteau », « plateau »)
    if (RegExp(r'\beau\b').hasMatch(text) || has(['water'])) return (Icons.water_drop, const Color(0xFF0277BD));
    if (has(['sandwich', 'panini', 'burger', 'chapati', 'baguette', 'mlawi', 'tacos', 'makloub'])) return (Icons.lunch_dining, const Color(0xFFE65100));
    if (has(['pizza'])) return (Icons.local_pizza, const Color(0xFFD84315));
    // Restaurant : plats
    if (has(['spaghetti', 'pâtes', 'pates', 'lasagne', 'macaroni', 'couscous'])) return (Icons.ramen_dining, const Color(0xFFC77800));
    if (has(['escalope', 'poulet', 'viande', 'grillade', 'brochette', 'steak', 'kebab', 'côtelette', 'merguez'])) return (Icons.kebab_dining, const Color(0xFF8D4004));
    if (has(['poisson', 'daurade', 'loup', 'crevette', 'fruits de mer'])) return (Icons.set_meal, const Color(0xFF00838F));
    if (has(['salade', 'entrée', 'entree'])) return (Icons.eco, const Color(0xFF43A047));
    if (has(['soupe', 'chorba', 'lablabi', 'ojja'])) return (Icons.soup_kitchen, const Color(0xFFBF360C));
    if (has(['riz'])) return (Icons.rice_bowl, const Color(0xFF6D4C41));
    if (has(['croissant', 'viennoiserie', 'pain', 'brioche'])) return (Icons.bakery_dining, const Color(0xFFF9A825));
    if (has(['glace'])) return (Icons.icecream, const Color(0xFF8E24AA));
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

/// Boutons « Prendre une photo », « Choisir une image » et « Retirer la photo » d'un article.
class ArticlePhotoActions extends StatefulWidget {
  const ArticlePhotoActions({super.key, required this.articleId, required this.hasPhoto, required this.onChanged});

  final int articleId;
  final bool hasPhoto;

  /// Appelé après l'envoi ou le retrait de la photo.
  final VoidCallback onChanged;

  @override
  State<ArticlePhotoActions> createState() => _ArticlePhotoActionsState();
}

class _ArticlePhotoActionsState extends State<ArticlePhotoActions> {
  bool _busy = false;

  int get _id => widget.articleId;

  Future<void> _upload(ImageSource source) async {
    final api = SessionScope.api(context);
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(source: source, imageQuality: 80, maxWidth: 900);
    } catch (_) {
      if (mounted) showError(context, ApiException(0, [tr('Impossible d\'ouvrir l\'appareil photo. Vérifiez l\'autorisation dans les réglages du téléphone.')]));
      return;
    }
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final name = file.name.toLowerCase();
      final type = file.mimeType ?? (name.endsWith('.png') ? 'image/png' : name.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
      await api.upload('/api/articles/$_id/photo', [UploadPage(file.name, await file.readAsBytes(), type)], const {}, 'photo');
      ArticleImage.forget(_id);
      if (!mounted) return;
      showDone(context, tr('Photo enregistrée.'));
      widget.onChanged();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    setState(() => _busy = true);
    try {
      await SessionScope.api(context).delete('/api/articles/$_id/photo');
      ArticleImage.forget(_id);
      if (mounted) widget.onChanged();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) return const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        // Sur téléphone, le navigateur ouvre aussi l'appareil photo
        Expanded(
          child: FilledButton.icon(
            onPressed: () => _upload(ImageSource.camera),
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(widget.hasPhoto ? tr('Nouvelle photo') : tr('Prendre une photo')),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _upload(ImageSource.gallery),
            icon: const Icon(Icons.image_outlined),
            label: Text(tr('Choisir une image')),
          ),
        ),
      ]),
      if (widget.hasPhoto) TextButton(onPressed: _remove, child: Text(tr('Retirer la photo'), style: const TextStyle(color: AppColors.danger))),
    ]);
  }
}
