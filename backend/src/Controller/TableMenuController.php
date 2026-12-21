<?php

namespace App\Controller;

use App\Api\Payload;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use App\Repository\ArticleRepository;
use App\Repository\DiningTableRepository;
use App\Repository\TableOrderRepository;
use App\Service\Orders\ExpressOrders;
use App\Service\Menu\MenuIllustrations;
use App\Service\Storage\MenuPhotos;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\RateLimiter\RateLimiterFactory;
use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Commande express : la carte ouverte par le QR code d'une table, avec panier et suivi de la commande.
 * Page publique : aucun compte, aucun traceur ; le jeton de la table dit seulement où servir.
 */
final class TableMenuController extends AbstractController
{
    /** Minutes pour envoyer la commande après le scan du QR code : au-delà, il faut le rescanner */
    public const SCAN_MINUTES = 15;

    public function __construct(#[Autowire('%kernel.secret%')] private readonly string $secret)
    {
    }

    #[Route('/menu/t/{token}', name: 'table_menu', requirements: ['token' => '[0-9a-f]{32}'], methods: ['GET'])]
    public function show(string $token, DiningTableRepository $tables, ArticleRepository $articles): Response
    {
        [$table, $ordering] = $this->open($token, $tables);
        $cafe = $table->getCafe();

        $categories = [];
        $photos = [];
        $pictures = [];
        foreach ($articles->menuFor($cafe) as $article) {
            $categories[$article->getCategory() ?? 'Autres'][] = $article;
            // Sans photo de l'établissement : une photo d'illustration selon l'article
            $pictures[$article->getId()] = MenuIllustrations::url(MenuIllustrations::article($article->getName(), $article->getCategory()));
            if (null !== $version = MenuPhotos::version($article)) {
                $photos[$article->getId()] = $version;
            }
        }

        $response = $this->render('orders/table_menu.html.twig', [
            'cafe' => $cafe,
            'table' => $table,
            'categories' => $categories,
            'ordering' => $ordering,
            'maxQuantity' => ExpressOrders::MAX_QUANTITY,
            'photos' => $photos,
            'pictures' => $pictures,
            // Heure du scan, signée : la commande doit partir dans les SCAN_MINUTES
            'session' => $this->session($token, time()),
            'scanMinutes' => self::SCAN_MINUTES,
            'onSite' => $cafe->hasLocation(),
            'radius' => ExpressOrders::ORDER_RADIUS,
        ]);
        // Le panier et le suivi sont propres au téléphone : pas de cache partagé
        $response->setPrivate();
        $response->setMaxAge(0);
        $response->headers->set('Referrer-Policy', 'no-referrer');

        return $response;
    }

    /** Photo d'un article de la carte, réduite pour le téléphone. L'adresse change avec la photo : cache long. */
    #[Route('/menu/t/{token}/articles/{id}/photo', requirements: ['token' => '[0-9a-f]{32}', 'id' => '\d+'], methods: ['GET'])]
    public function photo(string $token, int $id, DiningTableRepository $tables, ArticleRepository $articles, MenuPhotos $photos): Response
    {
        [$table] = $this->open($token, $tables);
        $article = $articles->find($id);
        // Seulement les articles de ce café montrés sur la carte
        if (null === $article || $article->getCafe() !== $table->getCafe() || !$article->isVisibleOnMenu()) {
            throw $this->createNotFoundException();
        }
        $content = $photos->thumbnail($article) ?? throw $this->createNotFoundException();
        $response = new Response($content, 200, ['Content-Type' => 'image/jpeg', 'X-Content-Type-Options' => 'nosniff']);
        $response->setPublic();
        $response->setMaxAge(30 * 86400);
        $response->setImmutable();

        return $response;
    }

    /**
     * La table du QR code, et si elle prend des commandes. Ni commande ni carte en ligne : rien à montrer.
     *
     * @return array{0: \App\Entity\DiningTable, 1: bool}
     */
    private function open(string $token, DiningTableRepository $tables): array
    {
        $table = $tables->findOneBy(['token' => $token]) ?? throw $this->createNotFoundException();
        $cafe = $table->getCafe();
        $ordering = $table->isActive() && $cafe->hasFeature(Feature::ExpressOrder);
        if (!$ordering && !$cafe->hasFeature(Feature::PublicMenu)) {
            throw $this->createNotFoundException();
        }

        return [$table, $ordering];
    }

    /** Envoi de la commande : { lines: [{ articleId, quantity }], note? } → { tracking, status }. */
    #[Route('/menu/t/{token}/orders', requirements: ['token' => '[0-9a-f]{32}'], methods: ['POST'])]
    public function place(
        string $token,
        Request $request,
        DiningTableRepository $tables,
        ExpressOrders $orders,
        RateLimiterFactory $expressOrderLimiter,
    ): JsonResponse {
        $table = $tables->findOneBy(['token' => $token]) ?? throw $this->createNotFoundException();
        // JSON seulement : un formulaire d'un autre site ne peut pas envoyer de commande à la place du client
        if ('json' !== $request->getContentTypeFormat()) {
            return new JsonResponse(['errors' => ['Requête attendue au format JSON.']], Response::HTTP_UNSUPPORTED_MEDIA_TYPE);
        }
        if (!$expressOrderLimiter->create($request->getClientIp() ?? 'inconnu')->consume()->isAccepted()) {
            return new JsonResponse(['errors' => ['Trop de commandes envoyées : patientez quelques minutes ou appelez le serveur.']], Response::HTTP_TOO_MANY_REQUESTS);
        }
        // Page publique, hors /api : les refus sont rendus ici, dans le même format que l'API
        try {
            $in = Payload::fromRequest($request);
            $lines = [];
            foreach ($in->list('lines') as $l) {
                $lines[] = ['articleId' => (int) $l->int('articleId'), 'quantity' => (int) $l->int('quantity', 0)];
            }
            if (\count($lines) > ExpressOrders::MAX_LINES * 2) {
                throw new BusinessRuleException(['Commande trop longue.']);
            }
            if (!$this->sessionIsFresh($token, (string) $in->string('session', ''))) {
                throw new BusinessRuleException([sprintf('Plus de %d minutes depuis le scan : rescannez le QR code de la table pour commander.', self::SCAN_MINUTES)]);
            }
            $order = $orders->place($table, $lines, $in->string('note', null, 500), $in->position('position'));
        } catch (BusinessRuleException $e) {
            return new JsonResponse(['errors' => $e->getErrors()], Response::HTTP_UNPROCESSABLE_ENTITY);
        }

        return new JsonResponse(self::status($order), Response::HTTP_CREATED);
    }

    /** Suivi par le client : l'état de sa commande, et seulement de la sienne. */
    #[Route('/menu/t/{token}/orders/{tracking}', requirements: ['token' => '[0-9a-f]{32}', 'tracking' => '[0-9a-f]{32}'], methods: ['GET'])]
    public function track(string $token, string $tracking, TableOrderRepository $orders, ExpressOrders $service): JsonResponse
    {
        $order = $orders->findOneBy(['trackingToken' => $tracking]);
        if (null === $order || !hash_equals($order->getDiningTable()->getToken(), $token)) {
            throw $this->createNotFoundException();
        }
        $service->expireIfOverdue($order);
        $response = new JsonResponse(self::status($order));
        $response->headers->set('Cache-Control', 'no-store');

        return $response;
    }

    /** Jeton « heure du scan.signature » : le client ne peut pas le rajeunir. */
    private function session(string $token, int $time): string
    {
        return $time.'.'.substr(hash_hmac('sha256', $token.'|'.$time, $this->secret), 0, 32);
    }

    private function sessionIsFresh(string $token, string $session): bool
    {
        $time = (int) strstr($session, '.', true);
        $age = time() - $time;

        return hash_equals($this->session($token, $time), $session) && $age >= -60 && $age <= self::SCAN_MINUTES * 60;
    }

    /** @return array<string, mixed> */
    private static function status(\App\Entity\TableOrder $order): array
    {
        return [
            'tracking' => $order->getTrackingToken(),
            'status' => $order->getStatus()->value,
            'statusLabel' => $order->getStatus()->label(),
            'reason' => $order->getReason(),
            'adjustments' => $order->getAdjustments(),
            'table' => $order->getTableName(),
            'total' => $order->getTotal(),
            'lines' => array_map(static fn ($l) => ['label' => $l->getLabel(), 'quantity' => $l->getQuantity(), 'amount' => $l->getAmount()], $order->getLines()->toArray()),
        ];
    }
}
