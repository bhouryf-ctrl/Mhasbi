# Deuxième validation de la partie RH et paie de Mhasbi

Décembre 2026. Relecture par un agent IA spécialisé en droit du travail et en paie tunisienne, après les 4 étapes de corrections (commits a6f4be8, 1783ae0, aa77fa5, ec2140a).

Ce qui a été fait :
- lecture du code modifié depuis le premier rapport (`docs/EVALUATION_RH.md`) : paie, versements, avances, pourboires, heures sup, planning, contrats ;
- lancement des tests : **40 tests de paie, RH et planning, tous réussis** (8 tests de calcul, 7 règles légales, 5 paie, 1 demandes, 6 outils RH, 2 espace employé, 3 exports comptable, 8 planning) ;
- calculs refaits à la main (bulletins, pourboires, heures sup) et comparés à Mhasbi ;
- **aucun fichier de code n'a été modifié.**

> **Attention, à lire d'abord.** Le moteur de calcul (`backend/src/Service/Payroll/TunisianPayroll.php`) **n'a pas changé** depuis le premier rapport. Les taux et barèmes (CNSS, IRPP, CSS, SMIG, TFP, FOPROLOS, accident du travail) sont donc toujours ceux de la loi de finances 2025. Ils ont pu changer avec les lois de finances 2026 et suivantes et avec les décrets du SMIG. **Ce rapport ne garantit aucun chiffre officiel.** Un expert-comptable ou un conseiller en paie tunisien doit les vérifier avant d'utiliser Mhasbi pour de vrais salariés.

---

## 1. La note

| | Note |
|---|---|
| Premier rapport | **7/10** |
| **Aujourd'hui** | **7,5/10** |

**Ce qui va mieux.** Les deux problèmes critiques du premier rapport sont corrigés pour l'essentiel :
- Mhasbi propose maintenant de verser le **net du bulletin**, et non le salaire de la fiche ;
- les pourboires versés sur la paie sont **dans le brut**, donc soumis à la CNSS et à l'impôt.

Les heures supplémentaires sont maintenant comptées **par semaine entière**, avec les heures **pointées**. Le planning avertit au-delà de 48 h et sous 11 h de repos. Une avance ne peut plus dépasser le net du bulletin.

**Pourquoi pas plus.**
1. La nouvelle **avance étalée sur plusieurs mois** a des trous : si le salarié part avant la fin, ou si son salaire d'un mois est trop bas, une partie de l'avance **n'est plus récupérée nulle part**.
2. **Les taux n'ont pas été vérifiés** : CSS, barème 2026, SMIG, jours fériés chômés et payés, réforme 2025 des CDD.
3. Plusieurs points « à améliorer » du premier rapport n'ont pas bougé : confidentialité pour le gérant, colonne accident du travail de l'état CNSS, indemnité de licenciement, congé de maternité, etc.

Mhasbi reste un **très bon outil pour préparer la paie** et la donner au comptable. Il ne peut pas encore **remplacer** le comptable sans contrôle.

### Les bulletins refaits à la main donnent toujours les mêmes chiffres

| Cas | Net calculé à la main | Net de Mhasbi |
|---|---|---|
| Serveur au SMIG 48 h 2026 (554,736 DT), célibataire | 498,112 | 498,112 |
| 1 000 DT brut, célibataire | 846,089 | 846,089 |
| 1 200 DT brut, chef de famille, 2 enfants | 998,263 | 998,263 (tests du dépôt) |

Nouveau calcul, **pourboires sur la paie** (1 000 DT brut + 100 DT de pourboires en octobre 2026) :

| Ligne | Montant |
|---|---|
| Brut (salaire + pourboires) | 1 100,000 |
| CNSS salarié 9,18 % | − 100,980 |
| IRPP | − 72,368 |
| CSS | − 2,413 |
| **Net à payer** | **924,239** |
| Coût total employeur | 1 320,770 |

Les pourboires sont donc bien soumis à la CNSS et à l'impôt. Il reste une petite erreur sur l'impôt : voir le point I-N3 plus bas.

---

## 2. Les points du premier rapport : où en est-on ?

Légende : ✅ corrigé · 🟡 corrigé en partie · ❌ pas corrigé

