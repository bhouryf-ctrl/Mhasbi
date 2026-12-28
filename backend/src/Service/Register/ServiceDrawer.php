<?php

namespace App\Service\Register;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Service\Analytics\SalesHistoryImport;
use App\Service\Orders\ExpressOrders;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Ventes comptées par service (« Matin », « Soir »…) : un seul tiroir pour la journée.
 * Quand le tiroir est compté, il contient aussi les espèces des services pas encore comptés : ils sont
 * rattachés à ce comptage, et leurs espèces y sont attendues en plus (sharedCash).
 * Un ticket photographié pour un service y entre aussi ; celui d'une caisse (1, 2…) a son propre tiroir et se compte seul.
 */
final class ServiceDrawer
{
    private const OTHERS = [RegisterSales::REGISTER, ExpressOrders::REGISTER, SalesHistoryImport::REGISTER];

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    public static function isService(CashClosure $closure): bool
    {
        return !$closure->isCheck() && null !== $closure->getBusinessDate() && ($closure->isForService() || [] === $closure->getPages()) && !\in_array($closure->getRegister(), self::OTHERS, true);
    }

    /**
     * Tiroirs à compter : la caisse d'abord ; sinon chaque ticket photographié et le tiroir commun des services
     * (« Matin », « Soir »…, compté sur le dernier service) ; les tables seules en dernier.
     *
     * @param list<CashClosure> $closures
     *
     * @return list<CashClosure>
     */
    public static function drawers(array $closures): array
    {
        // Un ticket qui vérifie le comptage n'est pas une vente : il n'a pas de tiroir
        $closures = array_values(array_filter($closures, static fn (CashClosure $c) => !$c->isCheck()));
        $till = array_values(array_filter($closures, static fn (CashClosure $c) => RegisterSales::REGISTER === $c->getRegister()));
        if ([] !== $till) {
            return $till;
        }
        $drawers = array_values(array_filter($closures, static fn (CashClosure $c) => ExpressOrders::REGISTER !== $c->getRegister() && !self::isService($c)));
        $services = array_filter($closures, static fn (CashClosure $c) => self::isService($c) && null === $c->getCountedWith());
        $waiting = array_filter($services, static fn (CashClosure $c) => null === $c->getCountedCash());
        $drawers = [...$drawers, ...array_filter($services, static fn (CashClosure $c) => null !== $c->getCountedCash()), ...\array_slice($waiting, -1)];

        return [] !== $drawers ? array_values($drawers) : $closures;
    }

    /** Le tiroir vient d'être compté sur cette vente : les autres services du jour pas encore comptés y sont inclus. */
    public function attach(CashClosure $counted): void
    {
        if (!self::isService($counted)) {
            return;
        }
        foreach ($this->services($counted->getCafe(), $counted->getBusinessDate()) as $c) {
            if ($c !== $counted && null === $c->getCountedCash() && null === $c->getCountedWith()) {
                $c->setCountedWith($counted);
            }
        }
        $this->sync($counted);
    }

    /** Remet à jour les espèces attendues dans le tiroir où cette vente est comptée (vente corrigée, remise, suppression). */
    public function sync(CashClosure $closure): void
    {
        if (!self::isService($closure)) {
            return;
        }
        $services = $this->services($closure->getCafe(), $closure->getBusinessDate());
        foreach ($services as $drawer) {
            $shared = 0;
            foreach ($services as $c) {
                if ($c->getCountedWith() !== $drawer) {
                    continue;
                }
                if (null === $drawer->getCountedCash()) {
                    // Comptage effacé : chaque service redevient « à compter »
                    $c->setCountedWith(null);
                } else {
                    $shared += $c->getExpectedCash() ?? 0;
                }
            }
            $drawer->setSharedCash($shared);
        }
    }

    /**
     * Le tiroir déjà compté plus tôt dans la journée, tant que personne n'a dit ce qui y est resté :
     * sans cette réponse, la monnaie de départ de ce service est inconnue et son écart serait faux.
     */
    public function countedBefore(CashClosure $closure): ?CashClosure
    {
        if (!self::isService($closure) || null !== $closure->getCountedCash() || null !== $closure->getOpeningFloat() || null !== $closure->getCountedWith()) {
            return null;
        }
        $before = array_filter($this->services($closure->getCafe(), $closure->getBusinessDate()),
            static fn (CashClosure $c) => null !== $c->getCountedCash() && $c->getId() < $closure->getId());

        return [] === $before ? null : $before[array_key_last($before)];
    }

    /** @return list<CashClosure> */
    private function services(Cafe $cafe, \DateTimeImmutable $day): array
    {
        return array_values(array_filter(
            $this->em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day], ['id' => 'ASC']),
            self::isService(...),
        ));
    }
}
