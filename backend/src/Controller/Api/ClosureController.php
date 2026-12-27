<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\CashClosure;
use App\Entity\PlanningRules;
use App\Entity\SaleLine;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Message\ReadDocument;
use App\Repository\CashClosureRepository;
use App\Service\Document\ClosureValidator;
use App\Service\Document\DocumentChecker;
use App\Service\Document\MappingSuggester;
use App\Api\Presenter;
use App\Service\Register\DayOuts;
use App\Service\Register\DayState;
use App\Service\Register\DrawerExpenses;
use App\Service\Register\ServiceDrawer;
use App\Service\Storage\DocumentStorage;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;
use App\Service\Partners\Partners;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Messenger\MessageBusInterface;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Clôtures de caisse : envoi des photos du bordereau, vérification, validation.
 */
#[Route('/api/closures')]
final class ClosureController extends ApiController
{
    use DocumentUploads;

    public function __construct(EntityManagerInterface $em, Presenter $presenter, private readonly DayState $state)
    {
        parent::__construct($em, $presenter);
    }

    #[Route('', methods: ['GET'])]
    public function list(Request $request, CashClosureRepository $closures): JsonResponse
    {
        $status = DocumentStatus::tryFrom((string) $request->query->get('status'));

        // Par pages de 50 (?page=2…) ; l'en-tête X-Has-More dit s'il en reste
        $page = max(1, min(1000, $request->query->getInt('page', 1)));
        $items = $closures->forCafe($this->cafe(), $status, 51, ($page - 1) * 50);
        $response = $this->json(array_map($this->presenter->closure(...), \array_slice($items, 0, 50)));
        $response->headers->set('X-Has-More', \count($items) > 50 ? '1' : '0');

        return $response;
    }

    /**
     * Photos du bordereau (pages[]), caisse (register, « 1 » par défaut)
     * et date de la journée (businessDate, AAAA-MM-JJ, facultative : lue sinon).
     */
    #[Route('', methods: ['POST'])]
    public function upload(Request $request, DocumentStorage $storage, MessageBusInterface $bus): JsonResponse
    {
        $cafe = $this->cafe();
        $form = Payload::fromArray($request->request->all());
        $closure = new CashClosure($cafe, $form->string('register', '1', 30) ?: '1', $this->storePages($request, $storage, $cafe->getId()));
        $closure->setBusinessDate($form->date('businessDate'));
        $this->state->assertOpen($cafe, $closure->getBusinessDate());
        $user = $this->getUser();
        $closure->setRecordedBy($user instanceof \App\Entity\User ? $user : null);
        // Ticket d'un service (« Soir ») : il partage le tiroir de la journée, au contraire de celui d'une caisse
        $closure->setForService(null !== $closure->getBusinessDate() && '1' === $form->string('forService', null, 1));
        $this->em->persist($closure);
        $this->em->flush();

        $bus->dispatch(new ReadDocument(ReadDocument::CLOSURE, $closure->getId()));
        $this->em->refresh($closure);

        return $this->json($this->presenter->closure($closure), Response::HTTP_ACCEPTED);
    }

