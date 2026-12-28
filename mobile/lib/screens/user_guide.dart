import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/trend.dart';
import '../ui/pastrami.dart';
import '../ui/widgets.dart';
import 'home_shell.dart';

/// Le compte vient d'être créé : la présentation s'ouvre une fois, à l'arrivée sur l'accueil.
/// Gardé sur l'appareil jusqu'à la fin de la présentation, même si la page est rechargée.
Future<void> showWelcomeGuideOnce(BuildContext context) async {
  final session = SessionScope.of(context);
  final storage = session.api.storage;
  if (session.me == null || await storage.read(Session.welcomeKey) != session.me!.email) return;
  if (!context.mounted) return;
  await showWelcomeGuide(context);
  await storage.write(Session.welcomeKey, null);
}

/// La présentation : l'essentiel de Mhasbi en six étapes, qu'on peut passer.
Future<void> showWelcomeGuide(BuildContext context) async {
  // La boule de Pastrami reste au-dessus de tout : elle se cache pendant la présentation
  PastramiDock.quiet.value = true;
  final bool? full;
  try {
    full = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => const _WelcomeGuide());
  } finally {
    PastramiDock.quiet.value = false;
  }
  if ((full ?? false) && context.mounted) HomeShell.open(context, 'guide');
}

typedef _WelcomeStep = ({IconData icon, String title, List<String> lines, Widget? picture});

List<_WelcomeStep> _welcomeSteps(Me me) => [
  (
    icon: Symbols.waving_hand_rounded,
    title: tr('Bienvenue sur Mhasbi'),
    lines: [
      tr('{0} est prêt. Voici l\'essentiel, en une minute.', [me.cafe]),
      tr('Ventes, stock, équipe et argent se suivent au même endroit.'),
      tr('Prix, équipe et réglages se changent à tout moment.'),
    ],
    picture: null,
  ),
  (
    icon: Symbols.explore_rounded,
    title: tr('Se repérer'),
    lines: [
      tr('Un seul menu : à gauche sur ordinateur, en bas sur téléphone. Touchez les trois traits en haut pour voir toutes les pages.'),
      me.shows('reservations')
          ? tr('Six sections : Service pour le quotidien, puis les ressources humaines, la comptabilité, les analyses, les réservations et la configuration.')
          : tr('Cinq sections : Service pour le quotidien, puis les ressources humaines, la comptabilité, les analyses et la configuration.'),
      tr('Vous cherchez une page ? Tapez son nom dans « Rechercher ».'),
    ],
    picture: const _ScreenSketch(),
  ),
  (
    icon: Symbols.restaurant_menu_rounded,
    title: tr('Préparez votre établissement'),
    lines: [
      // Boutiques et autres activités partent d'une liste vide
      const ['shop', 'other'].contains(me.businessType) ? tr('Ajoutez ce que vous vendez, avec son prix et son stock.') : tr('Des articles de départ sont déjà créés, à 0 DT : mettez vos vrais prix.'),
      me.tablesExist ? tr('Dans les réglages, choisissez comment vous vendez : comptage, tables ou caisse.') : tr('Dans les réglages, choisissez comment vous vendez : comptage ou caisse.'),
      tr('Créez un accès pour votre gérant et pour vos employés.'),
    ],
    picture: null,
  ),
  (
    icon: Symbols.receipt_long_rounded,
    title: tr('Recevez vos achats'),
    lines: [
      tr('Touchez « Facture fournisseur » et prenez-la en photo, ou ajoutez le PDF.'),
      me.autoReading ? tr('Mhasbi lit la facture. Relisez les lignes et corrigez si besoin.') : tr('Saisissez les lignes de la facture.'),
      tr('Une fois la facture validée, les achats entrent en stock.'),
    ],
    picture: null,
  ),
  (
    icon: Symbols.bedtime_rounded,
    title: tr('Le soir, finissez la journée'),
    lines: [
      tr('Touchez « Clôture de la journée » et suivez les étapes.'),
      tr('Vous enregistrez les ventes, puis l\'argent de la caisse.'),
      tr('Le résumé montre les ventes, les sorties d\'argent et ce qu\'il reste.'),
    ],
    picture: null,
  ),
  (
    icon: Symbols.help_rounded,
    title: tr('Aide'),
    lines: [
      tr('Touchez la boule jaune en haut de la page et posez votre question à Pastrami.'),
      tr('Sur l\'accueil, la liste « Pour bien démarrer » vous dit quoi faire en premier.'),
      tr('Le guide d\'utilisation explique chaque page. Il est toujours dans la configuration.'),
    ],
    picture: const PastramiFace(size: 72, still: true),
  ),
];

