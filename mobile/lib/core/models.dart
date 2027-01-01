/// Modèles des réponses de l'API. Montants en millimes, quantités en unité de base (g, ml, u).
library;

import 'i18n.dart';
import 'format.dart';

typedef Json = Map<String, dynamic>;

int? _int(dynamic v) => v == null ? null : (v as num).round();
double? _double(dynamic v) => v == null ? null : (v as num).toDouble();
List<Json> _list(dynamic v) => (v as List? ?? const []).cast<Json>();

class Subscription {
  Subscription.fromJson(Json j)
    : plan = j['plan'] as String?,
      planName = j['planName'] as String?,
      trial = j['trial'] as bool? ?? false,
      active = j['active'] as bool? ?? false,
      endsOn = j['endsOn'] as String?,
      daysLeft = j['daysLeft'] as int? ?? 0,
      pendingRequest = j['pendingRequest'] as bool? ?? false,
      readOnly = j['readOnly'] as bool? ?? false,
      readOnlyFrom = j['readOnlyFrom'] as String?,
      next = j['next'] as Json?;

  final String? plan;
  final String? planName;
  final bool trial;
  final bool active;
  final String? endsOn;
  final int daysLeft;
  final bool pendingRequest;

  /// Formule finie depuis plus de 15 jours : on consulte, on ne saisit plus.
  final bool readOnly;

  /// Premier jour en consultation seule, une fois la formule finie.
  final String? readOnlyFrom;

  /// Formule payée qui prendra le relais à la fin de l'actuelle : { planName, startsOn, endsOn }.
  final Json? next;

  /// « Ensuite : Pro du 1 janv. au 31 janv. », ou null.
  String? get nextText => next == null ? null : tr('Ensuite : {0} du {1} au {2}', [trServer(next!['planName'] as String?), date(next!['startsOn'] as String?), date(next!['endsOn'] as String?)]);

  /// À rappeler au propriétaire : essai ou abonnement qui se termine bientôt, ou terminé.
  bool get needsAttention => next == null && (!active || daysLeft <= 7);
}

class Me {
  Me.fromJson(Json j)
    : email = j['email'] as String,
      name = j['name'] as String?,
      displayName = j['displayName'] as String? ?? (j['email'] as String).split('@').first,
      role = j['role'] as String? ?? 'owner',
      _roleLabel = j['roleLabel'] as String? ?? tr('Propriétaire'),
      employeeId = j['employeeId'] as int?,
      eveningSummary = j['eveningSummary'] as bool? ?? false,
      cafe = j['cafe'] as String? ?? 'Mhasbi',
      cafeId = j['cafeId'] as int?,
      establishments = (j['establishments'] as List? ?? const []).cast<Json>(),
      draftKey = j['draftKey'] as String? ?? j['email'] as String,
      businessType = j['businessType'] as String? ?? 'cafe',
      _businessTypeLabel = j['businessTypeLabel'] as String? ?? '',
      transformsProducts = j['transformsProducts'] as bool? ?? true,
      makesPastries = j['makesPastries'] as bool? ?? false,
      managesTables = j['managesTables'] as bool? ?? false,
      loyalty = j['loyalty'] as Json?,
      words = j['words'] as Json? ?? const {},
      taxId = j['taxId'] as String?,
      autoReading = j['autoReading'] as bool? ?? true,
      ticketReading = j['ticketReading'] as bool? ?? j['autoReading'] as bool? ?? true,
      canCountSales = j['canCountSales'] as bool? ?? false,
      canSeeMoney = j['canSeeMoney'] as bool? ?? true,
      canHandover = j['canHandover'] as bool? ?? false,
      salesCountEnabled = j['salesCountEnabled'] as bool? ?? false,
      stockHidesArticles = j['stockHidesArticles'] as bool? ?? false,
      salesMode = j['salesMode'] as String?,
      salesModes = (j['salesModes'] as Map? ?? const {}).cast<String, bool>(),
      managerSeesMoney = j['managerSeesMoney'] as bool? ?? true,
      staffHandover = j['staffHandover'] as bool? ?? false,
      tipsTo = j['tipsTo'] as String? ?? 'team',
      tipsPayout = j['tipsPayout'] as String? ?? 'cash',
      salesCountAccountIds = (j['salesCountAccountIds'] as List? ?? const []).cast<int>(),
      tillAccountIds = (j['tillAccountIds'] as List?)?.cast<int>(),
      canUseTill = j['canUseTill'] as bool? ?? true,
      dayEndsAt = j['dayEndsAt'] as int? ?? 4,
      cashFloat = j['cashFloat'] as int? ?? 0,
      mustChangePassword = j['mustChangePassword'] as bool? ?? false,
      twoFactor = j['twoFactor'] as bool? ?? false,
      _features = (j['features'] as Map? ?? const {}).cast<String, bool>(),
      _locked = (j['lockedFeatures'] as List? ?? const []).cast<String>().toSet(),
      subscription = j['subscription'] == null ? null : Subscription.fromJson(j['subscription'] as Json),
      menuUrl = j['menuUrl'] as String?,
      valuationMethod = j['valuationMethod'] as String? ?? 'fifo',
      _valuationMethodLabel = j['valuationMethodLabel'] as String? ?? '',
      _valuationWarning = j['valuationWarning'] as String?;

