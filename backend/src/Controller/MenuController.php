<?php

namespace App\Controller;

use App\Repository\ArticleRepository;
use App\Repository\CafeRepository;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Menu public ouvert par le QR code : aucune application, aucun compte, aucun traceur.
 * N'affiche que le nom du café, les articles visibles et leurs prix.
 */
final class MenuController extends AbstractController
{
    #[Route('/menu/{token}', name: 'public_menu', requirements: ['token' => '[0-9a-f]{32}'], methods: ['GET'])]
    public function show(string $token, CafeRepository $cafes, ArticleRepository $articles): Response
    {
        $cafe = $cafes->findOneBy(['menuToken' => $token]) ?? throw $this->createNotFoundException();
        if (!$cafe->hasFeature(\App\Enum\Feature::PublicMenu)) {
            throw $this->createNotFoundException();
        }

        $categories = [];
        foreach ($articles->menuFor($cafe) as $article) {
            $categories[$article->getCategory() ?? 'Autres'][] = $article;
        }

        $response = $this->render('menu/show.html.twig', ['cafe' => $cafe, 'categories' => $categories]);
        // Court cache partagé : les prix modifiés apparaissent en moins d'une minute.
        $response->setPublic();
        $response->setMaxAge(60);

        return $response;
    }
}
