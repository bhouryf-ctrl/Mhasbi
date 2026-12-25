<?php

namespace App\Tests\Functional;

use App\Enum\BusinessType;
use App\Command\SeedDemoCommand;
use App\Entity\Cafe;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Bundle\FrameworkBundle\Console\Application;
use Symfony\Component\Console\Tester\CommandTester;
use Symfony\Component\Routing\RouterInterface;

/**
 * Séparation des données entre cafés : le propriétaire d'un autre café essaie chaque adresse de l'API
 * qui désigne une fiche par son numéro (lire, modifier, supprimer) avec les fiches du café de démonstration.
 * Toutes doivent répondre « introuvable » (ou « interdit »), et les fiches ne doivent pas changer.
 *
 * Le lien entre une adresse et le type de fiche est lu dans le contrôleur (appel à own(Classe::class, $param)) :
 * une nouvelle adresse est donc vérifiée sans toucher à ce test.
 */
final class CafeIsolationTest extends ApiTestCase
{

    public function testAnotherCafeCannotReachAnyRecordOfTheDemoCafe(): void
    {
        $container = static::getContainer();
        $em = $container->get(EntityManagerInterface::class);
        $tester = new CommandTester((new Application(static::$kernel))->find('app:demo:seed'));
        $tester->execute(['--password' => self::PASSWORD]);
        $demo = $em->getRepository(User::class)->findOneBy(['email' => SeedDemoCommand::EMAIL])?->getCafe();
        self::assertInstanceOf(Cafe::class, $demo);
        // Salon de thé : toutes les fonctions existent, réservations comprises
        $demo->setBusinessType(BusinessType::TeaRoom);
        $em->flush();

        // Fiches que la démonstration ne crée pas : tables, réservation, partenaire, pourboires
        $this->loginAs($em->getRepository(User::class)->findOneBy(['email' => SeedDemoCommand::EMAIL]));
        $this->api('PUT', '/api/tables', ['count' => 2]);
        $this->api('POST', '/api/reservations', ['name' => 'Client', 'phone' => '98765432', 'partySize' => 2, 'startsAt' => \App\Service\Reservations\Reservations::now()->modify('+2 days')->format('Y-m-d').'T20:30']);
        $this->api('POST', '/api/partners', ['name' => 'Club', 'code' => 'CLUB10', 'discountType' => 'percent', 'discountValue' => 10]);
        $this->api('POST', '/api/tips', ['date' => (new \DateTimeImmutable('yesterday'))->format('Y-m-d'), 'amount' => 100, 'method' => 'equal']);

        $this->loginAs($this->createCafe('Salon voisin', type: BusinessType::TeaRoom));

        $classes = [];
        foreach ($em->getMetadataFactory()->getAllMetadata() as $meta) {
            $classes[$meta->getReflectionClass()->getShortName()] = $meta;
        }

        $checked = 0;
        $leaks = [];
        foreach ($container->get(RouterInterface::class)->getRouteCollection() as $name => $route) {
            $path = $route->getPath();
            $controller = (string) $route->getDefault('_controller');
            if (!str_starts_with($path, '/api/') || !str_contains($path, '{') || !str_contains($controller, '::')) {
                continue;
            }
            [$class, $method] = explode('::', $controller);
            $source = $this->source(new \ReflectionMethod($class, $method));
            $url = $path;
            $ok = true;
            foreach ($route->compile()->getPathVariables() as $param) {
                if (1 !== preg_match('/own\((\w+)::class, \$'.$param.'\b/', $source, $m) || !isset($classes[$m[1]])) {
                    $ok = false;
                    break;
                }
                $meta = $classes[$m[1]];
                if (!$meta->hasAssociation('cafe')) {
                    $ok = false;
                    break;
                }
                $record = $em->getRepository($meta->getName())->findOneBy(['cafe' => $demo]);
                if (null === $record) {
                    $ok = false;
                    break;
                }
                $url = str_replace('{'.$param.'}', (string) $meta->getIdentifierValues($record)[$meta->getSingleIdentifierFieldName()], $url);
            }
            if (!$ok) {
                continue;
            }
            foreach ($route->getMethods() ?: ['GET'] as $verb) {
                $this->api($verb, $url, 'GET' === $verb ? null : []);
                $status = $this->client->getResponse()->getStatusCode();
                ++$checked;
                if (!\in_array($status, [403, 404], true)) {
                    $leaks[] = sprintf('%s %s (%s) → %d', $verb, $url, $name, $status);
                }
            }
        }

        self::assertSame([], $leaks, 'Adresses qui laissent passer un autre café :'."\n".implode("\n", $leaks));
        self::assertGreaterThan(60, $checked, 'Le test doit couvrir la plupart des adresses à numéro.');
    }

    private function source(\ReflectionMethod $method): string
    {
        $lines = file((string) $method->getFileName());

        return implode('', \array_slice($lines, $method->getStartLine() - 1, $method->getEndLine() - $method->getStartLine() + 1));
    }
}
