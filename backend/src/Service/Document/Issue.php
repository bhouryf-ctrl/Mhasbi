<?php

namespace App\Service\Document;

/**
 * Point à vérifier sur un document : champ incertain ou incohérent.
 */
final class Issue implements \JsonSerializable
{
    public function __construct(
        /** Champ concerné : « total », « lines.2.quantity »... */
        public readonly string $field,
        public readonly string $message,
    ) {
    }

    public function jsonSerialize(): array
    {
        return ['field' => $this->field, 'message' => $this->message];
    }
}
