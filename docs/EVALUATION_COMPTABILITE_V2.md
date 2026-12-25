# Évaluation de la partie comptable et fiscale de Mhasbi — 2e passage

Décembre 2026. Cette réévaluation suit les 4 étapes de corrections (commits `a6f4be8`, `1783ae0`, `aa77fa5`, `ec2140a`). Elle a été faite en lisant le code du serveur (`backend/src/Service/Accounting/`, `AccountingController.php`, entités `Expense` et `Cafe`), les modèles imprimables, les écrans de l'application (`mobile/lib/screens/`) et en lançant les tests de la comptabilité (`tests/Functional/AccountingTest.php` : 20 tests, tous réussis).

Le premier rapport est `docs/EVALUATION_COMPTABILITE.md`. Les codes C1, I1, A1… renvoient à ce rapport.

**À lire avant tout.** Ce document ne remplace pas l'avis d'un expert-comptable inscrit à l'Ordre. Les taux et les dates changent avec chaque loi de finances. Quand une règle a pu changer en 2024, 2025 ou 2026, c'est écrit **« à vérifier »**. Quand un problème est déduit de la lecture du code, sans test lancé pour le prouver, c'est écrit **« d'après le code »**.

---

## 1. Note globale : 6,5 / 10 (avant : 5 / 10)

**En une phrase :** les plus gros risques sur la TVA sont maîtrisés : un seul calcul, un mois déclaré qui ne bouge plus, TVA des dépenses déduite seulement avec une preuve, régime forfaitaire respecté dans les écritures. Les retenues à la source, la TCL, le stock et le calendrier existent maintenant. Mais il reste des trous qui peuvent donner des chiffres faux :
- le taux de TVA d'une vente n'est pas gardé avec la vente ;
- la TVA des factures d'achat scannées est déduite même sans le matricule du fournisseur ;
- la retenue de 1 % sur les grosses factures n'est qu'un conseil, elle n'est jamais passée en comptabilité ;
- le stock de départ gonfle le bénéfice du premier mois ;
- la caisse en comptabilité est toujours trop haute pour les partenaires payés au mois.

### Notes par domaine

| Domaine | Avant | Maintenant |
|---|---|---|
| Tenue des comptes et plan comptable | 5 | 5,5 |
| TVA | 4 | 7 |
| Retenues à la source et paie | 6,5 | 7,5 |
| Autres taxes (timbre, TCL, FODEC…) | 2,5 | 5 |
| Trésorerie et rapprochement | 5 | 5 |
| États financiers (résultat et bilan) | 3,5 | 5 |
| Facturation et pièces justificatives | 5 | 6 |
| Calendrier et obligations déclaratives | 3,5 | 6,5 |
| Export vers l'expert-comptable | 6,5 | 7 |
| Clarté pour un gérant non comptable | 7 | 7 |

```mermaid
xychart-beta
    title "Notes par domaine : avant et maintenant (sur 10)"
    x-axis ["Comptes", "TVA", "Paie et retenues", "Autres taxes", "Trésorerie", "États financiers", "Pièces", "Calendrier", "Export", "Clarté"]
    y-axis "Note" 0 --> 10
    bar [5, 4, 6.5, 2.5, 5, 3.5, 5, 3.5, 6.5, 7]
    bar [5.5, 7, 7.5, 5, 5, 5, 6, 6.5, 7, 7]
```

---

## 2. Les points du premier rapport : où en est-on ?

