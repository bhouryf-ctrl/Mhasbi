<?php

namespace App\Service\Reading;

use Anthropic\Client;
use GuzzleHttp\Client as HttpClient;

/**
 * Choisit le service de lecture : Claude si une clé d'API est configurée
 * (variable ANTHROPIC_API_KEY), sinon saisie manuelle.
 */
final class DocumentReaderFactory
{
    public static function create(#[\SensitiveParameter] string $apiKey, string $model): DocumentReader
    {
        if ('' === trim($apiKey)) {
            return new ManualEntryReader();
        }

        return new ClaudeDocumentReader(new Client(apiKey: $apiKey, requestOptions: [
            // Une facture de plusieurs pages peut demander une à deux minutes de lecture
            'transporter' => new HttpClient(['timeout' => 180.0]),
            'maxRetries' => 2,
        ]), '' === trim($model) ? ClaudeDocumentReader::DEFAULT_MODEL : $model);
    }
}