| N° | Problème du premier rapport | État | Ce qui a été fait, ce qui manque |
|---|---|---|---|
| **C-1** | Avant le calcul, Mhasbi proposait le salaire de la fiche (le brut), pas le net du bulletin | 🟡 presque ✅ | Le salaire proposé est maintenant le net du bulletin (`PayrollController.php:1836-1839`, `:1740-1741`). Le versement utilise ce net (`:165`, `SalaryPayments.php:33-47`). **Reste :** le propriétaire peut toujours taper un salaire plus haut que le net (`PayrollController.php:120-143`), sans avertissement. L'alerte ne vient qu'au contrôle, et seulement si l'argent est déjà versé (`:2250-2252`). |
| **C-2** | Pourboires sur la paie sans CNSS ni impôt | ✅ (une nuance) | Ligne « Pourboires reversés par l'employeur » dans le brut (`PayrollController.php:1631`). Plus ajoutés après le net (`:345`). Le bulletin dit « compris dans le brut » (`payslip.html.twig:101`). Test : `AccountsTest.php:246`. **Nuance :** les pourboires « donnés en espèces tout de suite » restent hors paie. C'est peut-être juste (pourboire du client), mais c'est la caisse du café qui les collecte : à faire confirmer (voir I-N4). |
| **I-1** | Règle de la CSS à confirmer | ❌ | Inchangée (`TunisianPayroll.php:49-50`, `:123`). |
| **I-2** | Un seul barème (LF 2025), aussi pour 2026 | ❌ | Toujours une seule ligne « 2025-01 » (`TunisianPayroll.php:57-66`). Pas d'alerte quand le barème a plus de 12 mois. |
| **I-3** | Heures sup : semaine à cheval sur deux mois, pointage non utilisé | ✅ | Toute la semaine compte (du lundi au dimanche), et elle va sur le mois où elle finit. Les heures pointées remplacent les heures prévues (`PayrollController.php:1675-1701`, `Shift.php:185-188`). Test : `HrLegalRulesTest.php:138-154`. Vérifié : 56 h du 28/09 au 03/10 → 0 h en septembre, 16 h en octobre. |
| **I-4** | Contrat de 40 h : seuil des 25 % compté sur le mois | ✅ (une réserve) | Seuils appliqués semaine par semaine : 8 h à 25 % + 8 h à 75 % pour une semaine de 56 h (`PayrollController.php:1610-1616`, `:1692-1698`). **Reste :** sans planning, on revient à l'ancienne règle « ramenée au mois » (`:1614`). **À vérifier** pour le temps partiel : les heures entre l'horaire du contrat et 40 h sont majorées de 25 %. La loi prévoit peut-être le taux normal. |
| **I-5** | Règles du CDD peut-être anciennes (réforme 2025) | 🟡 | Le motif « accord des deux parties » n'est plus proposé et il est refusé pour un nouveau contrat (`PayrollController.php:55`, `:842`, `:1152-1153`). **Reste :** la limite de 4 ans (`:991-1014`), la période d'essai de 6 mois (`:1156-1158`) et le libellé du motif (`:48`) suivent encore l'ancien texte. Aucun message pour les CDD déjà signés avec ce motif. **Un juriste doit confirmer le texte de 2025.** |
| **I-6** | SMIG : montants et dates à confirmer | ❌ | Inchangé (`TunisianPayroll.php:27-33`, `:251-262`) : toujours au 1er janvier, et 2027 n'est pas marqué « prévu ». |
| **I-7** | Tous les jours fériés traités comme « chômés et payés » | ❌ | Inchangé (`TunisianHolidays.php:15-34`, `PayrollController.php:1620`, `:1627-1628`). |
| **I-8** | Indemnité de licenciement saisie au-dessus du minimum : toute exonérée | ❌ | Inchangé (`TunisianPayroll.php:228-236`, `PayrollController.php:1378`). |
| **A-1** | Pas de régularisation annuelle de l'impôt | ❌ | Inchangé. Ce point devient plus important avec les pourboires (I-N3). |
| **A-2** | Charges de famille incomplètes | ❌ | Inchangé (`TunisianPayroll.php:46-48`, `:120`). |
| **A-3** | Planning sans garde-fous (84 h, 0 h de repos) | ✅ | Avertissements au-delà de 48 h et sous 11 h de repos, dans les réglages (`PlanningController.php:237-241`, `planning_rules_screen.dart:360-361`) et à la saisie de la semaine (`TeamController.php:77-78`). Les plafonds légaux restent **à confirmer**. |
| **A-4** | Avances : peuvent dépasser le net, pas d'étalement, pas de plafond par mois | 🟡 | Une avance ne peut plus dépasser le net du bulletin du mois (`StaffRequestController.php:100-106`, test `HrLegalRulesTest.php:156-173`). L'avance étalée sur 2 à 6 mois existe (`SalaryPayments.php:100-128`). **Reste :** pas de plafond de retenue par mois, et l'étalement a de nouveaux défauts (voir C-N1, I-N1, I-N2). |
| **A-5** | Absences manquantes : maternité, événements familiaux, accident du travail | ❌ | Toujours 5 types de demande (`StaffRequest.php:21`). |
| **A-6** | Arrêt maladie retenu à 100 % | ❌ | Inchangé (`PayrollController.php:1566`, `:290-292`). |
| **A-7** | État CNSS sans colonne accident du travail | ❌ | Inchangé (`PayrollController.php:568-575`, `:599-600`). |
| **A-8** | Le gérant voit les certificats médicaux et les avances | ❌ | Inchangé (`StaffRequestAccess.php:28-32`). |
| **A-9** | Payé à la journée : alerte « sous le SMIG » à tort | ❌ | Inchangé (`PayrollController.php:313-317`). |
| **A-10** | Taux d'accident du travail par défaut (0,5 %) | ❌ | Pas de contrôle « taux non renseigné » (`TunisianPayroll.php:23`). |
| **A-11** | SIVP et Karama simplifiés | ❌ | Inchangé (toujours marqués « à faire valider »). |
| **A-12** | Bulletin et attestations en arabe | ❌ | Seul le contrat existe en arabe. |

