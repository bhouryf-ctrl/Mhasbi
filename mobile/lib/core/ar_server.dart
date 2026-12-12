/// Traductions en arabe tunisien des textes envoyés par le serveur : libellés, catégories créées
/// à l'inscription, messages d'erreur et alertes du planning.
/// Le serveur répond en français ; l'application traduit ce qu'elle reconnaît.
library;

/// Textes fixes.
const serverArabic = <String, String>{
  // Rôles, activités, modes de paiement, méthodes de valorisation
  'Propriétaire': 'مولى المحلّ',
  'Gérant': 'المسيّر',
  'Employé': 'خدّام',
  'Café, salon de thé': 'قهوة، صالون تاي',
  'Restaurant, fast-food': 'ريستو، فاست فود',
  'Boulangerie, pâtisserie': 'كوشة، حلواني',
  'Épicerie, supérette': 'عطّار، سوبيرات',
  'Boutique, commerce de détail': 'حانوت، بيع بالتفصيل',
  'Autre activité': 'نشاط آخر',
  'Espèces': 'كاش',
  'Virement': 'فيرمون',
  'Carte': 'كارت',
  'Chèque': 'شيك',
  'PEPS (premier entré, premier sorti)': 'أوّل داخل، أوّل خارج',
  'CMUP (coût moyen unitaire pondéré)': 'السوم المعدّل',
  'DEPS (dernier entré, premier sorti)': 'آخر داخل، أوّل خارج',
  'Méthode non admise par les normes comptables : à utiliser pour le pilotage seulement.': 'الطريقة هاذي موش مقبولة في المحاسبة : استعملها كان للمتابعة متاعك.',
  'Avance': 'تسبقة',
  'Solde': 'الباقي',
  // Catégories de charges créées à l'inscription
  'Achats de marchandises': 'شراء السلعة',
  'Électricité, eau, gaz': 'الضو، الماء، الغاز',
  'Loyer': 'الكراء',
  'Salaires': 'الشهريات',
  'Charges sociales': 'الكنام والضمان',
  'Internet et téléphone': 'الأنترنات والتليفون',
  'Entretien et réparations': 'الصيانة والتصليح',
  'Fournitures et emballages': 'اللوازم والتغليف',
  'Frais bancaires': 'مصاريف البنكة',
  'Impôts et taxes': 'الأداءات',
  "Intérêts d'emprunt": 'فوائد الكريدي',
  'Remboursement de crédit (capital)': 'خلاص الكريدي',
  'Autres charges': 'مصاريف أخرى',
  // Messages d'erreur
  'Adresse e-mail invalide.': 'الإيميل موش صحيح.',
  'Ajoutez au moins un service.': 'زيد على الأقل سرفيس.',
  'Ajoutez au moins une photo du document.': 'زيد على الأقل تصويرة للوثيقة.',
  "Ajoutez d'abord les salariés de l'équipe.": 'زيد الأوّل الخدّامة متاع الفريق.',
  'Ce mois est passé : choisissez le mois en cours ou un mois à venir.': 'الشهر هذا فات : اختار الشهر هذا ولا شهر جاي.',
  'Cette adresse e-mail a déjà un compte Mhasbi.': 'الإيميل هذا عندو ديجا حساب في محاسبي.',
  'Cette clôture ne peut plus être modifiée.': 'التسكيرة هاذي ما عادش تتبدّل.',
  'Cette facture ne peut plus être modifiée.': 'الفاتورة هاذي ما عادش تتبدّل.',
  'Cette semaine a déjà un planning. Confirmez pour le remplacer.': 'الجمعة هاذي فيها ديجا بلانينغ. أكّد باش تبدّلو.',
  'Changez votre propre mot de passe depuis « Mon compte ».': 'بدّل كلمة السرّ متاعك من « حسابي ».',
  'Charge récurrente : modifiez son montant ou arrêtez le modèle plutôt que de la supprimer.': 'مصروف يرجع كل شهر : بدّل المبلغ ولا وقّفو عوض ما تفسخو.',
  'Choisissez une autre semaine.': 'اختار جمعة أخرى.',
  'Date au format AAAA-MM-JJ attendue.': 'التاريخ لازم يكون سنة-شهر-نهار.',
  'Date du service obligatoire.': 'تاريخ السرفيس لازم.',
  'Heures par semaine : entre 1 et 84.': 'السوايع في الجمعة : بين 1 و84.',
  'Indiquez la date.': 'حطّ التاريخ.',
  'Indiquez le salaire du mois.': 'حطّ شهرية الشهر.',
  'Inscription impossible avec cette adresse. Si vous avez déjà un compte, connectez-vous.': 'ما تنجمش تتسجّل بالإيميل هذا. كان عندك حساب، ادخل.',
  'La caisse a déjà été comptée. Demandez au gérant de corriger le montant.': 'الكاسة تحسبت ديجا. اطلب من المسيّر يصلّح المبلغ.',
  'La date de début doit précéder la date de fin.': 'تاريخ البداية لازم يكون قبل تاريخ النهاية.',
  'La période ne peut pas dépasser un an.': 'المدّة ما تنجمش تفوت عام.',
  'La quantité perdue doit être positive.': 'الكمية اللي ضاعت لازم تكون موجبة.',
  "Le gérant peut seulement activer ou désactiver le compte d'un employé.": 'المسيّر ينجم كان يشعّل ولا يطفّي حساب خدّام.',
  'Le montant compté ne peut pas être négatif.': 'المبلغ المحسوب ما ينجمش يكون سالب.',
  'Le montant doit être positif.': 'المبلغ لازم يكون موجب.',
  'Le salaire ne peut pas être négatif.': 'الشهرية ما تنجمش تكون سالبة.',
  'Le taux de TVA doit être compris entre 0 et 100.': 'نسبة الـTVA لازم تكون بين 0 و100.',
  'Les achats de marchandises passent par le scan des factures.': 'شراء السلعة يتعدّى بتصوير الفواتير.',
  'Mode de paiement inconnu.': 'طريقة خلاص موش معروفة.',
  'Mot de passe actuel incorrect.': 'كلمة السرّ الحالية غالطة.',
  "Nombre d'enfants : entre 0 et 20.": 'عدد الصغار : بين 0 و20.',
  'Seul le propriétaire peut modifier ce compte.': 'كان مولى المحلّ ينجم يبدّل الحساب هذا.',
  'Versement de salaire : annulez-le depuis la paie.': 'خلاص شهرية : بطّلو من شاشة الشهريات.',
  'Vous ne pouvez pas retirer vos propres droits de propriétaire.': 'ما تنجمش تنحّي على روحك صلاحيات مولى المحلّ.',
  'Serveur injoignable. Vérifiez la connexion internet puis réessayez.': 'ما نجّمناش نوصلو للسرفور. ثبّت في الأنترنات وعاود.',
  'Le serveur ne répond pas. Réessayez dans un instant.': 'السرفور ما يجاوبش. عاود بعد شوية.',
  "Pas de réseau, et plus assez de place sur l'appareil pour garder cet envoi.": 'ما فمّاش ريزو، وما فمّاش بلاصة في التليفون باش نخبّيو البعثة هاذي.',
  'Identifiants invalides.': 'الإيميل ولا كلمة السرّ غالطين.',
  'Invalid credentials.': 'الإيميل ولا كلمة السرّ غالطين.',
};

