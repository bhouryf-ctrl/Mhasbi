<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\Feature;
use App\Enum\ValuationMethod;
use App\Exception\BusinessRuleException;
use App\Service\Reading\ManualEntryReader;
use Endroid\QrCode\Builder\Builder;
use Endroid\QrCode\Writer\PngWriter;
use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Compte du café : paramètres et QR code du menu.
 */
#[Route('/api')]
final class AccountController extends ApiController
{
    #[Route('/me', methods: ['GET'])]
    public function me(
        #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl,
        \App\Service\Reading\DocumentReader $reader,
        \App\Service\Billing\Subscriptions $subscriptions,
        \App\Service\Loyalty\Loyalty $loyalty,
        \App\Repository\UserRepository $users,
    ): JsonResponse
    {
        $user = $this->user();
        if (null === $user->getCafe()) {
            // Administrateur de Mhasbi (back-office) : pas d'établissement
            return $this->json(['email' => $user->getUserIdentifier(), 'name' => $user->getName(), 'displayName' => $user->getDisplayName(), 'role' => 'admin', 'roleLabel' => 'Administrateur Mhasbi', 'mustChangePassword' => $user->mustChangePassword(), 'twoFactor' => $user->hasTwoFactor()]);
        }
        $cafe = $this->cafe();
        $role = $user->getRole();

        return $this->json([
            'email' => $user->getUserIdentifier(),
            'twoFactor' => $user->hasTwoFactor(),
            'name' => $user->getName(),
            'displayName' => $user->getDisplayName(),
            'role' => $role?->value,
            'roleLabel' => $role?->label(),
            'employeeId' => $user->getEmployee()?->getId(),
            'eveningSummary' => $user->wantsEveningSummary(),
            'cafe' => $cafe->getName(),
            'cafeId' => $cafe->getId(),
            // Le propriétaire de plusieurs établissements passe de l'un à l'autre (EstablishmentsController)
            'establishments' => \App\Enum\AccountRole::Owner === $role ? array_map(static fn (User $u) => ['id' => $u->getCafe()?->getId(), 'name' => $u->getCafe()?->getName(), 'businessType' => $u->getCafe()?->getBusinessType()->value], $users->establishments($user)) : [],
            // Brouillons gardés sur l'appareil : ceux d'un établissement ne s'ouvrent pas dans un autre
            'draftKey' => $user->getUserIdentifier().($user->isLinked() ? '#'.$cafe->getId() : ''),
            'dayEndsAt' => $cafe->getDayEndsAt(),
            'businessType' => $cafe->getBusinessType()->value,
            'businessTypeLabel' => $cafe->getBusinessType()->label(),
            'transformsProducts' => $cafe->getBusinessType()->transformsProducts(),
            // Les mots du métier (App\Service\Trade\Lexicon) : l'application n'en garde pas de copie
            'words' => \App\Service\Trade\Lexicon::for($cafe->getBusinessType()),
            'makesPastries' => $cafe->getBusinessType()->makesPastries(),
            // Plan de salle et QR codes des tables : ouverts à ce compte ?
            'managesTables' => $cafe->managesTables(),
            // Fidélité, pour l'encaissement ; null : pas ouverte
            'loyalty' => $loyalty->isOn($cafe) ? array_diff_key($cafe->getLoyaltyProgram(), ['active' => true]) : null,
            'menuUrl' => $this->menuUrl($baseUrl),
            // Lecture automatique des photos disponible ? Sinon l'application prévient : saisie à la main
            'autoReading' => !$reader instanceof ManualEntryReader && $cafe->hasFeature(Feature::PhotoReading),
            // Lecture du ticket de caisse : une formule peut l'ouvrir sans les factures
            'ticketReading' => !$reader instanceof ManualEntryReader && $cafe->hasFeature(Feature::TicketReading),
            // Fonctionnalités ouvertes par l'éditeur : l'application cache les autres
            // (la paie est réservée au propriétaire)
            'features' => \App\Enum\AccountRole::Owner === $role ? $cafe->getFeatures() : ['payroll' => false] + $cafe->getFeatures(),
            // Fonctionnalités qu'une autre formule ouvrirait : le propriétaire les voit avec un cadenas
            'lockedFeatures' => $cafe->getLockedFeatures(),
            'subscription' => $subscriptions->status($cafe),
            // Extension « Comptage des ventes » : ce compte peut-il compter ?
            'canCountSales' => $cafe->allowsSalesCount($user),
            // Bilan du mois, banque et caisse : le gérant seulement si le propriétaire le veut
            'canSeeMoney' => $cafe->showsMoneyTo($user),
            // Fin de service (restant et casse) : les employés seulement si le propriétaire l'ouvre
            'canHandover' => $cafe->allowsHandover($user),
            // Caisse : ce compte peut-il encaisser ? (le propriétaire choisit les employés)
            'canUseTill' => $cafe->allowsTill($user),
            // Mot de passe provisoire : l'application demande d'en choisir un avant d'aller plus loin
            'mustChangePassword' => $user->mustChangePassword(),
            ...$this->settings(),
        ]);
    }

