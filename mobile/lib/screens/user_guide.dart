import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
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
      tr('En haut, le bandeau bleu garde les raccourcis de l\'espace ouvert.'),
      tr('En bas, les espaces : Service pour le quotidien, puis les ressources humaines, la comptabilité, les analyses, les réservations et la configuration.'),
      tr('Le menu montre toutes les pages de l\'espace.'),
    ],
    picture: const _ScreenSketch(),
  ),
  (
    icon: Symbols.restaurant_menu_rounded,
    title: tr('Préparez votre établissement'),
    lines: [
      // Boutiques et autres activités partent d'une liste vide
      const ['shop', 'other'].contains(me.businessType) ? tr('Ajoutez ce que vous vendez, avec son prix.') : tr('Des articles de départ sont déjà créés, à 0 DT : mettez vos vrais prix.'),
      tr('Dans les réglages, choisissez comment vous vendez : comptage, tables ou caisse.'),
      tr('Créez un accès pour votre gérant et pour vos employés.'),
    ],
    picture: null,
  ),
  (
    icon: Symbols.receipt_long_rounded,
    title: tr('Recevez vos achats'),
    lines: [
      tr('Touchez « Recevoir une facture » et prenez-la en photo, ou ajoutez le PDF.'),
      me.autoReading ? tr('Mhasbi lit la facture. Relisez les lignes et corrigez si besoin.') : tr('Saisissez les lignes de la facture.'),
      tr('Une fois la facture validée, les achats entrent en stock.'),
    ],
    picture: null,
  ),
  (
    icon: Symbols.bedtime_rounded,
    title: tr('Le soir, finissez la journée'),
    lines: [
      tr('Touchez « Finir ma journée » et suivez les étapes.'),
      tr('Vous enregistrez les ventes, puis l\'argent de la caisse.'),
      tr('Le résumé montre les ventes, les sorties d\'argent et ce qu\'il reste.'),
    ],
    picture: null,
  ),
  (
    icon: Symbols.help_rounded,
    title: tr('Besoin d\'aide ?'),
    lines: [
      tr('Touchez la boule de Pastrami et posez votre question.'),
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
      padding: const EdgeInsets.all(Space.l),
      color: p.hero,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          step.picture ??
              Container(
                width: 72,
                height: 72,
                decoration: const BoxDecoration(color: Color(0x1FFFFFFF), shape: BoxShape.circle),
                child: Icon(step.icon, size: 38, color: p.accent),
              ),
          const SizedBox(height: Space.m),
          Semantics(
            header: true,
            child: Text(
              step.title,
              textAlign: TextAlign.center,
              style: TypeScale.bricolage(26, weight: 700).copyWith(color: Colors.white, height: 1.15),
            ),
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
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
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
        // Le bleu monte derrière l'heure du téléphone
        child: ColoredBox(
          color: p.hero,
          child: SafeArea(
            child: ColoredBox(color: p.surface, child: body),
          ),
        ),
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

/// Petit dessin de l'écran : le bandeau et ses raccourcis en haut, les espaces en bas.
class _ScreenSketch extends StatelessWidget {
  const _ScreenSketch();

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    Widget pill(IconData icon, {bool on = false}) => Container(
      margin: const EdgeInsetsDirectional.only(end: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: on ? p.accent : const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(12)),
      child: Icon(icon, size: 16, color: on ? p.sidebarDeep : Colors.white),
    );
    return ExcludeSemantics(
      child: Container(
        width: 240,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: p.background, borderRadius: BorderRadius.circular(Radii.card)),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: p.primary, borderRadius: BorderRadius.circular(Radii.field)),
              child: Row(children: [pill(Symbols.receipt_long_rounded, on: true), pill(Symbols.bedtime_rounded), pill(Symbols.calculate_rounded)]),
            ),
            const SizedBox(height: 34),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(Radii.field),
                border: Border.all(color: p.border),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final (i, icon) in const [
                    Symbols.storefront_rounded,
                    Symbols.diversity_3_rounded,
                    Symbols.account_balance_rounded,
                    Symbols.monitoring_rounded,
                    Symbols.event_seat_rounded,
                    Symbols.tune_rounded,
                  ].indexed)
                    Icon(icon, size: 18, color: i == 0 ? p.accentInk : p.inkMuted),
                ],
              ),
            ),
          ],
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
      'catalog': tr('Mettez le prix de chaque article. Dans sa recette, indiquez ce qu\'il consomme : le stock baisse à chaque vente.'),
      'settings': tr('Choisissez comment vous vendez, l\'heure de fin de journée et ce que le gérant peut voir.'),
      'accounts': tr('Créez un accès pour chaque personne. Un employé ne voit pas les chiffres de l\'établissement.'),
      'tables': tr('Indiquez le nombre de tables, placez-les sur le plan et imprimez les QR codes.'),
    },
  ),
  (
    icon: Symbols.today_rounded,
    title: tr('Chaque jour'),
    intro: tr('Le travail du matin au soir, dans l\'espace Service.'),
    pages: {
      'attendance': tr('Cochez qui est présent, en retard ou absent. La paie s\'en sert.'),
      'delivery': tr('Prenez la facture du fournisseur en photo. Après votre validation, les achats entrent en stock.'),
      'orders': tr('Les commandes des tables arrivent ici : validez, servez, encaissez.'),
      'till': tr('Saisissez chaque vente et encaissez en espèces ou par carte.'),
      'count': tr('Sans caisse : touchez les articles vendus à la fin du service.'),
      'closure': tr('Vous avez déjà une caisse ? Prenez en photo son ticket de fin de journée.'),
      'handover': tr('Comptez ce qui reste et ce qui est cassé à la fin du service.'),
      'finish': tr('Le soir, suivez les étapes : ventes, argent de la caisse, résumé.'),
    },
  ),
  (
    icon: Symbols.inventory_2_rounded,
    title: tr('Achats et stock'),
    intro: tr('Savoir ce qu\'il reste et quoi racheter.'),
    pages: {
      'stock': tr('Regardez ce qu\'il reste, notez une perte et faites l\'inventaire.'),
      'purchase_order': tr('Voyez ce qu\'il faut racheter et préparez la commande du fournisseur.'),
      'suppliers': tr('Retrouvez vos fournisseurs et vos achats chez chacun.'),
      'leak': tr('Comparez ce qui est sorti du stock avec ce qui a été vendu.'),
    },
  ),
  (
    icon: Symbols.diversity_3_rounded,
    title: tr('Équipe et paie'),
    intro: tr('Tout est dans l\'espace des ressources humaines.'),
    pages: {
      'hr': tr('Ajoutez chaque salarié avec son contrat et son salaire.'),
      'planning': tr('Préparez les horaires de la semaine.'),
      'staff_requests': tr('Acceptez ou refusez les congés, les avances et les autres demandes.'),
      'payroll': tr('À la fin de la période, calculez la paie, payez, puis clôturez.'),
      'payslips': tr('Retrouvez tous les bulletins, période par période.'),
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
      'documents': tr('Retrouvez vos factures et vos tickets, et ceux qui restent à vérifier.'),
      'vat': tr('Voyez la TVA à payer chaque mois.'),
      'accounting': tr('Consultez le grand livre et le bilan, puis envoyez-les au comptable.'),
    },
  ),
  (
    icon: Symbols.monitoring_rounded,
    title: tr('Analyses'),
    intro: tr('Comprendre vos ventes pour décider.'),
    pages: {
      'analytics_report': tr('Comparez deux jours, deux semaines, deux mois ou deux années.'),
      'analytics_products': tr('Voyez quels produits montent ou baissent, mois par mois.'),
      'analytics_goals': tr('Suivez ce qu\'il faut vendre aujourd\'hui, par serveur.'),
    },
  ),
  (
    icon: Symbols.event_seat_rounded,
    title: tr('Réservations'),
    intro: tr('Le carnet et les demandes reçues en ligne.'),
    pages: {'reservations': tr('Notez une réservation, confirmez les demandes et choisissez la table.'), 'reservations_all': tr('Cherchez une réservation parmi toutes les demandes reçues.')},
  ),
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
    return Scaffold(
      appBar: HeroBar(title: Text(tr('Guide d\'utilisation'))),
      body: PageBody(
        children: [
          Text(tr('Touchez une ligne pour ouvrir la page.'), style: TypeScale.body),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(onPressed: () => showWelcomeGuide(context), icon: const Icon(Symbols.slideshow_rounded, size: 18), label: Text(tr('Revoir la présentation'))),
          ),
          const SizedBox(height: Space.xs),
          for (final (i, c) in chapters.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: Surface(
                padding: EdgeInsets.zero,
                child: ExpansionTile(
                  key: PageStorageKey('guide-$i'),
                  initiallyExpanded: i == 0,
                  leading: Icon(c.chapter.icon, color: p.accentInk),
                  title: Text(c.chapter.title, style: TypeScale.h3),
                  subtitle: Text(c.chapter.intro, style: TypeScale.small),
                  children: [
                    for (final t in c.pages)
                      ListTile(
                        onTap: () => HomeShell.open(context, t.id),
                        leading: Icon(t.page.icon),
                        title: Text(t.page.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(t.page.locked ? '${t.how} ${tr('(pas dans votre formule)')}' : t.how),
                        trailing: Icon(t.page.locked ? Symbols.lock_rounded : Symbols.chevron_right_rounded, size: 20),
                      ),
                  ],
                ),
              ),
            ),
          InfoHint(tr('Une question ? Touchez la boule de Pastrami, sur tous les écrans.'), icon: Symbols.help_rounded),
        ],
      ),
    );
  }
}
