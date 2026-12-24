<?php

namespace App\Service\Accounting;

use App\Entity\Cafe;
use App\Entity\DeclaredMonth;
use App\Exception\BusinessRuleException;
use Doctrine\ORM\EntityManagerInterface;

/** Mois de TVA déjà déclarés : on n'y change plus rien, la correction se fait sur le mois en cours. */
final class DeclaredMonths
{
    /** @var array<int, array<string, true>> */
    private array $cache = [];

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    public function find(Cafe $cafe, string $month): ?DeclaredMonth
    {
        return $this->em->getRepository(DeclaredMonth::class)->findOneBy(['cafe' => $cafe, 'month' => $month]);
    }

    /** Dernier mois déclaré avant ce mois-ci */
    public function lastBefore(Cafe $cafe, string $month): ?DeclaredMonth
    {
        return $this->em->createQueryBuilder()->select('d')->from(DeclaredMonth::class, 'd')
            ->where('d.cafe = :cafe AND d.month < :m')->setParameter('cafe', $cafe)->setParameter('m', $month)
            ->orderBy('d.month', 'DESC')->setMaxResults(1)->getQuery()->getOneOrNullResult();
    }

    public function isDeclared(Cafe $cafe, \DateTimeInterface $date): bool
    {
        $id = (int) $cafe->getId();
        if (!isset($this->cache[$id])) {
            $months = $this->em->createQueryBuilder()->select('d.month')->from(DeclaredMonth::class, 'd')
                ->where('d.cafe = :cafe')->setParameter('cafe', $cafe)->getQuery()->getSingleColumnResult();
            $this->cache[$id] = array_fill_keys(array_map('strval', $months), true);
        }

        return isset($this->cache[$id][$date->format('Y-m')]);
    }

    public function forget(Cafe $cafe): void
    {
        unset($this->cache[(int) $cafe->getId()]);
    }

    /** Refuse un changement daté d'un mois déjà déclaré */
    public function assertOpen(Cafe $cafe, ?\DateTimeInterface $date, string $what): void
    {
        if (null !== $date && $this->isDeclared($cafe, $date)) {
            throw new BusinessRuleException([sprintf('La TVA de %s est déjà déclarée : %s ne peut plus changer. Notez la correction à la date d\'aujourd\'hui (régularisation sur le mois en cours).', self::label($date), $what)]);
        }
    }

    private static function label(\DateTimeInterface $date): string
    {
        $months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

        return $months[(int) $date->format('n') - 1].' '.$date->format('Y');
    }
}