    /**
     * Mon compte : { name?, eveningSummary?, currentPassword + newPassword? }.
     * Le résumé du soir est réservé au propriétaire et au gérant.
     */
    /** Déconnexion : le jeton de cet appareil cesse aussitôt d'être accepté par le serveur. */
    #[Route('/logout', methods: ['POST'])]
    public function logout(Request $request): JsonResponse
    {
        $header = (string) $request->headers->get('Authorization');
        if (str_starts_with($header, 'Bearer ')) {
            $this->em->createQuery('DELETE FROM '.\App\Entity\ApiToken::class.' t WHERE t.tokenHash = :hash')
                ->setParameter('hash', hash('sha256', trim(substr($header, 7))))
                ->execute();
        }

        return new JsonResponse(null, Response::HTTP_NO_CONTENT);
    }

    /**
     * Double authentification, étape 1 : une nouvelle clé (QR code à scanner) en attente de confirmation.
     * Si elle est déjà active, il faut d'abord la désactiver.
     */
    #[Route('/me/two-factor', methods: ['POST'])]
    public function startTwoFactor(Request $request, UserPasswordHasherInterface $hasher): JsonResponse
    {
        $user = $this->user();
        // Mot de passe redemandé : une session volée (téléphone prêté) ne peut pas verrouiller le compte avec un autre téléphone
        if (!$hasher->isPasswordValid($user, (string) Payload::fromRequest($request)->string('password', '', 4096))) {
            throw new BusinessRuleException(['Mot de passe incorrect.']);
        }
        if ($user->hasTwoFactor()) {
            throw new BusinessRuleException(['La double authentification est déjà active. Désactivez-la d\'abord pour changer de téléphone.']);
        }
        $secret = \App\Security\Totp::newSecret();
        $user->startTwoFactor($secret);
        $this->em->flush();
        $uri = \App\Security\Totp::uri($secret, $user->getUserIdentifier());
        $png = (new Builder(writer: new PngWriter(), data: $uri, size: 360, margin: 12))->build();

        return $this->json(['secret' => $secret, 'uri' => $uri, 'qr' => 'data:image/png;base64,'.base64_encode($png->getString())]);
    }

    /** Étape 2 : le premier code de l'application confirme la clé ; la connexion demandera ensuite le code. */
    #[Route('/me/two-factor/enable', methods: ['POST'])]
    public function enableTwoFactor(Request $request): JsonResponse
    {
        $user = $this->user();
        $in = Payload::fromRequest($request);
        if ($user->hasTwoFactor() || null === $user->getTotpSecret()) {
            throw new BusinessRuleException(['Commencez par afficher le QR code à scanner.']);
        }
        $step = \App\Security\Totp::verify($user->getTotpSecret(), (string) $in->string('code', '', 12));
        if (null === $step) {
            throw new BusinessRuleException(['Code incorrect. Entrez le code à 6 chiffres affiché maintenant dans l\'application.']);
        }
        $user->enableTwoFactor($step);
        $this->em->flush();

        return $this->json(['twoFactor' => true]);
    }

