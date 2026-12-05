<?php

namespace App\Enum;

/**
 * Rôle d'un compte dans son établissement.
 * Hiérarchie (security.yaml) : propriétaire ⊃ gérant ⊃ employé.
 */
enum AccountRole: string
{
    case Owner = 'owner';
    case Manager = 'manager';
    case Employee = 'employee';

    public function securityRole(): string
    {
        return match ($this) {
            self::Owner => 'ROLE_OWNER',
            self::Manager => 'ROLE_MANAGER',
            self::Employee => 'ROLE_EMPLOYEE',
        };
    }

    public function label(): string
    {
        return match ($this) {
            self::Owner => 'Propriétaire',
            self::Manager => 'Gérant',
            self::Employee => 'Employé',
        };
    }

    public static function fromSecurityRoles(array $roles): ?self
    {
        foreach (self::cases() as $role) {
            if (\in_array($role->securityRole(), $roles, true)) {
                return $role;
            }
        }

        return null;
    }
}