**Bilan : 4 corrigés, 4 corrigés en partie, 14 pas corrigés.** Les points corrigés étaient les plus graves.

---

## 3. Les nouveaux problèmes

### CRITIQUE (argent perdu ou mal versé)

**C-N1. Avance étalée : si le salarié part avant la fin, les mois restants ne sont jamais retenus.**
- **Ce qui se passe.** Exemple : le 10 décembre, on prête 600 DT sur 3 mois (200 en décembre, 200 en janvier, 200 en février). Le salarié démissionne le 15 janvier. Son solde de tout compte retient seulement les versements de **janvier** (`PayrollController.php:1381`, `:1406`). La part de février (200 DT) reste « avance de février » sur un salarié parti. Elle n'est jamais retenue, et personne n'est averti.
- `paySpread` ne vérifie pas non plus la date de fin du CDD ni un départ déjà enregistré (`SalaryPayments.php:100-128`). On peut étaler une avance au-delà de la fin du contrat.
- **Règle concernée.** Au départ, tout ce que le salarié doit encore à l'employeur doit apparaître dans le solde de tout compte et être retenu, dans la limite permise par la loi. Sinon, cela doit être écrit noir sur blanc comme une dette (reçu signé).
- **Correction proposée.**
  - À l'enregistrement d'un départ, ramener toutes les parts des mois suivants sur le mois du départ, et les montrer dans le solde de tout compte.
  - Refuser un étalement qui dépasse la fin du CDD ou la date de départ.
  - Si le net du départ ne suffit pas, afficher « reste dû par le salarié : X DT » sur le reçu.

**C-N2. Une avance plus grande que le net d'un mois : la différence disparaît.**
- **Ce qui se passe.** Le net à payer est calculé avec `max(0, net − avances)` (`PayrollController.php:345`). L'écriture comptable fait la même chose : `min(net, avances)` (`:2158`).
  - Cela arrive avec un étalement quand le salarié a des absences un mois prévu. Exemple : part de 840 DT, mais net du mois à 700 DT à cause d'un arrêt maladie.
  - Cela arrive aussi quand un versement est fait avant un changement du bulletin.
  - Les 140 DT en trop ne sont reportés ni sur le mois suivant ni dans les comptes. Le contrôle avant validation l'affiche (`:2250-2252`), mais rien ne garde la dette.
- **Correction proposée.** Reporter le surplus en « avance à retenir » sur le mois suivant. Dans l'écriture de paie, garder le vrai montant de l'avance (compte 421), et pas seulement la part couverte par le net.

### IMPORTANT (calcul faux dans certains cas, ou règle à confirmer)

