# Homologation de Mhasbi comme caisse enregistreuse (NACEF)

Note du 19 décembre 2026, mise à jour le 25 décembre 2026 (contenu du décret, journal de caisse et clôture Z). Elle sert à préparer la voie B du ticket fiscalisé de la commande express : faire homologuer Mhasbi.

Les exigences techniques détaillées ne sont pas publiques. Elles se trouvent dans le cahier des charges qu'on télécharge depuis l'espace fournisseur, après inscription. Cette note distingue donc ce qui est confirmé par la presse et l'administration, ce que disent seulement des éditeurs, et ce qui reste à vérifier.

## En bref

- Le système officiel s'appelle **NACEF** (système national des caisses enregistreuses fiscales). Il est géré par le ministère des Finances.
- Un éditeur de logiciel de caisse **s'inscrit** sur la plateforme d'homologation (homologation.nacef.tn). Il y **télécharge** le cahier des charges et le manuel des procédures, **passe les tests d'intégration** avec le système central, puis **dépose la demande d'accréditation**. Ensuite seulement, il peut vendre sa caisse.
- Les fournisseurs agréés figurent sur une liste publiée sur jibaya.tn. Seuls ces fournisseurs peuvent équiper les établissements concernés.
- Contact de l'administration : Centre d'information fiscale à distance, **81 100 400**.

## Cadre juridique (confirmé par la presse)

| Texte | Contenu |
| --- | --- |
| Décret gouvernemental n° 2019-1126 du 26 novembre 2019 | Modalités pratiques d'adoption de l'appareil d'enregistrement des opérations pour la consommation sur place |
| Arrêté du ministre des Finances du 14 octobre 2025 (JORT n° 125) | Établissements concernés et calendrier |
| Communiqué de la DGI du 8 avril 2026 | Rappel : mettre à niveau les caisses existantes ou en acheter de conformes |

Calendrier :

| Date | Qui |
| --- | --- |
| 1er novembre 2025 | Sociétés : restaurants touristiques classés, cafés de 2e et 3e catégorie, salons de thé |
| 1er juillet 2026 | Autres sociétés de consommation sur place |
| 1er juillet 2027 | Personnes physiques au régime réel |
| 1er juillet 2028 | Autres personnes physiques |

Le critère est la consommation sur place, quelle que soit la taille de l'établissement. Les cafés clients de Mhasbi sont donc presque tous concernés, ou le seront.

## Ce que fait une caisse homologuée (d'après la presse et les éditeurs, à confirmer dans le cahier des charges)

- **Tout enregistrer** : ventes, remboursements, tickets proforma.
- **Transmettre au système central** : les données partent vers la plateforme du ministère (centre informatique du ministère des Finances), en temps réel ou presque.
- **Interdire la modification et la suppression** d'une vente enregistrée, avec une trace de chaque opération et des alertes en cas de fraude supposée.
- **Signer chaque transaction** et imprimer un **QR code réglementaire** sur le ticket. Un éditeur décrit un identifiant fiscal propre au contribuable et une réserve d'identifiants pour les QR codes de secours (sans réseau).
- **Rapport de clôture journalière** et **mentions légales** sur le ticket.

Attention : selon un article spécialisé, l'« approbation » mise en avant par certains éditeurs porte parfois seulement sur la **signature électronique** (délivrée par l'ANCE / TunTrust), pas sur la caisse elle-même. L'homologation NACEF est une démarche à part.

## Ce que demande le décret n° 2019-1126

Résumé fait à partir du texte publié par jibaya.tn, lu par un outil automatique : à relire sur le texte officiel avant de s'y fier. Le cahier des charges technique, lui, n'a été trouvé nulle part en accès public.

| Article | Demande |
| --- | --- |
| 4 | Communication permanente avec la plateforme ; aucune modification ni suppression d'une opération ; rien ne change entre la saisie et l'impression du ticket ; traces du logiciel et du système ; alertes en cas de mauvais usage |
| 5 | Opérations prévues : achat, remboursement, formation |
| 6 | Rapport électronique de clôture chaque jour, avec les recettes et les ventes |
| 7 | Ticket : numéro, identifiant du module fiscal, date, raison sociale, nom commercial, matricule fiscal, type d'opération, type de ticket (normal, copie avec un autre numéro, pro forma), articles avec quantités et prix hors taxe, total, taxes et taux, moyen de paiement, montant reçu et rendu, QR code |
| 8 à 12 | Fournisseurs accrédités seulement ; certificat électronique par caisse ; caisse déclarée au ministère avant usage ; un identifiant par agent |

## Ce que Mhasbi a maintenant

| Demande | Dans Mhasbi |
| --- | --- |
| Numéro de ticket qui se suit sans trou | Oui, comptoir et tables |
| Aucune opération modifiée ni effacée | Oui : journal de caisse où chaque ligne porte l'empreinte de la précédente. La base refuse de modifier ou d'effacer une ligne ; « Vérifier le journal » contrôle toute la chaîne |
| Correction seulement par une opération visible | Oui : un ticket faux s'annule avec un motif. Après la clôture Z, son paiement ne change plus. Une journée faite de tickets ne se rouvre plus |
| Rapport de clôture | Oui : clôture Z numérotée (ventes, annulations, paiements, TVA par taux, vendeurs, total depuis le début), imprimable en 80 mm |
| Mentions du ticket | En partie : établissement, matricule fiscal, date, type d'opération, articles, total hors taxe, TVA par taux, paiement, reçu et rendu |
| Export | Oui, le journal en CSV |

