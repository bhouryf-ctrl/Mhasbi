<?php

namespace App\Service\Accounting;

use App\Entity\Cafe;
use Doctrine\DBAL\ArrayParameterType;
use Doctrine\DBAL\ParameterType;
use Doctrine\ORM\EntityManagerInterface;

/** Taux de TVA des ventes déjà validées quand le taux d'un article change. */
final class SalesVat
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /**
     * Le nouveau taux vaut pour les ventes du mois en cours et les suivantes ; les mois passés gardent le leur.
     * Un article à 0 % est un article sans taux renseigné : ses ventes passées sont complétées aussi.
     * Un mois déclaré ne bouge jamais.
     *
     * @param list<int> $articleIds
     */
    public function articleRateChanged(Cafe $cafe, array $articleIds, int $old, int $new): void
    {
        if ([] === $articleIds || $old === $new) {
            return;
        }
        $this->em->getConnection()->executeStatement(
            'UPDATE sale_line SET vat_rate = :new FROM cash_closure c
             WHERE c.id = sale_line.closure_id AND c.cafe_id = :cafe AND sale_line.article_id IN (:articles) AND sale_line.vat_rate IS NOT NULL
               AND (c.business_date >= :month OR (:old = 0 AND sale_line.vat_rate = 0))
               AND NOT EXISTS (SELECT 1 FROM declared_month d WHERE d.cafe_id = c.cafe_id AND d.month = TO_CHAR(c.business_date, \'YYYY-MM\'))',
            ['new' => $new, 'old' => $old, 'cafe' => $cafe->getId(), 'articles' => $articleIds, 'month' => (new \DateTimeImmutable('first day of this month'))->format('Y-m-d')],
            ['new' => ParameterType::INTEGER, 'old' => ParameterType::INTEGER, 'articles' => ArrayParameterType::INTEGER],
        );
    }
}