  final String email;
  final String? name;
  final String displayName;

  /// owner (propriétaire), manager (gérant) ou employee (employé).
  final String role;
  final String _roleLabel;
  String get roleLabel => trServer(_roleLabel);

  /// Personne du planning liée à ce compte.
  final int? employeeId;
  final bool eveningSummary;
  final String cafe;
  final int? cafeId;

  /// Propriétaire : ses établissements, celui-ci compris ({ id, name, businessType }).
  final List<Json> establishments;

  /// Ce compte dans cet établissement : ses brouillons gardés sur l'appareil ne s'ouvrent pas dans un autre.
  final String draftKey;

  bool get isOwner => role == 'owner';

  /// Salarié : saisies limitées (comptage des derniers jours, pas de chiffres de l'établissement).
  bool get isEmployee => role == 'employee';

  /// Administrateur de Mhasbi : le back-office, sans établissement.
  bool get isAdmin => role == 'admin';

  /// Mot de passe provisoire : à remplacer avant d'utiliser l'application.
  final bool mustChangePassword;

  /// Double authentification active : la connexion demande aussi un code à 6 chiffres.
  final bool twoFactor;

  /// Fonctionnalités ouvertes par l'éditeur (back-office) ; absente = ouverte.
  final Map<String, bool> _features;
  bool has(String feature) => _features[feature] ?? true;

  /// Fonctionnalités qu'une autre formule ouvrirait.
  final Set<String> _locked;

  /// Montrée avec un cadenas (propriétaire seulement) : un appui mène aux formules.
  bool locked(String feature) => !has(feature) && isOwner && _locked.contains(feature);

  /// À montrer dans les menus : ouverte, ou proposée au propriétaire avec un cadenas.
  bool shows(String feature) => has(feature) || locked(feature);

  /// Abonnement de l'établissement (formule, essai, fin).
  final Subscription? subscription;

  /// Propriétaire ou gérant : tout le travail quotidien.
  bool get canManage => role != 'employee';
  final String businessType;
  final String _businessTypeLabel;
  String get businessTypeLabel => trServer(_businessTypeLabel);

  /// Café, restaurant, boulangerie : les ventes sortent du stock par recettes.
  final bool transformsProducts;

  /// Production du jour et commandes de gâteaux.
  final bool makesPastries;

  /// Plan de salle et QR codes des tables ouverts, quel que soit le mode de vente choisi.
  final bool managesTables;

  /// Fidélité ouverte : { mode, goal, maxPrice } ; null : fermée.
  final Json? loyalty;

