# Évaluation de la partie comptable et fiscale de Mhasbi

Décembre 2026. Évaluation faite en lisant le code du serveur (`backend/`), les modèles imprimables (`backend/templates/`), les tests et les écrans de l'application (`mobile/`). Elle se place du point de vue d'un expert-comptable tunisien qui suit des cafés et des restaurants.

**À lire avant tout.** Ce document ne remplace pas l'avis d'un expert-comptable inscrit à l'Ordre. Les taux et les dates changent avec chaque loi de finances. Quand une règle a pu changer en 2024, 2025 ou 2026, c'est écrit **« à vérifier »**. Les numéros d'articles de loi sont donnés pour aider le comptable à retrouver le texte. Il doit les confirmer.

---

## 1. Note globale : 5 / 10

**En une phrase :** Mhasbi tient déjà une vraie comptabilité en partie double, équilibrée, tirée des factures, des caisses et de la paie, avec une bonne paie tunisienne. Mais plusieurs réglages par défaut peuvent fausser la TVA déclarée : articles à 0 %, régime forfaitaire ignoré dans les écritures, mois déjà déclarés encore modifiables. Et une partie des obligations fiscales d'un café n'est pas couverte : retenues sur loyers et fournisseurs, TCL, acomptes, minimum d'impôt, stock en fin d'année.

Depuis l'évaluation précédente (`docs/EVALUATION.md`), il y a eu de vrais progrès : soldes de départ, bouton « J'ai payé » pour l'État, déclaration de TVA préparée, certificat de retenue sur salaires. Ce rapport ne reprend pas ces points.

---

## 2. Notes par domaine

| Domaine | Note |
|---|---|
| Tenue des comptes et plan comptable | 5 / 10 |
| TVA | 4 / 10 |
| Retenues à la source et paie | 6,5 / 10 |
| Autres taxes (timbre, TCL, FODEC…) | 2,5 / 10 |
| Trésorerie et rapprochement | 5 / 10 |
| États financiers (résultat et bilan) | 3,5 / 10 |
| Facturation et pièces justificatives | 5 / 10 |
| Calendrier et obligations déclaratives | 3,5 / 10 |
| Export vers l'expert-comptable | 6,5 / 10 |
| Clarté pour un gérant non comptable | 7 / 10 |

### 2.1 Tenue des comptes et plan comptable : 5 / 10

**Points forts**
- Vraie partie double. Chaque écriture est équilibrée, avec des journaux séparés : ventes, achats, opérations diverses, paie, trésorerie, à-nouveaux (`GeneralLedger.php:48`). Un test vérifie que le total des débits égale celui des crédits (`AccountingTest.php:226`).
- Les écritures viennent des documents validés, sans ressaisie : clôtures de caisse, factures, charges, paie, virements.
- Les comptes des catégories de charges peuvent être changés par le comptable (`AccountingController.php:55`).
- La paie, les salaires et les charges sociales ne peuvent pas être saisis en plus comme dépenses, ce qui évite de les compter deux fois (`AccountingController.php:383-386`).
- Une alerte signale les soldes impossibles : caisse négative, banque à découvert, fournisseur trop payé (`GeneralLedger.php:231`).

**Problèmes**
- Les écritures sont **recalculées à chaque consultation**. Elles ne sont jamais figées. Si on modifie une vieille facture, les comptes du passé changent sans trace (voir C3).
- Les numéros d'écriture changent selon la période affichée (`GeneralLedger.php:213-215`). Ils ne sont pas définitifs.
- Certains numéros de compte sont douteux par rapport au plan comptable tunisien (voir I6). Par exemple :
  - le compte 436 est utilisé pour la TFP et le FOPROLOS, alors que ses sous-comptes 43661 et 43662 servent pour la TVA ;
  - « Autres charges » est en 658, un compte qui relève des charges financières ;
  - « Impôts et taxes » est sur le compte « 66 », un numéro de classe et non un compte de détail.
- N'importe quel numéro de compte est accepté pour une catégorie, sans contrôle (`AccountingController.php:47`).
- Il n'y a pas de notion d'**exercice comptable**. Les résultats des mois précédents vont dans le compte 110 « report à nouveau », même s'ils sont de la même année (`GeneralLedger.php:386`).
- Il manque les comptes de stock (classe 3), d'immobilisations et d'amortissements (classe 2 et compte 68), d'emprunts (16), les provisions, et l'impôt sur les bénéfices.

### 2.2 TVA : 4 / 10

