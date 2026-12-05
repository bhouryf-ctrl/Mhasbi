/// Traductions arabes des textes envoyés par le serveur : libellés, catégories créées
/// à l'inscription, messages d'erreur et alertes du planning.
/// Le serveur répond en français ; l'application traduit ce qu'elle reconnaît.
library;

/// Textes fixes.
const serverArabic = <String, String>{
  // Rôles, activités, modes de paiement, méthodes de valorisation
  'Propriétaire': 'المالك',
  'Gérant': 'المسيّر',
  'Employé': 'عامل',
  'Café, salon de thé': 'مقهى، صالون شاي',
  'Restaurant, fast-food': 'مطعم، أكلة سريعة',
  'Boulangerie, pâtisserie': 'مخبزة، مرطبات',
  'Épicerie, supérette': 'عطرية، مغازة صغيرة',
  'Boutique, commerce de détail': 'محل، تجارة تفصيل',
  'Autre activité': 'نشاط آخر',
  'Espèces': 'نقدًا',
  'Virement': 'تحويل بنكي',
  'Carte': 'بطاقة',
  'Chèque': 'صك',
  'PEPS (premier entré, premier sorti)': 'الوارد أولًا يُصرف أولًا',
  'CMUP (coût moyen unitaire pondéré)': 'الكلفة المتوسطة المرجّحة',
  'DEPS (dernier entré, premier sorti)': 'الوارد أخيرًا يُصرف أولًا',
  'Méthode non admise par les normes comptables : à utiliser pour le pilotage seulement.': 'طريقة غير مقبولة في المعايير المحاسبية: للمتابعة الداخلية فقط.',
  'Avance': 'تسبقة',
  'Solde': 'الباقي',
  // Catégories de charges créées à l'inscription
  'Achats de marchandises': 'شراءات البضائع',
  'Électricité, eau, gaz': 'الكهرباء، الماء، الغاز',
  'Loyer': 'الكراء',
  'Salaires': 'الأجور',
  'Charges sociales': 'الأعباء الاجتماعية',
  'Internet et téléphone': 'الإنترنت والهاتف',
  'Entretien et réparations': 'الصيانة والإصلاحات',
  'Fournitures et emballages': 'اللوازم والتغليف',
  'Frais bancaires': 'المصاريف البنكية',
  'Impôts et taxes': 'الضرائب والأداءات',
  "Intérêts d'emprunt": 'فوائد القروض',
  'Remboursement de crédit (capital)': 'تسديد القرض (الأصل)',
  'Autres charges': 'مصاريف أخرى',
  // Messages d'erreur
  'Adresse e-mail invalide.': 'بريد إلكتروني غير صالح.',
  'Ajoutez au moins un service.': 'أضف حصة واحدة على الأقل.',
  'Ajoutez au moins une photo du document.': 'أضف صورة واحدة على الأقل للوثيقة.',
  "Ajoutez d'abord les salariés de l'équipe.": 'أضف أولًا عمّال الفريق.',
  'Ce mois est passé : choisissez le mois en cours ou un mois à venir.': 'هذا الشهر انقضى: اختر الشهر الجاري أو شهرًا قادمًا.',
  'Cette adresse e-mail a déjà un compte Mhasbi.': 'لهذا البريد الإلكتروني حساب في محاسبي.',
  'Cette clôture ne peut plus être modifiée.': 'لم يعد ممكنًا تعديل هذا الإغلاق.',
  'Cette facture ne peut plus être modifiée.': 'لم يعد ممكنًا تعديل هذه الفاتورة.',
  'Cette semaine a déjà un planning. Confirmez pour le remplacer.': 'لهذا الأسبوع جدول عمل. أكّد لتعويضه.',
  'Changez votre propre mot de passe depuis « Mon compte ».': 'غيّر كلمة عبورك من « حسابي ».',
  'Charge récurrente : modifiez son montant ou arrêtez le modèle plutôt que de la supprimer.': 'مصروف دوري: عدّل مبلغه أو أوقفه بدل حذفه.',
  'Choisissez une autre semaine.': 'اختر أسبوعًا آخر.',
  'Date au format AAAA-MM-JJ attendue.': 'التاريخ بصيغة سنة-شهر-يوم.',
  'Date du service obligatoire.': 'تاريخ الحصة إجباري.',
  'Heures par semaine : entre 1 et 84.': 'الساعات في الأسبوع: بين 1 و84.',
  'Indiquez la date.': 'أدخل التاريخ.',
  'Indiquez le salaire du mois.': 'أدخل أجر الشهر.',
  'Inscription impossible avec cette adresse. Si vous avez déjà un compte, connectez-vous.': 'التسجيل غير ممكن بهذا البريد. إن كان لديك حساب، سجّل الدخول.',
  'La caisse a déjà été comptée. Demandez au gérant de corriger le montant.': 'تم عدّ الصندوق مسبقًا. اطلب من المسيّر تصحيح المبلغ.',
  'La date de début doit précéder la date de fin.': 'يجب أن يسبق تاريخ البداية تاريخ النهاية.',
  'La période ne peut pas dépasser un an.': 'لا يمكن أن تتجاوز الفترة سنة.',
  'La quantité perdue doit être positive.': 'يجب أن تكون الكمية الضائعة موجبة.',
  "Le gérant peut seulement activer ou désactiver le compte d'un employé.": 'يمكن للمسيّر فقط تفعيل أو إيقاف حساب عامل.',
  'Le montant compté ne peut pas être négatif.': 'لا يمكن أن يكون المبلغ المعدود سالبًا.',
  'Le montant doit être positif.': 'يجب أن يكون المبلغ موجبًا.',
  'Le salaire ne peut pas être négatif.': 'لا يمكن أن يكون الأجر سالبًا.',
  'Le taux de TVA doit être compris entre 0 et 100.': 'يجب أن تكون نسبة الأداء على القيمة المضافة بين 0 و100.',
  'Les achats de marchandises passent par le scan des factures.': 'شراءات البضائع تمرّ عبر تصوير الفواتير.',
  'Mode de paiement inconnu.': 'طريقة دفع غير معروفة.',
  'Mot de passe actuel incorrect.': 'كلمة العبور الحالية غير صحيحة.',
  "Nombre d'enfants : entre 0 et 20.": 'عدد الأطفال: بين 0 و20.',
  'Seul le propriétaire peut modifier ce compte.': 'المالك وحده يمكنه تعديل هذا الحساب.',
  'Versement de salaire : annulez-le depuis la paie.': 'دفعة أجر: ألغها من شاشة الأجور.',
  'Vous ne pouvez pas retirer vos propres droits de propriétaire.': 'لا يمكنك سحب صلاحيات المالك من نفسك.',
  'Serveur injoignable. Vérifiez la connexion internet puis réessayez.': 'تعذّر الاتصال بالخادم. تحقّق من الإنترنت ثم أعد المحاولة.',
  'Le serveur ne répond pas. Réessayez dans un instant.': 'الخادم لا يستجيب. أعد المحاولة بعد لحظة.',
  "Pas de réseau, et plus assez de place sur l'appareil pour garder cet envoi.": 'لا توجد شبكة، ولا مساحة كافية في الجهاز لحفظ هذا الإرسال.',
  'Identifiants invalides.': 'بيانات الدخول غير صحيحة.',
  'Invalid credentials.': 'بيانات الدخول غير صحيحة.',
};