  /// L'activité a des tables : ouvertes, ou dans une autre formule.
  bool get tablesExist => managesTables || _locked.contains('express_order');

  /// Matricule fiscal imprimé sur les tickets.
  final String? taxId;

  /// Les mots du métier, écrits par le serveur (voir core/trade.dart).
  final Json words;

  /// Lecture automatique des photos disponible sur le serveur (sinon, saisie à la main).
  final bool autoReading;

  /// Lecture automatique du ticket de caisse (une formule peut l'ouvrir sans les factures).
  final bool ticketReading;

  /// Extension « Comptage des ventes » : ce compte peut compter les ventes d'un service.
  final bool canCountSales;

  /// Bilan du mois, banque et caisse : le gérant seulement si le propriétaire le veut.
  final bool canSeeMoney;

  /// Fin de service (restant et casse) : les employés seulement si le propriétaire l'ouvre.
  final bool canHandover;
  final bool salesCountEnabled;

  /// Un article dont le stock est vide se grise tout seul
  final bool stockHidesArticles;

  /// Mode de vente choisi : count (comptage), tables (tables et QR code), register (caisse) ; null = pas choisi.
  final String? salesMode;

  /// Modes de vente que la formule permet.
  final Map<String, bool> salesModes;

  /// Réglages du propriétaire : le gérant voit l'argent du mois, les employés font la fin de service.
  final bool managerSeesMoney;
  final bool staffHandover;

  /// Caisse : comptes employés autorisés (null : toute l'équipe)
  final List<int>? tillAccountIds;
  final bool canUseTill;

  /// Heure de fin de la journée de vente (0 : minuit ; 4 : les ventes avant 4 h comptent pour la veille)
  final int dayEndsAt;

  /// Fond de caisse habituel (millimes)
  final int cashFloat;

  /// Pourboires de la caisse : au serveur (server) ou à l'équipe (team) ; en espèces (cash) ou sur la paie (payslip).
  final String tipsTo;
  final String tipsPayout;

  /// Comptes (gérant, employés) à qui le propriétaire a ouvert le comptage.
  final List<int> salesCountAccountIds;
  final String? menuUrl;
  final String valuationMethod;
  final String _valuationMethodLabel;
  String get valuationMethodLabel => trServer(_valuationMethodLabel);
  final String? _valuationWarning;
  String? get valuationWarning => _valuationWarning == null ? null : trServer(_valuationWarning);
}

class Issue {
  Issue.fromJson(Json j) : field = j['field'] as String, message = j['message'] as String;

  final String field;
  final String message;

  /// « lines.2.quantity » → 2 ; null si le point ne concerne pas une ligne.
  int? get line {
    final m = RegExp(r'^lines\.(\d+)').firstMatch(field);
    return m == null ? null : int.parse(m.group(1)!);
  }
}

class Product {
  Product.fromJson(Json j)
    : id = j['id'] as int,
      name = j['name'] as String,
      unit = j['unit'] as String,
      quantity = _int(j['quantity']) ?? 0,
      display = localizeStock(j['display'] as String),
      value = _int(j['value']) ?? 0,
      minThreshold = _int(j['minThreshold']) ?? 0,
      belowThreshold = j['belowThreshold'] as bool? ?? false,
      containerSize = _int(j['containerSize']),
      ordered = _int(j['ordered']) ?? 0,
      toOrder = j['toOrder'] as bool? ?? false,
      supplierId = j['supplierId'] as int?,
      shiftCheck = j['shiftCheck'] as bool? ?? false;

  final int id;
  final String name;
  final String unit;
  final int quantity;
  final String display;
  final int value;
  final int minThreshold;
  final bool belowThreshold;
  final int? containerSize;

  /// Déjà commandé et pas encore reçu, en unité de base
  final int ordered;

  /// Sous le minimum et pas encore commandé : la même liste dans Stock et dans Produits à commander
  final bool toOrder;