**I-N1. Avance étalée : les mois suivants sont contrôlés avec le brut de la fiche, pas avec le net.**
- **Ce qui se passe.** Le net du bulletin n'est donné que pour le **premier** mois (`PayrollController.php:165`). Pour les mois suivants, le « reste à payer » vient du salaire de la fiche (`SalaryPayments.php:36-38`), donc du **brut** pour un salarié payé en brut.
  - Exemple, 1 000 DT brut (846 DT net) : une avance de 4 200 DT sur 5 mois fait 840 DT par mois. Elle est acceptée.
  - Le salarié touche alors **6 DT par mois pendant 5 mois**.
  - Les mois 2 à 5 auraient même accepté jusqu'à 1 000 DT, plus que le net.
- **Pour un salarié payé à la journée**, le reste à payer d'un mois futur vaut 0. L'étalement est alors toujours refusé, avec un message peu clair (`SalaryPayments.php:42`, `:115-117`).
- **Correction proposée.**
  - Contrôler chaque part avec le net estimé du mois concerné.
  - Ajouter un **plafond de retenue par mois** (par exemple un pourcentage du net, réglable).
  - **À vérifier** avec un juriste : la loi tunisienne fixe-t-elle une part du salaire qui ne peut pas être retenue (quotité saisissable ou cessible) ?

**I-N2. Avance étalée : en comptabilité, la sortie d'argent est rangée dans le mauvais mois.**
- **Ce qui se passe.** Chaque part est une dépense datée du 1er du mois de retenue, mais « payée » le jour du prêt (`SalaryPayments.php:119-121`).
  - Le grand livre choisit les dépenses par leur date de charge (`AccountingReport.php:57`), puis écrit la sortie de caisse à la date du paiement (`GeneralLedger.php:151-157`).
  - Résultat : le livre de décembre ne montre que la première part, alors que **tout l'argent est sorti en décembre**. Les parts suivantes apparaissent dans le livre de janvier ou février, avec une date de décembre.
  - La caisse et la banque du livre ne correspondent donc plus à la réalité ce mois-là.
- **Règle concernée.** Un prêt au salarié est une **créance** le jour où l'argent sort (compte 421 « Personnel – avances et acomptes », ou un compte de prêt au personnel). Ce n'est pas un salaire du mois futur. **Le compte exact est à faire choisir par le comptable.**
- **Correction proposée.** Le jour du prêt : débit 421, crédit caisse ou banque, pour tout le montant. Puis, chaque mois, solder la part avec la paie (débit 425, crédit 421).

**I-N3. Pourboires : l'impôt retenu chaque mois est trop faible quand il y en a tous les mois.**
- **Ce qui se passe.** Les pourboires sont imposés comme une prime **ponctuelle**, au taux marginal (`TunisianPayroll.php:171`, `:194-211`). Seuls le transport et la prime de présence sont traités comme réguliers.
  - Or les pourboires reviennent **tous les mois**.
  - Exemple (1 000 DT brut + 100 DT de pourboires par mois) : Mhasbi retient 72,368 DT d'IRPP. Avec 1 100 DT réguliers, il faudrait 78,946 DT.
  - Il manque donc **6,578 DT par mois**, soit environ **79 DT par an**, parce que la tranche de 10 000 DT est dépassée.
  - Sans régularisation de fin d'année (A-1), l'employeur, qui doit retenir l'impôt, retient trop peu.
- **Correction proposée.** Ajouter `tips` aux éléments réguliers (`REGULAR_EXTRAS`), ou laisser le comptable choisir. Le même problème existe pour des heures sup faites tous les mois.

**I-N4. Pourboires « donnés en espèces tout de suite » : hors paie, à faire confirmer.**
- **Ce qui se passe.** Avec le réglage « espèces », les pourboires notés à la clôture de caisse sont répartis par l'employeur (`Tips.php:69-88`), sans passer par la paie.
- **Règle concernée.** La règle de C-2 s'applique peut-être aussi ici : quand l'employeur collecte et répartit, c'est en général un élément du salaire. Seul le pourboire remis **directement** par le client au serveur est clairement hors paie. **À faire confirmer par le comptable, avec la convention du secteur.**
- **Correction proposée.** Expliquer ce choix dans les réglages. Si le comptable le demande, faire passer aussi les pourboires « espèces » sur le bulletin, avec la mention « déjà versés » pour qu'ils ne soient pas payés deux fois.