    /**
     * Comptage des ventes d'un service, sans caisse ni photo (feuille à cocher remplacée) :
     * { businessDate, register: « Matin », « Soir »…, lines: [{articleId, quantity}], cardAmount?, countedCash?, openingFloat? }.
     * Le montant de chaque ligne vient du prix de la carte ; la clôture est validée aussitôt
     * (stock déduit par les recettes). Elle reste modifiable : la rouvrir pour corriger.
     */
    /**
     * Feuille de comptage : les articles de la carte (par catégorie) et les services du planning.
     * Ouverte aux comptes choisis par le propriétaire (extension Comptage des ventes), employés compris.
     */
    #[Route('/count-sheet', methods: ['GET'])]
    public function countSheet(): JsonResponse
    {
        $this->denyUnlessCounter();
        $cafe = $this->cafe();
        $articles = $this->em->getRepository(Article::class)->findBy(['cafe' => $cafe], ['position' => 'ASC', 'name' => 'ASC']);
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $cafe]) ?? new PlanningRules($cafe);

        return $this->json([
            'articles' => array_map(static fn (Article $a) => [
                'id' => $a->getId(), 'name' => $a->getName(), 'category' => $a->getCategory(), 'salePrice' => $a->getSalePrice(), 'position' => $a->getPosition(), 'hasPhoto' => null !== $a->getPhoto(),
            ], $articles),
            'services' => array_map(static fn (array $s) => ['label' => $s['label'], 'start' => $s['start'], 'end' => $s['end']], $rules->getShifts()),
            // Services déjà enregistrés aujourd'hui : à relire ou à corriger
            'recorded' => $this->recordedToday(),
            'closing' => DayState::view($this->state->closing($cafe, $cafe->businessDay())),
            // Déjà enregistré aujourd'hui par les commandes à table (QR code) : à ne pas recompter
            'tableOrders' => $this->tableOrdersToday(),
            // Sorti par la caisse aujourd'hui : déjà dans les ventes, repris dans le comptage et impossible à retirer
            'tillSales' => $this->tillSalesToday(),
        ]);
    }

    /** @return list<array<string, mixed>> */
    private function recordedToday(): array
    {
        return array_values(array_map(static fn (CashClosure $c) => [
            'label' => $c->getRegister(), 'closureId' => $c->getId(), 'status' => $c->getStatus()->value, 'ticket' => [] !== $c->getPages(),
            'by' => $c->getRecordedBy()?->getDisplayName(), 'at' => $c->getCreatedAt()->format(\DATE_ATOM), 'total' => $c->getTotalCollected(), 'cardAmount' => $c->getCardAmount() ?? 0,
            'lines' => array_values($c->getLines()->map(static fn (SaleLine $l) => ['articleId' => $l->getArticle()?->getId(), 'label' => $l->getArticle()?->getName() ?? $l->getLabel(), 'quantity' => $l->getQuantity(), 'amount' => $l->getAmount() ?? 0])->toArray()),
        ], array_filter($this->state->closures($this->cafe(), $this->cafe()->businessDay()), ServiceDrawer::isService(...))));
    }

    /** @return list<array{articleId: int, article: string, quantity: int}> */
    private function tillSalesToday(): array
    {
        $sale = $this->em->getRepository(CashClosure::class)->findOneBy([
            'cafe' => $this->cafe(), 'register' => \App\Service\Register\RegisterSales::REGISTER, 'businessDate' => $this->cafe()->businessDay(),
        ]);
        $out = [];
        foreach (null === $sale ? [] : $sale->getLines() as $l) {
            if (null !== $l->getArticle() && $l->getQuantity() > 0) {
                $out[] = ['articleId' => (int) $l->getArticle()->getId(), 'article' => $l->getLabel(), 'quantity' => $l->getQuantity()];
            }
        }

        return $out;
    }

    /** @return list<array{article: string, quantity: int}> */
    private function tableOrdersToday(): array
    {
        $sale = $this->em->getRepository(CashClosure::class)->findOneBy([
            'cafe' => $this->cafe(), 'register' => \App\Service\Orders\ExpressOrders::REGISTER, 'businessDate' => $this->cafe()->businessDay(),
        ]);

        return null === $sale ? [] : array_map(static fn (SaleLine $l) => ['article' => $l->getLabel(), 'quantity' => $l->getQuantity()], $sale->getLines()->toArray());
    }

    private const COUNT_DAYS_BACK = 3;

    #[Route('/count', methods: ['POST'])]
    public function count(Request $request, ClosureValidator $validator, CashClosureRepository $closures, Partners $partners, ServiceDrawer $drawer): JsonResponse
    {
        $this->denyUnlessCounter();
        $in = Payload::fromRequest($request);
        $date = $in->date('businessDate') ?? $this->cafe()->businessDay();
        if ($date > new \DateTimeImmutable('today')) {
            throw new BusinessRuleException(['On ne peut pas compter les ventes d\'un jour à venir.']);
        }
        // Un employé compte le service qui vient de finir : quelques jours de retard au plus
        if (!$this->isGranted('ROLE_MANAGER') && $date < new \DateTimeImmutable('-'.self::COUNT_DAYS_BACK.' days midnight')) {
            throw new BusinessRuleException([sprintf('Comptage possible pour les %d derniers jours seulement : demandez au gérant pour une date plus ancienne.', self::COUNT_DAYS_BACK)]);
        }
        $this->state->assertOpen($this->cafe(), $date);
        $user = $this->getUser();
        $user = $user instanceof \App\Entity\User ? $user : null;
        $old = null === $in->int('closureId') ? null : $this->correctable((int) $in->int('closureId'));
        $closure = $old ?? (new CashClosure($this->cafe(), $in->string('register', null, 30) ?: 'Service', []))->setBusinessDate($date)->setRecordedBy($user);
        // Une correction garde les prix du jour de la vente
        $prices = [];
        foreach ($old?->getLines() ?? [] as $l) {
            if (null !== $l->getArticle() && null !== $l->getAmount() && $l->getQuantity() > 0) {
                $prices[$l->getArticle()->getId()] = intdiv($l->getAmount(), $l->getQuantity());
            }
        }
        $sold = [];
        $total = 0;
        $seen = [];
        foreach ($in->list('lines') as $l) {
            $quantity = (int) $l->positiveInt('quantity', 0);
            if (0 === $quantity) {
                continue;
            }
            if ($quantity < 0 || $quantity > 100000) {
                throw new BusinessRuleException(['Quantité attendue : un nombre positif.']);
            }
            $article = $this->own(Article::class, $l->int('articleId'));
            if (isset($seen[$article->getId()])) {
                throw new BusinessRuleException([sprintf('« %s » apparaît deux fois.', $article->getName())]);
            }
            $seen[$article->getId()] = true;
            $amount = ($prices[$article->getId()] ?? $article->getSalePrice()) * $quantity;
            $line = new SaleLine($article->getName(), $quantity, $amount);
            $line->setArticle($article);
            $sold[] = $line;
            $total += $amount;
        }
        if ([] === $seen) {
            throw new BusinessRuleException(['Comptez au moins un article vendu.']);
        }
        if ($total > Payload::MAX_INT) {
            throw new BusinessRuleException(['Total trop élevé : vérifiez les quantités et les prix.']);
        }
        // Payé par carte ou D17 : cet argent arrive en banque, il n'est pas attendu dans le tiroir
        $card = (int) $in->positiveInt('cardAmount', 0);
        self::assertCard($card, $total);
        if (null !== $old) {
            return $this->correctCount($old, $sold, $total, $card, $validator, $partners, $drawer);
        }
        foreach ($sold as $line) {
            $closure->addLine($line);
        }
        $closure->setAmounts($total, $total - $card, $card);
        $counted = $in->positiveInt('countedCash');
        if (null !== $counted) {
            if ($counted < 0) {
                throw new BusinessRuleException(['Le montant compté ne peut pas être négatif.']);
            }
            $closure->setCountedCash($counted, $user);
            // Le fond de caisse resté dans le tiroir n'est pas une vente
            $closure->setDrawer($in->positiveInt('openingFloat'), 0);
        }
        $closure->setStatus(DocumentStatus::ToVerify);
        $partners->syncClosure($closure);
        $this->em->wrapInTransaction(function () use ($closure, $validator, $closures, $drawer): void {
            // Verrou sur l'établissement : deux envois simultanés (double appui) passent l'un après l'autre
            $this->em->lock($this->cafe(), LockMode::PESSIMISTIC_WRITE);
            $same = $closures->findDuplicate($closure, [DocumentStatus::Validated, DocumentStatus::ToVerify]);
            if (null !== $same) {
                $day = $closure->getBusinessDate()->format('d/m/Y');
                throw new BusinessRuleException([DocumentStatus::Validated === $same->getStatus()
                    ? sprintf('Le service « %s » du %s est déjà clôturé : rien à renvoyer.', $closure->getRegister(), $day)
                    : sprintf('Le service « %s » du %s est déjà envoyé et attend la vérification du gérant.', $closure->getRegister(), $day)]);
            }
            $this->em->persist($closure);
            // Compté par un employé : le gérant vérifie avant que le stock bouge ; sinon validé aussitôt
            if ($this->isGranted('ROLE_MANAGER')) {
                $validator->validate($closure);
            }
            $this->em->flush();
            if (null !== $closure->getCountedCash()) {
                $drawer->attach($closure);
                $this->em->flush();
            }
        });

        return $this->json($this->presenter->closure($closure) + ['stockWarnings' => self::stockWarnings($closure)], Response::HTTP_CREATED);
    }

    /** Comptage déjà enregistré à corriger : gérant ou propriétaire. */
    private function correctable(int $id): CashClosure
    {
        $this->denyAccessUnlessGranted('ROLE_MANAGER');
        $closure = $this->own(CashClosure::class, $id);
        $this->state->assertOpen($this->cafe(), $closure->getBusinessDate());
        $this->assertNotFromTickets($closure);
        if ([] !== $closure->getPages() || !ServiceDrawer::isService($closure)) {
            throw new BusinessRuleException(['Cette vente vient d\'un ticket : corrigez-la sur le ticket.']);
        }

        return $closure;
    }

    /**
     * Rouvre, remplace les quantités et valide de nouveau, d'un seul coup : jamais une vente à moitié corrigée.
     *
     * @param list<SaleLine> $lines
     */
    private function correctCount(CashClosure $closure, array $lines, int $total, int $card, ClosureValidator $validator, Partners $partners, ServiceDrawer $drawer): JsonResponse
    {
        $this->em->wrapInTransaction(function () use ($closure, $lines, $total, $card, $validator, $partners, $drawer): void {
            $this->em->lock($this->cafe(), LockMode::PESSIMISTIC_WRITE);
            if ($closure->isValidated()) {
                $validator->reopen($closure);
            }
            $closure->clearLines();
            $this->em->flush();
            foreach ($lines as $line) {
                $closure->addLine($line);
            }
            $closure->setAmounts($total, $total - $card, $card);
            $partners->syncClosure($closure);
            $validator->validate($closure);
            $drawer->sync($closure->getCountedWith() ?? $closure);
            $this->em->flush();
        });

        return $this->json($this->presenter->closure($closure) + ['stockWarnings' => self::stockWarnings($closure)]);
    }

    private static function assertCard(int $card, int $total): void
    {
        if ($card < 0 || $card > $total) {
            throw new BusinessRuleException([sprintf('Le montant payé par carte ne peut pas dépasser les ventes (%s).', \App\Service\Money::format($total))]);
        }
    }

    private function denyUnlessCounter(): void
    {
        $user = $this->getUser();
        if (!$user instanceof \App\Entity\User || !$this->cafe()->allowsSalesCount($user)) {
            throw new BusinessRuleException([$this->cafe()->isSalesCountEnabled()
                ? 'Le comptage des ventes n\'est pas ouvert à ce compte : demandez au propriétaire.'
                : 'Le comptage des ventes n\'est pas activé : le propriétaire l\'active dans les Réglages.']);
        }
    }

    #[Route('/{id}', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function show(int $id): JsonResponse
    {
        return $this->json($this->presenter->closure($this->own(CashClosure::class, $id)));
    }

    #[Route('/{id}', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function update(int $id, Request $request, MappingSuggester $suggester, Partners $partners, ServiceDrawer $drawer): JsonResponse
    {
        $closure = $this->own(CashClosure::class, $id);
        $this->assertNotFromTickets($closure);
        if (DocumentStatus::ToVerify !== $closure->getStatus()) {
            throw new BusinessRuleException(['Cette clôture ne peut plus être modifiée.']);
        }
        $in = Payload::fromRequest($request);
        // Corrigé à la main : plus rien à relire
        $closure->setReadingError(null);

        if ($in->has('register')) {
            $closure->setRegister($in->requiredString('register', 30));
        }
        if ($in->has('businessDate')) {
            $closure->setBusinessDate($in->date('businessDate'));
        }
        if ($in->has('totalCollected') || $in->has('cashAmount') || $in->has('cardAmount')) {
            $closure->setAmounts(
                $in->has('totalCollected') ? $in->positiveInt('totalCollected') : $closure->getTotalCollected(),
                $in->has('cashAmount') ? $in->positiveInt('cashAmount') : $closure->getCashAmount(),
                $in->has('cardAmount') ? $in->positiveInt('cardAmount') : $closure->getCardAmount(),
            );
        }
        if ($in->has('countedCash')) {
            // Même montant : on garde qui l'a compté ; montant corrigé : c'est la personne qui corrige
            $counted = $in->positiveInt('countedCash');
            if ($counted !== $closure->getCountedCash()) {
                $user = $this->getUser();
                $closure->setCountedCash($counted, $user instanceof \App\Entity\User ? $user : null);
            }
        }
        if ($in->has('covers')) {
            $closure->setCovers($in->positiveInt('covers'));
        }
        if ($in->has('lines')) {
            // Les nouvelles lignes sont toutes lues avant d'effacer les anciennes : une ligne refusée ne vide pas la clôture
            $lines = [];
            foreach ($in->list('lines') as $l) {
                $line = new SaleLine($l->requiredString('label'), (int) $l->positiveInt('quantity', 0), $l->positiveInt('amount'));
                $articleId = $l->int('articleId');
                if (null !== $articleId) {
                    $line->setArticle($this->own(Article::class, $articleId));
                }
                $lines[] = $line;
            }
            $closure->clearLines();
            $this->em->flush();
            foreach ($lines as $line) {
                $closure->addLine($line);
            }
        }
        $suggester->suggestForClosure($closure);
        $partners->syncClosure($closure);
        $drawer->sync($closure);
        $this->em->flush();

        return $this->json($this->presenter->closure($closure));
    }

    /** Supprime un document envoyé par erreur (photo floue, doublon…) ; validé, son effet sur le stock est annulé. */
    #[Route('/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function delete(int $id, DocumentStorage $storage, ClosureValidator $validator, ServiceDrawer $drawer): JsonResponse
    {
        $document = $this->own(CashClosure::class, $id);
        $this->state->assertOpen($this->cafe(), $document->getBusinessDate());
        $this->assertNotFromTickets($document);
        if (DocumentStatus::Validated === $document->getStatus()) {
            // Document validé annulé : son effet sur le stock est d'abord défait
            $validator->reopen($document);
        }
        $pages = $document->getPages();
        if (null !== $with = $document->getCountedWith()) {
            $document->setCountedWith(null);
            $drawer->sync($with);
        }
        $this->em->remove($document);
        $this->em->flush();
        foreach ($pages as $key) {
            try {
                $storage->delete($key);
            } catch (\Throwable) {
                // Le document est supprimé ; une image restée sur le disque ne gêne pas
            }
        }

        return new JsonResponse(null, Response::HTTP_NO_CONTENT);
    }

    /** Rouvre un document validé pour le corriger : son effet sur le stock est annulé. */
    #[Route('/{id}/reopen', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function reopen(int $id, ClosureValidator $validator): JsonResponse
    {
        $closure = $this->own(CashClosure::class, $id);
        $this->state->assertOpen($this->cafe(), $closure->getBusinessDate());
        $this->assertNotFromTickets($closure);
        $validator->reopen($closure);
        $this->em->flush();

        return $this->json($this->presenter->closure($closure));
    }

    /** Relance la lecture automatique quand elle a échoué ; ce que le gérant a déjà saisi n'est jamais écrasé. */
    #[Route('/{id}/read', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function readAgain(int $id, MessageBusInterface $bus, \App\Service\Billing\PhotoAllowance $photos): JsonResponse
    {
        $closure = $this->own(CashClosure::class, $id);
        if (DocumentStatus::ToVerify !== $closure->getStatus() || null === $closure->getReadingError() || [] === $closure->getPages()) {
            throw new BusinessRuleException(['Ce document n\'a pas besoin d\'être relu.']);
        }
        $photos->assertAvailable($this->cafe(), \count($closure->getPages()), ticket: true);
        $this->uploadQuota?->reserve($this->cafe()->getId(), \count($closure->getPages()), 0);
        $closure->clearLines();
        $closure->setReadingError(null);
        $closure->setStatus(DocumentStatus::Reading);
        $this->em->flush();
        $bus->dispatch(new ReadDocument(ReadDocument::CLOSURE, $id));
        $this->em->refresh($closure);

        return $this->json($this->presenter->closure($closure), Response::HTTP_ACCEPTED);
    }

    #[Route('/{id}/validate', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function validate(int $id, Request $request, ClosureValidator $validator, DocumentChecker $checker, ServiceDrawer $drawer): JsonResponse
    {
        $closure = $this->own(CashClosure::class, $id);
        // Totaux qui ne se recoupent pas : le stock sortirait pour un chiffre différent de celui encaissé
        $mismatch = array_values(array_filter($checker->checkClosure($closure), static fn ($i) => \in_array($i->field, ['totalCollected', 'cashAmount'], true)));
        if ([] !== $mismatch && true !== Payload::fromRequest($request)->bool('confirm')) {
            throw new BusinessRuleException([...array_map(static fn ($i) => $i->message, $mismatch), 'Corrigez les montants, ou confirmez pour valider quand même.']);
        }
        $validator->validate($closure);
        $drawer->sync($closure);
        $this->em->flush();

        return $this->json($this->presenter->closure($closure) + ['stockWarnings' => self::stockWarnings($closure)]);
    }

    /**
     * Produits que la validation a fait passer sous zéro : des ventes sans stock (facture pas encore saisie,
     * erreur de comptage…). Ces ventes sont valorisées à 0, le gérant est prévenu pour corriger.
     *
     * @return list<string>
     */
    /** Une vente faite de tickets se tient seule : elle ne se rouvre pas, on annule le ticket ou la commande avec un motif. */
    private function assertNotFromTickets(CashClosure $closure): void
    {
        if (\App\Service\Orders\ExpressOrders::REGISTER === $closure->getRegister()) {
            throw new BusinessRuleException(['Cette vente regroupe les commandes à table du jour : elle se met à jour toute seule. Pour la corriger, annulez la commande concernée dans « Commandes ».']);
        }
        if (null !== $this->em->getRepository(\App\Entity\RegisterTicket::class)->findOneBy(['closure' => $closure])) {
            throw new BusinessRuleException(['Cette vente regroupe les tickets de caisse du jour : elle ne se rouvre pas. Pour la corriger, annulez le ticket concerné dans « Caisse », avec un motif.']);
        }
    }

    private static function stockWarnings(CashClosure $closure): array
    {
        $products = [];
        foreach ($closure->getLines() as $line) {
            foreach ($line->getArticle()?->getRecipe() ?? [] as $recipe) {
                $product = $recipe->getProduct();
                if ($product->getQuantity() < 0) {
                    $products[$product->getName()] = sprintf('« %s » : stock insuffisant, le stock passe sous zéro. Vérifiez le comptage ou saisissez la facture d\'achat.', $product->getName());
                }
            }
        }

        return array_values($products);
    }

    /** Contrôle de caisse, possible aussi après validation : { countedCash, cardAmount? (ventes comptées par service), openingFloat?, outs?, tips?, reason? } en millimes. */
    #[Route('/{id}/cash-count', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function cashCount(int $id, Request $request, \App\Service\Hr\Tips $tips, \App\Service\Orders\ExpressOrders $orders, ServiceDrawer $drawer, DrawerExpenses $expenses): JsonResponse
    {
        $closure = $this->own(CashClosure::class, $id);
        $this->state->assertOpen($this->cafe(), $closure->getBusinessDate());
        // « Salle et caisse » : un seul tiroir, compté sur la vente de la caisse (qui attend aussi les espèces des tables)
        // Sans vente au comptoir ce jour-là, il n'y a que la vente des tables : c'est elle qui se compte
        if ('room' === $this->cafe()->getSalesMode() && \App\Service\Orders\ExpressOrders::REGISTER === $closure->getRegister()
            && null !== $this->em->getRepository(CashClosure::class)->findOneBy(['cafe' => $this->cafe(), 'businessDate' => $closure->getBusinessDate(), 'register' => \App\Service\Register\RegisterSales::REGISTER])) {
            throw new BusinessRuleException(['En « Salle et caisse », comptez le tiroir une seule fois, sur la vente de la caisse : les espèces des tables y sont déjà attendues.']);
        }
        if (null !== $with = $closure->getCountedWith()) {
            throw new BusinessRuleException([sprintf('Le tiroir a déjà été compté avec le service « %s » : corrigez le montant sur cette vente.', $with->getRegister())]);
        }
        if (null !== $closure->getBusinessDate()) {
            $orders->syncSharedDrawer($this->cafe(), $closure->getBusinessDate());
        }
        $in = Payload::fromRequest($request);
        $counted = $in->positiveInt('countedCash');
        if (null !== $counted && $counted < 0) {
            throw new BusinessRuleException(['Le montant compté ne peut pas être négatif.']);
        }
        // Un employé fait le premier comptage ; seul un gérant peut le corriger ensuite
        if (!$this->isGranted('ROLE_MANAGER') && null !== $closure->getCountedCash()) {
            throw new BusinessRuleException(['La caisse a déjà été comptée. Demandez au gérant de corriger le montant.']);
        }
        $user = $this->getUser();
        if ($in->has('cardAmount') && ServiceDrawer::isService($closure)) {
            $total = (int) $closure->getTotalCollected();
            $card = (int) $in->positiveInt('cardAmount', 0);
            self::assertCard($card, $total);
            $closure->setAmounts($total, $total - $card, $card);
        }
        $closure->setCountedCash($counted, $user instanceof \App\Entity\User ? $user : null);
        if ($in->has('reason')) {
            $reason = $in->string('reason', null, 20);
            if (null !== $reason && !\in_array($reason, ['monnaie', 'depense', 'vente'], true)) {
                throw new BusinessRuleException(['Motif attendu : erreur de monnaie, dépense oubliée ou vente mal comptée.']);
            }
            $closure->setGapReason($reason);
        }
        $drawer->attach($closure);
        // Fond de caisse resté dans le tiroir, et espèces sorties pour payer un achat : notées en dépenses payées en espèces
        $outs = $closure->getDrawerOuts();
        // Tiroir déjà compté sur la vente des tables, avant la première vente au comptoir : ce comptage le remplace
        $tables = 'room' === $this->cafe()->getSalesMode() && \App\Service\Register\RegisterSales::REGISTER === $closure->getRegister()
            ? $this->em->getRepository(CashClosure::class)->findOneBy(['cafe' => $this->cafe(), 'businessDate' => $closure->getBusinessDate(), 'register' => \App\Service\Orders\ExpressOrders::REGISTER]) : null;
        if (null !== $tables && null !== $tables->getCountedCash()) {
            $outs += $tables->getDrawerOuts();
            $tables->setCountedCash(null);
            $tables->setDrawer(null, 0);
        }
        foreach ($in->list('outs') as $o) {
            $amount = (int) $o->positiveInt('amount', 0);
            if ($amount <= 0) {
                continue;
            }
            $category = null !== $o->int('categoryId') ? $this->own(\App\Entity\ExpenseCategory::class, (int) $o->int('categoryId')) : null;
            if (null !== $category?->getSystemKey()) {
                throw new BusinessRuleException(['Choisissez une catégorie de dépense ordinaire pour cette sortie.']);
            }
            $day = $closure->getBusinessDate() ?? new \DateTimeImmutable('today');
            $label = trim((string) $o->string('label', null, 120));
            // Sortie notée par un employé : motif obligatoire et nom de l'employé, pour que le gérant puisse la vérifier
            if (!$this->isGranted('ROLE_MANAGER')) {
                if ('' === $label) {
                    throw new BusinessRuleException(['Écrivez à quoi a servi chaque sortie de caisse : le gérant la vérifiera.']);
                }
                $label .= ' – notée par '.($user instanceof \App\Entity\User ? $user->getDisplayName() : 'un employé').', à vérifier';
            }
            $expenses->create($this->cafe(), mb_substr('' === $label ? 'Sortie de caisse' : $label, 0, 160 - 20).' (sortie de caisse)', $day, $amount, \App\Entity\Expense::FROM_COUNT, $category);
            $outs += $amount;
        }
        $float = $in->has('openingFloat') ? (int) $in->positiveInt('openingFloat', 0) : $closure->getOpeningFloat();
        $closure->setDrawer($float, $outs);
        // Pourboires de la boîte (à part des espèces de la caisse)
        $pool = null;
        if ($in->has('tips')) {
            $pool = $tips->recordForClosure($closure, (int) $in->positiveInt('tips'), $user instanceof \App\Entity\User ? $user : null);
        }
        $this->em->flush();
        // Recompté : les dépenses en espèces notées depuis le premier comptage sortent de ce tiroir
        if (null !== $closure->getCountedCash() && null !== $closure->getBusinessDate() && DayOuts::sync($this->em, $this->cafe(), $closure->getBusinessDate(), [$closure])) {
            $this->em->flush();
        }

        return $this->json($this->presenter->closure($closure) + ['tips' => null === $pool ? null : [
            'amount' => $pool->getAmount(), 'payout' => $pool->getPayout(), 'shares' => $pool->getShares(),
        ]]);
    }

    #[Route('/{id}/pages/{page}', methods: ['GET'], requirements: ['id' => '\d+', 'page' => '\d+'])]
    public function page(int $id, int $page, DocumentStorage $storage): Response
    {
        $pages = $this->own(CashClosure::class, $id)->getPages();
        $key = $pages[$page - 1] ?? throw $this->createNotFoundException();

        return new Response($storage->read($key), 200, InvoiceController::pageHeaders(match (pathinfo($key, \PATHINFO_EXTENSION)) {
            'png' => 'image/png', 'webp' => 'image/webp', 'pdf' => 'application/pdf', default => 'image/jpeg',
        }));
    }
}
