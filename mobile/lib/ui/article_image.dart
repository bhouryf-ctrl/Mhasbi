import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/illustrations.dart';
import '../core/session.dart';
import 'widgets.dart';

/// Image d'un article : sa photo si elle existe, sinon une photo d'illustration selon l'article (ou un dessin hors ligne).
class ArticleImage extends StatefulWidget {
  const ArticleImage({super.key, required this.articleId, required this.name, this.category, this.hasPhoto = false, this.iconSize = 44, this.stock = true, this.decodeHeight});

  final int articleId;
  final String name;
  final String? category;
  final bool hasPhoto;
  final double iconSize;

  /// Sans photo de l'établissement : photo d'illustration, ou (caisse) l'icône et la couleur de la catégorie.
  final bool stock;

  /// Hauteur affichée : l'image est lue à cette taille, pour des listes longues qui défilent sans peine.
  final double? decodeHeight;

  static final _cache = <int, Future<Uint8List>>{};

  /// Oublie la photo gardée en mémoire (après un changement).
  static void forget(int articleId) => _cache.remove(articleId);

  /// Icône et couleur selon le nom ou la catégorie de l'article.
  static (IconData, Color) illustration(String name, String? category) {
    final text = '${name.toLowerCase()} ${(category ?? '').toLowerCase()}';
    bool has(List<String> words) => words.any(text.contains);
    if (has(['gâteau', 'gateau', 'cake', 'tarte', 'patisserie', 'pâtisserie', 'dessert'])) return (Symbols.cake_rounded, const Color(0xFF5C84DE));
    if (has(['croissant', 'viennoiserie', 'pain au', 'brioche'])) return (Symbols.bakery_dining_rounded, const Color(0xFFE0A100));
    if (has(['thé', 'the ', 'infusion', 'tisane', 'شاي'])) return (Symbols.emoji_food_beverage_rounded, const Color(0xFF2F55B8));
    if (has(['chocolat', 'cacao'])) return (Symbols.local_cafe_rounded, const Color(0xFF1F3A5F));
    if (has(['cappuccino', 'latte', 'crème', 'creme', 'noisette', 'direct'])) return (Symbols.coffee_rounded, const Color(0xFF5C84DE));
    if (has(['café', 'cafe', 'expresso', 'espresso', 'قهوة'])) return (Symbols.coffee_rounded, const Color(0xFF1F3A5F));
    if (has(['soda', 'canette', 'cola', 'boisson gazeuse'])) return (Symbols.local_drink_rounded, const Color(0xFF2F55B8));
    if (has(['jus', 'citronnade', 'orange', 'smoothie', 'cocktail'])) return (Symbols.local_bar_rounded, const Color(0xFFE0A100));
    if (has(['sirop'])) return (Symbols.local_bar_rounded, const Color(0xFF5C84DE));
    // « eau » seul (pas « gâteau », « plateau »)
    if (RegExp(r'\beau\b').hasMatch(text) || has(['water'])) return (Symbols.water_drop_rounded, const Color(0xFF2F55B8));
    if (has(['sandwich', 'panini', 'burger', 'chapati', 'baguette', 'mlawi', 'tacos', 'makloub'])) return (Symbols.lunch_dining_rounded, const Color(0xFFE0A100));
    if (has(['pizza'])) return (Symbols.local_pizza_rounded, const Color(0xFF2F55B8));
    // Restaurant : plats
    if (has(['spaghetti', 'pâtes', 'pates', 'lasagne', 'macaroni', 'couscous'])) return (Symbols.ramen_dining_rounded, const Color(0xFFE0A100));
    if (has(['escalope', 'poulet', 'viande', 'grillade', 'brochette', 'steak', 'kebab', 'côtelette', 'merguez'])) return (Symbols.kebab_dining_rounded, const Color(0xFF1F3A5F));
    if (has(['poisson', 'daurade', 'loup', 'crevette', 'fruits de mer'])) return (Symbols.set_meal_rounded, const Color(0xFF2F55B8));
    if (has(['salade', 'entrée', 'entree'])) return (Symbols.eco_rounded, const Color(0xFF2F55B8));
    if (has(['soupe', 'chorba', 'lablabi', 'ojja'])) return (Symbols.soup_kitchen_rounded, const Color(0xFF5C84DE));
    if (has(['riz'])) return (Symbols.rice_bowl_rounded, const Color(0xFF1F3A5F));
    if (has(['croissant', 'viennoiserie', 'pain', 'brioche'])) return (Symbols.bakery_dining_rounded, const Color(0xFFE0A100));
    if (has(['glace'])) return (Symbols.icecream_rounded, const Color(0xFF5C84DE));
    if (has(['chicha', 'narguilé'])) return (Symbols.smoking_rooms_rounded, const Color(0xFF1F3A5F));
    if (has(['omelette', 'oeuf', 'œuf', 'petit-déjeuner', 'petit déjeuner'])) return (Symbols.egg_alt_rounded, const Color(0xFFE0A100));
    if (has(['plat'])) return (Symbols.dinner_dining_rounded, const Color(0xFF1F3A5F));
    if (has(['boisson'])) return (Symbols.local_drink_rounded, const Color(0xFF2F55B8));
    return (Symbols.shopping_bag_rounded, AppColors.accent);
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

  int? get _pixels => widget.decodeHeight == null ? null : (widget.decodeHeight! * MediaQuery.devicePixelRatioOf(context)).ceil();

  /// Sans photo de l'établissement : photo d'illustration selon l'article (servie par le serveur), sinon un dessin.
  Widget _drawing() {
    if (!widget.stock) return _icon();
    final key = Illustrations.article(widget.name, widget.category);
    return Image.network(
      Illustrations.url(SessionScope.api(context).baseUrl, key),
      cacheHeight: _pixels,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, sync) => sync || frame != null ? child : ColoredBox(color: AppColors.line.withValues(alpha: .4)),
      errorBuilder: (_, _, _) => _icon(),
    );
  }

  Widget _icon() {
    final (icon, color) = ArticleImage.illustration(widget.name, widget.category);
    return DecoratedBox(
      decoration: BoxDecoration(color: color.withValues(alpha: .10)),
      child: Center(
        child: Icon(icon, size: widget.iconSize, color: color),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_photo == null) return _drawing();
    return FutureBuilder<Uint8List>(
      future: _photo,
      builder: (context, snap) {
        if (snap.hasData && snap.data!.isNotEmpty) {
          return Image.memory(snap.data!, cacheHeight: _pixels, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => _drawing());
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
      final type =
          file.mimeType ??
          (name.endsWith('.png')
              ? 'image/png'
              : name.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg');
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
    if (_busy) {
      return const Center(
        child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            // Sur téléphone, le navigateur ouvre aussi l'appareil photo
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _upload(ImageSource.camera),
                icon: const Icon(Symbols.photo_camera_rounded),
                label: Text(widget.hasPhoto ? tr('Nouvelle photo') : tr('Prendre une photo')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(onPressed: () => _upload(ImageSource.gallery), icon: const Icon(Symbols.image_rounded), label: Text(tr('Choisir une image'))),
            ),
          ],
        ),
        if (widget.hasPhoto)
          TextButton(
            onPressed: _remove,
            child: Text(tr('Retirer la photo'), style: TextStyle(color: AppColors.danger)),
          ),
      ],
    );
  }
}
