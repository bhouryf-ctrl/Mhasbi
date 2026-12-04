<?php

namespace App\Exception;

/**
 * Règle métier non respectée (doublon, ligne sans produit...). Renvoyée au client en 422,
 * avec des messages en français destinés au gérant.
 */
class BusinessRuleException extends \DomainException
{
    /** @param list<string> $errors */
    public function __construct(private readonly array $errors)
    {
        parent::__construct(implode(' ', $errors));
    }

    /** @return list<string> */
    public function getErrors(): array
    {
        return $this->errors;
    }
}