**Points forts**
- La TVA collectée est calculée par taux, article par article, à partir du prix TTC : TVA = TTC × taux / (100 + taux) (`AccountingReport.php:67-80`, `VatReturn.php:101`).
- Les remises accordées aux partenaires sont déduites de la base, ce qui est juste quand la remise est faite au moment de la vente (`VatReturn.php:133-137`).
- Le crédit de TVA est reporté sur les mois suivants (`VatReturn.php:70-80`).
- Une alerte signale les articles vendus à 0 % (`VatReturn.php:60`).
- Au régime forfaitaire, l'appli dit bien qu'il n'y a pas de déclaration mensuelle de TVA (`VatReturn.php:30-35`).
- Les dates limites sont justes en principe : le 15 du mois suivant pour une personne physique, le 28 pour une société (`VatReturn.php:53-56`). À vérifier chaque année dans le calendrier fiscal.
- Le compte de TVA déductible est soldé sur la TVA collectée à la fin de chaque mois (`GeneralLedger.php:194-209`).

**Problèmes**
- **Les articles sont créés à 0 % de TVA par défaut** (voir C1).
- **Au régime forfaitaire, les écritures séparent quand même la TVA** (voir C2).
- Deux chiffres de TVA différents pour le même mois, selon la page consultée (voir I1).
- La TVA des charges saisies à la main est déduite sans facture jointe et sans contrôle (voir I3).
- Il n'y a aucune règle pour la TVA qui ne se récupère pas. L'article 10 du Code de la TVA exclut notamment certains véhicules, le carburant de ces véhicules, et certains cadeaux et frais de réception.
- Il n'y a pas de prorata de déduction si le café a aussi des ventes exonérées.
- N'importe quel taux entre 0 et 100 % est accepté (`CatalogController.php:205-209`), au lieu des seuls taux légaux (0, 7, 13 ou 19 %, à vérifier selon la loi de finances en vigueur).
- La TVA déductible d'une facture n'est pas ventilée selon ce qu'exige la déclaration (immobilisations, autres biens et services).

### 2.3 Retenues à la source et paie : 6,5 / 10

**Points forts**
- Paie tunisienne sérieuse (`TunisianPayroll.php`) :
  - CNSS : 9,18 % pour le salarié et 16,57 % pour l'employeur ;
  - accident du travail : taux réglable par café ;
  - TFP à 2 %, taux des activités non industrielles ;
  - FOPROLOS à 1 % ;
  - IRPP selon le barème de la LF 2025 (`TunisianPayroll.php:43`), avec frais professionnels de 10 % plafonnés à 2 000 DT, chef de famille 300 DT et 100 DT par enfant (4 au plus) ;
  - CSS de 0,5 % au-delà de 5 000 DT par an (`TunisianPayroll.php:123`).
  - Les taux sont **datés** (`TunisianPayroll.php:57`), ce qui permet d'ajouter un nouveau barème sans fausser les anciens bulletins.
- L'écriture de paie est juste dans son principe (`GeneralLedger.php:257-290`) :
  - au débit : 640 (salaires), 647 (charges sociales) et 661 (TFP, FOPROLOS) ;
  - au crédit : 453 (CNSS), 432 (IRPP et CSS retenus), 436 (TFP, FOPROLOS) et 425 (net à payer).
- Les états existent :
  - récapitulatif trimestriel CNSS (`PayrollController.php:522`) ;
  - état annuel des retenues IRPP et CSS (`PayrollController.php:588`) ;
  - certificat de retenue par salarié (`PayrollController.php:607`).

**Problèmes**
- **Aucune retenue à la source sur les loyers, les honoraires et les achats importants** (voir C4).
- Le certificat de retenue dit « reversé au Trésor » même si l'appli n'a aucune trace du paiement (voir I8).
- Les déductions pour enfants étudiants ou handicapés ne sont pas prévues. Elles sont plus élevées que 100 DT. À vérifier.
- Les taux CNSS, TFP et accident du travail sont à confirmer à chaque loi de finances et selon la notification CNSS du café.

### 2.4 Autres taxes (timbre, TCL, FODEC…) : 2,5 / 10

**Points forts**
- Le droit de timbre des factures d'achat est lu, contrôlé (HT + TVA + timbre = TTC, `DocumentChecker.php:75-83`) et passé en charge (`GeneralLedger.php:111`, compte 663). Le test prend 1 DT par facture, montant en vigueur depuis la LF 2023 (à vérifier).

**Problèmes**
- **La TCL n'existe pas dans l'appli** (voir I4).
- Le FODEC éventuellement facturé par un fournisseur industriel n'est pas lu à part. Il se retrouve mélangé dans le HT.
- Selon la catégorie de l'établissement (café ou restaurant touristique), d'autres contributions peuvent s'appliquer, par exemple au profit du fonds touristique. À vérifier.
- Il n'y a ni l'impôt de l'entreprise elle-même (IRPP du gérant ou IS de la société), ni le **minimum d'impôt**, ni les **acomptes provisionnels**.

### 2.5 Trésorerie et rapprochement : 5 / 10

