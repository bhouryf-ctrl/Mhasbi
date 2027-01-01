<?php

namespace App\Service\Reading;

use Anthropic\Client;
use GuzzleHttp\Client as HttpClient;
use Psr\Log\LoggerInterface;

/**
 * Choisit le service de lecture : Claude si une clé d'API est configurée (variable ANTHROPIC_API_KEY),
 * sinon la lecture sur notre serveur si elle y est installée (variable LOCAL_READER_PYTHON, donnée par le Dockerfile),
 * sinon saisie manuelle. Avec HANDWRITING_API_KEY, les factures que notre serveur ne sait pas lire partent à un
 * modèle bon marché ; cette clé n'allume rien d'autre (ni Pastrami, ni l'assistant du site).
 */
final class DocumentReaderFactory
{
    public const HANDWRITING_MODEL = 'claude-haiku-5-5';

    public static function create(#[\SensitiveParameter] string $apiKey, string $model, string $localPython = '', #[\SensitiveParameter] string $handwritingKey = '', string $handwritingModel = '', ?LoggerInterface $logger = null): DocumentReader
    {
        if ('' === trim($apiKey)) {
            if ('' === trim($localPython)) {
                return new ManualEntryReader();
            }
            // Après le site : une lecture ne doit pas ralentir ceux qui travaillent
            $local = new LocalDocumentReader(['nice', '-n', '10', $localPython, \dirname(__DIR__, 3).'/reader/lire.py']);

            return '' === trim($handwritingKey) ? $local : new HandwritingReader(
                $local,
                new ClaudeDocumentReader(self::client(trim($handwritingKey), 180.0, 2), trim($handwritingModel) ?: self::HANDWRITING_MODEL),
                $logger,
            );
        }

        return new ClaudeDocumentReader(
            // Une facture de plusieurs pages peut demander une à deux minutes de lecture
            self::client($apiKey, 180.0, 2),
            '' === trim($model) ? ClaudeDocumentReader::DEFAULT_MODEL : $model,
            // Un très long ticket : jusqu'à dix minutes, lu en tâche de fond ; une relance paierait la lecture une fois de plus
            self::client($apiKey, 600.0, 1),
        );
    }

    private static function client(#[\SensitiveParameter] string $apiKey, float $timeout, int $retries): Client
    {
        return new Client(apiKey: $apiKey, requestOptions: ['transporter' => new HttpClient(['timeout' => $timeout]), 'maxRetries' => $retries]);
    }
}