const _days = {'lun.': 'الاثنين', 'mar.': 'الثلاثاء', 'mer.': 'الأربعاء', 'jeu.': 'الخميس', 'ven.': 'الجمعة', 'sam.': 'السبت', 'dim.': 'الأحد'};
const _kinds = {'le matin': 'الصباح', "l'après-midi": 'بعد الظهر', 'le soir': 'المساء'};

/// « 3 fois » / « une fois » → « 3 مرات » / « مرة واحدة ».
String _times(String fr) => fr == 'une fois' ? 'مرة واحدة' : '${fr.replaceAll(' fois', '')} مرات';

/// « 49 h », « 7 h 30 » → avec l'heure en arabe.
String _hours(String fr) => fr.replaceAll(' h', ' س');

/// Messages avec des valeurs : motif reconnu → traduction.
final serverPatterns = <(RegExp, String Function(RegExpMatch))>[
  (RegExp(r'^(.+) : (.+) prévues pour (\d+) h au contrat\.$'), (m) => '${m[1]}: ${_hours(m[2]!)} مبرمجة مقابل ${m[3]} س في العقد.'),
  (RegExp(r'^(\S+) (\d+/\d+) · (.+) : il manque une personne\.$'), (m) => '${_days[m[1]] ?? m[1]} ${m[2]} · ${m[3]}: ينقص شخص.'),
  (RegExp(r'^(.+) : travaille (.+) en dehors de sa préférence \((.*)\), faute de remplaçant\.$'),
      (m) => '${m[1]}: يعمل ${_times(m[2]!)} خارج تفضيله (${_kinds[m[3]] ?? m[3]})، لغياب من يعوّضه.'),
  (RegExp(r'^(.+) : travaille (.+) un jour de repos souhaité\.$'), (m) => '${m[1]}: يعمل ${_times(m[2]!)} في يوم راحة مرغوب.'),
  (RegExp(r'^(.+) : habite loin mais ouvre tôt ou ferme tard (.+)\.$'), (m) => '${m[1]}: يسكن بعيدًا لكنه يفتح باكرًا أو يغلق متأخرًا ${_times(m[2]!)}.'),
  (RegExp(r'^(.+) : dépasse (.+) les heures de son contrat sur la semaine\.$'), (m) => '${m[1]}: يتجاوز ساعات عقده في الأسبوع ${_times(m[2]!)}.'),
  (RegExp(r'^Ce mois a déjà (\d+) service\(s\) au planning\. Confirmez pour les remplacer\.$'), (m) => 'لهذا الشهر ${m[1]} حصة في جدول العمل. أكّد لتعويضها.'),
  (RegExp(r"^Il y a déjà (\d+) service\(s\) prévus à partir d'aujourd'hui\. Confirmez pour les remplacer\.$"), (m) => 'توجد ${m[1]} حصة مبرمجة ابتداءً من اليوم. أكّد لتعويضها.'),
  (RegExp(r'^(.+) travaille déjà de (\S+) à (\S+) ce jour-là\.$'), (m) => '${m[1]} يعمل مسبقًا من ${m[2]} إلى ${m[3]} في ذلك اليوم.'),
  (RegExp(r'^(\w+) : obligatoire$'), (m) => '${m[1]}: إجباري'),
];
