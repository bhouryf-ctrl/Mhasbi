<?php

namespace App\Service\Reading;

/**
 * Ce qui a été lu sur une carte d'identité tunisienne (recto et verso).
 * Rien n'est enregistré : les valeurs servent seulement à remplir le formulaire du contrat.
 */
final class IdCardReading
{
    /** Champs renvoyés au formulaire, dans l'ordre du contrat */
    public const FIELDS = ['name', 'cin', 'cinDate', 'cinPlace', 'birthDate', 'address', 'nationality'];

    /**
     * @param array<string, ?ReadField> $fields
     */
    public function __construct(public readonly bool $readable = false, public readonly array $fields = [])
    {
    }

    /** @return array{readable: bool, fields: array<string, ?string>, uncertain: list<string>} */
    public function toArray(): array
    {
        $values = [];
        $uncertain = [];
        foreach (self::FIELDS as $key) {
            $field = $this->fields[$key] ?? null;
            $values[$key] = null === $field?->value ? null : (string) $field->value;
            if (null !== $values[$key] && $field->confidence < 0.85) {
                $uncertain[] = $key;
            }
        }

        return ['readable' => $this->readable, 'fields' => $values, 'uncertain' => $uncertain];
    }
}
