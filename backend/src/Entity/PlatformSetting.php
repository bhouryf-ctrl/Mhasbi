<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Réglage de la plateforme, modifiable dans le back-office (coordonnées de paiement…). */
#[ORM\Entity]
class PlatformSetting
{
    public const PAYMENT_INSTRUCTIONS = 'payment_instructions';

    #[ORM\Id]
    #[ORM\Column(length: 40)]
    private string $name;

    #[ORM\Column(type: 'text')]
    private string $value;

    public function __construct(string $name, string $value)
    {
        $this->name = $name;
        $this->value = $value;
    }

    public function getName(): string { return $this->name; }
    public function getValue(): string { return $this->value; }
    public function setValue(string $value): void { $this->value = $value; }
}
