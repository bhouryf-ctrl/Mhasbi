<?php

namespace App\Service\Pastrami;

use Anthropic\Client;

/**
 * Pastrami sur l'API Claude (côté serveur uniquement : la clé ne quitte jamais le serveur).
 * Modèle rapide et économique par défaut, effort bas : des réponses courtes de guidage.
 */
final class ClaudePastramiModel implements PastramiModel
{
    public const DEFAULT_MODEL = 'claude-haiku-5-5';

    public function __construct(
        private readonly Client $client,
        private readonly string $model = self::DEFAULT_MODEL,
    ) {
    }

    public function reply(array $system, array $messages, array $tools): array
    {
        $response = $this->client->messages->create(
            model: $this->model,
            maxTokens: 4000,
            system: $system,
            messages: $messages,
            tools: $tools,
            outputConfig: ['effort' => 'low'],
        );
        $blocks = [];
        foreach ($response->content as $block) {
            if ('text' === $block->type) {
                $blocks[] = ['type' => 'text', 'text' => $block->text];
            } elseif ('tool_use' === $block->type) {
                $blocks[] = ['type' => 'tool_use', 'id' => $block->id, 'name' => $block->name, 'input' => (array) $block->input];
            }
        }

        return ['stop' => (string) ($response->stopReason ?? 'end_turn'), 'blocks' => $blocks, 'raw' => $response->content];
    }
}