class _WelcomeGuide extends StatefulWidget {
  const _WelcomeGuide();

  @override
  State<_WelcomeGuide> createState() => _WelcomeGuideState();
}

class _WelcomeGuideState extends State<_WelcomeGuide> {
  int _step = 0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    final steps = _welcomeSteps(SessionScope.of(context).me!);
    final step = steps[_step];
    final last = _step == steps.length - 1;

    final header = Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 200),
      padding: const EdgeInsets.fromLTRB(Space.l, Space.xl, Space.l, 0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          step.picture ?? Icon(step.icon, size: 48, color: p.primary),
          const SizedBox(height: Space.m),
          Semantics(
            header: true,
            child: Text(step.title, textAlign: TextAlign.center, style: TypeScale.h1.copyWith(fontSize: 26, height: 1.3)),
          ),
        ],
      ),
    );

    final lines = Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.l, Space.l, Space.xs),
      child: Column(
        children: [
          for (final line in step.lines)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.m),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Symbols.check_circle_rounded, size: 22, color: p.success),
                  const SizedBox(width: Space.s),
                  Expanded(child: Text(line, style: TypeScale.body)),
                ],
              ),
            ),
          if (last)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(onPressed: () => Navigator.pop(context, true), icon: const Icon(Symbols.menu_book_rounded, size: 18), label: Text(tr('Ouvrir le guide d\'utilisation'))),
            ),
        ],
      ),
    );

    final footer = Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.m),
      child: Row(
        children: [
          _step == 0 ? TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Passer'))) : TextButton(onPressed: () => setState(() => _step--), child: Text(tr('Retour'))),
          Expanded(
            child: Semantics(
              label: tr('Étape {0} sur {1}', [_step + 1, steps.length]),
              child: Wrap(
                alignment: WrapAlignment.center,
                runSpacing: 4,
                children: [
                  for (var i = 0; i < steps.length; i++)
                    AnimatedContainer(
                      duration: Motion.of(context, Motion.open),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == _step ? 18 : 7,
                      height: 7,
                      decoration: BoxDecoration(color: i == _step ? p.primary : p.borderStrong, borderRadius: BorderRadius.circular(4)),
                    ),
                ],
              ),
            ),
          ),
          FilledButton(onPressed: () => last ? Navigator.pop(context) : setState(() => _step++), child: Text(last ? tr('Commencer') : tr('Suivant'))),
        ],
      ),
    );

    final body = Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(_step),
            child: Column(children: [header, lines]),
          ),
        ),
        footer,
      ],
    );
    if (phone) {
      return Dialog.fullscreen(
        backgroundColor: p.surface,
        child: SafeArea(child: body),
      );
    }
    return Dialog(
      backgroundColor: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.hero)),
      // Même hauteur à chaque étape : les boutons ne bougent pas
      child: SizedBox(width: 560, height: 540, child: body),
    );
  }
}

