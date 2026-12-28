<?php

namespace App\Entity;

use App\Enum\AccountRole;
use App\Repository\UserRepository;
use Doctrine\ORM\Mapping as ORM;
use Symfony\Component\Security\Core\User\PasswordAuthenticatedUserInterface;
use Symfony\Component\Security\Core\User\UserInterface;

/**
 * Compte d'un établissement (propriétaire, gérant ou employé, voir AccountRole)
 * ou administrateur de la plateforme (ROLE_ADMIN, sans établissement).
 */
#[ORM\Entity(repositoryClass: UserRepository::class)]
#[ORM\Table(name: '`user`')]
class User implements UserInterface, PasswordAuthenticatedUserInterface
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(length: 180, unique: true)]
    private string $email;

    /** @var list<string> */
    #[ORM\Column]
    private array $roles = [];

    #[ORM\Column]
    private string $password = '';

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'CASCADE')]
    private ?Cafe $cafe;

    /**
     * Compte principal du propriétaire de plusieurs établissements. Chaque établissement ajouté a son propre compte,
     * pour que ses données restent séparées ; le nom, l'adresse, le mot de passe et la double authentification sont ceux du principal.
     */
    #[ORM\ManyToOne(targetEntity: self::class)]
    #[ORM\JoinColumn(nullable: true, onDelete: 'CASCADE')]
    private ?User $main = null;

    /** Double authentification : clé de l'application d'authentification (en attente tant que totpEnabledAt est vide). */
    #[ORM\Column(length: 64, nullable: true)]
    private ?string $totpSecret = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $totpEnabledAt = null;

    /** Dernier pas de temps accepté : un code ne sert qu'une fois. */
    #[ORM\Column(nullable: true)]
    private ?int $totpLastStep = null;

    /** Nom affiché (« Amira », « Sami – caisse soir »). */
    #[ORM\Column(length: 80, nullable: true)]
    private ?string $name = null;

    /** Personne du planning qui utilise ce compte : elle y voit ses services. */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Employee $employee = null;

    /** Un compte désactivé ne peut plus se connecter ; son historique reste. */
    #[ORM\Column(options: ['default' => true])]
    private bool $active = true;

    /** Mot de passe provisoire donné par le propriétaire : à changer avant de continuer. */
    #[ORM\Column(options: ['default' => false])]
    private bool $mustChangePassword = false;

    /** Reçoit le résumé de la journée par e-mail, chaque soir. */
    #[ORM\Column(options: ['default' => false])]
    private bool $eveningSummary = false;

    /** Briefing du matin de Pastrami : activé, heure à partir de laquelle il s'ouvre, dernier jour montré. */
    #[ORM\Column(options: ['default' => true])]
    private bool $briefingEnabled = true;

    #[ORM\Column(type: 'smallint', options: ['default' => 0])]
    private int $briefingFrom = 0;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $briefingShownOn = null;

    /** Le créateur de l'établissement en est le propriétaire. */
    public function __construct(string $email, ?Cafe $cafe, AccountRole $role = AccountRole::Owner)
    {
        $this->email = mb_strtolower($email);
        $this->cafe = $cafe;
        $this->roles = $cafe ? [$role->securityRole()] : ['ROLE_ADMIN'];
        $this->eveningSummary = null !== $cafe && AccountRole::Owner === $role;
    }

    /** Compte du même propriétaire dans un autre de ses établissements ; on y entre depuis l'application, jamais par la connexion. */
    public static function linkedTo(self $main, Cafe $cafe): self
    {
        $user = new self(sprintf('%s@etablissement.invalid', bin2hex(random_bytes(12))), $cafe);
        $user->main = $main->getMain();

        return $user;
    }

    public function isLinked(): bool
    {
        return null !== $this->main;
    }

    /** Le compte qui porte le mot de passe : celui-ci, ou le principal. */
    public function getMain(): self
    {
        return $this->main ?? $this;
    }

    public function getRole(): ?AccountRole
    {
        return AccountRole::fromSecurityRoles($this->roles);
    }

    public function setRole(AccountRole $role): static
    {
        $this->roles = [$role->securityRole()];

        return $this;
    }

    public function getName(): ?string
    {
        if (null !== $this->main) {
            return $this->main->getName();
        }
        return $this->name;
    }

    /** Nom affiché, à défaut le début de l'adresse e-mail. */
    public function getDisplayName(): string
    {
        if (null !== $this->main) {
            return $this->main->getDisplayName();
        }
        return $this->name ?? strstr($this->email, '@', true) ?: $this->email;
    }

    public function setName(?string $name): static
    {
        if (null !== $this->main) {
            $this->main->setName($name);

            return $this;
        }
        $this->name = null === $name || '' === trim($name) ? null : trim($name);

        return $this;
    }

    public function getEmployee(): ?Employee
    {
        return $this->employee;
    }

    public function setEmployee(?Employee $employee): static
    {
        $this->employee = $employee;

        return $this;
    }

    public function isActive(): bool
    {
        return $this->active && (null === $this->main || $this->main->isActive());
    }

    public function setActive(bool $active): static
    {
        $this->active = $active;

        return $this;
    }

    public function wantsEveningSummary(): bool
    {
        return $this->eveningSummary;
    }

    public function setEveningSummary(bool $eveningSummary): static
    {
        $this->eveningSummary = $eveningSummary;

        return $this;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getEmail(): string
    {
        if (null !== $this->main) {
            return $this->main->getEmail();
        }
        return $this->email;
    }

    public function getUserIdentifier(): string
    {
        if (null !== $this->main) {
            return $this->main->getUserIdentifier();
        }
        return $this->email;
    }

    public function getRoles(): array
    {
        return array_values(array_unique([...$this->roles, 'ROLE_USER']));
    }

    public function getPassword(): string
    {
        if (null !== $this->main) {
            return $this->main->getPassword();
        }
        return $this->password;
    }

    public function setPassword(string $password): static
    {
        if (null !== $this->main) {
            $this->main->setPassword($password);

            return $this;
        }
        $this->password = $password;

        return $this;
    }

    public function getCafe(): ?Cafe
    {
        return $this->cafe;
    }

    public function eraseCredentials(): void
    {
    }

    public function mustChangePassword(): bool
    {
        if (null !== $this->main) {
            return $this->main->mustChangePassword();
        }
        return $this->mustChangePassword;
    }

    public function hasTwoFactor(): bool
    {
        if (null !== $this->main) {
            return $this->main->hasTwoFactor();
        }
        return null !== $this->totpEnabledAt && null !== $this->totpSecret;
    }

    public function getTotpSecret(): ?string
    {
        if (null !== $this->main) {
            return $this->main->getTotpSecret();
        }
        return $this->totpSecret;
    }

    public function getTotpLastStep(): ?int
    {
        if (null !== $this->main) {
            return $this->main->getTotpLastStep();
        }
        return $this->totpLastStep;
    }

    /** Nouvelle clé en attente de confirmation (la double authentification n'est pas encore active). */
    public function startTwoFactor(string $secret): static
    {
        if (null !== $this->main) {
            $this->main->startTwoFactor($secret);

            return $this;
        }
        $this->totpSecret = $secret;
        $this->totpEnabledAt = null;
        $this->totpLastStep = null;

        return $this;
    }

    public function enableTwoFactor(int $step): static
    {
        if (null !== $this->main) {
            $this->main->enableTwoFactor($step);

            return $this;
        }
        $this->totpEnabledAt = new \DateTimeImmutable();
        $this->totpLastStep = $step;

        return $this;
    }

    public function useTwoFactorStep(int $step): static
    {
        if (null !== $this->main) {
            $this->main->useTwoFactorStep($step);

            return $this;
        }
        $this->totpLastStep = $step;

        return $this;
    }

    public function disableTwoFactor(): static
    {
        if (null !== $this->main) {
            $this->main->disableTwoFactor();

            return $this;
        }
        $this->totpSecret = null;
        $this->totpEnabledAt = null;
        $this->totpLastStep = null;

        return $this;
    }

    public function setMustChangePassword(bool $must): static
    {
        if (null !== $this->main) {
            $this->main->setMustChangePassword($must);

            return $this;
        }
        $this->mustChangePassword = $must;

        return $this;
    }

    public function isBriefingEnabled(): bool { return $this->briefingEnabled; }
    public function setBriefingEnabled(bool $enabled): static { $this->briefingEnabled = $enabled; return $this; }
    public function getBriefingFrom(): int { return $this->briefingFrom; }
    public function setBriefingFrom(int $hour): static { $this->briefingFrom = max(0, min(23, $hour)); return $this; }
    public function getBriefingShownOn(): ?\DateTimeImmutable { return $this->briefingShownOn; }
    public function setBriefingShownOn(?\DateTimeImmutable $day): static { $this->briefingShownOn = $day; return $this; }
}