| Point | Sujet | État | Ce qui a été fait, ce qui manque |
|---|---|---|---|
| **C1** | Articles à 0 % de TVA par défaut | **Corrigé en partie** | Un taux de TVA des ventes se choisit une fois (0, 7, 13 ou 19 %, `Cafe.php:82-89`) et les nouveaux articles le prennent (`Article.php:79`). On peut le donner aussi aux articles à 0 % (`AccountController.php:249-255`). **Mais** le choix reste facultatif, les articles du catalogue de départ sont créés avant ce choix (donc à 0 %), et une caisse avec des articles à 0 % se valide toujours sans blocage : seule une alerte s'affiche (`VatReturn.php:73`). |
| **C2** | Forfaitaire : TVA séparée quand même | **Corrigé en partie** | Le grand livre compte ventes et achats TTC sans TVA au forfait (`GeneralLedger.php:106`, `:116-117`, `:127-129`, `:160`). **Mais** les « États du mois » (`AccountingController.php:329`), le fichier `tva.csv` de l'export (`AccountingExport.php:57`) et le « Bilan du mois » (`AccountingReport.php:182-192` et `:225-226`) calculent encore de la TVA et un chiffre d'affaires HT sans regarder le régime. Le régime reste facultatif (`Cafe.php:34`) : s'il est vide, la TVA est séparée comme au réel, mais sans TCL ni retenue. |
| **C3** | Mois déclaré encore modifiable | **Corrigé en grande partie** | Bouton « J'ai déclaré ce mois » : les chiffres déposés sont gardés (`DeclaredMonth.php`), le mois est verrouillé pour les factures, les ventes et les dépenses (`InvoiceValidator.php:32` et `:67`, `ClosureValidator.php:36` et `:74`, `AccountingController.php:93`, `:132`, `:216`). Le crédit de TVA repart du dernier mois déclaré (`VatReturn.php:86-88`). **Il reste des portes ouvertes** : voir N1, N5 et N6 plus bas. Les écritures du grand livre sont toujours recalculées à chaque affichage. |
| **C4** | Pas de retenue sur loyers, honoraires, gros achats | **Corrigé en partie** | Retenue par catégorie et par paiement, payée au net, inscrite au 432 (`GeneralLedger.php:167-169`), relevé du mois et certificat (`TaxObligations.php:32-78`, `AccountingController.php:352-368`). **Mais** la retenue de 1 % sur les factures d'au moins 1 000 DT TTC n'est qu'une liste de conseils : elle n'est jamais enregistrée (voir N2). |
| **I1** | Deux chiffres de TVA différents | **Corrigé** | Un seul calcul, `AccountingReport::closureByRate()` (`AccountingReport.php:83-101`), utilisé par la déclaration, les états du mois, l'export et le grand livre. La page « Marges » prend aussi 0 % pour une ligne sans article (`ProfitReport.php:41`). Petit reste : arrondi par caisse dans le grand livre, par mois dans la déclaration (quelques millimes d'écart possibles). |
| **I2** | Pas de stock en comptabilité | **Corrigé en partie** | Écriture mensuelle de variation de stock 37 / 6037 (`GeneralLedger.php:172-183`). **Mais** le stock de départ crée un faux bénéfice le premier mois (voir N4), et le stock est valorisé HT même au forfait. |
| **I3** | TVA des dépenses déduite sans facture | **Corrigé en partie** | Pour les dépenses : TVA déduite seulement avec la photo de la facture et le matricule du fournisseur (`Expense.php:211-220`), sinon comptée dans la charge. **Mais** rien de tel pour les factures d'achat scannées, qui sont la plus grosse partie de la TVA déductible (voir N3). Les anciennes dépenses gardent leur TVA sans preuve (`Expense.php:74-75`) : à faire revoir par le comptable. |
| **I4** | Pas de TCL | **Corrigé** (règle à vérifier) | 0,2 % des ventes TTC au régime réel, en charge et en dette (`GeneralLedger.php:185-193`, `TaxObligations.php:81-93`), avec bouton « J'ai payé » (`StatePayments.php:193`). Le minimum et le plafond de la TCL ne sont pas gérés (à vérifier, Code de la fiscalité locale). |
| **I5** | Acomptes, minimum d'impôt, impôt annuel | **Corrigé en partie** | Acomptes provisionnels (3 × 30 % de l'impôt de l'an passé, `TaxObligations.php:96-108`), compte 434, déclaration annuelle dans le calendrier. **Pas de minimum d'impôt**, et les acomptes s'affichent aussi au forfait (voir N8). |
| **I6** | Numéros de compte à revoir | **Pas corrigé** | Toujours 436 pour TFP et FOPROLOS à côté de 43661 et 43662 pour la TVA (`GeneralLedger.php:34-37`), « Impôts et taxes » en « 66 », qui sert maintenant aussi à la TCL (`GeneralLedger.php:47`, `:190`, `CafeOnboarding.php:34`), « Autres charges » en 658 (`CafeOnboarding.php:37`), et n'importe quel numéro accepté pour une catégorie (`AccountingController.php:48` et `:65`). |
| **I7** | Partenaires payés au mois mis en caisse | **Pas corrigé** | Le montant facturé au partenaire n'entre pas dans le tiroir (`PartnerUse.php:97-100`), mais l'écriture de vente met en caisse 531 tout ce qui n'est ni carte ni crédit (`GeneralLedger.php:110-113`). D'après le code. |
| **I8** | Certificat qui affirme un versement non vérifié | **Corrigé en partie** | Le nouveau certificat (loyer, honoraires) ne dit « reversé au Trésor » que si un paiement « impôts retenus » existe après (`AccountingController.php:361-362`, modèle `templates/accounting/withholding_certificate.html.twig:52`). Le contrôle est faible : n'importe quel paiement, même petit, suffit. Le certificat de **paie** dit toujours « reversé au Trésor » sans contrôle (`templates/payroll/withholding_certificate.html.twig:57`). |
| **I9** | Carte bancaire et écarts de caisse | **Pas corrigé** | La carte va en banque le jour même, au brut, sans commission (`GeneralLedger.php:114`). L'écart de caisse n'est pas comptabilisé. Pas de pointage du relevé. |
| **A1** | Pas d'exercice comptable | Pas corrigé | Tout le passé va en 110 (`GeneralLedger.php:435`). |
| **A2** | Emprunt : compte 16 à l'actif | Pas corrigé | `CafeOnboarding.php:36`. |
| **A3** | Immobilisations et amortissements | Pas corrigé | |
| **A4** | Avoirs et facture à plusieurs taux | Pas corrigé | Montants négatifs refusés (`InvoiceValidator.php:96`). |
| **A5** | Taux de TVA libre | **Corrigé** | 0, 7, 13 ou 19 % seulement (`CatalogController.php:251-257`, `Cafe.php:84`). Taux à vérifier selon la loi de finances. |
| **A6** | Tolérance de 0,5 % sur les factures | Pas corrigé | `DocumentChecker.php:136`. |
| **A7** | Numéros d'écriture qui changent | Pas corrigé | `GeneralLedger.php:262-264`. |
| **A8** | Dépense saisie en HT | Pas corrigé | Le champ est toujours « Montant HT » (`expenses_screen.dart:521`). |
| **A9** | Dépense sans fournisseur | **Corrigé en partie** | Nom et matricule du fournisseur sur la dépense (`Expense.php:59-64`). Pas de relevé par fournisseur ni de lettrage. |
| **A10** | Personne physique ou société | **Corrigé** | Réglage « Vous êtes » (`AccountController.php:231-237`), utilisé pour les dates (`TaxObligations.php:153-161`). Facultatif. |