/// Petit dessin de l'écran : le menu et ses sections à côté de la page (en bas sur téléphone).
class _ScreenSketch extends StatelessWidget {
  const _ScreenSketch();

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    Widget bar(double width, {double height = 6, Color? color}) => Container(
      width: width,
      height: height,
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(color: color ?? p.border, borderRadius: BorderRadius.circular(3)),
    );
    final reservations = SessionScope.of(context).me!.shows('reservations');
    final icons = [
      for (final (i, icon) in const [
        Symbols.storefront_rounded,
        Symbols.diversity_3_rounded,
        Symbols.account_balance_rounded,
        Trend.board,
        Symbols.event_seat_rounded,
        Symbols.tune_rounded,
      ].indexed)
        if (reservations || icon != Symbols.event_seat_rounded)
          Padding(
            padding: const EdgeInsets.all(3),
            child: Icon(icon, size: 18, color: i == 0 ? p.primary : p.inkMuted),
          ),
    ];
    final page = Padding(
      padding: const EdgeInsets.all(Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bar(70, height: 9, color: p.primary),
          bar(110),
          const SizedBox(height: Space.xs),
          bar(90, height: 14, color: p.data),
          bar(120),
          bar(100),
        ],
      ),
    );
    return ExcludeSemantics(
      child: Container(
        width: 220,
        decoration: BoxDecoration(
          color: p.background,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: p.borderStrong),
        ),
        child: phone
            ? Column(
                children: [
                  page,
                  Divider(height: 1, color: p.border),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: icons.take(5).toList()),
                ],
              )
            : IntrinsicHeight(
                child: Row(
                  children: [
                    Column(children: icons),
                    VerticalDivider(width: 1, color: p.border),
                    Expanded(child: page),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Un chapitre : à quoi sert l'espace, puis ses pages (identifiant du menu → comment s'en servir).
typedef _Chapter = ({IconData icon, String title, String intro, Map<String, String> pages});

List<_Chapter> _chapters(Me me) => [
  (
    icon: Symbols.rocket_launch_rounded,
    title: tr('Pour commencer'),
    intro: tr('À faire une seule fois, dans cet ordre.'),
    pages: {
      'catalog': me.transformsProducts
          ? tr('Mettez le prix de chaque article. Dans sa recette, indiquez ce qu\'il consomme : le stock baisse à chaque vente.')
          : tr('Mettez le prix de chaque article et activez le suivi de son stock : il baisse à chaque vente.'),
      'settings': tr('Choisissez comment vous vendez, l\'heure de fin de journée et ce que le gérant peut voir.'),
      'accounts': tr('Créez un accès pour chaque personne. Un employé ne voit pas les chiffres de l\'établissement.'),
      'establishments': tr('Ajoutez un autre lieu à votre compte : même mot de passe, chiffres et équipe séparés.'),
      'tables': tr('Dessinez le plan de la salle, imprimez les QR codes, et laissez vos clients choisir leur table en réservant.'),
      'partners': tr('Créez un code de remise pour une entreprise, un club ou une école.'),
      'loyalty': tr('Choisissez au bout de combien de visites, ou de quel montant, un article est offert.'),
    },
  ),
  (
    icon: Symbols.today_rounded,
    title: tr('Chaque jour'),
    intro: tr('Le travail du matin au soir, dans l\'espace Service.'),
    pages: {
      'attendance': tr('Cochez qui est présent, en retard ou absent. La paie s\'en sert.'),
      'delivery': tr('Prenez la facture du fournisseur en photo. Après votre validation, les achats entrent en stock.'),
      'production': tr('Le matin, notez les pièces préparées. Le soir, notez les invendus.'),
      'cakes': tr('Notez le gâteau, la date de retrait et l\'acompte. Le rappel arrive la veille.'),
      'orders': tr('Les commandes des tables arrivent ici : validez, servez, encaissez.'),
      'kitchen': tr('Laissez cette page ouverte sur une tablette : les commandes à préparer s\'affichent seules.'),
      'till': tr('Touchez les articles, puis encaissez : espèces, carte, D17 ou crédit. Chaque vente a son ticket.'),
      'count': tr('Sans caisse : touchez les articles vendus, puis notez le fond de caisse et l\'argent compté.'),
      'closure': tr('Vous avez déjà une caisse ? Comptez les ventes, puis prenez en photo le ticket final : Mhasbi compare les deux.'),
      'handover': tr('Comptez les restants et la casse à la fin du service.'),
      'finish': tr('Le soir, suivez les étapes : ventes, argent de la caisse, résumé.'),
      'day': tr('Relisez les ventes, les dépenses et le résumé de la journée.'),
      'fiscal': tr('Faites la clôture Z chaque soir. Chaque vente et chaque annulation restent écrites.'),
      'lateness': tr('Voyez les retards et les heures supplémentaires de chacun sur le mois.'),
    },
  ),
  (
    icon: Symbols.inventory_2_rounded,
    title: tr('Achats et stock'),
    intro: tr('Suivre le stock et les commandes.'),
    pages: {
      'stock': tr('Regardez ce qu\'il reste, notez une perte et faites l\'inventaire.'),
      'purchase_order': tr('Voyez les produits à commander et préparez la commande du fournisseur.'),
      'suppliers': tr('Retrouvez vos fournisseurs et vos achats chez chacun.'),
      'leak': tr('Comparez ce qui est sorti du stock avec ce qui a été vendu.'),
    },
  ),
  (
    icon: Symbols.diversity_3_rounded,
    title: tr('Équipe et paie'),
    intro: tr('Tout est dans l\'espace des ressources humaines.'),
    pages: {
      'hr': tr('Touchez « Nouvelle embauche » pour ajouter un salarié, puis faites son contrat.'),
      'contracts': tr('Relisez ou réimprimez les contrats de l\'équipe.'),
      'team_hr': tr('Suivez les contrats et les congés de votre équipe, sans les salaires.'),
      'planning': tr('Préparez les horaires de la semaine.'),
      'staff_requests': tr('Acceptez ou refusez les congés, les avances et les autres demandes.'),
      'payroll': tr('À la fin de la période, calculez la paie, payez, puis clôturez.'),
      'payslips': tr('Retrouvez tous les bulletins, période par période.'),
      'declarations': tr('Préparez la CNSS du trimestre et les impôts retenus à verser.'),
      'payroll_rates': tr('Consultez les taux de paie et saisissez les nouveaux, avec leur date d\'effet.'),
    },
  ),
  (
    icon: Symbols.account_balance_rounded,
    title: tr('Argent et comptabilité'),
    intro: tr('Tout est dans l\'espace Comptabilité.'),
    pages: {
      'summary': tr('Voyez si le mois est gagnant ou perdant.'),
      'expenses': tr('Notez le loyer, les frais fixes et les achats payés.'),
      'treasury': tr('Entrez d\'abord vos soldes de départ. Vous suivez ensuite l\'argent et les paiements à venir.'),
      'bank_statement': tr('Comparez le relevé bancaire avec vos paiements et la commission sur les cartes.'),
      'documents': tr('Retrouvez vos factures et vos tickets, et ceux qui restent à vérifier.'),
      'vat': tr('Voyez la TVA à payer chaque mois.'),
      'taxes': tr('Suivez les retenues, les acomptes et les dates à ne pas manquer.'),
      'accounting': tr('Consultez le grand livre et le bilan, puis envoyez-les au comptable.'),
    },
  ),
  (
    icon: Trend.board,
    title: tr('Analyses'),
    intro: tr('Comprendre vos ventes pour décider.'),
    pages: {
      'analytics_report': tr('Comparez deux jours, deux semaines, deux mois ou deux années.'),
      'analytics_products': tr('Voyez quels produits montent ou baissent, mois par mois.'),
      'analytics_forecast': tr('Voyez l\'objectif de chaque jour, les quantités à préparer et ce qu\'il faut commander.'),
      'analytics_goals': tr('Suivez les ventes attendues aujourd\'hui, par personne.'),
      'analytics_types': tr('Voyez ce qui se vend plus en été ou en hiver.'),
      'analytics_team': tr('Regardez la marge, les ventes par heure et les ventes attendues.'),
      'analytics_servers': tr('Affectez les tables à vos serveurs, puis voyez le chiffre d\'affaires de chacun.'),
      'analytics_profit': tr('Voyez ce que chaque produit rapporte une fois son coût retiré.'),
      'analytics_matrix': tr('Repérez les articles à garder, à pousser ou à revoir.'),
      'analytics_calendar': tr('Préparez les fêtes et les saisons qui changent vos ventes.'),
      'analytics_decisions': tr('Confirmez ou refusez les propositions de Mhasbi.'),
      'analytics_table': tr('Retrouvez les ventes jour par jour et mois par mois.'),
    },
  ),
  (
    icon: Symbols.event_seat_rounded,
    title: tr('Réservations'),
    intro: tr('Le carnet et les demandes reçues en ligne.'),
    pages: {'reservations': tr('Notez une réservation, confirmez les demandes et voyez la salle à chaque heure.'), 'reservations_all': tr('Cherchez une réservation parmi toutes les demandes reçues.')},
  ),
  (icon: Symbols.tune_rounded, title: tr('Votre compte'), intro: tr('Votre formule et son paiement.'), pages: {'subscription': tr('Voyez ce que votre formule comprend et changez-la.')}),
];

/// Un cas pratique : la page à ouvrir, la question, puis la réponse.
typedef _Case = ({String id, String question, String answer});

/// Les questions du quotidien, selon l'activité et la façon de vendre.
List<_Case> _cases(Me me) => [
  if (!me.transformsProducts)
    (
      id: 'catalog',
      question: tr('Suivre le stock d\'un article'),
      answer: tr('Ouvrez l\'article, activez « Suivre le stock de cet article », puis indiquez la quantité et le prix d\'achat. À faire une fois par article.'),
    ),
  if (me.has('register')) ...[
    (id: 'cakes', question: tr('Encaisser un gâteau commandé'), answer: tr('L\'acompte entre en caisse avec un ticket. Au retrait, touchez « Encaisser » : le reste à payer est déjà calculé.')),
    (id: 'cakes', question: tr('Un client annule son gâteau'), answer: tr('Touchez « Annuler la commande », puis choisissez de garder ou de rendre l\'acompte.')),
  ],
  (id: 'orders', question: tr('Faire l\'addition'), answer: tr('Touchez la table sur le plan, puis « Addition ». Un seul paiement, des parts égales, ou chacun paie ses articles et peut partir avant les autres.')),
  if (me.has('partners'))
    (id: 'orders', question: tr('Appliquer une remise partenaire'), answer: tr('Le client saisit son code en commandant avec le QR code. La remise est déduite de l\'addition et du ticket.')),
  (id: 'orders', question: tr('Un client perd le réseau'), answer: tr('Il peut renvoyer sa commande : elle n\'arrive qu\'une fois. Il garde son suivi à l\'écran.')),
  if (me.has('express_order')) ...[
    (
      id: 'orders',
      question: tr('Prendre une commande à emporter'),
      answer: tr('Dans les commandes, touchez « À emporter ». Choisissez les articles, puis écrivez le client et son heure. Elle arrive en préparation comme les autres.'),
    ),
    (
      id: 'orders',
      question: tr('Suivre une livraison'),
      answer: tr('Touchez la livraison, puis « Donner au livreur ». À son retour, touchez son nom : ce qu\'il doit rapporter s\'encaisse d\'un coup.'),
    ),
  ],
  if (me.has('express_order'))
    (
      id: 'orders',
      question: tr('Servir les tables sans internet'),
      answer: tr('Continuez : commandes et additions sont gardées sur le téléphone et partent au retour d\'internet. Prévenez la préparation de vive voix, elle ne voit pas la commande avant.'),
    ),
  if (me.has('express_order')) (id: 'partners', question: tr('Partenaire facturé au mois'), answer: tr('Le client ne paie rien à table. La somme s\'ajoute à ce que le partenaire doit vous régler.')),
  if (me.loyalty != null)
    (
      id: 'loyalty',
      question: tr('Offrir un article à un client fidèle'),
      answer: tr('En encaissant, touchez « Fidélité » et écrivez son numéro. S\'il a droit à un cadeau, choisissez l\'article : il passe à 0 DT sur le ticket.'),
    ),
  if (me.isOwner) (id: 'establishments', question: tr('Passer d\'un établissement à l\'autre'), answer: tr('Ouvrez « Mes établissements » et touchez celui que vous voulez. Vous y voyez aussi les ventes de tous, réunies.')),
  (id: 'till', question: tr('Corriger une vente'), answer: tr('Touchez le ticket dans la liste du jour, puis « Annuler le ticket » avec le motif. Le stock est rendu.')),
  (id: 'till', question: tr('Vendre à crédit'), answer: tr('Choisissez « Crédit » et écrivez le nom du client. Ce qu\'il doit est dans « Crédits clients », en haut de la caisse.')),
  (id: 'till', question: tr('Vendre sans réseau'), answer: tr('Continuez : les ventes sont gardées sur le téléphone et partent au retour du réseau.')),
  (
    id: 'closure',
    question: tr('Vérifier le comptage avec le ticket de caisse'),
    answer: tr(
      'Dans les réglages, choisissez « J\'ai déjà une caisse ». Le soir, comptez les ventes puis photographiez le ticket final. Reliez les noms inconnus, puis gardez le comptage ou suivez le ticket. Les ventes ne comptent qu\'une fois.',
    ),
  ),
  (id: 'count', question: tr('Trouver un écart de caisse'), answer: tr('En validant le comptage, indiquez le fond du matin et l\'argent du tiroir. Mhasbi calcule l\'écart.')),
];

/// Guide d'utilisation : à quoi sert chaque page et comment s'en servir, avec un bouton pour l'ouvrir.
/// Les pages que le compte n'a pas n'y figurent pas.
class UserGuideScreen extends StatelessWidget {
  const UserGuideScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me!;
    final p = Palette.current;
    final chapters = [
      for (final c in _chapters(me))
        (
          chapter: c,
          pages: [
            for (final MapEntry(key: id, value: how) in c.pages.entries)
              if (HomeShell.pageInfo(context, id) case final page?) (id: id, how: how, page: page),
          ],
        ),
    ].where((c) => c.pages.isNotEmpty);
    // Les cas pratiques : seulement ceux des pages ouvertes dans la formule
    final cases = [
      for (final c in _cases(me))
        if (HomeShell.pageInfo(context, c.id) case final page? when !page.locked) (id: c.id, question: c.question, answer: c.answer, icon: page.icon),
    ];
    Widget section(String key, IconData icon, String title, String intro, List<Widget> lines, {bool open = false}) => Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Surface(
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          key: PageStorageKey(key),
          initiallyExpanded: open,
          leading: Icon(icon, color: p.accentInk),
          title: Text(title, style: TypeScale.h3),
          subtitle: Text(intro, style: TypeScale.small),
          children: lines,
        ),
      ),
    );
    return Scaffold(
      appBar: PageBar(title: Text(tr('Guide d\'utilisation'))),
      body: PageBody(
        children: [
          Text(tr('Touchez une ligne pour ouvrir la page.'), style: TypeScale.body),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(onPressed: () => showWelcomeGuide(context), icon: const Icon(Symbols.slideshow_rounded, size: 18), label: Text(tr('Revoir la présentation'))),
          ),
          const SizedBox(height: Space.xs),
          for (final (i, c) in chapters.indexed) ...[
            section('guide-$i', c.chapter.icon, c.chapter.title, c.chapter.intro, open: i == 0, [
              for (final t in c.pages)
                ListTile(
                  onTap: () => HomeShell.open(context, t.id),
                  leading: Icon(t.page.icon),
                  title: Text(t.page.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(t.page.locked ? '${t.how} ${tr('(pas dans votre formule)')}' : t.how),
                  trailing: Icon(t.page.locked ? Symbols.lock_rounded : Symbols.chevron_right_rounded, size: 20),
                ),
            ]),
            // Juste après « Chaque jour »
            if (i == 1 && cases.isNotEmpty)
              section('guide-cases', Symbols.lightbulb_rounded, tr('Cas pratiques'), tr('Que faire quand…'), [
                for (final c in cases)
                  ListTile(
                    onTap: () => HomeShell.open(context, c.id),
                    leading: Icon(c.icon),
                    title: Text(c.question, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(c.answer),
                    trailing: const Icon(Symbols.chevron_right_rounded, size: 20),
                  ),
              ]),
          ],
          InfoHint(tr('Une question ? Touchez la boule jaune en haut de la page : Pastrami vous répond.'), icon: Symbols.help_rounded),
        ],
      ),
    );
  }
}
