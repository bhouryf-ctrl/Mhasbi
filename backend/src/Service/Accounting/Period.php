<?php

namespace App\Service\Accounting;

use App\Exception\BusinessRuleException;

/**
 * Période d'un état : un mois (AAAA-MM), bornes incluses.
 */
final class Period
{
    private function __construct(
        public readonly \DateTimeImmutable $from,
        public readonly \DateTimeImmutable $to,
    ) {
    }

    public static function month(?string $month): self
    {
        $month ??= (new \DateTimeImmutable('today'))->format('Y-m');
        $start = \DateTimeImmutable::createFromFormat('!Y-m-d', $month.'-01');
        if (false === $start || $start->format('Y-m') !== $month) {
            throw new BusinessRuleException(['Mois au format AAAA-MM attendu.']);
        }

        return new self($start, $start->modify('last day of this month'));
    }

    /** Plusieurs mois entiers, du mois $from au mois $to inclus (au plus 24 mois). */
    public static function months(string $from, string $to): self
    {
        $start = self::month($from)->from;
        $end = self::month($to)->to;
        if ($end < $start) {
            [$start, $end] = [self::month($to)->from, self::month($from)->to];
        }
        if ($start->modify('+24 months') <= $end) {
            throw new BusinessRuleException(['Choisissez une période de 24 mois au plus.']);
        }

        return new self($start, $end);
    }

    /** Période quelconque (jours inclus), pour les soldes reportés : sans limite de durée. */
    public static function between(\DateTimeImmutable $from, \DateTimeImmutable $to): self
    {
        return new self($from->setTime(0, 0), $to->setTime(0, 0));
    }

    public function previous(): self
    {
        $start = $this->from->modify('first day of previous month');

        return new self($start, $start->modify('last day of this month'));
    }

    public function sameMonthLastYear(): self
    {
        $start = $this->from->modify('-1 year');

        return new self($start, $start->modify('last day of this month'));
    }

    public function label(): string
    {
        return $this->from->format('Y-m');
    }

    public function contains(?\DateTimeImmutable $date): bool
    {
        return null !== $date && $date >= $this->from && $date <= $this->to;
    }
}