    /** Désactivation : mot de passe et code actuels. */
    #[Route('/me/two-factor/disable', methods: ['POST'])]
    public function disableTwoFactor(Request $request, UserPasswordHasherInterface $hasher): JsonResponse
    {
        $user = $this->user();
        $in = Payload::fromRequest($request);
        if (!$hasher->isPasswordValid($user, (string) $in->string('password', '', 4096))) {
            throw new BusinessRuleException(['Mot de passe incorrect.']);
        }
        if ($user->hasTwoFactor()) {
            $step = \App\Security\Totp::verify((string) $user->getTotpSecret(), (string) $in->string('code', '', 12), $user->getTotpLastStep());
            if (null === $step) {
                throw new BusinessRuleException(['Code incorrect ou déjà utilisé.']);
            }
        }
        $user->disableTwoFactor();
        $this->em->flush();

        return $this->json(['twoFactor' => false]);
    }

    #[Route('/me', methods: ['PATCH'])]
    public function updateMe(Request $request, UserPasswordHasherInterface $hasher, \App\Repository\UserRepository $users): JsonResponse
    {
        $user = $this->user();
        $in = Payload::fromRequest($request);
        if ($in->has('name')) {
            $user->setName($in->string('name', null, 80));
        }
        if ($in->has('eveningSummary')) {
            if (AccountRole::Employee === $user->getRole()) {
                throw new BusinessRuleException(['Le résumé du soir est réservé au propriétaire et au gérant.']);
            }
            $user->setEveningSummary((bool) $in->bool('eveningSummary'));
        }
        if ($in->has('newPassword')) {
            if (!$hasher->isPasswordValid($user, (string) $in->string('currentPassword', '', 4096))) {
                throw new BusinessRuleException(['Mot de passe actuel incorrect.']);
            }
            $password = (string) $in->string('newPassword', '', 4096);
            if (null !== ($weak = RegistrationController::weakness($password, $user->getUserIdentifier()))) {
                throw new BusinessRuleException([str_replace('Le mot de passe', 'Le nouveau mot de passe', $weak)]);
            }
            if ($hasher->isPasswordValid($user, $password)) {
                throw new BusinessRuleException(['Choisissez un mot de passe différent de l\'actuel.']);
            }
            $user->setPassword($hasher->hashPassword($user, $password))->setMustChangePassword(false);
            // Les autres appareils connectés avec l'ancien mot de passe sont déconnectés ; celui-ci reste connecté
            $current = hash('sha256', (string) preg_replace('/^Bearer\s+/i', '', (string) $request->headers->get('Authorization')));
            $users->closeSessions($user, $current);
        }
        $this->em->flush();

        return $this->forward(self::class.'::me');
    }