  /// Fournisseur choisi pour ce produit
  final int? supplierId;

  /// Ce qui manque pour revenir au minimum
  int get lack => minThreshold - quantity;

  /// Prix d'achat d'une unité de base, null quand le stock est vide
  double? get unitCost => quantity > 0 ? value / quantity : null;

  /// Compté à chaque fin de service (verres, chicha…).
  final bool shiftCheck;
}

class Movement {
  Movement.fromJson(Json j)
    : id = j['id'] as int? ?? 0,
      cancelled = j['cancelled'] == true,
      type = j['type'] as String,
      quantity = _int(j['quantity']) ?? 0,
      value = _int(j['value']) ?? 0,
      date = j['date'] as String,
      reason = j['reason'] as String?,
      label = j['label'] as String?;

  final int id;

  /// Annulé (ou annulation) : gardé dans l'historique, ne compte plus
  final bool cancelled;
  final String type;
  final int quantity;
  final int value;
  final String date;
  final String? reason;
  final String? label;

  static Map<String, String> get typeLabels => {'purchase': tr('Achat'), 'sale': tr('Ventes'), 'loss': tr('Perte'), 'inventory': tr('Inventaire'), 'opening': tr('Stock de départ')};
}

class Supplier {
  Supplier.fromJson(Json j) : id = j['id'] as int, name = j['name'] as String, taxId = j['taxId'] as String?, phone = j['phone'] as String?;

  final int id;
  final String name;
  final String? taxId;
  final String? phone;
}

class Category {
  Category.fromJson(Json j)
    : id = j['id'] as int,
      _name = j['name'] as String,
      accountCode = j['accountCode'] as String?,
      operatingExpense = j['operatingExpense'] as bool? ?? true,
      goods = j['goods'] as bool? ?? false;

  final int id;
  final String _name;

  /// Nom affiché (les catégories créées à l'inscription sont traduites).
  String get name => trServer(_name);

  /// Nom tel qu'enregistré (en français pour les catégories créées à l'inscription).
  String get rawName => _name;
  final String? accountCode;
  final bool operatingExpense;
  final bool goods;
}

class Article {
  Article.fromJson(Json j)
    : id = j['id'] as int,
      name = j['name'] as String,
      shortName = j['shortName'] as String?,
      category = j['category'] as String?,
      description = j['description'] as String?,
      salePrice = _int(j['salePrice']) ?? 0,
      vatRate = _int(j['vatRate']) ?? 0,
      visibleOnMenu = j['visibleOnMenu'] as bool? ?? false,
      soldByWeight = j['soldByWeight'] as bool? ?? false,
      hasPhoto = j['hasPhoto'] as bool? ?? false,
      _availability = j['availability'] as Json? ?? const {},
      recipe = _list(j['recipe']),
      options = _list(j['options']),
      station = j['station'] as String?,
      defaultStation = j['defaultStation'] as String?;

  final int id;
  final String name;

  /// Nom écrit sur les touches de la caisse et des commandes ; null : le nom complet
  final String? shortName;
  final String? category;
  final String? description;
  final int salePrice;
  final int vatRate;
  final bool visibleOnMenu;

  /// Vendu au poids : le prix est au kilo, la caisse demande les grammes
  final bool soldByWeight;
  final bool hasPhoto;

  final Json _availability;

  /// Grisé sur la carte : choisi à la main, ou plus de stock
  bool get unavailable => _availability['unavailable'] == true;
  bool get outByStock => _availability['by'] == 'stock';

  /// Grisé pour aujourd'hui seulement
  bool get backTomorrow => _availability['today'] == true;

  /// Remis en vente malgré le stock
  bool get keptOnSale => _availability['kept'] == true;

  /// Produits du stock qui manquent pour en faire un, même quand rien n'est grisé
  List<String> get missing => ((_availability['missing'] as List?) ?? const []).cast<String>();
  final List<Json> recipe;