**Bilan :** sur 23 points, 4 corrigés, 11 corrigés en partie ou en grande partie, 8 pas corrigés.

```mermaid
pie title État des 23 points du premier rapport
    "Corrigés" : 4
    "Corrigés en partie" : 11
    "Pas corrigés" : 8
```

---

## 3. Nouveaux problèmes trouvés

### Critiques : risque de chiffres faux ou de redressement

**N1. Le taux de TVA d'une vente n'est pas gardé avec la vente.**
- **Ce qui se passe.** La TVA d'une caisse est calculée à chaque affichage avec le taux **actuel** de l'article (`AccountingReport.php:90`). Si le gérant change le taux d'un article, ou clique « Oui, à tous » quand il choisit le taux des ventes (`AccountController.php:252-254`, `vat_return_screen.dart:69-72`), la TVA de **tous les mois passés** change. La déclaration d'un mois déclaré garde ses chiffres (`VatReturn.php:40-43`), mais le grand livre de ce même mois (comptes 706 et 43661) change. Le crédit de TVA des mois pas encore déclarés aussi. D'après le code.
- **Pourquoi c'est grave.** La comptabilité doit rester identique à ce qui a été déclaré (loi 96-112). Le comptable verrait une TVA différente entre la déclaration et le grand livre.
- **Correction.** Garder le taux de TVA sur chaque ligne de vente au moment où la caisse est validée, et ne plus jamais le relire sur l'article. Le changement de taux ne vaut que pour les ventes à venir.