**I-N5. Heures sup proposées à partir du pointage : un pointage en avance les gonfle.**
- **Ce qui se passe.** On peut pointer son arrivée **jusqu'à 2 h avant** le début du service (`AttendanceController.php:23-24`). Le temps travaillé est « départ − arrivée » (`Shift.php:185-188`).
  - Un serveur qui pointe 1 h trop tôt chaque jour fait apparaître **6 h sup par semaine** dans la proposition (`PayrollController.php:347`, `:1675-1701`).
  - Ce n'est qu'une proposition : le propriétaire tape lui-même les heures. Mais il risque de la recopier.
- **Correction proposée.** Compter à partir de l'heure prévue quand l'arrivée est en avance, sauf si le gérant valide les heures en plus. Montrer « dont X h pointées en avance ».

### À AMÉLIORER

- **A-N1. Paie à la semaine sur le brut de la fiche.**
  - Pour un salarié au mois payé chaque semaine, le gagné de la semaine est calculé ainsi : salaire de la fiche × jours ÷ 26 (`SalaryPayments.php:162-164`). Pour un salaire en brut, c'est donc le **brut**.
  - Le total du mois reste limité par le net, mais les premières semaines sont trop payées et la dernière ne vaut presque rien.
  - **Correction :** partir du net du bulletin.
- **A-N2. Salaire confirmé qui n'est plus à jour.**
  - Le net est enregistré à l'étape « Calculer » (`PayrollController.php:757-767`).
  - Si l'on ajoute ensuite des pourboires (clôture de caisse) ou une absence, le salaire confirmé reste l'ancien jusqu'au prochain calcul. L'écran le signale (`payroll_screen.dart:77`, `:140`), c'est bien.
  - Mais ajouter ou supprimer des pourboires n'oblige pas à recalculer la paie, alors qu'une prime le fait (`:905`). Fichiers : `TipController.php:64-85`, `Tips.php:69-88`.
  - **Correction :** invalider la campagne du mois quand des pourboires sur la paie changent.
- **A-N3. Supprimer un versement d'un mois clôturé reste possible** (`PayrollController.php:183-190`, pas de contrôle du mois fermé). Le bulletin figé ne correspond alors plus à l'argent versé.
- **A-N4. L'employé ne voit pas ses avances.**
  - Les écrans de l'employé (`my_hr_screen.dart`) ne montrent ni l'avance en cours, ni les parts qui restent à retenir.
  - Le bulletin montre seulement « Déjà versé ce mois (avances, semaines) » (`payslip.html.twig:106`). Ce libellé est faux : le montant ne compte que les avances, pas les semaines (`PayrollController.php:342`).
  - **Correction :** afficher « Avance du JJ/MM : part 2 sur 4, reste 400 DT ».
- **A-N5. Période du Ramadan.**
  - Le planning du Ramadan change seulement les heures des services (`PlanningGenerator.php:37`, `:68-69`).
  - Rien n'est prévu pour une éventuelle majoration du travail de nuit (services tardifs), ni pour une réduction d'horaire si la convention en prévoit une.
  - **À vérifier avec la convention du secteur.**
- **A-N6. Code à ranger.**
  - Dans `SalaryPayments.php:22`, le commentaire de `salaryFor` est placé au-dessus d'une autre ligne.
  - `SalaryPayments` garde le net en mémoire entre deux appels (`:24-31`). Cela fonctionne, mais c'est fragile.
  - `StaffRequestController` utilise directement `PayrollController` (`StaffRequestController.php:65`, `:230`). Un service « net du bulletin » partagé serait plus sûr.
- **A-N7. Pas de test pour l'avance étalée.** Aucun test ne couvre `paySpread` : départ en cours d'étalement, mois avec absences, mois futurs. À ajouter avant toute correction de C-N1, C-N2 et I-N1.

---

## 4. Ce qui reste à faire, par ordre de priorité

### Tout de suite (avant de l'utiliser pour de vrais salariés)
1. **Avance étalée** :
   - retenir toutes les parts restantes au départ, et refuser un étalement après la fin du contrat (C-N1) ;
   - reporter le surplus d'avance sur le mois suivant (C-N2) ;
   - contrôler chaque mois avec le net et un plafond par mois (I-N1) ;
   - ajouter des tests (A-N7).
