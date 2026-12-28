<?php

namespace App\Controller;

use App\Repository\ArticleRepository;
use App\Repository\CafeRepository;
use App\Service\Menu\MenuIllustrations;
use App\Service\Storage\MenuPhotos;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Menu public ouvert par le QR code : aucune application, aucun compte, aucun traceur.
 * N'affiche que le nom du café, les articles visibles, leurs prix et leurs photos.
 */
final class MenuController extends AbstractController
{
    #[Route('/menu/{token}', name: 'public_menu', requirements: ['token' => '[0-9a-f]{32}'], methods: ['GET'])]
    public function show(string $token, CafeRepository $cafes, ArticleRepository $articles, \App\Service\Stock\Availability $availability): Response
    {
        $cafe = $cafes->findOneBy(['menuToken' => $token]) ?? throw $this->createNotFoundException();
        if (!$cafe->hasFeature(\App\Enum\Feature::PublicMenu)) {
            throw $this->createNotFoundException();
        }

        $categories = [];
        $pictures = [];
        $shown = $articles->menuFor($cafe);
        foreach ($shown as $article) {
            $categories[$article->getCategory() ?? 'Autres'][] = $article;
            // La photo de l'établissement si elle existe, sinon une photo d'illustration selon l'article
            $version = MenuPhotos::version($article);
            $pictures[$article->getId()] = null !== $version
                ? sprintf('/menu/%s/articles/%d/photo?v=%s', $token, $article->getId(), $version)
                : MenuIllustrations::url(MenuIllustrations::article($article->getName(), $article->getCategory()));
        }

        $response = $this->render('menu/show.html.twig', ['cafe' => $cafe, 'categories' => \App\Service\Menu\CourseOrder::sort($categories), 'pictures' => $pictures, 'prices' => \App\Service\Menu\TimedPrices::shown($shown), 'states' => $availability->of($cafe, $shown),
            'reservations' => $cafe->hasFeature(\App\Enum\Feature::Reservations) && $cafe->getReservationSettings()['online']]);
        // Court cache partagé : les prix modifiés et les articles indisponibles apparaissent en moins d'une minute.
        $response->setPublic();
        $response->setMaxAge(60);

        return $response;
    }

    /** Photo d'un article de la carte en ligne, réduite pour le téléphone. L'adresse change avec la photo : cache long. */
    #[Route('/menu/{token}/articles/{id}/photo', requirements: ['token' => '[0-9a-f]{32}', 'id' => '\d+'], methods: ['GET'])]
    public function photo(string $token, int $id, CafeRepository $cafes, ArticleRepository $articles, MenuPhotos $photos): Response
    {
        $cafe = $cafes->findOneBy(['menuToken' => $token]) ?? throw $this->createNotFoundException();
        $article = $articles->find($id);
        if (!$cafe->hasFeature(\App\Enum\Feature::PublicMenu) || null === $article || $article->getCafe() !== $cafe || !$article->isVisibleOnMenu()) {
            throw $this->createNotFoundException();
        }
        $content = $photos->thumbnail($article) ?? throw $this->createNotFoundException();
        $response = new Response($content, 200, ['Content-Type' => 'image/jpeg', 'X-Content-Type-Options' => 'nosniff']);
        $response->setPublic();
        $response->setMaxAge(30 * 86400);
        $response->setImmutable();

        return $response;
    }
}