**N2. La retenue de 1 % sur les factures d'au moins 1 000 DT TTC n'est jamais enregistrée.**
- **Ce qui se passe.** L'écran dit : « retenez 1 % en payant le fournisseur, et remettez-lui un certificat » (`tax_calendar_screen.dart:178`). Mais le paiement d'une facture sort toujours le TTC entier de la caisse ou de la banque, sans ligne au 432 (`GeneralLedger.php:138-141`). Il n'y a ni champ « retenue » sur la facture, ni certificat pour ce fournisseur. Si le gérant suit le conseil et paie 99 %, la comptabilité montre une dette de 1 % envers le fournisseur et aucune dette envers l'État. De plus, la liste prend la date de la facture (`TaxObligations.php:53`), alors que la retenue est due le mois du **paiement**.
- **Pourquoi c'est grave.** La retenue non déclarée reste due par le café, avec pénalités (Code de l'IRPP et de l'IS, article 52 ; taux de 1 % et seuil de 1 000 DT TTC à vérifier selon la loi de finances, ainsi que les exceptions).
- **Correction.** Même traitement que pour le loyer : retenue proposée au paiement de la facture, paiement au net, 432 au crédit, certificat, liste faite sur la date de paiement.

**N3. La TVA des factures d'achat scannées est déduite sans matricule du fournisseur.**
- **Ce qui se passe.** La règle « photo + matricule » ne vaut que pour les dépenses saisies à la main. Pour les factures scannées, la TVA est toujours déduite (`VatReturn.php:120`, `AccountingReport.php:188`, `GeneralLedger.php:135`), même si le fournisseur n'a pas de matricule (`Supplier.php:26`, facultatif). Aucun contrôle dans `InvoiceValidator.php`.
- **Pourquoi c'est grave.** C'est la plus grosse partie de la TVA déductible d'un café. Une facture sans le matricule du fournisseur peut être refusée en contrôle (Code de la TVA, articles 9 et 18).
- **Correction.** À la validation d'une facture avec TVA, exiger le matricule du fournisseur. Sans lui, mettre la TVA dans le coût, comme pour les dépenses, et l'afficher dans l'alerte « TVA non déduite ».

### Importants : erreurs de chiffres ou trous dans le verrouillage

