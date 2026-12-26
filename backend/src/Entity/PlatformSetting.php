<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Réglage de la plateforme, modifiable dans le back-office (coordonnées de paiement…). */
#[ORM\Entity]
class PlatformSetting
{
    public const PAYMENT_INSTRUCTIONS = 'payment_instructions';
    /** « 1 » : les plans de salle en photo sont lus par l'IA ; éteint tant que l'éditeur ne l'a pas ouvert */
    public const FLOOR_PLAN_READING = 'floor_plan_reading';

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
