<?php

namespace App\Service\Pastrami;

use Anthropic\Client;
use GuzzleHttp\Client as HttpClient;
use Symfony\Component\DependencyInjection\Attribute\Autowire;

/**
 * Crée le modèle de Pastrami si la variable ANTHROPIC_API_KEY est renseignée ; sinon null :
 * Pastrami passe en mode « hors service » et répond seulement avec la carte de l'application.
 * Modèle : PASTRAMI_MODEL (claude-haiku-5-5 par défaut).
 */
class PastramiModelFactory
{
    public function __construct(
        #[Autowire(env: 'ANTHROPIC_API_KEY')] #[\SensitiveParameter] private readonly string $apiKey,
        #[Autowire(env: 'default::PASTRAMI_MODEL')] private readonly ?string $model = null,
    ) {
    }

    public function create(): ?PastramiModel
    {
        if ('' === trim($this->apiKey)) {
            return null;
        }

        return new ClaudePastramiModel(new Client(apiKey: $this->apiKey, requestOptions: [
            // Un guide doit répondre vite : au-delà, réponse de la carte
            'transporter' => new HttpClient(['timeout' => 45.0]),
            'maxRetries' => 1,
        ]), '' === trim((string) $this->model) ? ClaudePastramiModel::DEFAULT_MODEL : trim((string) $this->model));
    }
}