    /**
     * Méthode de valorisation : { valuationMethod: fifo | wavg | lifo } ;
     * extension Comptage des ventes : { salesCountEnabled, salesCountAccountIds: [comptes du gérant ou des employés] } ;
     * accès : { managerSeesMoney, staffHandover } ; articles sans stock grisés : { stockHidesArticles }.
     */
    #[Route('/settings', methods: ['PATCH'])]
    public function updateSettings(Request $request, \App\Service\Accounting\SalesVat $salesVat): JsonResponse
    {
        $in = Payload::fromRequest($request);
        if ($in->has('valuationMethod')) {
            $method = ValuationMethod::tryFrom((string) $in->string('valuationMethod'))
                ?? throw new BusinessRuleException(['Méthode attendue : fifo (PEPS), wavg (CMUP) ou lifo (DEPS).']);
            $this->cafe()->setValuationMethod($method);
        }
        if ($in->has('salesCountEnabled') || $in->has('salesCountAccountIds')) {
            $cafe = $this->cafe();
            $ids = $in->has('salesCountAccountIds') ? $in->ints('salesCountAccountIds') : $cafe->getSalesCountAccounts();
            foreach ($ids as $id) {
                $account = $this->em->getRepository(User::class)->find($id);
                if (null === $account || $account->getCafe() !== $cafe) {
                    throw new BusinessRuleException(['Compte introuvable.']);
                }
            }
            $cafe->setSalesCount((bool) ($in->has('salesCountEnabled') ? $in->bool('salesCountEnabled') : $cafe->isSalesCountEnabled()), $ids);
        }
        if ($in->has('salesMode')) {
            $mode = (string) $in->string('salesMode', '', 10);
            if ('' !== $mode && !\in_array($mode, \App\Entity\Cafe::SALES_MODES, true)) {
                throw new BusinessRuleException(['Mode de vente inconnu.']);
            }
            if ('' !== $mode && !$this->cafe()->allowsSalesMode($mode)) {
                $tables = \in_array($mode, ['tables', 'room'], true) && !Feature::ExpressOrder->existsFor($this->cafe()->getBusinessType());
                throw new BusinessRuleException([$tables ? Feature::ExpressOrder->notForActivity() : 'Ce mode de vente n\'est pas compris dans votre formule.']);
            }
            $this->cafe()->setSalesMode('' === $mode ? null : $mode);
            // Avec sa propre caisse, l'établissement compte ses ventes : le comptage s'ouvre avec ce mode
            if ('ticket' === $mode && !$this->cafe()->isSalesCountEnabled()) {
                $this->cafe()->setSalesCount(true, $this->cafe()->getSalesCountAccounts());
            }
        }
        // Matricule fiscal imprimé sur les tickets : ici aussi, une activité sans tables n'a pas leur page
        if ($in->has('taxId')) {
            $this->cafe()->setTaxId($in->string('taxId', null, 30));
        }
        if ($in->has('legalForm')) {
            $form = (string) $in->string('legalForm', '', 12);
            if ('' !== $form && !\in_array($form, ['individual', 'company'], true)) {
                throw new BusinessRuleException(['Forme attendue : personne physique ou société.']);
            }
            $this->cafe()->setLegalForm('' === $form ? null : $form);
        }
        if ($in->has('lastYearTax')) {
            $this->cafe()->setLastYearTax($in->isNull('lastYearTax') ? null : $in->positiveInt('lastYearTax'));
        }
        if ($in->has('taxRegime')) {
            $regime = $in->string('taxRegime', null, 5);
            if (null !== $regime && '' !== $regime && !\in_array($regime, ['real', 'flat'], true)) {
                throw new BusinessRuleException(['Régime fiscal attendu : réel ou forfaitaire.']);
            }
            $this->cafe()->setTaxRegime($regime);
        }
        // Taux de TVA des ventes : { salesVatRate, applyVatToZero? } donne aussi ce taux aux articles encore à 0 %
        if ($in->has('salesVatRate')) {
            $rate = $in->int('salesVatRate');
            $this->cafe()->setSalesVatRate($rate);
            if (null !== $rate && $rate > 0 && $in->bool('applyVatToZero', false)) {
                $ids = array_map('intval', $this->em->createQuery('SELECT a.id FROM App\Entity\Article a WHERE a.cafe = :cafe AND a.vatRate = 0')
                    ->setParameter('cafe', $this->cafe())->getSingleColumnResult());
                $this->em->createQuery('UPDATE App\Entity\Article a SET a.vatRate = :rate WHERE a.cafe = :cafe AND a.vatRate = 0')
                    ->setParameter('rate', $rate)->setParameter('cafe', $this->cafe())->execute();
                $salesVat->articleRateChanged($this->cafe(), $ids, 0, $rate);
            }
        }
        if ($in->has('managerSeesMoney')) {
            $this->cafe()->setManagerSeesMoney((bool) $in->bool('managerSeesMoney'));
        }
        if ($in->has('stockHidesArticles')) {
            $this->cafe()->setStockHidesArticles((bool) $in->bool('stockHidesArticles'));
        }
        if ($in->has('tipsTo') || $in->has('tipsPayout')) {
            $this->cafe()->setTips($in->string('tipsTo', null, 10), $in->string('tipsPayout', null, 10));
        }
        if ($in->has('staffHandover')) {
            $this->cafe()->setStaffHandover((bool) $in->bool('staffHandover'));
        }
        // Caisse : employés choisis (null ou absent : toute l'équipe), fin de journée, fond de caisse
        if ($in->has('tillAccountIds')) {
            $ids = $in->isNull('tillAccountIds') ? null : $in->ints('tillAccountIds');
            foreach ($ids ?? [] as $id) {
                $account = $this->em->getRepository(User::class)->find($id);
                if (null === $account || $account->getCafe() !== $this->cafe()) {
                    throw new BusinessRuleException(['Compte introuvable.']);
                }
            }
            $this->cafe()->setTillAccounts($ids);
        }
        if ($in->has('dayEndsAt')) {
            $this->cafe()->setDayEndsAt((int) $in->int('dayEndsAt'));
        }
        if ($in->has('cashFloat')) {
            $this->cafe()->setCashFloat((int) $in->positiveInt('cashFloat', 0));
        }
        $this->em->flush();

        return $this->json($this->settings());
    }

