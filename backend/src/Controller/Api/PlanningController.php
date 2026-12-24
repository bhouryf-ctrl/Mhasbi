<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Employee;
use App\Entity\PlanningRules;
use App\Entity\Shift;
use App\Exception\BusinessRuleException;
use App\Service\Planning\PlanningGenerator;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Règles de gestion du planning et génération du planning d'un mois.
 */
#[Route('/api/planning')]
final class PlanningController extends ApiController
{
    private const KINDS = ['morning', 'afternoon', 'evening'];

    #[Route('/rules', methods: ['GET'])]
    public function rules(): JsonResponse
    {
        return $this->json(self::rulesJson($this->rulesEntity()));
    }

    /**
     * { shifts: [{label, start, end, kind, staff[7], posts?: [{name, staff[7]}]}], minRestHours, maxWeeklyHours, restDaysPerWeek }.
     * Avec des postes (Caissier, Serveur…), l'effectif du service est la somme des postes.
     */
    #[Route('/rules', methods: ['PUT'])]
    public function saveRules(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $shifts = [];
        foreach ($in->list('shifts') as $i => $s) {
            $n = $i + 1;
            $label = $s->string('label', null, 30) ?: "Service $n";
            $start = $s->time('start');
            $end = $s->time('end');
            if ($start === $end) {
                throw new BusinessRuleException(["$label : l'heure de fin doit différer de l'heure de début."]);
            }
            $kind = (string) $s->string('kind', 'morning');
            if (!\in_array($kind, self::KINDS, true)) {
                throw new BusinessRuleException(["$label : moment de la journée inconnu."]);
            }
            $posts = [];
            foreach ($s->list('posts') as $p) {
                $name = trim((string) $p->string('name', null, 40));
                $need = $p->ints('staff');
                if ('' === $name) {
                    continue;
                }
                if (7 !== \count($need) || [] !== array_filter($need, static fn (int $v) => $v < 0 || $v > 20)) {
                    throw new BusinessRuleException(["$label · $name : indiquez le nombre de personnes (0 à 20) pour chacun des 7 jours."]);
                }
                if (\in_array(mb_strtolower($name), array_map(static fn ($x) => mb_strtolower($x['name']), $posts), true)) {
                    throw new BusinessRuleException(["$label : le poste « $name » apparaît deux fois."]);
                }
                $posts[] = ['name' => $name, 'staff' => $need];
            }
            $staff = [] === $posts ? $s->ints('staff') : array_map(static fn (int $d) => array_sum(array_map(static fn ($p) => $p['staff'][$d], $posts)), range(0, 6));
            if (7 !== \count($staff) || [] !== array_filter($staff, static fn (int $v) => $v < 0 || $v > 20)) {
                throw new BusinessRuleException(["$label : indiquez l'effectif (0 à 20) pour chacun des 7 jours."]);
            }
            $shifts[] = ['label' => $label, 'start' => self::clock($start), 'end' => self::clock($end), 'kind' => $kind, 'staff' => $staff, 'posts' => $posts];
        }
        if ([] === $shifts) {
            throw new BusinessRuleException(['Ajoutez au moins un service.']);
        }
        $rest = $in->int('minRestHours', 11);
        $max = $in->int('maxWeeklyHours', 48);
        $restDays = $in->int('restDaysPerWeek', 1);
        $errors = [];
        if ($rest < 0 || $rest > 24) {
            $errors[] = 'Repos entre deux services : entre 0 et 24 heures.';
        }
        if ($max < 1 || $max > 84) {
            $errors[] = 'Heures maximales par semaine : entre 1 et 84.';
        }
        if ($restDays < 1 || $restDays > 6) {
            $errors[] = 'Jours de repos par semaine : au moins 1 (repos hebdomadaire obligatoire de 24 heures), au plus 6.';
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
        $periods = $in->has('periods') ? $this->periods($in, \count($shifts)) : null;
        $rules = $this->rulesEntity();
        $rules->update($shifts, $rest, $max, $restDays);
        if (null !== $periods) {
            $rules->setPeriods($periods);
        }
        $this->em->flush();

        return $this->json(self::rulesJson($rules));
    }

    /**
     * Génère le planning d'un mois : { month: AAAA-MM, replace?, dryRun? }.
     * Pour le mois en cours, seuls les jours à partir d'aujourd'hui sont générés.
     * Sans replace, refuse si le mois contient déjà des services ; avec, ils sont remplacés.
     * dryRun calcule le résultat sans rien enregistrer.
     */
    #[Route('/generate', methods: ['POST'])]
    public function generate(Request $request, PlanningGenerator $generator): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $month = (string) $in->string('month');
        if (!preg_match('/^\d{4}-(0[1-9]|1[0-2])$/', $month)) {
            throw new BusinessRuleException(['Mois attendu au format AAAA-MM.']);
        }
        $next = (new \DateTimeImmutable($month.'-01'))->modify('+1 month');
        // Mois en cours : à partir d'aujourd'hui, les jours passés sont conservés
        $today = new \DateTimeImmutable('today');
        if ($next <= $today) {
            throw new BusinessRuleException(['Ce mois est passé : choisissez le mois en cours ou un mois à venir.']);
        }
        $first = max(new \DateTimeImmutable($month.'-01'), $today);
        $dryRun = $in->bool('dryRun', false);

        $employees = $this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe(), 'active' => true], ['name' => 'ASC']);
        if ([] === $employees) {
            throw new BusinessRuleException(['Ajoutez d\'abord les salariés de l\'équipe.']);
        }

        $existing = $this->between($first, $next);
        if ([] !== $existing && !$in->bool('replace', false) && !$dryRun) {
            throw new BusinessRuleException([sprintf($first->format('d') === '01' ? 'Ce mois a déjà %d service(s) au planning. Confirmez pour les remplacer.' : 'Il y a déjà %d service(s) prévus à partir d\'aujourd\'hui. Confirmez pour les remplacer.', \count($existing))]);
        }
        // Services voisins conservés : semaine qui chevauche le début et la fin du mois
        $kept = $this->between($first->modify("-7 days"), $first);
        $kept = array_merge($kept, $this->between($next, $next->modify('+7 days')));

        $result = $generator->generate($this->rulesEntity(), $employees, $month, $kept, $first);

        if (!$dryRun) {
            foreach ($existing as $shift) {
                $this->em->remove($shift);
            }
            foreach ($result['shifts'] as $s) {
                $this->em->persist($shift = new Shift($s['employee'], $s['date'], $s['start'], $s['end']));
                $shift->setPost($s['post']);
            }
            $this->em->flush();
        }

        return $this->json([
            'month' => $month,
            'from' => $first->format('Y-m-d'),
            'saved' => !$dryRun,
            'created' => \count($result['shifts']),
            'replaced' => $dryRun ? 0 : \count($existing),
            'unfilled' => $result['unfilled'],
            'warnings' => $result['warnings'],
            'employees' => $result['stats'],
        ], $dryRun ? 200 : 201);
    }

    // ---

    /**
     * Horaires spéciaux : [{label, from, to, hours: [{start, end}] une par service}].
     *
     * @return list<array{label: string, from: string, to: string, hours: list<array{start: string, end: string}>}>
     */
    private function periods(Payload $in, int $services): array
    {
        $periods = [];
        foreach ($in->list('periods') as $p) {
            $label = $p->string('label', null, 40) ?: 'Ramadan';
            $from = $p->date('from');
            $to = $p->date('to');
            if (null === $from || null === $to) {
                throw new BusinessRuleException(["$label : indiquez la date de début et la date de fin."]);
            }
            if ($to < $from) {
                throw new BusinessRuleException(["$label : la date de fin est avant la date de début."]);
            }
            if ($from->diff($to)->days > 92) {
                throw new BusinessRuleException(["$label : une période spéciale dure au plus 3 mois."]);
            }
            $hours = [];
            foreach ($p->list('hours') as $i => $h) {
                $start = $h->time('start');
                $end = $h->time('end');
                if ($start === $end) {
                    throw new BusinessRuleException([sprintf('%s, service %d : l\'heure de fin doit différer de l\'heure de début.', $label, $i + 1)]);
                }
                $hours[] = ['start' => self::clock($start), 'end' => self::clock($end)];
            }
            if (\count($hours) !== $services) {
                throw new BusinessRuleException(["$label : indiquez les heures de chacun des $services service(s)."]);
            }
            foreach ($periods as $other) {
                if ($from->format('Y-m-d') <= $other['to'] && $to->format('Y-m-d') >= $other['from']) {
                    throw new BusinessRuleException(["$label : ces dates chevauchent la période « {$other['label']} »."]);
                }
            }
            $periods[] = ['label' => $label, 'from' => $from->format('Y-m-d'), 'to' => $to->format('Y-m-d'), 'hours' => $hours];
        }
        usort($periods, static fn ($a, $b) => $a['from'] <=> $b['from']);

        return $periods;
    }

    private function rulesEntity(): PlanningRules
    {
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $this->cafe()]);
        if (null === $rules) {
            $this->em->persist($rules = new PlanningRules($this->cafe()));
            $this->em->flush();
        }

        return $rules;
    }

    /** @return list<Shift> */
    private function between(\DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        return $this->em->createQueryBuilder()->select('s')->from(Shift::class, 's')
            ->where('s.cafe = :c AND s.date >= :a AND s.date < :b')
            ->setParameter('c', $this->cafe())->setParameter('a', $from)->setParameter('b', $to)
            ->getQuery()->getResult();
    }

    private static function rulesJson(PlanningRules $r): array
    {
        return [
            'shifts' => $r->getShifts(),
            'minRestHours' => $r->getMinRestHours(),
            'maxWeeklyHours' => $r->getMaxWeeklyHours(),
            'restDaysPerWeek' => $r->getRestDaysPerWeek(),
            'periods' => $r->getPeriods(),
            // Avertissements (sans blocage) : au-delà de la durée légale, ou repos trop court entre deux services
            'warnings' => array_values(array_filter([
                $r->getMaxWeeklyHours() > 48 ? sprintf('Plus de 48 h par semaine (%d h) : les heures au-delà sont des heures supplémentaires majorées de 75 %%. Vérifiez le plafond légal avec votre comptable.', $r->getMaxWeeklyHours()) : null,
                $r->getMinRestHours() < 11 ? sprintf('Repos de %d h seulement entre deux services : un repos d\'au moins 11 h est conseillé (à confirmer selon la convention).', $r->getMinRestHours()) : null,
            ])),
        ];
    }

    private static function clock(int $minute): string
    {
        return sprintf('%02d:%02d', intdiv($minute, 60), $minute % 60);
    }
}