Une « remise à zéro » des données par le propriétaire reste possible : elle laisse une ligne dans le journal.

**Les tickets et les clôtures Z portent la mention « non fiscal » tant que Mhasbi n'est pas homologué.**

## Ce qui manque encore

1. **Signature de chaque ticket** avec un certificat, et le **QR code réglementaire**.
2. **Connexion au système central NACEF** : envoi des ventes, reprise après une coupure, mode de secours sans réseau.
3. **Identifiant du module fiscal** et déclaration de chaque caisse au ministère.
4. **Tickets copie et pro forma** avec leur propre numérotation, **mode formation**, prix hors taxe par article.
5. **Format exact** du rapport Z et du ticket : à reprendre du cahier des charges.
6. **La société éditrice** dépose la demande. Il faut donc une structure juridique pour Mhasbi, et sans doute un certificat de signature au nom de cette société.

## Prochaines étapes

1. **Inscrire la société Mhasbi** sur homologation.nacef.tn. C'est à faire par le représentant de la société : Claude ne peut pas créer ce compte.
2. **Télécharger le cahier des charges et le manuel des procédures**, puis me les donner (fichiers PDF dans le dépôt ou dans la conversation). Je les compare alors point par point à Mhasbi et je chiffre le travail.
3. **Appeler le 81 100 400** pour poser les questions ci-dessous.
4. En parallèle, demander à un fournisseur déjà agréé s'il propose une **interface (API)** pour la voie A. C'est la solution de repli si l'homologation est trop lourde.

## Questions pour l'administration

- Un logiciel en ligne (sur serveur, utilisé depuis un téléphone ou une tablette) peut-il être homologué, ou faut-il un appareil physique ?
- Faut-il un boîtier ou un élément de sécurité matériel, ou une signature logicielle suffit-elle ?
- Quel certificat de signature exige le système, et auprès de qui (ANCE / TunTrust) ?
- Quels sont les délais et les frais d'accréditation ?
- Une commande passée par le client depuis sa table doit-elle donner un ticket fiscal à la validation, ou au moment du paiement ?

## Sources

- [La Presse : le système numérique pour les caisses enregistreuses mis en place](https://lapresse.tn/2025/10/17/tunisie-un-systeme-numerique-pour-les-caisses-enregistreuses-mis-en-place/)
- [WMC : plateforme pour les fournisseurs et tests d'intégration](https://www.webmanagercenter.com/2025/10/17/553889/caisse-enregistreuse-la-tunisie-met-en-place-une-plateforme-pour-les-fournisseurs-et-tests-dintegration)
- [Webdo : lancement du système d'homologation](https://www.webdo.tn/fr/actualite/national/tunisie-fiscalite-lancement-du-systeme-dhomologation-des-caisses-enregistreuses/385862/)
- [Jibaya : avis aux éditeurs de logiciels de caisse et fournisseurs](https://jibaya.tn/blog/avis-pour-les-personnes-et-les-societes-editrices-de-logiciels-de-caisses-ainsi-que-les-fournisseurs-de-caisses-enregistreuses/)
- [Jibaya : NACEF, le système national de caisses enregistreuses fiscales](https://jibaya.tn/blog/nacef-le-systeme-national-de-caisses-enregistreuses-fiscales-2/)
- [Managers : détails de l'obligation à partir de novembre 2025](https://managers.tn/2025/10/16/a-partir-de-novembre-2025-restaurants-cafes-et-salons-de-the-devront-utiliser-des-appareils-denregistrement-des-operations-details/)
- [Kapitalis : généralisation au 1er juillet 2028](https://kapitalis.com/tunisie/2025/10/16/tunisie-les-caisses-enregistreuses-seront-generalisees-le-1er-juillet-2028/)
- [Business News : rappel de la DGI, avril 2026](https://businessnews.com.tn/2026/04/08/caisses-enregistreuses-les-restaurants-et-les-cafes-rappeles-a-lordre/1395686/)
- [Ecotous : fonctionnement du module de caisse](https://ecotous.tn/cafes-restaurants-salons-de-the-la-tunisie-passe-aux-caisses-enregistreuses/)
- [Aisysnext : ce que la loi exige vraiment (signature ANCE / TunTrust)](https://aisysnext.com/en/tunisia-sme-guides/approved-erp-tunisia-legal-requirements/)
- [Megasoft : logiciel de caisse homologué NACEF (source commerciale)](https://www.megasofterp.com/logiclel-caisse-homologue-nacef-tunisie/)

Les pages officielles (homologation.nacef.tn, jibaya.tn) n'ont pas pu être lues directement pour cette note : leur contenu est repris de la presse et des résultats de recherche.
