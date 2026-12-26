import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/core/api.dart';
import 'package:mhasbi/core/session.dart';
import 'package:mhasbi/main.dart';
import 'package:mhasbi/screens/accounts_screen.dart';
import 'package:mhasbi/screens/subscription_screen.dart';
import 'package:mhasbi/screens/user_guide.dart';
import 'package:mhasbi/ui/pastrami.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Serveur simulé : réponses minimales de l'API Mhasbi.
MockClient fakeServer({bool acceptLogin = true, Map<String, bool>? features}) => MockClient((request) async {
  http.Response json(Object body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});
  final authorized = request.headers['Authorization'] == 'Bearer jeton';
  switch (request.url.path) {
    case '/api/login':
      final body = jsonDecode(request.body) as Map;
      return acceptLogin && body['password'] == 'secret'
          ? json({'token': 'jeton', 'cafe': 'Café Test'})
          : json({
              'errors': ['Identifiants incorrects.'],
            }, 401);
    case '/api/business-types':
      return json([
        {'value': 'cafe', 'label': 'Café, salon de thé', 'transformsProducts': true},
        {
          'value': 'grocery',
          'label': 'Épicerie, supérette',
          'transformsProducts': false,
          'trialPlan': 'Premium',
          'words': {
            'exampleName': 'Épicerie du Coin',
            'promises': ['Le stock de chaque produit et les produits à commander'],
            'starter': 'Au départ : des produits courants vendus à l\'unité.',
          },
        },
      ]);
    case '/api/register':
      final body = jsonDecode(request.body) as Map;
      return body['businessType'] == 'grocery' && (body['password'] as String).length >= 12
          ? json({'token': 'jeton', 'cafe': body['name']}, 201)
          : json({
              'errors': ['Inscription refusée.'],
            }, 422);
    case '/api/me':
      return authorized
          ? json({'email': 'gerant@cafe.tn', 'cafe': 'Café Test', 'menuUrl': null, 'valuationMethod': 'fifo', 'valuationMethodLabel': 'PEPS', 'valuationWarning': null, 'features': ?features})
          : json({
              'errors': ['Session expirée.'],
            }, 401);
    case '/api/dashboard':
      return json({
        'revenue': 1144300,
        'previousRevenue': 1000000,
        'revenueChange': 14.4,
        'revenueByDay': [
          {'date': '2026-12-04', 'revenue': 192800},
          {'date': '2026-12-05', 'revenue': 150000},
        ],
        'salesByArticle': [
          {'article': 'Expresso', 'quantity': 252, 'amount': 378000},
        ],
        'consumption': [],
      });
    case '/api/alerts':
      return json({
        'lowStock': [
          {'id': 1, 'name': 'Lait', 'unit': 'ml', 'quantity': 4000, 'display': '4 l', 'value': 6000, 'minThreshold': 6000, 'belowThreshold': true, 'containerSize': null},
        ],
        'invoicesToVerify': 1,
        'closuresToVerify': 0,
        'paymentsDue': [],
      });
  }
  return json({
    'errors': ['Introuvable.'],
  }, 404);
});

Future<Session> startApp(WidgetTester tester, MockClient client) async {
  final session = Session(Api(baseUrl: 'http://api.test', client: client));
  await session.restore();
  await tester.pumpWidget(MhasbiApp(session: session));
  await tester.pumpAndSettle();
  return session;
}