  /// Groupes d'options proposés à la commande : { name, multiple, required, choices }
  final List<Json> options;

  /// Qui prépare : kitchen, bar, none ; null : d'après la catégorie
  final String? station;
  final String? defaultStation;
}

Map<String, String> get paymentMethods => {'cash': tr('Espèces'), 'transfer': tr('Virement'), 'card': tr('Carte'), 'cheque': tr('Chèque')};

/// Facture fournisseur lue puis vérifiée par le gérant.
class Invoice {
  Invoice.fromJson(Json j)
    : id = j['id'] as int,
      status = j['status'] as String,
      kind = j['kind'] as String? ?? 'goods',
      category = j['category'] == null ? null : Category.fromJson(j['category'] as Json),
      dueDate = j['dueDate'] as String?,
      overdue = j['overdue'] == true,
      paidOn = j['paidOn'] as String?,
      paymentMethod = j['paymentMethod'] as String?,
      dueOn = j['dueOn'] as String?,
      paidAmount = _int(j['paidAmount']) ?? 0,
      remaining = _int(j['remaining']) ?? 0,
      payments = _list(j['payments']),
      supplier = j['supplier'] == null ? null : Supplier.fromJson(j['supplier'] as Json),
      readSupplierName = j['readSupplierName'] as String?,
      number = j['number'] as String?,
      issuedOn = j['issuedOn'] as String?,
      totalExclTax = _int(j['totalExclTax']),
      totalTax = _int(j['totalTax']),
      stampDuty = _int(j['stampDuty']) ?? 0,
      totalInclTax = _int(j['totalInclTax']),
      warnings = [for (final w in j['warnings'] as List? ?? const []) trServer(w as String)],
      pageCount = j['pageCount'] as int? ?? 0,
      readingError = j['readingError'] as String?,
      lines = _list(j['lines']).map(InvoiceLine.fromJson).toList(),
      issues = _list(j['issues']).map(Issue.fromJson).toList();

  final int id;
  final String status;
  final String kind;
  final Category? category;
  final String? dueDate;

  /// Pas payée à temps, calculé par le serveur (sans échéance écrite : 30 jours après la date de facture)
  final bool overdue;
  final String? paidOn;
  final String? paymentMethod;

  /// Jour où elle doit être payée : l'échéance écrite, sinon 30 jours après la date de facture
  final String? dueOn;

  /// Payée en plusieurs fois : déjà payé, et ce qui reste dû
  final int paidAmount;
  final int remaining;
  final List<Json> payments;
  final Supplier? supplier;
  final String? readSupplierName;
  final String? number;
  final String? issuedOn;
  final int? totalExclTax;
  final int? totalTax;
  final int stampDuty;
  final int? totalInclTax;

  /// À confirmer avant de valider (montants incohérents, produit reçu à 0,000)
  final List<String> warnings;
  final int pageCount;

  /// Lecture automatique ratée : service, unreadable ou file ; null si tout va bien
  final String? readingError;
  final List<InvoiceLine> lines;
  final List<Issue> issues;

  bool get reading => status == 'reading';
  bool get toVerify => status == 'to_verify';
  bool get validated => status == 'validated';
  bool get paid => paidOn != null;
  String get supplierName => supplier?.name ?? readSupplierName ?? tr('Fournisseur inconnu');
  String get title => number == null ? supplierName : tr('{0} · n° {1}', [supplierName, number]);
}

class InvoiceLine {
  InvoiceLine.fromJson(Json j)
    : designation = j['designation'] as String,
      quantity = _double(j['quantity']) ?? 0,
      unit = j['unit'] as String?,
      unitPrice = _int(j['unitPrice']) ?? 0,
      total = _int(j['total']) ?? 0,
      productId = j['productId'] as int?,
      conversion = _double(j['conversion']),
      tracked = j['tracked'] as bool? ?? true,
      vatRate = j['vatRate'] as int?;

