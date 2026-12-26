<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use App\Service\Payroll\PayrollRates;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/** Taux de paie (CNSS, TFP, FOPROLOS, CSS, IRPP, SMIG) : un tableau par cotisation, avec ses dates d'effet. Propriétaire seulement. */
#[Route('/api/payroll/rates')]
final class PayrollRatesController extends ApiController
{
    #[Route('', methods: ['GET'])]
    public function show(PayrollRates $rates): JsonResponse
    {
        return $this->json($rates->view($this->cafe()));
    }

    /**
     * Saisir ou modifier un tableau : { table: "cnss", since: AAAA-MM, label?, rates: { cnssEmployee: "9,68", … } ou brackets: [{ to, rate }], replaces?: AAAA-MM, confirmed }.
     * Sans « confirmed », rien n'est enregistré : la réponse dit ce qui change.
     */
    #[Route('', methods: ['PUT'])]
    public function save(Request $request, PayrollRates $rates): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $since = self::month($in->requiredString('since', 7));
        $replaces = $in->string('replaces', null, 7);
        $body = $request->toArray();
        $user = $this->getUser();
        $draft = $rates->draft($this->cafe(), $in->requiredString('table', 20), $since, $in->string('label', null, 200), \is_array($body['rates'] ?? null) ? $body['rates'] : [], $body['brackets'] ?? null,
            null === $replaces ? null : self::month($replaces), $user instanceof User ? $user->getDisplayName() : null);
        $confirmed = true === $in->bool('confirmed', false);
        if ($confirmed) {
            $this->cafe()->setPayrollRates($draft['entries']);
            $this->em->flush();
        }

        return $this->json(['saved' => $confirmed, 'since' => $since, 'sinceLabel' => PayrollController::label($since), 'changes' => $draft['changes'], 'example' => $draft['example'],
            // Mois déjà commencés et pas clôturés : leurs bulletins sont recalculés
            'recalculates' => min($since, $replaces ?? $since) <= date('Y-m')]);
    }

    #[Route('/{table}/{since}', methods: ['DELETE'], requirements: ['table' => '[a-z]+', 'since' => '\d{4}-\d{2}'])]
    public function remove(string $table, string $since, PayrollRates $rates): JsonResponse
    {
        $rates->remove($this->cafe(), $table, $since);
        $this->em->flush();

        return $this->json(['removed' => $since]);
    }

    private static function month(string $month): string
    {
        return 1 === preg_match('/^\d{4}-(0[1-9]|1[0-2])$/', $month) ? $month : throw new BusinessRuleException(['Mois attendu au format AAAA-MM.']);
    }
}