    /** Emplacement de l'établissement, pour le pointage et la commande sur place : { latitude, longitude } | null. */
    #[Route('/location', methods: ['GET'])]
    public function location(): JsonResponse
    {
        $cafe = $this->cafe();

        return $this->json(['location' => $cafe->hasLocation() ? ['latitude' => $cafe->getLatitude(), 'longitude' => $cafe->getLongitude()] : null]);
    }

    /** { location: { latitude, longitude } | null } */
    #[Route('/location', methods: ['PUT'])]
    public function saveLocation(Request $request): JsonResponse
    {
        $location = Payload::fromRequest($request)->position('location');
        $this->cafe()->setLocation($location['latitude'] ?? null, $location['longitude'] ?? null);
        $this->em->flush();

        return $this->location();
    }

    /** QR code du menu, à imprimer : il ne change jamais, seul le contenu du menu change. */
    #[Route('/menu/qr', methods: ['GET'])]
    public function qr(#[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): Response
    {
        $png = (new Builder(writer: new PngWriter(), data: $this->menuUrl($baseUrl), size: 600, margin: 20))->build();

        return new Response($png->getString(), 200, [
            'Content-Type' => 'image/png',
            'Content-Disposition' => 'attachment; filename="menu-qr.png"',
        ]);
    }

    /** @return array<string, mixed> */
    private function settings(): array
    {
        $method = $this->cafe()->getValuationMethod();

        return [
            'valuationMethod' => $method->value,
            'valuationMethodLabel' => $method->label(),
            'valuationWarning' => $method->isAllowedForOfficialAccounts()
                ? null
                : 'DEPS sert à l\'analyse de gestion : ces chiffres ne doivent pas servir à la comptabilité officielle.',
            'salesCountEnabled' => $this->cafe()->isSalesCountEnabled(),
            'salesCountAccountIds' => $this->cafe()->getSalesCountAccounts(),
            'stockHidesArticles' => $this->cafe()->stockHidesArticles(),
            'managerSeesMoney' => $this->cafe()->managerSeesMoney(),
            'staffHandover' => $this->cafe()->isStaffHandover(),
            'tillAccountIds' => $this->cafe()->getTillAccounts(),
            'dayEndsAt' => $this->cafe()->getDayEndsAt(),
            'cashFloat' => $this->cafe()->getCashFloat(),
            'tipsTo' => $this->cafe()->getTipsTo(),
            'tipsPayout' => $this->cafe()->getTipsPayout(),
            'salesMode' => $this->cafe()->getSalesMode(),
            'taxId' => $this->cafe()->getTaxId(),
            'taxRegime' => $this->cafe()->getTaxRegime(),
            'salesVatRate' => $this->cafe()->getSalesVatRate(),
            'legalForm' => $this->cafe()->getLegalForm(),
            'lastYearTax' => $this->cafe()->getLastYearTax(),
            'articlesWithoutVat' => (int) $this->em->createQuery('SELECT COUNT(a.id) FROM App\Entity\Article a WHERE a.cafe = :cafe AND a.vatRate = 0')->setParameter('cafe', $this->cafe())->getSingleScalarResult(),
            'salesModes' => array_combine(\App\Entity\Cafe::SALES_MODES, array_map($this->cafe()->allowsSalesMode(...), \App\Entity\Cafe::SALES_MODES)),
        ];
    }

    private function user(): User
    {
        $user = $this->getUser();
        \assert($user instanceof User);

        return $user;
    }

    private function menuUrl(string $baseUrl): string
    {
        return rtrim($baseUrl, '/').$this->generateUrl('public_menu', ['token' => $this->cafe()->getMenuToken()]);
    }
}
