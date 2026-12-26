<?php

namespace App\Service\Onboarding;

use App\Entity\Cafe;
use App\Entity\Employee;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\BusinessType;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Réglages de départ mis au point avec le salon de thé Ettawfik, appliqués à chaque établissement :
 * comptage des ventes ouvert au gérant, planning Matin / Soir par poste, produits contrôlés à chaque service.
 *
 * Appliqués une seule fois par établissement (Cafe::defaultsVersion) : ce que le propriétaire change
 * ensuite n'est jamais écrasé au redémarrage suivant.
 */
final class CafeDefaults
{
    /** À augmenter quand on ajoute un réglage de départ : il sera appliqué aux établissements existants. */
    public const VERSION = 1;

    /** Produits contrôlés à chaque passation : ce qui se casse, se perd ou part sans ticket. */
    private const SHIFT_CHECK = '/chicha|maassel|tabac|jirak|moatter|charbon|aluminium|\b3al\b|verre|\bkes\b|tasse|canette|bouteille|soda|\beau\b/iu';

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /**
     * Applique les réglages manquants ; renvoie la liste de ce qui a été fait (vide si déjà à jour).
     * Un réglage que le propriétaire peut avoir choisi (comptage des ventes) n'est posé qu'à la création
     * ([$newCafe]) : sur un établissement existant, « fermé » peut être son choix.
     */
    public function apply(Cafe $cafe, bool $newCafe = false): array
    {
        if ($cafe->getDefaultsVersion() >= self::VERSION) {
            return [];
        }
        $done = [];

        // 1. Comptage des ventes : ouvert à la création, et confié aux gérants
        if ($newCafe && !$cafe->isSalesCountEnabled()) {
            $managers = array_map(
                static fn (User $u) => $u->getId(),
                array_filter(
                    $this->em->getRepository(User::class)->findBy(['cafe' => $cafe]),
                    static fn (User $u) => AccountRole::Manager === $u->getRole() && $u->isActive(),
                ),
            );
            $cafe->setSalesCount(true, [...$cafe->getSalesCountAccounts(), ...$managers]);
            $done[] = 'comptage des ventes ouvert';
        }

        // 2. Planning par poste
        $employees = $this->em->getRepository(Employee::class)->findBy(['cafe' => $cafe]);
        foreach ($employees as $employee) {
            if ([] === $employee->getPosts() && null !== $employee->getRole() && '' !== trim($employee->getRole())) {
                $employee->setPosts([trim($employee->getRole())]);
            }
        }
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $cafe]);
        if (null === $rules) {
            $rules = new PlanningRules($cafe);
            $rules->update(self::services($cafe->getBusinessType()), 11, 48, 1);
            $this->em->persist($rules);
            $done[] = 'planning par poste';
        } elseif ([] === array_filter($rules->getShifts(), static fn (array $s) => [] !== ($s['posts'] ?? []))) {
            // Règles déjà réglées sans postes : on garde les horaires et l'effectif, on ajoute les postes
            $byKind = [];
            foreach (self::services($cafe->getBusinessType()) as $s) {
                $byKind[$s['kind']] = $s['posts'];
            }
            $shifts = array_map(static function (array $s) use ($byKind): array {
                $posts = $byKind[$s['kind']] ?? $byKind['evening'] ?? reset($byKind);
                // Un poste « principal » prend l'effectif réglé, les autres sont des renforts à 0
                $s['posts'] = array_map(static fn (array $p, int $i) => ['name' => $p['name'], 'staff' => 0 === $i ? $s['staff'] : [0, 0, 0, 0, 0, 0, 0]], $posts, array_keys($posts));

                return $s;
            }, $rules->getShifts());
            $rules->update($shifts, $rules->getMinRestHours(), $rules->getMaxWeeklyHours(), $rules->getRestDaysPerWeek());
            $done[] = 'postes ajoutés au planning';
        }

        // 3. Produits contrôlés à chaque service, si aucun ne l'est encore
        $products = $this->em->getRepository(Product::class)->findBy(['cafe' => $cafe]);
        if ([] === array_filter($products, static fn (Product $p) => $p->isShiftCheck())) {
            $checked = 0;
            foreach ($products as $product) {
                if (1 === preg_match(self::SHIFT_CHECK, $product->getName())) {
                    $product->setShiftCheck(true);
                    ++$checked;
                }
            }
            if ($checked > 0) {
                $done[] = sprintf('%d produit(s) contrôlé(s) à chaque service', $checked);
            }
        }

        $cafe->setDefaultsVersion(self::VERSION);

        return $done;
    }

    /**
     * Services types et postes, selon l'activité.
     *
     * @return list<array{label: string, start: string, end: string, kind: string, staff: list<int>, posts: list<array{name: string, staff: list<int>}>}>
     */
    public static function services(BusinessType $type): array
    {
        [$first, $second] = match ($type) {
            BusinessType::Cafe => [['Matin', '07:00', '15:00', ['Caissier', 'Serveur', 'Comptoir']], ['Soir', '15:00', '23:00', ['Caissier', 'Serveur', 'Comptoir']]],
            BusinessType::Restaurant => [['Midi', '10:00', '15:00', ['Cuisinier', 'Serveur', 'Caissier']], ['Soir', '18:00', '23:00', ['Cuisinier', 'Serveur', 'Caissier']]],
            BusinessType::Bakery => [['Matin', '06:00', '14:00', ['Boulanger', 'Vendeur']], ['Soir', '14:00', '21:00', ['Vendeur']]],
            BusinessType::TeaRoom => [['Matin', '07:00', '15:00', ['Pâtissier', 'Serveur', 'Vendeur']], ['Soir', '15:00', '23:00', ['Serveur', 'Vendeur']]],
            BusinessType::Shop => [['Matin', '08:00', '14:00', ['Vendeur']], ['Soir', '14:00', '21:00', ['Vendeur']]],
            default => [['Matin', '08:00', '14:00', ['Vendeur', 'Caissier']], ['Soir', '14:00', '21:00', ['Vendeur', 'Caissier']]],
        };
        $all = [1, 1, 1, 1, 1, 1, 1];
        $service = static fn (array $s, string $kind) => [
            'label' => $s[0], 'start' => $s[1], 'end' => $s[2], 'kind' => $kind,
            'staff' => array_fill(0, 7, \count($s[3])),
            'posts' => array_map(static fn (string $p) => ['name' => $p, 'staff' => $all], $s[3]),
        ];

        return [$service($first, 'morning'), $service($second, 'evening')];
    }
}
