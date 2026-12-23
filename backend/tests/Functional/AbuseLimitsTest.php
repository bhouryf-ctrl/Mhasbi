<?php

namespace App\Tests\Functional;

/** Plafonds contre les abus : photos lues par l'IA, invitations d'équipe, réservations en ligne fantômes. */
final class AbuseLimitsTest extends ApiTestCase
{
    public function testPhotosPerDayAreCappedPerCafe(): void
    {
        $this->loginAs($this->createCafe('Café Photos'));
        $this->upload('/api/invoices', 100);
        self::assertResponseStatusCodeSame(202);
        $this->upload('/api/invoices', 50);
        self::assertResponseStatusCodeSame(202);
        $refused = $this->upload('/api/invoices', 1);
        self::assertResponseStatusCodeSame(429);
        self::assertStringContainsString('Limite du jour', implode(' ', $refused['errors'] ?? []));

        // Un autre café n'est pas touché
        $this->loginAs($this->createCafe('Café Voisin'));
        $this->upload('/api/invoices', 1);
        self::assertResponseStatusCodeSame(202);
    }

    public function testTeamInvitationsPerDayAreCapped(): void
    {
        $this->loginAs($this->createCafe('Café Équipe'));
        for ($i = 1; $i <= 30; ++$i) {
            $this->api('POST', '/api/accounts', ['email' => sprintf('membre%d@example.test', $i), 'name' => 'Membre '.$i, 'role' => 'employee']);
            self::assertResponseIsSuccessful();
        }
        $this->api('POST', '/api/accounts', ['email' => 'membre31@example.test', 'name' => 'Membre 31', 'role' => 'employee']);
        self::assertResponseStatusCodeSame(422);
    }
}
