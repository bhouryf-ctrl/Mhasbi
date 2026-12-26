<?php

namespace App\Controller\Api;

use App\Entity\FloorPlanImport;
use App\Exception\BusinessRuleException;
use App\Message\ReadFloorPlan;
use App\Service\Reading\PhotoPreparer;
use App\Service\Room\FloorPlanReading;
use App\Service\Storage\DocumentStorage;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Exception\NotFoundHttpException;
use Symfony\Component\Messenger\MessageBusInterface;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Plan de salle lu sur une photo : envoi, attente, proposition à vérifier. Seule l'image part au service d'IA.
 * Le plan enregistré ne change que par PUT /api/tables/plan, quand le gérant enregistre.
 */
#[Route('/api/tables/plan-import')]
final class FloorPlanImportController extends ApiController
{
    use DocumentUploads;

    /** Image ou PDF d'une page (champ « pages[] ») */
    #[Route('', methods: ['POST'])]
    public function send(Request $request, DocumentStorage $storage, FloorPlanReading $reading, MessageBusInterface $bus): JsonResponse
    {
        $cafe = $this->cafe();
        if (null === $reading->reader($cafe)) {
            throw new BusinessRuleException(['La lecture du plan en photo n\'est pas ouverte : placez vos tables à la main.']);
        }
        if (0 === $reading->leftThisMonth($cafe)) {
            throw new BusinessRuleException([sprintf('%d plans lus ce mois-ci, c\'est la limite. Placez vos tables à la main, ou réessayez le mois prochain.', FloorPlanReading::PER_MONTH)]);
        }
        if (1 !== \count($request->files->all('pages')) && [] !== $request->files->all('pages')) {
            throw new BusinessRuleException(['Envoyez une seule image : la feuille entière, ou un PDF.']);
        }
        [$file] = $this->storePages($request, $storage, (int) $cafe->getId());
        $this->discard($storage);
        $import = new FloorPlanImport($cafe, $file);
        $this->em->persist($import);
        $this->em->flush();
        $bus->dispatch(new ReadFloorPlan((int) $import->getId()));

        return $this->json($this->view($import), 201);
    }

    /** Dernier plan envoyé, tant qu'il n'est ni enregistré ni abandonné */
    #[Route('', methods: ['GET'])]
    public function show(): JsonResponse
    {
        $import = $this->current();

        return $this->json(['import' => null === $import ? null : $this->view($import)]);
    }

    /** L'image telle qu'elle a été lue (tournée dans le bon sens), pour entourer les tables trouvées */
    #[Route('/image', methods: ['GET'])]
    public function image(DocumentStorage $storage): Response
    {
        $bytes = $storage->read((string) ($this->current()?->getFile() ?? throw new NotFoundHttpException()));
        $type = (new \finfo(\FILEINFO_MIME_TYPE))->buffer($bytes) ?: '';
        if (!str_starts_with($type, 'image/')) {
            throw new NotFoundHttpException();
        }
        [$bytes, $type] = PhotoPreparer::prepare($bytes, $type);

        return new Response($bytes, 200, ['Content-Type' => $type, 'Cache-Control' => 'private, no-store', 'X-Content-Type-Options' => 'nosniff']);
    }

    /** Plan enregistré ou abandonné : l'image et la proposition sont effacées */
    #[Route('', methods: ['DELETE'])]
    public function close(DocumentStorage $storage): JsonResponse
    {
        $this->discard($storage);
        $this->em->flush();

        return $this->json(['import' => null]);
    }

    private function discard(DocumentStorage $storage): void
    {
        foreach ($this->em->getRepository(FloorPlanImport::class)->findBy(['cafe' => $this->cafe()]) as $import) {
            if (null !== $import->getFile()) {
                $storage->delete($import->getFile());
            }
            if (FloorPlanImport::CLOSED !== $import->getStatus()) {
                $import->close();
            }
        }
    }

    private function current(): ?FloorPlanImport
    {
        $import = $this->em->getRepository(FloorPlanImport::class)->findOneBy(['cafe' => $this->cafe()], ['id' => 'DESC']);

        return null === $import || FloorPlanImport::CLOSED === $import->getStatus() ? null : $import;
    }

    /** @return array<string, mixed> */
    private function view(FloorPlanImport $import): array
    {
        return [
            'id' => $import->getId(),
            'status' => $import->getStatus(),
            // file, limit, service ou unreadable
            'error' => $import->getError(),
            'isImage' => !str_ends_with((string) $import->getFile(), '.pdf'),
            'result' => $import->getResult(),
        ];
    }
}
