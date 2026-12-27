/// Saisie vocale : une phrase dite (« 2 litres de lait renversés », « payé la STEG 85 dinars »)
/// devient une perte de stock ou une charge à vérifier avant d'enregistrer.
///
/// L'analyse se fait sur l'appareil, par règles, pour marcher aussi sans réseau.
library;

import 'models.dart';

sealed class VoiceEntry {
  const VoiceEntry(this.text);

  /// Phrase comprise, telle que reconnue.
  final String text;
}

/// Perte de stock : produit (null s'il n'est pas reconnu), quantité en unité de base.
class VoiceLoss extends VoiceEntry {
  const VoiceLoss(super.text, {this.product, this.quantity, required this.reason});

  final Product? product;
  final int? quantity;

  /// Motif proposé : Renversé, Casse, Périmé, Offert ou Perte.
  final String reason;
}

/// Petite dépense : libellé, montant en millimes, catégorie proposée.
class VoiceExpense extends VoiceEntry {
  const VoiceExpense(super.text, {required this.label, this.amount, this.category});

  final String label;
  final int? amount;
  final Category? category;
}

/// Phrase où ni produit ni montant n'ont été reconnus.
class VoiceUnknown extends VoiceEntry {
  const VoiceUnknown(super.text);
}

/// Minuscules, sans accents ni ponctuation (les lettres arabes sont gardées).
String normalize(String s) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
  final out = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    out.write(i >= 0 ? to[i] : ch);
  }
  return out.toString().replaceAll(RegExp(r'[’`]'), "'").replaceAll(RegExp(r"[^a-z0-9؀-ۿ,.'\s]"), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Mot au singulier, pour comparer « bouteilles » et « bouteille ».
String _stem(String w) => w.length > 3 && (w.endsWith('s') || w.endsWith('x')) ? w.substring(0, w.length - 1) : w;

const _words = {
  'un': 1, 'une': 1, 'deux': 2, 'trois': 3, 'quatre': 4, 'cinq': 5, 'six': 6, 'sept': 7, 'huit': 8, 'neuf': 9,
  'dix': 10, 'onze': 11, 'douze': 12, 'treize': 13, 'quatorze': 14, 'quinze': 15, 'seize': 16, 'vingt': 20,
  'trente': 30, 'quarante': 40, 'cinquante': 50, 'soixante': 60, 'cent': 100, 'mille': 1000,
  // Tunisien
  'واحد': 1, 'زوز': 2, 'ثلاثة': 3, 'ربعة': 4, 'خمسة': 5, 'ستة': 6, 'سبعة': 7, 'ثمنية': 8, 'تسعة': 9, 'عشرة': 10,
  // Arabe standard
  'اثنان': 2, 'اثنين': 2, 'ثلاث': 3, 'أربعة': 4, 'أربع': 4, 'خمس': 5, 'ست': 6, 'سبع': 7, 'ثمانية': 8, 'ثماني': 8, 'تسع': 9, 'عشر': 10, 'عشرون': 20, 'عشرين': 20,
};

/// Unités dites → (unité de base du produit, facteur), ou « container » pour bouteille, paquet…
const _units = <String, (String, num)>{
  'litre': ('ml', 1000),
  'l': ('ml', 1000),
  'لتر': ('ml', 1000),
  'ليترة': ('ml', 1000),
  'cl': ('ml', 10),
  'centilitre': ('ml', 10),
  'ml': ('ml', 1),
  'millilitre': ('ml', 1),
  'kilo': ('g', 1000),
  'kg': ('g', 1000),
  'kilogramme': ('g', 1000),
  'كيلو': ('g', 1000),
  'gramme': ('g', 1),
  'g': ('g', 1),
  'gr': ('g', 1),
  'غرام': ('g', 1),
  'bouteille': ('container', 1),
  'paquet': ('container', 1),
  'pack': ('container', 1),
  'boite': ('container', 1),
  'carton': ('container', 1),
  'sac': ('container', 1),
  'sachet': ('container', 1),
  'pot': ('container', 1),
  'canette': ('u', 1),
  'piece': ('u', 1),
  'unite': ('u', 1),
  'verre': ('u', 1),
  'tasse': ('u', 1),
  'دبوزة': ('container', 1),
  'قارورة': ('container', 1),
  'علبة': ('container', 1),
  'باكو': ('container', 1),
  'حبة': ('u', 1),
  'كاس': ('u', 1),
};

/// Motifs de perte : début de mot → motif (mêmes libellés que les puces de l'écran).
const _reasons = <String, String>{
  'renvers': 'Renversé',
  'tomb': 'Renversé',
  'coul': 'Renversé',
  'تكب': 'Renversé',
  'انسكب': 'Renversé',
  'طاح': 'Renversé',
  'cass': 'Casse',
  'brise': 'Casse',
  'تكسر': 'Casse',
  'انكسر': 'Casse',
  'مكسور': 'Casse',
  'perim': 'Périmé',
  'expir': 'Périmé',
  'pourri': 'Périmé',
  'moisi': 'Périmé',
  'tourne': 'Périmé',
  'jete': 'Périmé',
  'فسد': 'Périmé',
  'خامج': 'Périmé',
  'تلف': 'Périmé',
  'offert': 'Offert',
  'offre': 'Offert',
  'gratuit': 'Offert',
  'cadeau': 'Offert',
  'هدية': 'Offert',
  'perdu': 'Perte',
  'perte': 'Perte',
  'gaspill': 'Perte',
  'ضاع': 'Perte',
};

/// Mots qui annoncent une dépense.
const _expenseWords = ['paye', 'achete', 'regle', 'depense', 'facture', 'frais', 'dinar', 'dt', 'millime', 'خلصت', 'شريت', 'دفعت', 'اشتريت', 'دينار', 'مليم'];

/// Catégories de charges créées à l'inscription : mots qui les désignent.
const _categoryWords = <String, List<String>>{
  'Électricité, eau, gaz': ['electricite', 'steg', 'eau', 'sonede', 'gaz', 'bouteille de gaz', 'courant', 'ضو', 'ماء', 'قاز', 'كهرباء', 'غاز'],
  'Loyer': ['loyer', 'location', 'كراء'],
  'Internet et téléphone': ['internet', 'telephone', 'ooredoo', 'orange', 'telecom', 'recharge', 'wifi', 'انترنت', 'تلفون', 'هاتف'],
  'Entretien et réparations': ['reparation', 'repare', 'plombier', 'electricien', 'entretien', 'nettoyage', 'peinture', 'تصليح', 'إصلاح', 'صيانة'],
  'Fournitures et emballages': ['gobelet', 'sac', 'emballage', 'serviette', 'fourniture', 'paille', 'sucre en sachet', 'produit menager', 'javel', 'savon'],
  'Frais bancaires': ['banque', 'bancaire', 'agios'],
  'Impôts et taxes': ['impot', 'taxe', 'patente', 'municipal'],
};

class VoiceParser {
  VoiceParser({required this.products, required this.categories});

  final List<Product> products;
  final List<Category> categories;

  VoiceEntry parse(String said) {
    final text = normalize(said);
    final tokens = text.split(' ').where((t) => t.isNotEmpty).toList();
    final stems = tokens.map(_stem).toList();

    final reason = _reason(stems);
    final product = _product(stems);
    final money = _amount(tokens);
    final expenseHint = stems.any((s) => _expenseWords.any(s.startsWith));

    if (product != null && (reason != null || money == null)) {
      return VoiceLoss(said, product: product, quantity: _quantity(tokens, product), reason: reason ?? 'Perte');
    }
    if (money != null || expenseHint) {
      return VoiceExpense(said, label: _label(said), amount: money, category: _category(text));
    }
    if (reason != null) return VoiceLoss(said, reason: reason);
    return VoiceUnknown(said);
  }

  String? _reason(List<String> stems) {
    for (final s in stems) {
      for (final e in _reasons.entries) {
        if (s.startsWith(e.key)) return e.value;
      }
    }
    return null;
  }

  /// Produit dont le plus de mots (de 3 lettres ou plus) sont dans la phrase.
  Product? _product(List<String> stems) {
    Product? best;
    var bestScore = 0.0;
    for (final p in products) {
      final words = normalize(p.name).split(' ').where((w) => w.length >= 3).map(_stem).toList();
      if (words.isEmpty) continue;
      final hits = words.where(stems.contains).length;
      if (hits == 0) continue;
      // Tous les mots trouvés valent mieux qu'un seul : « lait concentré » avant « lait »
      final score = hits + hits / words.length;
      if (score > bestScore) {
        best = p;
        bestScore = score;
      }
    }
    return best;
  }

  /// Nombre dit en chiffres (« 2 », « 1,5 ») ou en lettres (« deux », « un litre et demi »).
  static num? _number(List<String> tokens, int at) {
    final t = tokens[at];
    final digits = num.tryParse(t.replaceAll(',', '.'));
    if (digits != null) return digits;
    if (t == 'demi' || t == 'نص') return .5;
    if (t == 'quart') return .25;
    return _words[t];
  }

  int? _quantity(List<String> tokens, Product product) {
    for (var i = 0; i < tokens.length; i++) {
      var n = _number(tokens, i);
      if (n == null) continue;
      // « deux litres et demi »
      var j = i + 1;
      final unitAt = j < tokens.length ? _units[_stem(tokens[j])] : null;
      if (unitAt != null) j++;
      if (j + 1 < tokens.length && tokens[j] == 'et' && tokens[j + 1] == 'demi') n += .5;
      // « un demi litre »
      if (j < tokens.length && tokens[j] == 'demi' && n == 1) n = .5;
      final unit = unitAt ?? (j < tokens.length ? _units[_stem(tokens[j])] : null);
      return _toBase(n, unit, product);
    }
    // « un demi-litre de lait » sans nombre devant
    final demi = tokens.indexOf('demi');
    if (demi >= 0 && demi + 1 < tokens.length) return _toBase(.5, _units[_stem(tokens[demi + 1])], product);
    return null;
  }

  int _toBase(num n, (String, num)? unit, Product product) {
    if (unit == null) {
      // Sans unité : pièces, ou litres / kilos pour un produit au poids ou au volume si le nombre est petit
      if (product.unit == 'u') return n.round();
      if (n < 20) return (n * 1000).round();
      return n.round();
    }
    final (kind, factor) = unit;
    if (kind == 'container') return (n * (product.containerSize ?? 1)).round();
    if (kind == product.unit) return (n * factor).round();
    return n.round();
  }

  /// Montant en millimes : « 85 dinars », « 12,500 dt », « 15 dinars 500 », « 800 millimes ».
  int? _amount(List<String> tokens) {
    for (var i = 0; i < tokens.length; i++) {
      final n = _number(tokens, i);
      if (n == null) continue;
      final next = i + 1 < tokens.length ? _stem(tokens[i + 1]) : '';
      if (next.startsWith('millime') || next == 'مليم') return n.round();
      if (next.startsWith('dinar') || next == 'dt' || next == 'د' || next == 'دينار' || next == 'tnd') {
        var millimes = (n * 1000).round();
        if (i + 2 < tokens.length) {
          final rest = num.tryParse(tokens[i + 2]);
          if (rest != null && rest < 1000 && rest == rest.roundToDouble()) millimes += rest.toInt();
        }
        return millimes;
      }
    }
    // Un seul nombre dans une phrase de dépense : on le prend en dinars
    final numbers = [
      for (var i = 0; i < tokens.length; i++)
        if (num.tryParse(tokens[i].replaceAll(',', '.')) != null) num.parse(tokens[i].replaceAll(',', '.')),
    ];
    if (numbers.length == 1 && tokens.any((t) => _expenseWords.any(normalize(t).startsWith))) return (numbers.single * 1000).round();
    return null;
  }

  Category? _category(String text) {
    for (final e in _categoryWords.entries) {
      if (e.value.any((w) => RegExp('(^| )${RegExp.escape(w)}').hasMatch(text))) {
        final found = categories.where((c) => c.rawName == e.key);
        if (found.isNotEmpty) return found.first;
      }
    }
    final other = categories.where((c) => c.rawName == 'Autres charges');
    return other.isEmpty ? null : other.first;
  }

  /// Libellé : la phrase sans le montant ni les verbes de paiement, avec une majuscule.
  static String _label(String said) {
    var s = said
        .replaceAll(RegExp(r'\d+([.,]\d+)?\s*(dinars?|dt|tnd|millimes?|د\.?ت|دينار|مليم)?(\s+\d{1,3}\b)?', caseSensitive: false), ' ')
        .replaceAll(RegExp(r"(^|\s)(j'ai |on a )?(pay[ée]s?|achet[ée]s?|r[ée]gl[ée]s?|d[ée]pens[ée]s?)(?=\s|$)", caseSensitive: false), ' ')
        .replaceAll(RegExp(r'^\s*(la|le|les|l|de|du|des|pour)\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    s = s.replaceAll(RegExp(r'^(la|le|les|de|du|des|pour)\s+', caseSensitive: false), '').replaceAll(RegExp(r"^l'"), '');
    if (s.isEmpty) return said.trim();
    return s[0].toUpperCase() + s.substring(1);
  }
}