**Points forts**
- Soldes de caisse et de banque, échéancier à 30 jours, contrôle des écarts de caisse (`TreasuryController.php:21-44`).
- Virements entre caisse et banque, apports et retraits de l'exploitant (compte 455).
- Le crédit client (« kredi ») est suivi au compte 411, avec ses remboursements (`GeneralLedger.php:173-179`).

**Problèmes**
- **Pas de rapprochement bancaire.** On ne peut ni importer un relevé ni pointer les lignes.
- Les paiements par carte sont mis en banque le jour même et pour leur montant brut (`GeneralLedger.php:93`). La commission de la banque n'est jamais comptée, et l'argent arrive en réalité plus tard. La banque de Mhasbi ne correspondra donc jamais au relevé.
- **L'écart de caisse (manque ou surplus) n'est pas passé en comptabilité.** La page Banque et caisse se base sur l'argent compté (`TreasuryService.php:64`), la comptabilité sur l'argent déclaré (`GeneralLedger.php:89-92`). Dès qu'il y a un écart, les deux pages donnent un solde de caisse différent.
- Pour un partenaire payé au mois, la vente semble mise en caisse alors que l'argent n'est pas entré (voir I7).

### 2.6 États financiers (résultat et bilan) : 3,5 / 10

**Points forts**
- Un état de résultat et un bilan simplifiés, toujours équilibrés, tirés de la balance (`GeneralLedger.php:323-356`), et expliqués en mots simples : « ce que le café possède », « ce que le café doit ».

**Problèmes**
- **Deux résultats différents pour le même mois** (voir I2).
  - Le « Bilan du mois » compte les marchandises quand elles sont utilisées (`AccountingReport.php:184-233`).
  - La comptabilité les compte le jour de la facture (`GeneralLedger.php:107`).
  - L'écran le dit (`accounting_screen.dart:234`), mais aucun des deux chiffres n'est le vrai résultat comptable, faute de variation de stock.
- Le bilan n'a pas la forme prévue par le système comptable tunisien (NC 01 : actifs non courants et courants, capitaux propres, passifs). Il manque l'état des flux de trésorerie et les notes.
- Le remboursement du capital d'un prêt (compte 16) est enregistré sans que le prêt l'ait été. Le compte 16 devient « débiteur » et apparaît dans l'**actif**, comme si le café possédait cette somme (`CafeOnboarding.php:35`, `GeneralLedger.php:135-137` et `:342`).
- Pas d'immobilisations ni d'amortissements : le matériel (machine à café, frigo, mobilier) passe soit en charge, soit nulle part.
- Pas de clôture d'exercice, pas d'affectation du résultat, pas d'impôt sur le résultat.

### 2.7 Facturation et pièces justificatives : 5 / 10

**Points forts**
- Les factures d'achat sont scannées et lues. Les contrôles sont bons :
  - numéro, date et fournisseur obligatoires ;
  - doublon refusé (`InvoiceValidator.php:120-126`) ;
  - lignes et totaux vérifiés.
- Les images des factures partent dans l'export pour le comptable.
- Le ticket de caisse dit clairement qu'il n'est **pas fiscal** (`templates/till/ticket.html.twig:26`). C'est honnête, en attendant une caisse homologuée.

