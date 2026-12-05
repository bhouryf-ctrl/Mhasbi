<?php

namespace App\Repository;

use Doctrine\Common\Collections\ArrayCollection;
use Doctrine\ORM\Query\Parameter;

/**
 * Paramètres nommés pour QueryBuilder::setParameters() (Doctrine ORM 3 attend une collection).
 */
final class QueryParams
{
    /**
     * @param array<string, mixed> $params
     *
     * @return ArrayCollection<int, Parameter>
     */
    public static function of(array $params): ArrayCollection
    {
        return new ArrayCollection(array_map(
            static fn (string $name, mixed $value) => new Parameter($name, $value, $value instanceof \DateTimeImmutable ? 'date_immutable' : null),
            array_keys($params),
            $params,
        ));
    }
}
