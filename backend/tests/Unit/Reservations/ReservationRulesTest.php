<?php

namespace App\Tests\Unit\Reservations;

use App\Service\Reservations\Reservations;
use PHPUnit\Framework\TestCase;

final class ReservationRulesTest extends TestCase
{
    public function testLastArrivalIsHalfAnHourBeforeClosing(): void
    {
        $at = static fn (string $t) => new \DateTimeImmutable('2026-12-26 '.$t);
        self::assertTrue(Reservations::isOpenAt('12:00', '23:00', $at('22:30')));
        self::assertFalse(Reservations::isOpenAt('12:00', '23:00', $at('23:00')));
        self::assertFalse(Reservations::isOpenAt('12:00', '23:00', $at('11:45')));
        // Service qui passe minuit
        self::assertTrue(Reservations::isOpenAt('18:00', '01:00', $at('00:30')));
        self::assertFalse(Reservations::isOpenAt('18:00', '01:00', $at('00:45')));
        self::assertFalse(Reservations::isOpenAt('18:00', '01:00', $at('17:00')));
    }

    public function testAfterMidnightBelongsToTheNextMorning(): void
    {
        $saturday = new \DateTimeImmutable('2026-12-26 00:30');
        self::assertSame('2026-12-27 00:30', Reservations::serviceTime('18:00', '01:00', $saturday)->format('Y-m-d H:i'));
        self::assertSame('2026-12-26 20:00', Reservations::serviceTime('18:00', '01:00', new \DateTimeImmutable('2026-12-26 20:00'))->format('Y-m-d H:i'));
        self::assertSame('2026-12-26 00:30', Reservations::serviceTime('00:00', '23:00', $saturday)->format('Y-m-d H:i'));
    }

    public function testTunisianNumberIsWrittenOneWay(): void
    {
        foreach (['20123456', '20 123 456', '+216 20 123 456', '0021620123456', '216.20.123.456'] as $written) {
            self::assertSame('20123456', Reservations::normalizePhone($written), $written);
        }
        self::assertSame('+33612345678', Reservations::normalizePhone('+33 6 12 34 56 78'));
    }
}