2. **Faire vérifier les taux par un expert-comptable** : CSS, barème de la loi de finances 2026, SMIG 2025-2026-2027 avec la date de chaque décret, taux d'accident du travail du café (I-1, I-2, I-6, A-10). Ajouter une ligne datée au barème si besoin.
3. **Faire relire les contrats par un juriste** au regard de la réforme de 2025 : limite de 4 ans, période d'essai, CDD en cours signés « d'un commun accord » (I-5).
4. **Comptabilité de l'avance étalée** : écrire le prêt en compte 421 le jour où l'argent sort (I-N2), avec le compte choisi par le comptable.

### Ce mois-ci
5. Pourboires imposés comme un élément régulier (I-N3). Décision du comptable sur les pourboires « espèces » (I-N4).
6. Avertir quand le salaire saisi n'est pas égal au net du bulletin (reste de C-1).
7. Jours fériés « chômés et payés : oui / non », réglables (I-7).
8. Indemnité de licenciement : séparer la part légale et la part en plus (I-8).
9. Cacher au gérant les certificats médicaux et le montant des avances (A-8).
10. Colonne « accident du travail » dans l'état CNSS (A-7).
11. Heures sup : ne pas compter le pointage en avance sans accord du gérant (I-N5). Paie à la semaine à partir du net (A-N1).

### Plus tard
12. Régularisation annuelle de l'impôt (A-1) et charges de famille complètes (A-2).
13. Maternité, événements familiaux, accident du travail, maintien du salaire en maladie selon la convention (A-5, A-6).
14. Alerte « sous le SMIG » juste pour les employés payés à la journée (A-9).
15. Écran employé : avances et parts restantes (A-N4). Recalcul obligatoire quand les pourboires changent (A-N2). Mois clôturé bloqué pour les suppressions (A-N3).
16. Bulletin, attestation et certificat de retenue en arabe (A-12).
17. Fichier de télédéclaration CNSS, **seulement** avec le format officiel fourni par la CNSS (Mhasbi ne doit pas l'inventer).
18. Un rappel chaque 1er décembre : mettre à jour le barème, le SMIG et les dates des fêtes religieuses de l'année suivante.

---

## 5. Ce qu'un professionnel de la paie doit toujours valider

Même quand Mhasbi calcule juste, un comptable ou un conseiller en paie doit vérifier :

1. **Les taux du mois du bulletin** : CNSS salarié et employeur, accident du travail du café, TFP, FOPROLOS, barème IRPP, CSS, frais professionnels, charges de famille. Ils suivent la loi de finances et les textes de la CNSS **de l'année en cours** (2026, 2027…).
2. **Le SMIG** et la **grille de la convention collective** (hôtellerie, cafés et restaurants) pour la catégorie et l'échelon de chaque salarié.
3. **La convention collective** : primes obligatoires, jours fériés chômés et payés, maintien du salaire en maladie, majorations de nuit, horaires du Ramadan.
4. **Les pourboires** : ceux qui passent sur la paie, ceux remis en espèces, et la façon de les imposer.
5. **Les avances et prêts** : montant retenu chaque mois, limite légale de retenue, et ce qui reste dû au départ du salarié.
6. **Les contrats** : motif et durée du CDD, période d'essai, conformité avec le Code du travail **après la réforme de 2025**.
7. **Les heures sup et les jours fériés travaillés**, comparés au pointage réel et aux heures demandées par le gérant.
8. **Le solde de tout compte** : préavis, congés non pris, indemnité de licenciement (part exonérée ou soumise), avances restantes, reçu signé.
9. **L'égalité « net du bulletin = argent versé »** avant de clôturer le mois, pour chaque salarié.
10. **Les déclarations** : déclaration CNSS trimestrielle sur le portail officiel (avec l'accident du travail), retenues IRPP et CSS reversées chaque mois, déclaration annuelle de l'employeur, certificats de retenue. Les états de Mhasbi sont des **récapitulatifs**, pas des fichiers officiels.
11. **L'écriture comptable de la paie et des avances** : choix des comptes (421, 425, 640, 647, 661…) par le comptable.
12. **Les dates des fêtes religieuses**, à corriger chaque année selon l'annonce officielle.

---

*Rapport rédigé sans aucune modification du code. Les numéros de ligne correspondent au dépôt au commit ec2140a (décembre 2026).*