const _days = {'lun.': 'الاثنين', 'mar.': 'الثلاثاء', 'mer.': 'الأربعاء', 'jeu.': 'الخميس', 'ven.': 'الجمعة', 'sam.': 'السبت', 'dim.': 'الأحد'};
const _kinds = {'le matin': 'الصباح', "l'après-midi": 'العشيّة', 'le soir': 'الليل'};

/// « 3 fois » / « une fois » → « 3 مرات » / « مرة واحدة ».
String _times(String fr) => fr == 'une fois' ? 'مرّة وحدة' : '${fr.replaceAll(' fois', '')} مرّات';

/// « 49 h », « 7 h 30 » → avec l'heure en arabe.
String _hours(String fr) => fr.replaceAll(' h', ' س');

/// Messages avec des valeurs : motif reconnu → traduction.
final serverPatterns = <(RegExp, String Function(RegExpMatch))>[
  (RegExp(r'^« (.+) » : stock insuffisant, le stock passe sous zéro\. Vérifiez le comptage ou saisissez la facture d.achat\.$'),
      (m) => '« ${m[1]} »: الستوك ما يكفيش، ولّى تحت الصفر. ثبّت في العدّ ولا دخّل فاتورة الشراء.'),
  (RegExp(r'^« (.+) » n.est pas activé pour votre établissement\. Contactez Mhasbi pour l.ouvrir\.$'),
      (m) => '« ${m[1]} » موش محلول لمحلّك. كلّم Mhasbi باش يحلّوهولك.'),
  (RegExp(r'^(.+) : (.+) prévues pour (\d+) h au contrat\.$'), (m) => '${m[1]}: ${_hours(m[2]!)} مبرمجة والعقد ${m[3]} س.'),
  (RegExp(r'^(\S+) (\d+/\d+) · (.+) : il manque une personne\.$'), (m) => '${_days[m[1]] ?? m[1]} ${m[2]} · ${m[3]}: ناقص واحد.'),
  (RegExp(r'^(.+) : travaille (.+) en dehors de sa préférence \((.*)\), faute de remplaçant\.$'),
      (m) => '${m[1]}: يخدم ${_times(m[2]!)} موش كيف ما يحبّ (${_kinds[m[3]] ?? m[3]})، خاطر ما فمّاش شكون يعوّضو.'),
  (RegExp(r'^(.+) : travaille (.+) un jour de repos souhaité\.$'), (m) => '${m[1]}: يخدم ${_times(m[2]!)} في نهار راحة يحبّو.'),
  (RegExp(r'^(.+) : habite loin mais ouvre tôt ou ferme tard (.+)\.$'), (m) => '${m[1]}: ساكن بعيد أما يحلّ بكري ولا يسكّر معطّل ${_times(m[2]!)}.'),
  (RegExp(r'^(.+) : dépasse (.+) les heures de son contrat sur la semaine\.$'), (m) => '${m[1]}: يفوت سوايع العقد متاعو في الجمعة ${_times(m[2]!)}.'),
  (RegExp(r'^Ce mois a déjà (\d+) service\(s\) au planning\. Confirmez pour les remplacer\.$'), (m) => 'الشهر هذا فيه ديجا ${m[1]} سرفيس في البلانينغ. أكّد باش تبدّلهم.'),
  (RegExp(r"^Il y a déjà (\d+) service\(s\) prévus à partir d'aujourd'hui\. Confirmez pour les remplacer\.$"), (m) => 'فمّا ديجا ${m[1]} سرفيس مبرمجين من اليوم. أكّد باش تبدّلهم.'),
  (RegExp(r'^(.+) travaille déjà de (\S+) à (\S+) ce jour-là\.$'), (m) => '${m[1]} يخدم ديجا من ${m[2]} لـ ${m[3]} في النهار هذاكا.'),
  (RegExp(r'^(\w+) : obligatoire$'), (m) => '${m[1]}: لازم'),
];
