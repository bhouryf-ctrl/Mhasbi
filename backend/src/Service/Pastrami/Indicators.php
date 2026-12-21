<?php

namespace App\Service\Pastrami;

use App\Entity\Cafe;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Enum\Feature;
use App\Repository\CashClosureRepository;
use App\Repository\InvoiceRepository;
use App\Repository\ProductRepository;
use App\Service\Billing\Subscriptions;
use App\Service\Leak\LeakAnalyzer;
use App\Service\Stats\DashboardStats;
use Doctrine\DBAL\Connection;

/**
 * Chiffres en lecture seule que Pastrami peut lire pour guider, filtrés selon le rôle :
 * un employé ne voit ni les ventes, ni l'anti-fuite, ni l'abonnement.
 */
final class Indicators
{
    public const ALL = ['ventes_du_jour', 'stock_bas', 'a_verifier', 'fin_de_service_aujourdhui', 'anti_fuite_du_mois', 'essai'];

    public function __construct(
        private readonly Connection $db,
        private readonly DashboardStats $stats,
        private readonly ProductRepository $products,
        private readonly InvoiceRepository $invoices,
        private readonly CashClosureRepository $closures,
        private readonly LeakAnalyzer $leaks,
        private readonly Subscriptions $subscriptions,
    ) {
    }

    /** @return list<string> indicateurs ouverts à ce compte */
    public static function allowed(User $user, Cafe $cafe): array
    {
        $role = PlatformMap::role($user);
        if ('employee' === $role) {
            return $cafe->hasFeature(Feature::Handover) && $cafe->allowsHandover($user) ? ['fin_de_service_aujourdhui'] : [];
        }
        $out = ['stock_bas', 'a_verifier'];
        if ($cafe->showsMoneyTo($user)) {
            $out[] = 'ventes_du_jour';
        }
        if ($cafe->hasFeature(Feature::Handover)) {
            $out[] = 'fin_de_service_aujourdhui';
        }
        if ($cafe->hasFeature(Feature::LeakControl)) {
            $out[] = 'anti_fuite_du_mois';
        }
        if ('owner' === $role) {
            $out[] = 'essai';
        }

        return $out;
    }

    /**
     * @param list<string> $names
     *
     * @return array<string, mixed> montants en DT (texte), refus pour ce qui n'est pas ouvert à ce compte
     */
    public function read(User $user, Cafe $cafe, array $names): array
    {
        $allowed = self::allowed($user, $cafe);
        $today = new \DateTimeImmutable('today');
        $out = [];
        foreach (array_unique($names) as $name) {
            if (!\in_array($name, $allowed, true)) {
                $out[$name] = 'non disponible pour ce compte';
                continue;
            }
            try {
                $out[$name] = match ($name) {
                    'ventes_du_jour' => self::dt($this->stats->revenue($cafe, $today, $today)),
                    'stock_bas' => (function () use ($cafe) {
                        $low = $this->products->belowThreshold($cafe);

                        return ['nombre' => \count($low), 'produits' => array_slice(array_map(static fn ($p) => $p->getName(), $low), 0, 5)];
                    })(),
                    'a_verifier' => [
                        'factures' => \count($this->invoices->forCafe($cafe, DocumentStatus::ToVerify, 500)),
                        'clotures' => \count($this->closures->forCafe($cafe, DocumentStatus::ToVerify, 500)),
                    ],
                    'fin_de_service_aujourdhui' => (int) $this->db->fetchOne(
                        'SELECT COUNT(*) FROM stock_count WHERE cafe_id = :cafe AND counted_on = :day AND service IS NOT NULL',
                        ['cafe' => $cafe->getId(), 'day' => $today->format('Y-m-d')],
                    ) > 0 ? 'faite' : 'pas encore faite',
                    'anti_fuite_du_mois' => (function () use ($cafe, $today) {
                        $e = $this->leaks->estimate($cafe, $today->modify('first day of this month'), $today);
                        $rows = $e['analysis']['rows'];
                        $complete = \count(array_filter($rows, static fn ($r) => null === $r['incomplete']));

                        return [
                            'fuite_estimee' => self::dt($e['total']),
                            'fiabilite' => [] === $rows ? '0 %' : round(100 * $complete / \count($rows)).' %',
                            'fuites_probables' => array_slice(array_map(static fn ($p) => $p['product'], $e['leaks']), 0, 3),
                        ];
                    })(),
                    'essai' => (function () use ($cafe) {
                        $s = $this->subscriptions->status($cafe);

                        return ['formule' => $s['planName'], 'essai_gratuit' => $s['trial'], 'jours_restants' => $s['daysLeft']];
                    })(),
                    default => 'inconnu',
                };
            } catch (\Throwable) {
                $out[$name] = 'indisponible pour le moment';
            }
        }

        return $out;
    }

    private static function dt(int $millimes): string
    {
        return number_format($millimes / 1000, 3, ',', ' ').' DT';
    }
}