**N4. Le stock de départ crée un faux bénéfice le premier mois.**
- **Ce qui se passe.** La valeur du stock est reconstituée à partir des mouvements (`GeneralLedger.php:68-78`). Le stock compté au premier inventaire entre comme un mouvement « inventaire » positif (`StockLedger.php:55-73`), sans facture d'achat. La variation du premier mois passe donc toute cette valeur au crédit du 6037 (`GeneralLedger.php:177-181`) : les charges baissent et le bénéfice monte d'autant, alors que ces marchandises ont été achetées avant. D'après le code.
- **Correction.** Le stock existant au début du suivi doit aller dans les soldes de départ (37 contre 101 ou 110), comme la trésorerie de départ (`GeneralLedger.php:412-423`), et pas dans la variation du mois. Au forfait, valoriser le stock TTC, car les achats sont comptés TTC (aujourd'hui le stock est HT, `StockLedger.php:27`).

**N5. Les charges récurrentes peuvent se créer dans un mois déjà déclaré.**
- **Ce qui se passe.** Une charge récurrente peut commencer à une date passée (`AccountingController.php:252`). Le générateur crée alors les charges de chaque mois, sans vérifier le verrouillage (`RecurringExpenseGenerator.php:36-41`). Il se lance à chaque ouverture de la comptabilité (`AccountingController.php:82`, `:453`). Un mois déclaré peut donc recevoir un loyer de plus, avec sa retenue.
- **Correction.** Ne jamais générer dans un mois déclaré : créer la charge à la date du jour (régularisation), avec un message.

**N6. La date de paiement n'est pas verrouillée, alors que la retenue en dépend.**
- **Ce qui se passe.** Le paiement d'une vieille charge reste libre (`AccountingController.php:130`, `PaymentInput.php:28`), avec une date de paiement choisie, même dans un mois déclaré. Or la retenue est rattachée au mois de paiement (`TaxObligations.php:36`). On peut aussi « dé-payer » une charge (`PaymentInput.php:18-20`) et faire disparaître une retenue déjà déclarée. Le mois déclaré ne garde que la TVA (`DeclaredMonth.php:226-237`), pas les retenues ni la TCL.
- **Correction.** Refuser une date de paiement dans un mois déclaré, refuser de dé-payer une charge payée dans un mois déclaré, et garder dans le mois déclaré les montants de retenues et de TCL déposés.

**N7. Calendrier et écrans fiscaux pas adaptés au forfait.**
- **Ce qui se passe.** Le calendrier affiche, même au forfait, la déclaration mensuelle « TVA, retenues, TCL… » et les trois acomptes provisionnels (`TaxObligations.php:117-143`, aucun test du régime). Au forfait, il n'y a pas de TVA mensuelle (l'appli le dit elle-même, `VatReturn.php:30-35`) et, en principe, pas d'acomptes provisionnels. À vérifier avec le comptable, en particulier pour les retenues sur salaires d'un forfaitaire qui a des employés.
- **Correction.** Construire le calendrier selon le régime : au forfait, l'impôt forfaitaire annuel, la CNSS et les retenues sur salaires s'il y a des employés.

**N8. Le certificat de retenue est incomplet.**
- **Ce qui se passe.** Le matricule du bénéficiaire reste en pointillés (`templates/accounting/withholding_certificate.html.twig:39`), alors que la dépense connaît souvent le matricule du fournisseur (`Expense.php:63-64`). Le test « reversé au Trésor » accepte n'importe quel paiement « impôts retenus », même d'un montant plus petit, même s'il couvrait seulement les salaires (`AccountingController.php:361-362`). L'administration fixe un modèle de certificat : celui de Mhasbi n'en est pas la copie (à vérifier).
- **Correction.** Reprendre le nom et le matricule du fournisseur. Dire « reversé » seulement si le 432 du mois est soldé. Faire vérifier le modèle par le comptable.

**N9. Taux de retenue par défaut à revoir pour les honoraires.**
- **Ce qui se passe.** Les honoraires ont 10 % par défaut (`CafeOnboarding.php:62-64`). En principe, le taux est plus bas (3 % selon les dernières règles connues) quand le bénéficiaire est au régime réel, ce qui est le cas d'un expert-comptable ou d'un avocat. Taux **à vérifier** selon la loi de finances. La retenue est calculée sur le TTC (`Expense.php:242`) : c'est en principe la règle, **à vérifier**.
- **Correction.** Demander à chaque paiement d'honoraires si le bénéficiaire est au régime réel, et proposer le taux en fonction. Faire valider les taux par le comptable.