void main() {
  PastramiFace.animations = false;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('connexion puis tableau de bord avec alertes', (tester) async {
    // Écran haut : tout l'accueil tient sans défilement
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await startApp(tester, fakeServer());
    expect(find.text('Se connecter'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'gerant@cafe.tn');
    await tester.enterText(find.byType(TextFormField).at(1), 'secret');
    await tester.ensureVisible(find.text('Se connecter'));
    await tester.tap(find.text('Se connecter'));
    await tester.pumpAndSettle();

    // Plus de page de choix : l'espace Service s'ouvre, et le menu range les six sections
    expect(find.text('Où voulez-vous aller ?'), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    for (final section in ['Accueil', 'Autres espaces', 'Ressources humaines', 'Comptabilité', 'Analyses', 'Réservations', 'Configuration']) {
      expect(
        find.descendant(of: find.byKey(const ValueKey('menu')), matching: find.text(section)),
        findsOneWidget,
        reason: section,
      );
    }
    Navigator.of(tester.element(find.byKey(const ValueKey('menu')))).pop();
    await tester.pumpAndSettle();

    expect(find.textContaining('Café Test'), findsOneWidget);
    expect(find.text('Facture à vérifier'), findsOneWidget);
    expect(find.text('Produits à commander'), findsWidgets);
    expect(find.textContaining('Lait'), findsWidgets);
    // Les 7 derniers jours : total et variation honnête par rapport à la semaine d'avant
    await tester.ensureVisible(find.text('Plus de chiffres'));
    await tester.tap(find.text('Plus de chiffres'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(SegmentedButton<String>), matching: find.text('7 jours')));
    await tester.pumpAndSettle();
    expect(find.textContaining('144,300 DT'), findsOneWidget);
    expect(find.textContaining('14,4 %'), findsOneWidget);
  });

  testWidgets('mauvais mot de passe : message de l\'API affiché', (tester) async {
    await startApp(tester, fakeServer());
    await tester.enterText(find.byType(TextFormField).at(0), 'gerant@cafe.tn');
    await tester.enterText(find.byType(TextFormField).at(1), 'faux');
    await tester.ensureVisible(find.text('Se connecter'));
    await tester.tap(find.text('Se connecter'));
    await tester.pumpAndSettle();

    expect(find.text('Identifiants incorrects.'), findsOneWidget);
    expect(find.text('Se connecter'), findsOneWidget);
  });

  testWidgets('session reprise au lancement avec le jeton enregistré', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'mhasbi_token': 'jeton'});
    await startApp(tester, fakeServer());
    expect(find.textContaining('Café Test'), findsOneWidget);
    expect(find.text('Se connecter'), findsNothing);
  });

  testWidgets('menu du téléphone : les anciens raccourcis sont des pages du menu', (tester) async {
    tester.view.physicalSize = const Size(390, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({'mhasbi_token': 'jeton'});
    await startApp(tester, fakeServer());
    Finder inMenu(String label) => find.descendant(of: find.byKey(const ValueKey('menu')), matching: find.text(label));

    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(inMenu('Facture fournisseur'), findsOneWidget);
    expect(inMenu('Clôture de la journée'), findsOneWidget);

    // Un autre espace s'ouvre ; le menu montre alors ses pages
    await tester.ensureVisible(inMenu('Configuration'));
    await tester.pumpAndSettle();
    await tester.tap(inMenu('Configuration'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('menu')), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(inMenu('Comptes et accès'), findsOneWidget);
    await tester.ensureVisible(inMenu('Mon abonnement'));
    await tester.pumpAndSettle();
    await tester.tap(inMenu('Mon abonnement'));
    await tester.pumpAndSettle();
    expect(find.byType(SubscriptionScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('menu')), findsNothing);
  });

  for (final (label, open) in [('café', false), ('restaurant', true)]) {
    testWidgets('$label : la section Réservations du menu suit l\'activité, les tables restent', (tester) async {
      tester.view.physicalSize = const Size(390, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      FlutterSecureStorage.setMockInitialValues({'mhasbi_token': 'jeton'});
      await startApp(tester, fakeServer(features: {'express_order': true, 'reservations': open}));
      Finder inMenu(String label) => find.descendant(of: find.byKey(const ValueKey('menu')), matching: find.text(label));

      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      expect(inMenu('Tables et QR codes'), findsOneWidget);
      expect(inMenu('Réservations'), open ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('inscription : choix de l\'activité puis accès direct à l\'application', (tester) async {
    tester.view.physicalSize = const Size(1260, 4800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await startApp(tester, fakeServer());
    await tester.ensureVisible(find.text('Créer un compte'));
    await tester.tap(find.text('Créer un compte'));
    await tester.pumpAndSettle();

    // Sans activité choisie, l'inscription est refusée avec un message clair
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();
    expect(find.text('Choisissez votre activité.'), findsOneWidget);

    await tester.tap(find.text('Épicerie, supérette'));
    await tester.pumpAndSettle();
    expect(find.textContaining('vendus à l\'unité'), findsOneWidget);
    expect(find.text('Le stock de chaque produit et les produits à commander'), findsOneWidget);
    expect(find.textContaining('la formule Premium'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Nom de l\'établissement'), 'Épicerie du Centre');
    await tester.enterText(find.widgetWithText(TextFormField, 'Adresse e-mail'), 'gerant@cafe.tn');
    await tester.enterText(find.widgetWithText(TextFormField, 'Mot de passe'), 'un-mot-de-passe-solide');
    await tester.tap(find.text('Créer mon compte'));
    await tester.pumpAndSettle();

    // Compte tout neuf : la présentation s'ouvre, étape par étape
    expect(find.text('Bienvenue sur Mhasbi'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.text('Suivant'));
      await tester.pumpAndSettle();
    }
    expect(find.text('Aide'), findsOneWidget);
    await tester.tap(find.text('Commencer'));
    await tester.pumpAndSettle();
    expect(find.text('Aide'), findsNothing);

    // Tableau de bord du compte connecté : sur téléphone, l'établissement est nommé dans le menu
    expect(find.text('Créer mon compte'), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Café Test'), findsOneWidget);
  });

  testWidgets('présentation : une seule fois, puis le guide d\'utilisation ouvre les pages', (tester) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({'mhasbi_token': 'jeton'});
    SharedPreferences.setMockInitialValues({Session.welcomeKey: 'gerant@cafe.tn'});
    await startApp(tester, fakeServer());

    // Passée dès la première étape : elle ne revient plus
    await tester.tap(find.text('Passer'));
    await tester.pumpAndSettle();
    expect(find.text('Bienvenue sur Mhasbi'), findsNothing);
    expect((await SharedPreferences.getInstance()).getString(Session.welcomeKey), isNull);

    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    final menuConfig = find.descendant(of: find.byKey(const ValueKey('menu')), matching: find.text('Configuration'));
    await tester.ensureVisible(menuConfig);
    await tester.tap(menuConfig);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('menu')), matching: find.text('Guide d\'utilisation')));
    await tester.pumpAndSettle();
    expect(find.text('Pour commencer'), findsOneWidget);
    // Chaque page citée par le guide existe dans le menu : aucun chapitre ne manque
    for (final title in ['Chaque jour', 'Cas pratiques', 'Achats et stock', 'Équipe et paie', 'Argent et comptabilité', 'Analyses', 'Réservations']) {
      expect(
        find.descendant(of: find.byType(UserGuideScreen), matching: find.text(title)),
        findsOneWidget,
        reason: title,
      );
    }
    await tester.tap(find.descendant(of: find.byType(UserGuideScreen), matching: find.widgetWithText(ListTile, 'Comptes et accès')));
    await tester.pumpAndSettle();
    expect(find.byType(UserGuideScreen), findsNothing);
    expect(find.byType(AccountsScreen), findsOneWidget);
  });

  test('chaque page expliquée par le guide existe dans le menu', () {
    final shell = File('lib/screens/home_shell.dart').readAsStringSync();
    final guide = File('lib/screens/user_guide.dart').readAsStringSync();
    final ids = [for (final m in RegExp(r"^      '([a-z_]+)': tr\(", multiLine: true).allMatches(guide)) m.group(1)!];
    expect(ids.length, greaterThan(25));
    expect([
      for (final id in ids)
        if (!shell.contains("('$id'") && !shell.contains("id: '$id'") && !RegExp("feature\\(\\s*'$id'").hasMatch(shell)) id,
    ], isEmpty);
    // Et chaque page du menu est expliquée, sauf l'accueil et le guide lui-même
    final menu = {
      for (final m in RegExp(r"(?:tab|page|feature)\(\s*'([a-z_]+)'").allMatches(shell)) m.group(1)!,
      for (final m in RegExp(r"^ +id: '([a-z_]+)',$", multiLine: true).allMatches(shell)) m.group(1)!,
    };
    expect(menu.length, greaterThan(40));
    expect(menu.difference({'home', 'guide'}).where((id) => !guide.contains("'$id': ")), isEmpty);
  });

  testWidgets('jeton périmé : retour à la connexion', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'mhasbi_token': 'ancien'});
    await startApp(tester, fakeServer());
    expect(find.text('Se connecter'), findsOneWidget);
  });
}