  InvoiceLine({required this.designation, this.quantity = 1, this.unit, this.unitPrice = 0, this.total = 0, this.productId, this.conversion, this.tracked = true, this.vatRate});

  String designation;
  double quantity;
  String? unit;
  int unitPrice;
  int total;
  int? productId;

  /// Combien d'unités de base (g, ml, u) contient une unité facturée.
  double? conversion;

  /// Faux : cette ligne n'entre pas dans le stock
  bool tracked;

  /// TVA de la ligne, quand elle a été saisie
  int? vatRate;

  Json toJson() => {
    'designation': designation,
    'quantity': quantity,
    'unit': unit,
    'unitPrice': unitPrice,
    'total': total,
    'productId': productId,
    'conversion': conversion,
    'tracked': tracked,
    'vatRate': vatRate,
  };
}

/// Bordereau de clôture de caisse.
class Closure {
  Closure.fromJson(Json j)
    : id = j['id'] as int,
      status = j['status'] as String,
      register = j['register'] as String? ?? '1',
      businessDate = j['businessDate'] as String?,
      totalCollected = _int(j['totalCollected']),
      cashAmount = _int(j['cashAmount']),
      cardAmount = _int(j['cardAmount']),
      countedCash = _int(j['countedCash']),
      covers = _int(j['covers']),
      averageTicket = _int(j['averageTicket']),
      expectedCash = _int(j['expectedCash']),
      sharedCash = _int(j['sharedCash']) ?? 0,
      countedWith = j['countedWith'] as String?,
      cashGap = _int(j['cashGap']),
      creditAmount = _int(j['creditAmount']) ?? 0,
      openingFloat = _int(j['openingFloat']),
      drawerBefore = j['drawerBefore'] as String?,
      drawerOuts = (_int(j['drawerOuts']) ?? 0) + (_int(j['dayOuts']) ?? 0),
      pageCount = j['pageCount'] as int? ?? 0,
      readingError = j['readingError'] as String?,
      lines = _list(j['lines']).map(SaleLine.fromJson).toList(),
      paymentChanges = _list(j['paymentChanges']),
      check = j['check'] as Json?,
      machine = j['machine'] as Json?,
      totalOnly = j['totalOnly'] == true,
      ticket = j['ticket'] == true,
      issues = _list(j['issues']).map(Issue.fromJson).toList();

  final int id;
  final String status;
  final String register;
  final String? businessDate;
  final int? totalCollected;
  final int? cashAmount;
  final int? cardAmount;
  final int? countedCash;
  final int? covers;
  final int? averageTicket;
  final int? expectedCash;

  /// Espèces d'autres ventes du jour tombées dans le même tiroir, comprises dans l'attendu
  final int sharedCash;

  /// Service avec lequel le tiroir de cette vente a déjà été compté
  final String? countedWith;
  final int? cashGap;

  /// Vendu à crédit ce jour-là (le client paiera plus tard)
  final int creditAmount;

  /// Fond de caisse laissé le matin, et sorties payées avec l'argent du tiroir
  final int? openingFloat;

  /// Service avec lequel le tiroir a déjà été compté ce jour-là : la monnaie de départ est à écrire
  final String? drawerBefore;
  final int drawerOuts;
  final int pageCount;

  /// Lecture automatique ratée : service, unreadable ou file ; null si tout va bien
  final String? readingError;
  final List<SaleLine> lines;

  /// Tickets et commandes dont le paiement a été changé après la vente (historique complet)
  final List<Json> paymentChanges;
  final List<Issue> issues;

  /// Ce ticket vérifie un comptage : les deux côte à côte. Null pour une vente ordinaire.
  final Json? check;

  /// Ce que dit le compteur de la machine à café, relevé avec le comptage
  final Json? machine;

  /// Ticket sans détail : une seule ligne porte le total
  final bool totalOnly;

