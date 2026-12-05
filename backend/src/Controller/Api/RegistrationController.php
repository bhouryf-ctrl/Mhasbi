<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\ApiToken;
use App\Enum\BusinessType;
use App\Exception\BusinessRuleException;
use App\Repository\UserRepository;
use App\Service\Onboarding\CafeOnboarding;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\RateLimiter\RateLimiterFactory;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Inscription depuis l'application : un gérant crée son établissement en choisissant son activité.
 */
final class RegistrationController extends AbstractController
{
    public const MIN_PASSWORD_LENGTH = 12;

    /** Activités proposées à l'inscription : [{ value, label }]. */
    #[Route('/api/business-types', methods: ['GET'])]
    public function businessTypes(): JsonResponse
    {
        return $this->json(array_map(
            static fn (BusinessType $t) => ['value' => $t->value, 'label' => $t->label(), 'transformsProducts' => $t->transformsProducts()],
            BusinessType::cases(),
        ));
    }

    /**
     * { name, businessType, email, password } → { token, expiresAt, cafe }, comme /api/login.
     */
    #[Route('/api/register', methods: ['POST'])]
    public function register(
        Request $request,
        CafeOnboarding $onboarding,
        UserRepository $users,
        EntityManagerInterface $em,
        RateLimiterFactory $registrationLimiter,
    ): JsonResponse {
        if (!$registrationLimiter->create($request->getClientIp() ?? 'inconnu')->consume()->isAccepted()) {
            return $this->json(['errors' => ['Trop d\'inscriptions depuis cette connexion : réessayez dans une heure.']], Response::HTTP_TOO_MANY_REQUESTS);
        }

        $in = Payload::fromRequest($request);
        $errors = [];
        $name = trim((string) $in->string('name', '', 120));
        if ('' === $name) {
            $errors[] = 'Indiquez le nom de votre établissement.';
        }
        $type = BusinessType::tryFrom((string) $in->string('businessType'));
        if (null === $type) {
            $errors[] = 'Choisissez votre activité.';
        }
        $email = mb_strtolower(trim((string) $in->string('email', '', 180)));
        if (false === filter_var($email, \FILTER_VALIDATE_EMAIL)) {
            $errors[] = 'Adresse e-mail invalide.';
        }
        $password = (string) $in->string('password', '', 4096);
        if (mb_strlen($password) < self::MIN_PASSWORD_LENGTH) {
            $errors[] = sprintf('Le mot de passe doit faire au moins %d caractères.', self::MIN_PASSWORD_LENGTH);
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
        if (null !== $users->findOneBy(['email' => $email])) {
            // Message neutre : ne confirme pas qu'un compte existe à une personne qui chercherait des adresses
            throw new BusinessRuleException(['Inscription impossible avec cette adresse. Si vous avez déjà un compte, connectez-vous.']);
        }

        $manager = $onboarding->create($name, $email, $password, $type);
        [$apiToken, $plain] = ApiToken::issue($manager);
        $em->persist($apiToken);
        $em->flush();

        return $this->json([
            'token' => $plain,
            'expiresAt' => $apiToken->getExpiresAt()->format(\DATE_ATOM),
            'cafe' => $manager->getCafe()?->getName(),
        ], Response::HTTP_CREATED);
    }
}