**Problèmes**
- Le **matricule fiscal du fournisseur** n'est ni exigé ni contrôlé (`Supplier.php:26` est facultatif). Sans lui, la TVA de la facture peut être refusée en contrôle fiscal (article 9 et article 18 du Code de la TVA).
- Les **avoirs** (factures de remboursement d'un fournisseur) sont impossibles, car les montants négatifs sont refusés (`InvoiceValidator.php:91-96`).
- Une facture ne peut avoir qu'un seul total de TVA, alors que certaines mélangent 7 % et 19 %.
- La tolérance des contrôles est de 0,5 % (`DocumentChecker.php:136`), soit 50 DT sur une facture de 10 000 DT. C'est beaucoup pour une facture.
- Le café ne peut pas émettre de **facture de vente** conforme pour un client professionnel (mentions de l'article 18 du Code de la TVA, timbre, numérotation suivie). Le relevé des partenaires (`templates/partners/statement.html.twig`) n'est pas une facture.
- La facture électronique a été étendue par les dernières lois de finances (LF 2025 et 2026, **à vérifier**). Rien n'est prévu.

### 2.8 Calendrier et obligations déclaratives : 3,5 / 10

**Points forts**
- La date limite de la TVA est affichée (`vat_return_screen.dart:106-108`).
- Le CNSS et l'état des retenues sont proposés par trimestre et par année.

**Problèmes**
- Il n'y a pas de **calendrier des obligations** avec rappels. Il devrait contenir :
  - la déclaration mensuelle (TVA, retenues à la source, TCL, TFP, FOPROLOS) ;
  - le CNSS trimestriel ;
  - les acomptes provisionnels ;
  - la déclaration d'employeur annuelle ;
  - la déclaration annuelle de l'IRPP ou de l'IS ;
  - le dépôt des états financiers.
- On ne garde pas trace de ce qui a été **déclaré** (montant, date, référence de dépôt), seulement de ce qui a été payé.
- Le code ne sait pas si l'exploitant est une personne physique ou une société. Les deux dates sont donc affichées.
- Le régime fiscal n'est pas obligatoire. S'il est vide, l'appli calcule comme au régime réel.

### 2.9 Export vers l'expert-comptable : 6,5 / 10

**Points forts**
- Le dossier ZIP (`LedgerExport.php`) contient le journal, le grand livre, la balance, le résultat et le bilan. Les fichiers CSV s'ouvrent dans Excel (point-virgule, virgule décimale, UTF-8), avec une page imprimable et les alertes.
- Un export mensuel séparé donne les journaux d'achats, de ventes et de charges, la TVA et les images des factures (`AccountingExport.php`).
- Le bouton « Envoyer au comptable » est simple.

**Problèmes**
- Il n'y a pas de format prêt à importer dans les logiciels comptables utilisés en Tunisie. Le format attendu par les comptables est toujours une question ouverte (`cahier-des-charges.md:808`).
- Le fichier `tva.csv` de l'export reprend le chiffre de TVA non corrigé des remises (voir I1).
- Les écritures n'ont pas de numéro définitif. Le comptable ne peut pas refaire le lien d'un export à l'autre.

### 2.10 Clarté pour un gérant non comptable : 7 / 10

**Points forts**
- Les mots sont simples : « Bénéfice comptable : le café gagne de l'argent », « J'ai payé », « Crédit à reporter ».
- Des notes rappellent que les chiffres sont à vérifier par le comptable.
- Les alertes sont compréhensibles.

**Problèmes**
- La saisie d'une dépense demande le « Montant HT » et la « TVA » (`expenses_screen.dart:456-461`). Un gérant connaît le TTC de son ticket, pas le HT.
- Deux résultats et deux TVA différents selon la page, ce qui sème le doute.
- Rien n'avertit, au moment de modifier une vieille facture, que le mois a déjà été déclaré.

### Comment ces notes ont été fixées

```mermaid
xychart-beta
    title "Notes par domaine (sur 10)"
    x-axis ["Comptes", "TVA", "Paie et retenues", "Autres taxes", "Trésorerie", "États financiers", "Pièces", "Calendrier", "Export", "Clarté"]
    y-axis "Note" 0 --> 10
    bar [5, 4, 6.5, 2.5, 5, 3.5, 5, 3.5, 6.5, 7]
```

---

## 3. Erreurs et risques, du plus grave au moins grave

### Critiques : risque de redressement fiscal ou de chiffres faux

**C1. Les articles sont à 0 % de TVA par défaut.**
- **Ce qui se passe.** Un article neuf n'a pas de TVA (`Article.php:41`). Les articles du catalogue de départ sont créés sans taux (`CafeOnboarding.php:74`). Les articles créés automatiquement depuis un ticket Z aussi (`ClosureValidator.php:103`). Un café au régime réel qui ne corrige pas sa carte déclare donc **0 DT de TVA collectée**. L'alerte « articles à 0 % » existe, mais elle ne bloque rien. Les démonstrations, elles, mettent bien 19 % (`SeedDemoCommand.php:134`).
- **Pourquoi c'est grave.** La TVA est due sur le prix de vente, au taux légal (Code de la TVA, articles 1 et 7, taux à vérifier selon la loi de finances). Sous-déclarer la TVA entraîne un rappel d'impôt, avec pénalités de retard.
- **Correction.**
  - Demander le taux à la création du café : réel ou forfaitaire, puis le taux habituel des consommations sur place, que le comptable confirme selon la catégorie de l'établissement.
  - L'appliquer aux articles de départ et aux articles créés depuis un ticket.
  - Au régime réel, refuser de valider une caisse qui contient un article à 0 % non confirmé.

**C2. Au régime forfaitaire, la comptabilité sépare quand même la TVA.**
- **Ce qui se passe.** Les écritures mettent de la TVA collectée sur les ventes et de la TVA déductible sur les achats et les charges, quel que soit le régime (`GeneralLedger.php:88-98`, `:111` et `:136`). Seule la page « Déclaration de TVA » tient compte du forfait (`VatReturn.php:30`). Résultat pour un café au forfait :
  - un chiffre d'affaires trop bas (il est compté hors taxe) ;
  - une dette de TVA envers l'État qui n'existe pas ;
  - des charges trop basses, car la TVA de ses achats ne se récupère pas et fait partie du coût.
- **Pourquoi c'est grave.** Au forfait, l'exploitant ne collecte pas et ne déduit pas de TVA (Code de l'IRPP, régime forfaitaire, et Code de la TVA). Le bilan et le résultat sont donc faux. Beaucoup de petits cafés sont au forfait.
- **Correction.** Quand le régime est « forfaitaire », passer les ventes TTC en produits et les achats TTC en charges, sans comptes de TVA. Rendre le choix du régime obligatoire (aujourd'hui il est vide par défaut, et l'appli calcule alors comme au réel).

**C3. Un mois déjà déclaré peut toujours être modifié.**
- **Ce qui se passe.** Une facture validée peut être rouverte ou supprimée à tout moment (`InvoiceController.php:141-172`), comme une clôture de caisse (`ClosureValidator.php:70-82`) ou une dépense (`AccountingController.php:115-159`). Les écritures sont recalculées à chaque affichage (`GeneralLedger.php:70`), et le crédit de TVA aussi (`VatReturn.php:70-80`). La TVA d'un mois déjà déposé peut donc changer sans que personne le voie.
- **Pourquoi c'est grave.** Le système comptable des entreprises (loi 96-112 et norme comptable générale NC 01) demande des enregistrements chronologiques et **définitifs**. Une erreur se corrige par une nouvelle écriture, jamais en effaçant. En contrôle, les chiffres de l'appli ne correspondraient plus aux déclarations déposées.
- **Correction.**
  - Un bouton « Mois déclaré » qui verrouille le mois, avec la date, le montant déclaré et la référence de dépôt.
  - Après verrouillage, une correction passe sur le mois en cours (écriture de régularisation), avec une trace.
  - Enregistrer chaque déclaration et ne plus recalculer le crédit de TVA : partir du montant réellement déclaré.

**C4. Aucune retenue à la source sur les loyers, les honoraires et les gros achats.**
- **Ce qui se passe.** Le loyer est payé en entier (exemple du test : `AccountingTest.php:58` et `:235`, 800 DT sans retenue). Rien n'existe pour les honoraires (comptable, avocat), ni pour les achats d'au moins 1 000 DT TTC. Pas de certificat de retenue pour le bailleur ou le fournisseur. Pas de ligne « retenues sur loyers et honoraires » dans la déclaration mensuelle. Ce point était déjà prévu dans le cahier des charges (`cahier-des-charges.md:438`).
- **Pourquoi c'est grave.** Une société, ou une personne physique au régime réel, doit retenir l'impôt à la source sur ces paiements, le reverser chaque mois et remettre un certificat (Code de l'IRPP et de l'IS, article 52, et Code des droits et procédures fiscaux). Taux habituels, **à vérifier selon la LF en vigueur** : 10 % sur les loyers, 3 % ou 10 % sur les honoraires selon le cas, 1 % sur les achats d'au moins 1 000 DT TTC. Si le café ne retient pas, il doit payer lui-même l'impôt qu'il aurait dû retenir, avec des pénalités.
- **Correction.**
  - Dans chaque catégorie de charge (loyer, honoraires) et sur les factures de 1 000 DT TTC ou plus, proposer la retenue.
  - Payer le net, et inscrire la retenue au crédit du compte 432 (impôts retenus).
  - Éditer le certificat de retenue et ajouter ces montants à l'état mensuel.
  - Faire valider les taux par le comptable.

### Importants : erreurs de chiffres ou obligations manquantes

**I1. Deux chiffres de TVA différents pour le même mois.**
- **Ce qui se passe.** La page « Déclaration de TVA » retire les remises partenaires de la base (`VatReturn.php:122-140`). Mais l'écran « États du mois » (`AccountingController.php:257`), le fichier `tva.csv` de l'export (`AccountingExport.php:58`) et le calcul du crédit reporté (`VatReturn.php:75`) passent par `AccountingReport::vat()` (`AccountingReport.php:146-153`), qui ne les retire pas. De plus, la page « Marges » prend 19 % pour une ligne sans article (`ProfitReport.php:41`), alors que la TVA la prend à 0 % (`AccountingReport.php:72`).
- **Pourquoi c'est un problème.** Le comptable reçoit un chiffre et le gérant en voit un autre. Le crédit reporté est un peu faux dès qu'il y a des remises.
- **Correction.** Un seul calcul de TVA, utilisé partout, celui de `VatReturn`.

**I2. Pas de stock en comptabilité, donc deux résultats différents.**
- **Ce qui se passe.** La comptabilité passe tout l'achat de marchandises en charge le jour de la facture (compte 607, `GeneralLedger.php:107`). Le « Bilan du mois » compte la consommation réelle (`AccountingReport.php:160-173`). En fin d'année, le stock restant n'apparaît nulle part dans le bilan. Pourtant l'appli connaît sa valeur, en PEPS ou au coût moyen.
- **Pourquoi c'est un problème.** La norme sur les stocks (NC 04) demande d'inscrire le stock final à l'actif et de passer la **variation de stock** en charge. Sans elle, le résultat déclaré est faux, trop bas l'année où on stocke beaucoup.
- **Correction.** À chaque fin de mois, ou au moins à la clôture de l'année, générer l'écriture de variation de stock à partir de la valeur déjà calculée par Mhasbi :
  - stock final au débit du compte 3x ;
  - variation au compte 603x.
  
  Le comptable confirme les comptes. Les deux résultats deviennent alors identiques.

**I3. Une dépense saisie à la main donne droit à déduire la TVA sans facture.**
- **Ce qui se passe.** Une dépense n'a ni fournisseur, ni matricule fiscal, ni photo de la pièce (`Expense.php:22-50`). Pourtant sa TVA est déduite (`VatReturn.php:105`, `GeneralLedger.php:136`).
- **Pourquoi c'est un problème.** La TVA ne se déduit que sur une facture conforme, avec le matricule fiscal du fournisseur et les mentions obligatoires (Code de la TVA, articles 9 et 18). En contrôle, ces montants sont refusés.
- **Correction.** Exiger une photo de la facture et le fournisseur (avec son matricule) pour toute dépense qui a de la TVA. Sinon, mettre la TVA à 0 et compter le TTC en charge.

**I4. La TCL n'existe pas.**
- **Ce qui se passe.** La taxe sur les établissements à caractère industriel, commercial ou professionnel n'apparaît nulle part.
- **Pourquoi c'est un problème.** Elle est due par les cafés et les restaurants : en principe 0,2 % du chiffre d'affaires brut, avec un minimum, et elle se paie avec la déclaration mensuelle (Code de la fiscalité locale ; taux, minimum et plafond **à vérifier**). Les oublis s'accumulent mois après mois.
- **Correction.** Calculer la TCL du mois à partir des ventes, l'afficher à côté de la TVA, l'enregistrer en dette envers l'État (compte à confirmer par le comptable) et l'ajouter au bouton « J'ai payé ».

**I5. Ni acomptes provisionnels, ni minimum d'impôt, ni impôt annuel.**
- **Ce qui se passe.** Rien ne prévient le gérant de ses acomptes provisionnels. En principe, ce sont trois acomptes de 30 % de l'impôt de l'année précédente, dont les dates diffèrent entre personnes physiques et sociétés (à vérifier). Rien non plus pour le minimum d'impôt calculé sur le chiffre d'affaires, ni pour la déclaration annuelle.
- **Pourquoi c'est un problème.** Ce sont des paiements obligatoires (Code de l'IRPP et de l'IS, articles 44, 49 et 51, à vérifier). Un oubli entraîne des pénalités de retard.
- **Correction.** Une fiche « Impôt de l'année » : impôt de l'an passé saisi par le comptable, acomptes calculés avec leurs dates, rappels, et bouton « J'ai payé ».

**I6. Des numéros de compte à revoir.**
- **Ce qui se passe.**
  - La TVA collectée est en 43661 et la TVA déductible en 43662, alors que la TFP et le FOPROLOS sont en 436 (`GeneralLedger.php:33-35`). Le compte 436 sert donc à la fois de taxe sur salaires et de « parent » des comptes de TVA.
  - Dans la nomenclature tunisienne couramment utilisée, il est d'usage de mettre la TVA déductible en 4366x et la TVA collectée en 4367 (**à confirmer**), et la TFP et le FOPROLOS dans un autre sous-compte d'impôts et taxes.
  - « Autres charges » est en 658, qui relève des charges financières (`CafeOnboarding.php:36`).
  - « Impôts et taxes » est en « 66 » (`CafeOnboarding.php:33`).
  - Les ventes sont toutes en 706 (`GeneralLedger.php:45`). Il serait préférable de séparer la restauration (prestation) de la revente de boissons ou de produits achetés tels quels (ventes de marchandises), selon le plan tunisien (**à confirmer**).
- **Pourquoi c'est un problème.** Le comptable doit tout reclasser, et les totaux par classe sont trompeurs.
- **Correction.** Faire valider un plan de comptes par un expert-comptable tunisien. Proposer des comptes de détail. Contrôler que le numéro saisi existe dans ce plan.

**I7. Partenaires payés au mois : la vente semble mise en caisse au lieu d'une dette du client.**
- **Ce qui se passe.** Pour un partenaire facturé au mois, l'argent n'entre pas dans le tiroir (`PartnerUse.php:97-100`). Mais l'écriture de vente met en caisse tout ce qui n'est ni carte ni crédit (`GeneralLedger.php:89-92`). D'après le code, le montant à facturer au partenaire semble donc compté en caisse, et son règlement plus tard n'a pas d'écriture. À confirmer par un test.
- **Pourquoi c'est un problème.** La caisse en comptabilité est trop haute. La dette du partenaire envers le café (compte 411) n'est pas suivie.
- **Correction.** Mettre le montant à facturer au compte 411 « Clients ». Quand le partenaire paie, enregistrer l'encaissement, comme pour le crédit client.

**I8. Le certificat de retenue affirme un paiement que l'appli ne vérifie pas.**
- **Ce qui se passe.** Le certificat dit « avoir retenu et reversé au Trésor » (`templates/payroll/withholding_certificate.html.twig:57`), même si aucun paiement « J'ai payé » n'a été enregistré au compte 432.
- **Pourquoi c'est un problème.** C'est un document que l'employeur signe et dont il est responsable. Il ne doit pas affirmer un fait non vérifié.
- **Correction.** Afficher en clair, avant l'impression, ce qui reste dû au compte 432 pour l'année. Ne mettre la phrase que si les retenues de l'année sont soldées. Sinon, prévenir le gérant.

**I9. Les paiements par carte et les écarts de caisse ne sont pas fidèles.**
- **Ce qui se passe.** La carte est mise en banque le jour même, au montant brut, sans commission (`GeneralLedger.php:93`). L'écart de caisse n'est pas passé en comptabilité (`CashClosure.php:307`, `TreasuryService.php:64`).
- **Pourquoi c'est un problème.** La banque comptable ne correspond jamais au relevé. La caisse de la comptabilité diffère de celle de « Banque et caisse ». Un manque de caisse est une perte qui doit apparaître.
- **Correction.**
  - Passer la carte par un compte d'attente (« encaissements carte en cours »), soldé quand le virement arrive, avec la commission en frais bancaires.
  - Passer l'écart de caisse dans un compte de charge ou de produit divers (à confirmer).
  - Ajouter un écran simple de pointage du relevé bancaire.

### À améliorer

- **A1.** Pas de notion d'exercice : le résultat des mois de la même année part en « report à nouveau » 110 (`GeneralLedger.php:363-389`). Il faut une clôture annuelle et l'affectation du résultat.
- **A2.** Remboursement d'emprunt passé au compte 16 sans l'emprunt lui-même : le compte 16 apparaît à l'actif (`CafeOnboarding.php:35`, `GeneralLedger.php:342-343`). Il faut saisir le prêt reçu, ou au moins son capital restant dû au départ.
- **A3.** Pas d'immobilisations ni d'amortissements (normes NC 05 et NC 06). Il faudrait une fiche « matériel » : date, prix, durée, amortissement mensuel automatique.
- **A4.** Pas d'avoirs fournisseurs (`InvoiceValidator.php:91-96`), et une seule TVA par facture.
- **A5.** Taux de TVA libre entre 0 et 100 % (`CatalogController.php:205-209`). Il faut limiter aux taux légaux.
- **A6.** Tolérance de 0,5 % dans les contrôles de facture (`DocumentChecker.php:136`). Mettre un plafond fixe, par exemple 1 DT.
- **A7.** Numéros d'écriture qui changent selon la période (`GeneralLedger.php:213-215`). Il faut un numéro définitif par écriture.
- **A8.** Saisie des dépenses en HT (`expenses_screen.dart:456`). Proposer le TTC et le taux, et calculer le HT.
- **A9.** Les dépenses n'ont pas de fournisseur. On ne peut donc pas faire le relevé par fournisseur ni le lettrage des paiements (le lettrage n'existe pas en général).
- **A10.** Le régime (personne physique ou société) n'est pas demandé. Il fixe les dates et les comptes de capital (101 ou compte de l'exploitant).

### Où se trouvent les problèmes

```mermaid
xychart-beta
    title "Nombre de problèmes par gravité"
    x-axis ["Critiques", "Importants", "À améliorer"]
    y-axis "Nombre" 0 --> 10
    bar [4, 9, 10]
```

---

## 4. Préconisations : plan d'action

### Tout de suite (une à deux semaines) : arrêter les erreurs de TVA

| N° | Action | Fichiers | Gain pour le gérant |
|---|---|---|---|
| 1 | Taux de TVA demandé à la création du café et appliqué à tous les articles, y compris ceux créés depuis un ticket. Blocage au régime réel si un article est à 0 % sans confirmation (C1). | `Article.php:41`, `CafeOnboarding.php:74`, `ClosureValidator.php:103` | Il ne déclare plus 0 DT de TVA par erreur. |
| 2 | Régime fiscal obligatoire. Au forfait, comptabilité sans TVA (C2). | `GeneralLedger.php:88-137`, `Cafe.php:34` | Bilan et résultat justes pour les petits cafés. |
| 3 | Un seul calcul de TVA partout (I1). | `AccountingReport.php:146`, `AccountingController.php:257`, `AccountingExport.php:58` | Un seul chiffre, le même pour lui et pour son comptable. |
| 4 | Certificat de retenue : avertir si les retenues de l'année ne sont pas payées (I8). | `withholding_certificate.html.twig:57` | Il ne signe pas une attestation fausse. |
| 5 | Taux de TVA limités aux taux légaux (A5). | `CatalogController.php:205` | Moins de fautes de frappe. |

### Ce mois-ci : sécuriser les déclarations

| N° | Action | Gain pour le gérant |
|---|---|---|
| 6 | Bouton « Mois déclaré » : verrouillage du mois, montant et date de dépôt gardés, corrections par régularisation sur le mois en cours (C3). | Ses chiffres restent identiques à ce qu'il a déposé. Il est tranquille en cas de contrôle. |
| 7 | Retenues à la source sur loyers, honoraires et achats d'au moins 1 000 DT TTC, avec certificat et état mensuel. Taux validés par un comptable (C4). | Il évite de payer lui-même l'impôt qu'il aurait dû retenir, et les pénalités. |
| 8 | TCL calculée chaque mois et ajoutée à « J'ai payé » (I4). | Pas de retard qui s'accumule. |
| 9 | Photo de la facture et fournisseur exigés pour toute dépense avec TVA (I3). | La TVA déduite tient en contrôle. |
| 10 | Calendrier fiscal avec rappels : le 15 ou le 28, CNSS trimestriel, acomptes, déclaration d'employeur, déclaration annuelle (dates à faire valider). | Il ne rate plus d'échéance. |

### Plus tard : une comptabilité complète

| N° | Action | Gain pour le gérant |
|---|---|---|
| 11 | Variation de stock mensuelle tirée de la valeur du stock déjà calculée (I2). | Un seul résultat, le vrai. |
| 12 | Carte bancaire par compte d'attente avec commission, écart de caisse comptabilisé, pointage du relevé bancaire (I9). | Sa banque dans Mhasbi correspond à son relevé. |
| 13 | Partenaires payés au mois en compte client (I7). | Il sait qui lui doit combien. |
| 14 | Plan de comptes validé par un expert-comptable tunisien et contrôle des numéros (I6). | Moins de reclassements, donc des honoraires plus bas. |
| 15 | Exercice comptable, clôture annuelle, immobilisations et amortissements, emprunts, avoirs (A1 à A4). | Des états de fin d'année presque prêts pour le comptable. |
| 16 | Acomptes provisionnels et minimum d'impôt (I5). | Pas de mauvaise surprise d'impôt. |
| 17 | Export dans un format importable par les logiciels des comptables tunisiens, avec numéros d'écriture définitifs (A7). | Le comptable gagne des heures, donc le gérant paie moins. |
| 18 | Facture de vente conforme pour les clients professionnels, puis facture électronique (règles 2025-2026 à vérifier). | Il peut servir les entreprises et rester en règle. |

```mermaid
xychart-beta
    title "Nombre d'actions par étape"
    x-axis ["Tout de suite", "Ce mois-ci", "Plus tard"]
    y-axis "Actions" 0 --> 10
    bar [5, 5, 8]
```

---

## 5. Ce qu'un expert-comptable devra toujours valider

Mhasbi prépare les chiffres. Il ne peut pas prendre seul les décisions suivantes.

1. **Le régime fiscal et la forme juridique** : forfait ou réel, personne physique ou société. Ce choix change toute la TVA et l'impôt. Les conditions du forfait ont été modifiées par les lois de finances récentes (à vérifier).
2. **Le taux de TVA de chaque produit.** Il dépend de la catégorie de l'établissement et de la nature du produit (consommation sur place, revente, produit exonéré).
3. **Le plan de comptes** et le classement de chaque catégorie de charge.
4. **Les taux légaux de chaque année** : barème de l'IRPP, CSS, CNSS, accident du travail (selon la notification CNSS), TFP, FOPROLOS, retenues à la source, TCL, timbre. À mettre à jour à chaque loi de finances.
5. **Les déclarations officielles.** Mhasbi ne dépose rien. Le dépôt se fait sur les portails de l'administration fiscale et de la CNSS, et les formats officiels ne sont pas reproduits.
6. **Les écritures de fin d'année** : inventaire et stock, amortissements, provisions, charges et produits à rattacher à l'année, impôt sur le résultat, affectation du résultat.
7. **Les états financiers annuels** (bilan, état de résultat, flux de trésorerie, notes) et leur dépôt.
8. **La TVA qui ne se récupère pas** et les cas particuliers : véhicules, cadeaux, ventes exonérées, prorata.
9. **Les cas de paie particuliers** : SIVP, Karama, indemnités de licenciement, primes, pourboires.
10. **La caisse fiscale.** Le ticket Mhasbi n'est pas un ticket fiscal. Le café reste responsable de son obligation de caisse enregistreuse homologuée, si elle le concerne (décret 2019-1126 et arrêté du 14 octobre 2025, à vérifier).
11. **La conservation des documents.** Les pièces et la comptabilité se gardent 10 ans (Code des droits et procédures fiscaux, article 62, et loi 96-112, à vérifier). Le gérant ne doit pas supprimer une facture validée sans en garder une copie.