  /// Points qui rendraient les ventes fausses : à corriger, ou à confirmer avant de valider
  List<Issue> get doubts => [
    for (final i in issues)
      if (const {'totalCollected', 'cashAmount', 'ticketDate', 'sameTicket', 'otherTicket', 'otherSales', 'photoGap'}.contains(i.field)) i,
  ];

  bool get reading => status == 'reading';
  bool get toVerify => status == 'to_verify';
  bool get validated => status == 'validated';

  /// Ticket d'une autre caisse, photographié ou recopié : son total fait foi
  final bool ticket;

  /// Vente comptée à la main : les montants viennent des quantités
  bool get handCounted => pageCount == 0 && !ticket;
}

class SaleLine {
  SaleLine.fromJson(Json j) : label = j['label'] as String, quantity = _int(j['quantity']) ?? 0, amount = _int(j['amount']), articleId = j['articleId'] as int?;

  SaleLine({required this.label, this.quantity = 1, this.amount, this.articleId});

  String label;
  int quantity;
  int? amount;
  int? articleId;

  Json toJson() => {'label': label, 'quantity': quantity, 'amount': amount, 'articleId': articleId};
}

class Expense {
  Expense.fromJson(Json j)
    : id = j['id'] as int,
      label = j['label'] as String,
      category = Category.fromJson(j['category'] as Json),
      date = j['date'] as String,
      amountExclTax = _int(j['amountExclTax']) ?? 0,
      vat = _int(j['vat']) ?? 0,
      amountInclTax = _int(j['amountInclTax']) ?? 0,
      withholding = _int(j['withholding']) ?? 0,
      supplierName = j['supplierName'] as String?,
      supplierTaxId = j['supplierTaxId'] as String?,
      hasReceipt = j['hasReceipt'] == true,
      deductibleVat = _int(j['deductibleVat']) ?? _int(j['vat']) ?? 0,
      dueDate = j['dueDate'] as String?,
      paidOn = j['paidOn'] as String?,
      paymentMethod = j['paymentMethod'] as String?,
      recurringId = j['recurringId'] as int?;

  final int id;
  final String label;
  final Category category;
  final String date;
  final int amountExclTax;
  final int vat;
  final int amountInclTax;

  /// Retenue à la source gardée pour l'État (loyer, honoraires) : le bénéficiaire reçoit le reste
  final int withholding;

  /// Fournisseur, matricule fiscal et photo de la facture : sans eux, la TVA ne se déduit pas
  final String? supplierName;
  final String? supplierTaxId;
  final bool hasReceipt;
  final int deductibleVat;
  final String? dueDate;
  final String? paidOn;
  final String? paymentMethod;
  final int? recurringId;
}

class RecurringExpense {
  RecurringExpense.fromJson(Json j)
    : id = j['id'] as int,
      label = j['label'] as String,
      category = Category.fromJson(j['category'] as Json),
      amountExclTax = _int(j['amountExclTax']) ?? 0,
      vat = _int(j['vat']) ?? 0,
      dayOfMonth = j['dayOfMonth'] as int,
      paymentMethod = j['paymentMethod'] as String?,
      paidAutomatically = j['paidAutomatically'] as bool? ?? false,
      active = j['active'] as bool? ?? true;

  final int id;
  final String label;
  final Category category;
  final int amountExclTax;
  final int vat;
  final int dayOfMonth;
  final String? paymentMethod;
  final bool paidAutomatically;
  final bool active;
}

/// Échéance à payer (facture ou charge).
class Due {
  Due.fromJson(Json j)
    : type = j['type'] as String,
      id = j['id'] as int,
      label = j['label'] as String,
      dueDate = j['dueDate'] as String,
      amount = _int(j['amount']) ?? 0,
      overdue = j['overdue'] as bool? ?? false;

  final String type;
  final int id;
  final String label;
  final String dueDate;
  final int amount;
  final bool overdue;
}
