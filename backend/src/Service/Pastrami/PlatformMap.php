<?php

namespace App\Service\Pastrami;

use App\Entity\Cafe;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\Feature;
use App\Service\Trade\Lexicon;
use Symfony\Component\DependencyInjection\Attribute\Autowire;

/**
 * Carte de l'application (config/pastrami/platform_map.json) : écrans, boutons montrables, étapes,
 * mots des utilisateurs, visites guidées. Pastrami ne parle que de ce qui y figure, filtré selon
 * le rôle du compte et la formule de l'établissement.
 */
final class PlatformMap
{
    /** @var array{screens: list<array<string, mixed>>, tours: list<array<string, mixed>>, navigation?: string}|null */
    private ?array $map = null;

    public function __construct(
        #[Autowire('%kernel.project_dir%/config/pastrami/platform_map.json')] private readonly string $path,
    ) {
    }

    /** @return list<array<string, mixed>> tous les écrans, sans filtre */
    public function screens(): array
    {
        return $this->load()['screens'];
    }

    /** Comment l'application est rangée : les sections du menu que cette activité a vraiment. */
    public function navigation(Cafe $cafe): string
    {
        $reservations = Feature::Reservations->existsFor($cafe->getBusinessType()) ? 'Réservations (carnet, demandes en ligne, tables), ' : '';

        return str_replace('{reservations}', $reservations, (string) ($this->load()['navigation'] ?? ''));
    }

    /** @return list<array<string, mixed>> */
    public function tours(): array
    {
        return $this->load()['tours'];
    }

    /**
     * Écrans que ce compte peut ouvrir, avec « locked » quand une autre formule les ouvrirait
     * (montrés seulement au propriétaire, comme dans le menu).
     *
     * @return list<array<string, mixed>>
     */
    public function forUser(User $user, Cafe $cafe): array
    {
        $role = self::role($user);
        $out = [];
        foreach ($this->screens() as $screen) {
            if (!\in_array($role, $screen['roles'], true)) {
                continue;
            }
            if (($screen['money'] ?? false) && !$cafe->showsMoneyTo($user)) {
                continue;
            }
            if ('payroll' === $screen['id'] && 'owner' !== $role) {
                continue;
            }
            $locked = false;
            if (null !== $screen['feature'] && !$cafe->hasFeature(Feature::from($screen['feature']))) {
                if ('owner' !== $role || !\in_array($screen['feature'], $cafe->getLockedFeatures(), true)) {
                    continue;
                }
                $locked = true;
            }
            // Ce qu'un employé ne peut pas faire n'apparaît pas pour lui
            if ('count' === $screen['id'] && !$locked && !$cafe->allowsSalesCount($user)) {
                continue;
            }
            if ('employee' === $role && 'handover' === $screen['id'] && !$cafe->allowsHandover($user)) {
                continue;
            }
            if ('leak' === $screen['id'] && !$cafe->hasFeature(Feature::LeakTeam)) {
                $screen['actions'] = array_values(array_filter($screen['actions'], static fn ($a) => 'leak.team' !== $a['guide_id']));
            }
            $out[] = ['locked' => $locked] + self::inWordsOf($cafe, $screen);
        }

        return $out;
    }

    /**
     * L'écran avec les mots de l'activité : la carte dit « Articles et prix », le menu d'une épicerie « Produits et prix ».
     *
     * @param array<string, mixed> $screen
     *
     * @return array<string, mixed>
     */
    private static function inWordsOf(Cafe $cafe, array $screen): array
    {
        $words = Lexicon::for($cafe->getBusinessType());
        if ('Carte et salle' === $screen['group']) {
            $screen['group'] = $words['menuGroup'];
        }
        $say = ['Articles et prix' => $words['listTitle'], 'Nouvel article' => $words['addItem'], 'ajouter un article à la carte' => 'ajouter un article',
            'la carte en ligne' => 'la page « '.$words['onlineList'].' »', 'carte en ligne, langue' => mb_strtolower($words['onlineList']).', langue'];
        array_walk_recursive($screen, static function (mixed &$value, string|int $key) use ($say): void {
            if (\is_string($value) && !\in_array($key, ['id', 'guide_id', 'feature'], true)) {
                $value = strtr($value, $say);
            }
        });

        return $screen;
    }

    /** @return list<array<string, mixed>> visites dont tous les écrans sont ouverts à ce compte */
    public function toursForUser(User $user, Cafe $cafe): array
    {
        $open = array_column(array_filter($this->forUser($user, $cafe), static fn ($s) => !$s['locked']), null, 'id');

        return array_values(array_filter($this->tours(), static fn ($t) => [] === array_filter($t['steps'], static fn ($s) => !isset($open[$s['screen']]))));
    }

    /** @param list<array<string, mixed>> $screens */
    public static function find(array $screens, string $id): ?array
    {
        foreach ($screens as $s) {
            if ($s['id'] === $id) {
                return $s;
            }
        }

        return null;
    }

    /** @param list<array<string, mixed>> $screens */
    public static function hasGuide(array $screens, string $screenId, string $guideId): bool
    {
        $screen = self::find($screens, $screenId);

        return null !== $screen && \in_array($guideId, array_column($screen['actions'], 'guide_id'), true);
    }

    public static function role(User $user): string
    {
        return match ($user->getRole()) {
            AccountRole::Owner => 'owner',
            AccountRole::Employee => 'employee',
            default => 'manager',
        };
    }

    /** @return array{screens: list<array<string, mixed>>, tours: list<array<string, mixed>>} */
    private function load(): array
    {
        return $this->map ??= json_decode((string) file_get_contents($this->path), true, 512, \JSON_THROW_ON_ERROR);
    }
}