### À améliorer

- **N10.** Le message de la page comptable est faux depuis l'ajout du stock : il dit que les marchandises comptent « le jour de la facture » (`accounting_screen.dart:234`). Avec la variation de stock, les deux résultats devraient presque se rejoindre. Mettre le texte à jour.
- **N11.** Pour un mois déclaré, le « à payer » affiché est recalculé (`VatReturn.php:44`) au lieu de reprendre le montant déposé (`DeclaredMonth::getToPay()`). Les deux sont présents dans la réponse : il faut afficher celui qui a été déposé.
- **N12.** La page de TVA affiche toujours les deux dates limites (`VatReturn.php:64-67`), alors que le calendrier connaît maintenant la forme de l'exploitant (`TaxObligations.php:157-161`). Utiliser la même règle.
- **N13.** La TCL du mois en cours est passée avec une date dans le futur (fin du mois, `GeneralLedger.php:190`), alors que l'imputation de la TVA attend la fin du mois (`GeneralLedger.php:255`). Faire pareil pour la TCL.
- **N14.** Le compte « 66 » est un numéro de classe. Il sert maintenant à la TCL (`GeneralLedger.php:47`) : proposer un compte de détail validé par le comptable.
- **N15.** Les charges récurrentes avec TVA (loyer avec TVA, par exemple) perdent leur TVA déductible chaque mois tant qu'on n'ajoute pas la photo et le matricule (`Expense.php:91-106`, le matricule n'est pas repris du modèle). Reprendre le fournisseur du modèle et rappeler d'ajouter la facture du mois.
- **N16.** Le bouton « J'ai déclaré ce mois » ne s'annule pas. C'est bien pour la traçabilité, mais il faut une sortie en cas d'erreur de clic (par exemple « déclaration rectificative », avec une trace).

```mermaid
xychart-beta
    title "Nouveaux problèmes par gravité"
    x-axis ["Critiques", "Importants", "À améliorer"]
    y-axis "Nombre" 0 --> 8
    bar [3, 6, 7]
```

---

## 4. Ce qui reste à faire, par ordre de priorité

### Tout de suite : TVA juste et déclarations stables

| N° | Action | Fichiers | Gain pour le gérant |
|---|---|---|---|
| 1 | Garder le taux de TVA sur chaque ligne de vente validée (N1). | `AccountingReport.php:90`, `AccountController.php:252` | Sa comptabilité reste identique à ce qu'il a déclaré. |
| 2 | Exiger le matricule du fournisseur pour déduire la TVA d'une facture scannée (N3). | `VatReturn.php:120`, `GeneralLedger.php:135`, `InvoiceValidator.php` | La TVA déduite tient en contrôle. |
| 3 | Retenue de 1 % réellement enregistrée au paiement des factures d'au moins 1 000 DT TTC, avec certificat, au mois du paiement (N2). | `GeneralLedger.php:138-141`, `TaxObligations.php:49-67` | Il ne paie pas lui-même une retenue oubliée. |
| 4 | Fermer les portes du verrouillage : charges récurrentes, dates de paiement, retenues et TCL gardées dans le mois déclaré (N5, N6). | `RecurringExpenseGenerator.php:36-41`, `PaymentInput.php`, `DeclaredMonth.php` | Un mois déclaré ne bouge vraiment plus. |
| 5 | Régime fiscal et taux des ventes obligatoires avant la première caisse ; blocage au réel si un article est à 0 % sans confirmation (fin de C1, C2). | `Cafe.php:34`, `ClosureValidator.php` | Il ne déclare plus 0 DT de TVA par oubli. |

### Ce mois-ci : des chiffres cohérents partout

| N° | Action | Gain pour le gérant |
|---|---|---|
| 6 | Stock de départ en solde d'ouverture, pas en bénéfice du premier mois (N4). | Un premier mois juste. |
| 7 | Forfait respecté aussi dans les États du mois, le Bilan du mois et l'export `tva.csv` (fin de C2). | Les mêmes chiffres partout. |
| 8 | Partenaires payés au mois en compte client 411 (I7). | Il sait qui lui doit combien, et sa caisse est juste. |
| 9 | Calendrier selon le régime ; minimum d'impôt (N7, I5). | Pas de fausse échéance, pas d'oubli. |
| 10 | Certificats : matricule du bénéficiaire, « reversé » seulement si c'est vrai, y compris pour la paie (N8, I8). | Il ne signe pas une attestation fausse. |

### Plus tard : une comptabilité complète

| N° | Action | Gain pour le gérant |
|---|---|---|
| 11 | Plan de comptes validé par un expert-comptable et contrôle des numéros (I6, N14). | Moins de reclassements, donc des honoraires plus bas. |
| 12 | Carte bancaire par compte d'attente avec commission, écart de caisse comptabilisé, pointage du relevé (I9). | Sa banque dans Mhasbi correspond à son relevé. |
| 13 | Écritures figées avec un numéro définitif (A7, reste de C3). | Le comptable retrouve les mêmes écritures d'un envoi à l'autre. |
| 14 | Exercice, clôture annuelle, immobilisations, emprunts, avoirs (A1 à A4). | Des états de fin d'année presque prêts. |
| 15 | Saisie des dépenses en TTC (A8), tolérance fixe des factures (A6). | Moins d'erreurs de saisie. |
| 16 | Facture de vente conforme et facture électronique (règles 2025-2026 à vérifier). | Il peut servir les entreprises et rester en règle. |

---

## 5. Ce qu'un vrai expert-comptable doit toujours valider

Mhasbi prépare les chiffres. Il ne peut pas prendre seul les décisions suivantes.

1. **Le régime fiscal et la forme juridique** : forfait ou réel, personne physique ou société. Les conditions du forfait ont changé avec les lois de finances récentes (à vérifier).
2. **Le taux de TVA de chaque produit**, selon la catégorie de l'établissement et la nature du produit.
3. **Les taux et les règles des retenues à la source** : loyers, honoraires (3 % ou 10 % selon le cas), achats d'au moins 1 000 DT TTC, base TTC ou HT, exceptions. À revoir à chaque loi de finances.
4. **La TCL** : taux, base, minimum, plafond, et le cas du forfait (Code de la fiscalité locale, à vérifier).
5. **Les acomptes provisionnels et le minimum d'impôt** : montant de l'impôt de l'an passé, dates, imputation des retenues subies.
6. **Le plan de comptes**, en particulier les comptes de TVA, de TFP et FOPROLOS, de TCL, de stock (37 ou 31 pour les matières de cuisine) et de variation (6037 ou 6031).
7. **Les écritures de fin d'année** : inventaire réel, valeur du stock, amortissements, provisions, impôt sur le résultat, affectation du résultat.
8. **Les anciennes dépenses dont la TVA est encore déduite sans preuve** (dépenses saisies avant la nouvelle règle).
9. **Les déclarations officielles et les certificats.** Mhasbi ne dépose rien et ne reproduit pas les formulaires officiels. Le dépôt se fait sur les portails de l'administration fiscale et de la CNSS.
10. **Les dates du calendrier fiscal**, à reprendre chaque année dans le calendrier officiel (déclaration mensuelle, CNSS, acomptes, déclaration d'employeur, déclaration annuelle, dépôt des états financiers).
11. **La caisse fiscale.** Le ticket Mhasbi n'est pas un ticket fiscal. L'obligation de caisse enregistreuse homologuée, si elle concerne le café, reste à vérifier (décret 2019-1126 et textes suivants).
12. **La conservation des pièces** pendant 10 ans (à vérifier) : photos de factures, certificats, déclarations.
