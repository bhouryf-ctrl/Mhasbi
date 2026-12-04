<?php

namespace App\Message;

/**
 * Tâche de fond : lire un document scanné.
 */
final class ReadDocument
{
    public const INVOICE = 'invoice';
    public const CLOSURE = 'closure';

    public function __construct(
        public readonly string $type,
        public readonly int $id,
    ) {
    }
}
