# Validation de la partie RH et paie de Mhasbi

Décembre 2026. Relecture par un agent IA spécialisé en droit du travail et en paie tunisienne.

Ce qui a été fait :
- lecture du code de la paie, des contrats, du planning, des congés, des avances et des pourboires ;
- lancement des tests : 8 tests de calcul et 45 tests RH, paie et planning, **tous réussis** ;
- calcul à la main de deux bulletins, comparé au calcul de Mhasbi ;
- quelques essais en plus sur une base de test (rien n'a été changé dans le code).

> **Attention, à lire d'abord.** Les taux et barèmes (CNSS, IRPP, CSS, SMIG, TFP, FOPROLOS, accident du travail) changent avec les lois de finances et les décrets (2024, 2025, 2026…). Ce rapport ne garantit **aucun chiffre officiel**. Tous doivent être vérifiés par un expert-comptable ou un conseiller en paie tunisien avant d'utiliser Mhasbi pour de vrais salariés. Quand je ne suis pas sûr d'une règle, je l'écris.

---

## 1. Avis global

**Validable avec réserves — 7/10**

Le moteur de calcul du bulletin est **juste et bien construit**. La méthode est la bonne : brut, puis CNSS, puis salaire imposable, puis frais professionnels, puis charges de famille, puis barème annuel divisé par 12. Mes deux bulletins faits à la main donnent **exactement** les mêmes chiffres que Mhasbi, au millime près.

Le mois clôturé est figé. Chaque mois garde son barème. Les contrôles avant validation sont utiles, et les documents existent : contrat, attestation, solde de tout compte, état CNSS, état IRPP, certificat de retenue.

Ce qui empêche une validation sans réserve :
1. **Deux montants différents pour « ce qu'on doit au salarié ».** Avant le calcul de la campagne, l'écran des salaires propose de payer le salaire de la fiche, et non le net du bulletin. Pour un salarié payé « en brut », Mhasbi propose de verser le **brut** (exemple : 1 000 DT au lieu de 846,089 DT).
2. **Les pourboires versés sur la paie** sont ajoutés **après** le net, sans CNSS ni impôt.
3. **Heures supplémentaires sous-estimées dans certains cas :**
   - semaine à cheval sur deux mois ;
   - contrat de 40 h avec une très grosse semaine ;
   - le pointage réel n'est pas utilisé.
4. **Plusieurs règles sont à confirmer** :
   - la CSS ;
   - les dates et montants du SMIG ;
   - la loi de finances 2026 ;
   - la réforme du Code du travail de 2025 sur les CDD ;
   - la liste des jours fériés « chômés et payés ».

Pour un petit café qui veut **préparer** sa paie et la donner à son comptable, Mhasbi est déjà très utile. Pour **remplacer** le comptable sans contrôle, ce n'est pas encore possible.

---

## 2. Les deux bulletins refaits à la main

Montants en dinars (DT), arrondis au millime. Taux utilisés par Mhasbi, à vérifier :
- CNSS : 9,18 % pour le salarié, 16,57 % pour l'employeur ;
- accident du travail : 0,5 % ;
- TFP : 2 % ;
- FOPROLOS : 1 % ;
- barème IRPP de la loi de finances 2025 ;
- CSS : 0,5 % au-delà de 5 000 DT par an ;
- frais professionnels : 10 %, au plus 2 000 DT par an ;
- chef de famille : 300 DT ;
- enfant : 100 DT chacun, 4 enfants au plus.

### Bulletin A — Serveur au SMIG, 48 h par semaine, célibataire, 2026

| Ligne | Calcul | Montant |
|---|---|---|
| Salaire de base (SMIG 48 h 2026 retenu par Mhasbi) | — | 554,736 |
| CNSS salarié | 554,736 × 9,18 % | − 50,925 |
| Salaire imposable du mois | 554,736 − 50,925 | 503,811 |
| Imposable sur l'année | × 12 | 6 045,732 |
| Frais professionnels | 10 % | − 604,573 |
| Base de l'impôt | | 5 441,159 |
| IRPP de l'année | (5 441,159 − 5 000) × 15 % = 66,174 | |
| IRPP du mois | ÷ 12 | − 5,515 |
| CSS du mois | 441,159 × 0,5 % ÷ 12 | − 0,184 |
| **Net à payer** | | **498,112** |
| Charges employeur | CNSS 91,920 + AT 2,774 + TFP 11,095 + FOPROLOS 5,547 | 111,336 |
| **Coût total employeur** | | **666,072** |

**Mhasbi donne exactement ces chiffres.**

À vérifier : le montant du SMIG 2026 et sa date d'entrée en vigueur (voir problème I-6).

### Bulletin B — Salarié à 1 200 DT brut, chef de famille, 2 enfants

| Ligne | Calcul | Montant |
|---|---|---|
| Salaire brut | | 1 200,000 |
| CNSS salarié | 9,18 % | − 110,160 |
| Imposable du mois | | 1 089,840 |
| Imposable sur l'année | × 12 | 13 078,080 |
| Frais professionnels | 10 % (sous le plafond de 2 000) | − 1 307,808 |
| Charges de famille | 300 + 2 × 100 | − 500,000 |
| Base de l'impôt | | 11 270,272 |
| IRPP de l'année | 5 000 × 15 % + 1 270,272 × 25 % = 1 067,568 | |
| IRPP du mois | ÷ 12 | − 88,964 |
| CSS du mois | 6 270,272 × 0,5 % ÷ 12 | − 2,613 |
| **Net à payer** | | **998,263** |
| CNSS employeur | 16,57 % | 198,840 |
| **Coût total employeur** | | **1 440,840** |

**Mhasbi donne exactement ces chiffres.**

Si les 1 200 DT sont un **net** convenu, Mhasbi retrouve le brut correspondant : 1 488,291 DT. Ce brut redonne bien 1 200,000 DT de net.

Les tests du dépôt contiennent d'autres bulletins faits à la main : `backend/tests/Unit/TunisianPayrollTest.php:9-52` (1 000 DT brut, net 846,089 ; absences ; recherche du brut à partir du net). Ils réussissent tous.

---

## 3. Grille par domaine

| Domaine | Note | Points forts | Problèmes |
|---|---|---|---|
| **Contrats** | 6,5/10 | Contrat en français ou en arabe. Le motif du CDD est obligatoire. Période d'essai de 6 mois au plus. Contrôle du SMIG et de la grille de la convention. Alerte de fin de contrat. Passage en CDI. | Le motif « accord des deux parties (4 ans) » et la limite de 4 ans suivent l'ancien Code du travail. Une réforme de 2025 a pu les changer (I-5). Le contrôle du SMIG pour un salaire net ne tient pas compte de la situation de famille (mineur). |
| **Planning et pointage** | 7/10 | Repos de la semaine obligatoire (au moins 1 jour). Repos entre deux services. Pas deux services en même temps. Pointage avec retards. | On peut régler jusqu'à 84 h par semaine et 0 h de repos entre deux services, sans avertissement (A-3). Le pointage réel ne sert pas aux heures sup (I-3). |
| **Heures sup et jours fériés** | 6/10 | Majoration de 75 % au-delà de 48 h. Pour un contrat de moins de 48 h : 25 % jusqu'à 48 h, puis 75 %. Taux horaire = brut ÷ 208 h pour 48 h. Heures sup proposées à partir du planning. Férié travaillé payé en plus. | Semaine à cheval sur deux mois : heures perdues (I-3). Le seuil de 25 % est compté sur le mois, pas sur la semaine (I-4). Tous les jours fériés sont traités comme « chômés et payés » (I-7). |
| **Congés et absences** | 7,5/10 | Congé annuel : 1 jour par mois, 12 jours au plus, plus 1 jour par 5 ans d'ancienneté, 18 jours au plus. Report d'une année. Les jours fériés ne comptent pas comme congé. Le solde est vérifié avant d'accepter. | Pas de congé de maternité, ni de congé pour événement familial (mariage, naissance, décès) (A-5). Maladie : toujours retenue à 100 %, sans maintien prévu par une convention (A-6). Le certificat médical est visible par le gérant (A-8). |
| **Bulletin : CNSS, IRPP, CSS** | 8,5/10 | Calcul exact. Barème daté par mois. Primes ponctuelles imposées au taux marginal (pas × 12). SIVP et Karama traités à part. Taux d'accident du travail réglable par café. Lignes dans l'ordre d'un bulletin tunisien. | La règle de la CSS est à confirmer (I-1). Un seul barème (LF 2025) est aussi utilisé en 2026 (I-2). Pas de régularisation de l'impôt en fin d'année (A-1). Les déductions « enfant étudiant », « enfant handicapé » et « parents à charge » manquent (A-2). |
| **Solde de tout compte** | 7/10 | Jours travaillés, congés non pris, préavis, indemnité de licenciement proposée (1 jour par mois de présence, 3 mois au plus). Reçu à signer, certificat de travail. Indemnité hors CNSS et hors IRPP. | Une indemnité saisie au-dessus du minimum légal reste toute exonérée (I-8). Pas de cas « rupture d'un CDD avant la date de fin par l'employeur ». |
| **Avances et pourboires** | 5/10 | Avances tracées, retirées du reste à payer, demande par l'employé avec l'avis du gérant. Pourboires partagés selon les heures. | Pourboires sur la paie sans CNSS ni impôt (C-2). Une avance peut dépasser le net du bulletin (C-1). Pas de plafond de retenue par mois (A-4). |
| **Documents et déclarations** | 7/10 | État trimestriel CNSS, état des retenues IRPP et CSS, certificat de retenue, journal de paie, écriture comptable, export tableur. Mois clôturé figé. | L'état CNSS n'a pas de colonne accident du travail (A-7). Pas de fichier officiel de télédéclaration (normal : le format n'est pas inventé). Bulletin en arabe absent. Certificat de retenue « modèle simplifié ». |
| **Droits d'accès et confidentialité** | 8/10 | Paie réservée au propriétaire. Le gérant ne voit pas les salaires. L'employé voit seulement ses bulletins clôturés. La carte d'identité est lue puis oubliée. Validation de la paie avec mot de passe. | Le gérant voit les arrêts maladie (certificats) et le montant des avances des employés (A-8). |
| **Clarté des écrans** | 7,5/10 | Français simple. Étapes de la campagne de paie claires. Avertissements visibles (« points à vérifier »). Barème affiché avec sa date. | Deux chiffres proches qui ne veulent pas dire la même chose : « Salaire » (fiche) et « Net du bulletin » (C-1). Pas de bulletin en arabe. |

---

## 4. Erreurs et risques

### CRITIQUE (argent mal versé ou mal déclaré)

**C-1. Avant le calcul, Mhasbi propose de payer le salaire de la fiche, pas le net du bulletin.**
- **Ce qui se passe.** Dans « Salaires du mois », le montant à payer vient de la fiche du salarié tant que la campagne n'a pas été calculée. La fenêtre de paiement le remplit tout seul.
  - Salarié payé « en brut » : Mhasbi propose 1 000 DT. Le bulletin dit 846,089 DT net. Essai fait : `remaining = 1 000 000`, `bulletinNet = 846 089`.
  - Salarié payé « en net » avec des primes, des heures sup ou des fériés travaillés : ces montants manquent jusqu'au calcul.
  - Le propriétaire peut aussi taper un autre salaire (exemple du test : 950 DT « heures en plus »), sans qu'aucune ligne n'apparaisse sur le bulletin.
- **Règle concernée.** Le salarié doit recevoir le net de son bulletin. CNSS et impôt sont déclarés sur ce bulletin. Verser plus que le bulletin, c'est payer une partie « hors déclaration ». Verser le brut, c'est donner au salarié la CNSS et l'impôt qu'on doit reverser à l'État.
- **Où.**
  - `backend/src/Controller/Api/PayrollController.php:1689` (salaire proposé) ;
  - `:1710` (reste à payer) ;
  - `:1724` (montant pré-rempli) ;
  - `:1771-1778` (salaire de la fiche par défaut) ;
  - `backend/src/Service/Payroll/SalaryPayments.php:59-70`.
- **Correction.**
  - Proposer **toujours** le net du bulletin (avec primes, absences, fériés), comme l'étape « Calculer » (`PayrollController.php:719-771`).
  - Refuser, ou au moins avertir fortement, quand le salaire saisi n'est pas égal au net du bulletin : « ajoutez la prime au bulletin ».

**C-2. Les pourboires versés sur la paie échappent à la CNSS et à l'impôt.**
- **Ce qui se passe.** Les pourboires « ajoutés à la paie » sont ajoutés **après** le net. Ils ne sont pas dans le brut, donc ni CNSS ni IRPP.
- **Règle concernée.** En général, quand c'est l'employeur qui collecte et reverse les pourboires, on les considère comme un élément du salaire, donc soumis aux cotisations et à l'impôt. Les pourboires donnés directement par le client au serveur, en espèces, sont un autre cas. **À faire confirmer par le comptable** (et voir la convention collective du secteur).
- **Où.**
  - `backend/src/Controller/Api/PayrollController.php:325-326` ;
  - `:1708-1710` ;
  - `backend/src/Service/Hr/Tips.php:91` ;
  - `backend/templates/payroll/payslip.html.twig:100-101`.
- **Correction.** Proposer un réglage, avec par défaut « dans le brut » :
  - **soit** les pourboires vont dans le brut, avec un code « pourboires » ;
  - **soit** ils restent « remis en espèces par le client, hors paie », et ne passent jamais par le bulletin.

### IMPORTANT (règle à confirmer ou calcul faux dans certains cas)

**I-1. Règle de la CSS à confirmer.**
- **Ce qui se passe.** Mhasbi applique 0,5 % sur la part de la base annuelle au-delà de 5 000 DT.
- **Règle concernée.** La CSS sur les salaires a changé plusieurs fois depuis 2018 : barème de l'IRPP plus un point, taux réduits, seuil de 5 000 DT… Je ne peux pas affirmer la règle exacte pour 2025-2026. Est-ce 0,5 % sur la part au-delà de 5 000 DT, ou sur tout le revenu dès qu'il dépasse 5 000 DT ? Le taux dépend-il de la tranche ?
- **Où.** `backend/src/Service/Payroll/TunisianPayroll.php:49-50` et `:123`.
- **Correction.** Faire valider par un comptable avec le texte de la loi de finances. Mettre la règle dans le barème daté.

**I-2. Un seul barème, celui de la loi de finances 2025, sert aussi pour 2026 et après.**
- **Ce qui se passe.** Le tableau `RATE_SCHEDULE` n'a qu'une ligne, « 2025-01 ».
- **Règle concernée.** Chaque loi de finances peut changer le barème IRPP, la CSS, les déductions ou les taux CNSS. Pour les bulletins de 2026, il faut vérifier si la loi de finances 2026 a changé quelque chose.
- **Où.** `backend/src/Service/Payroll/TunisianPayroll.php:57-66` et `:43`.
- **Correction.** Avant chaque 1er janvier, un comptable confirme les taux, et on ajoute une ligne datée si besoin. Afficher une alerte dans l'appli quand le barème a plus de 12 mois.

**I-3. Heures sup : semaine à cheval sur deux mois, et pointage non utilisé.**
- **Ce qui se passe.**
  - Les heures sup se comptent semaine par semaine, mais seulement avec les jours du mois.
  - Essai : 54 h du lundi 30 novembre au samedi 5 décembre 2026. Mhasbi trouve 0 h sup en novembre et 0 h en décembre, alors qu'il y a 6 h au-delà de 48 h.
  - Le calcul prend les heures **prévues** au planning, pas les heures **pointées**.
- **Règle concernée.** Durée du travail de 48 h (ou 40 h) **par semaine**. Les heures au-delà sont majorées.
- **Où.**
  - `backend/src/Controller/Api/PayrollController.php:1633-1651`, en particulier `:1644` (`durationMinutes` au lieu de `workedMinutes`) ;
  - `backend/src/Entity/Shift.php:185-198`.
- **Correction.** Compter toute la semaine, y compris les jours du mois d'avant. Rattacher les heures sup au mois où la semaine finit. Utiliser les heures pointées quand elles existent.

**I-4. Contrat de 40 h : le seuil des 25 % est compté sur le mois, pas sur la semaine.**
- **Ce qui se passe.** Pour un contrat de moins de 48 h, Mhasbi met les premières heures sup du **mois** à 25 %, jusqu'à (48 − horaire) × 52 ÷ 12. Le reste passe à 75 %.
  - Exemple : 16 h sup sur une seule semaine (56 h). Elles sont toutes payées à 25 %.
  - Il fallait 8 h à 25 % (de 40 à 48 h) et 8 h à 75 % (au-delà de 48 h).
- **Règle concernée.** Majorations par semaine.
- **Où.** `backend/src/Controller/Api/PayrollController.php:1587-1588`.
- **Correction.** Enregistrer les heures sup par semaine et appliquer les seuils semaine par semaine.
- **À vérifier.** Pour un temps partiel (moins de 40 h), les heures jusqu'à 40 h sont-elles majorées ? Mhasbi les majore de 25 %, ce qui paie peut-être trop.

**I-5. Les règles du CDD sont peut-être anciennes.**
- **Ce qui se passe.** Mhasbi propose le motif « accord des deux parties (4 ans au plus) » et accepte un CDD jusqu'à 4 ans.
- **Règle concernée.** À ma connaissance, une loi de mai 2025 a modifié le Code du travail :
  - le CDI devient la règle ;
  - le CDD est réservé à des cas précis ;
  - la sous-traitance de main-d'œuvre est interdite ;
  - les règles de la période d'essai changent.

  **Je ne suis pas certain du texte exact ni des dates. Un juriste doit confirmer.** Si c'est bien le cas, le motif « accord des parties » et la limite de 4 ans ne sont plus valables.
- **Où.**
  - `backend/src/Controller/Api/PayrollController.php:43-49` (motif à la ligne 48) ;
  - `:968-996` ;
  - `:1131-1136` (période d'essai).
- **Correction.** Faire relire les modèles de contrat et les règles CDD et essai par un juriste. Les mettre à jour, et prévoir un message pour les CDD déjà en cours.

**I-6. SMIG : montants et dates à confirmer.**
- **Ce qui se passe.** Mhasbi utilise un SMIG 48 h de 528,320 DT en 2025, 554,736 DT en 2026 et 582,400 DT en 2027, à partir du **1er janvier**. Le SMIG 40 h est obtenu par un rapport tiré des montants de 2023, pas d'un texte officiel.
- **Règle concernée.** Le SMIG est fixé par décret, souvent avec une date en cours d'année (pas toujours le 1er janvier). Les montants 2026 et 2027 ne sont peut-être pas encore officiels.
- **Où.** `backend/src/Service/Payroll/TunisianPayroll.php:27-33` et `:251-262`.
- **Correction.** Indiquer la date exacte de chaque décret (mois, pas année). Marquer « prévu » les montants non publiés. Ajouter le SMAG si des salariés agricoles sont concernés (rare dans un café).

**I-7. Tous les jours fériés sont traités comme « chômés et payés ».**
- **Ce qui se passe.** Les 14 jours (fêtes nationales et religieuses) sont payés même non travaillés. S'ils sont travaillés, ils sont payés une deuxième fois (salaire du jour en plus).
- **Règle concernée.** Dans le secteur privé, la loi et les conventions distinguent :
  - les jours fériés **chômés et payés** : une liste plus courte, avec par exemple le 1er mai et des fêtes religieuses ;
  - les autres jours fériés.

  La règle « travaillé = payé double » vaut surtout pour les jours chômés et payés. **Liste à confirmer avec la convention du secteur** (tourisme, cafés et restaurants).
- **Où.**
  - `backend/src/Service/Payroll/TunisianHolidays.php:15-34` ;
  - `backend/src/Controller/Api/PayrollController.php:1599-1600` et `:1663-1685`.
- **Correction.** Marquer chaque jour « chômé et payé : oui / non », réglable par le café. Payer le supplément seulement pour les jours « oui ». Payer aux employés à la journée les jours fériés chômés et payés quand la loi le prévoit.

**I-8. Indemnité de licenciement saisie à la main : tout est exonéré.**
- **Ce qui se passe.** Si le propriétaire tape plus que l'indemnité proposée (exemple du test : 2 000 DT au lieu de 1 750 DT), tout reste hors CNSS et hors impôt.
- **Règle concernée.** En général, l'exonération vaut pour l'indemnité légale ou fixée par la convention ou le juge. La part en plus, négociée, peut être imposable. **À confirmer.**
- **Où.**
  - `backend/src/Service/Payroll/TunisianPayroll.php:228-245` ;
  - `backend/src/Controller/Api/PayrollController.php:1354-1357` ;
  - `:1619-1620`.
- **Correction.** Séparer la part légale (exonérée) et la part en plus (soumise). Ou afficher un avertissement : « au-delà de l'indemnité légale, demandez à votre comptable ».

### À AMÉLIORER

- **A-1. Pas de régularisation annuelle de l'impôt.**
  - Chaque mois est imposé comme s'il se répétait 12 fois.
  - Un mois d'embauche, un mois avec beaucoup d'absences ou des salaires qui changent donnent un total annuel retenu un peu différent de l'impôt réellement dû.
  - **Correction :** proposer un calcul de régularisation en décembre ou au départ du salarié, validé par le comptable. Fichier : `TunisianPayroll.php:118-123`.
- **A-2. Charges de famille incomplètes.**
  - Manquent : enfant étudiant sans bourse, enfant handicapé, parents à charge.
  - Le « chef de famille » est une simple case : rien n'explique qui y a droit.
  - **Montants à confirmer.** Fichier : `TunisianPayroll.php:46-48` et `:120`.
- **A-3. Planning sans garde-fous.**
  - On peut régler jusqu'à 84 h par semaine et 0 h de repos entre deux services, sans aucun avertissement.
  - **Correction :** afficher un avertissement au-delà de 48 h et sous un repos minimum. Les plafonds légaux d'heures sup et de repos quotidien sont à confirmer. Fichier : `backend/src/Controller/Api/PlanningController.php:74-86`.
- **A-4. Avances.**
  - Une avance est limitée par le « reste à payer », qui peut être faux (C-1). Essai : avance de 999 DT acceptée pour un net de 846,089 DT.
  - Il n'y a pas d'avance étalée sur plusieurs mois, ni de plafond de retenue par mois.
  - **À vérifier :** la loi limite-t-elle la part du salaire retenue chaque mois pour rembourser une avance ?
  - Fichiers : `SalaryPayments.php:59-70`, `StaffRequestController.php:96-107`.
- **A-5. Absences manquantes.** Congé de maternité, congés pour événements familiaux, accident du travail. Fichier : `backend/src/Entity/StaffRequest.php:21`.
- **A-6. Arrêt maladie.**
  - Retenu à 100 %. La note sur les indemnités CNSS est bien là.
  - Certaines conventions demandent à l'employeur de maintenir une partie du salaire : à prévoir en réglage.
  - Fichiers : `PayrollController.php:1545` et `:272-274`.
- **A-7. État CNSS sans colonne « accident du travail ».**
  - Cette cotisation est pourtant payée à la CNSS. L'écriture comptable la compte bien (`PayrollController.php:2091-2093`).
  - Fichier : `PayrollController.php:546-556`.
- **A-8. Confidentialité.**
  - Le gérant voit les arrêts maladie (photo du certificat) et les avances des employés.
  - **Correction :** il devrait voir seulement « absent du … au … », sans le document médical ni le montant.
  - Fichier : `backend/src/Service/Payroll/StaffRequestAccess.php:28-32`.
- **A-9. Employés payés à la journée.**
  - L'avertissement « sous le SMIG » compare le total du mois au SMIG mensuel. Il se déclenche à tort quand la personne a peu travaillé.
  - **Correction :** comparer le prix de la journée au SMIG de la journée ou de l'heure. Fichier : `PayrollController.php:295-299`.
- **A-10. Taux d'accident du travail par défaut (0,5 %).** Chaque café doit saisir son vrai taux, celui que la CNSS lui a notifié. Ajouter un contrôle « taux non renseigné ». Fichier : `TunisianPayroll.php:23`.
- **A-11. Régimes SIVP et Karama.** Ils sont simplifiés, et le code le dit lui-même (« à faire valider »). Fichier : `TunisianPayroll.php:37-40`.
- **A-12. Bulletin et attestations en arabe.** Ils ne sont pas encore faits.

---

## 5. Préconisations en 3 temps

### Tout de suite (avant de l'utiliser pour de vrais salariés)
1. **Un seul « net à payer » : celui du bulletin** (C-1). Pré-remplir les versements avec le net du bulletin. Avertir quand le salaire saisi n'est pas égal à ce net.
2. **Pourboires sur la paie dans le brut**, ou hors paie, au choix du café (C-2).
3. **Faire vérifier les taux par un expert-comptable** : CSS, barème de la loi de finances 2026, SMIG 2025-2026 avec la date des décrets, taux d'accident du travail du café (I-1, I-2, I-6). Ajouter la ligne datée si besoin.
4. **Faire relire les contrats CDD et la période d'essai par un juriste**, au regard de la réforme de 2025 (I-5). En attendant, retirer le motif « accord des deux parties ».

### Ce mois-ci
5. Heures sup **par semaine complète**, même à cheval sur deux mois, avec les heures pointées (I-3, I-4).
6. Jours fériés « chômés et payés : oui / non », réglables (I-7).
7. Indemnité de licenciement : séparer la part légale et la part en plus (I-8).
8. Avertissements du planning au-delà de 48 h et sous un repos minimum (A-3).
9. Cacher au gérant les certificats médicaux et le montant des avances (A-8).
10. Colonne « accident du travail » dans l'état CNSS (A-7).

### Plus tard
11. Régularisation annuelle de l'impôt (A-1) et déductions de famille complètes (A-2).
12. Maternité, événements familiaux, accident du travail, maintien du salaire en maladie selon la convention (A-5, A-6).
13. Avances étalées sur plusieurs mois, avec un plafond de retenue par mois (A-4).
14. Bulletin, attestation et certificat de retenue en arabe. Modèle officiel du certificat de retenue validé.
15. Fichier de télédéclaration CNSS, **seulement** avec le format officiel fourni par la CNSS.
16. Un « contrôle de fin d'année » : chaque 1er décembre, rappel de mettre à jour le barème, le SMIG et les jours fériés religieux de l'année suivante.

---

## 6. Ce qu'un professionnel de la paie doit toujours vérifier

Même quand Mhasbi calcule juste, un comptable ou un conseiller en paie doit vérifier :

1. **Les taux de l'année** : CNSS salarié et employeur, accident du travail du café, TFP (le taux dépend de l'activité), FOPROLOS, barème IRPP, CSS, frais professionnels, charges de famille. Ils doivent suivre la loi de finances et les textes de la CNSS en vigueur **le mois du bulletin**.
2. **Le SMIG** (et le SMAG si besoin) et la **grille de la convention collective** du secteur, pour la catégorie et l'échelon de chaque salarié.
3. **La convention collective** : primes obligatoires (ancienneté, transport, présence), jours fériés chômés et payés, maintien du salaire en maladie, congés en plus, majorations de nuit.
4. **La situation de famille** de chaque salarié (chef de famille, enfants à charge), avec les justificatifs.
5. **Les contrats** : motif et durée du CDD, période d'essai, conformité avec le Code du travail **après la réforme de 2025**.
6. **Les heures sup et les jours fériés travaillés** du mois, comparés au pointage réel.
7. **Le solde de tout compte** : préavis, congés non pris, indemnité de licenciement (part exonérée ou soumise), motif du départ, reçu signé.
8. **L'égalité « net du bulletin = argent versé »**, avances et pourboires compris, avant de clôturer le mois.
9. **Les déclarations** : déclaration trimestrielle CNSS (avec l'accident du travail) faite sur le portail officiel, retenues IRPP et CSS reversées chaque mois, déclaration annuelle de l'employeur, certificats de retenue remis aux salariés. Les états de Mhasbi sont des **récapitulatifs**, pas des fichiers officiels.
10. **Les dates des fêtes religieuses**, à corriger selon l'annonce officielle de chaque année.

---

*Rapport rédigé sans aucune modification du code. Les numéros de ligne correspondent au dépôt en décembre 2026.*
