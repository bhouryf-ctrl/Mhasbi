<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Employee;
use App\Entity\StaffRequest;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Exception\BusinessRuleException;
use App\Repository\UserRepository;
use App\Service\Mail\Mails;
use App\Service\Payroll\StaffDays;
use App\Service\Payroll\StaffRequestAccess;
use App\Service\Push\WebPush;
use App\Service\Storage\DocumentStorage;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Demandes de l'équipe : congé, congé sans solde, arrêt maladie, document.
 * - Les serveurs et le gérant envoient leurs demandes (avec photo ou PDF) et suivent la réponse.
 * - Le gérant peut aussi saisir une demande pour un employé (arrêt reçu sur papier) ; il voit celles des employés.
 * - Parcours guidé : pour un employé, le gérant donne d'abord son avis, puis le propriétaire décide.
 * - Seul le propriétaire valide ou refuse, et il peut revenir en arrière (la demande attend de nouveau).
 */
#[Route('/api/staff-requests')]
final class StaffRequestController extends ApiController
{
    private const OPINIONS = [StaffRequest::APPROVED => 'favorable', StaffRequest::REFUSED => 'défavorable'];

    use DocumentUploads;

    public function __construct(\Doctrine\ORM\EntityManagerInterface $em, \App\Api\Presenter $presenter, private readonly StaffRequestAccess $access, private readonly WebPush $push, private readonly \App\Service\Payroll\SalaryPayments $salaryPayments)
    {
        parent::__construct($em, $presenter);
    }

    #[Route('', methods: ['GET'])]
    public function list(Request $request, StaffDays $days): JsonResponse
    {
        $status = Payload::fromArray($request->query->all())->string('status');
        $criteria = ['cafe' => $this->cafe()] + (null !== $status && isset(StaffRequest::STATUSES[$status]) ? ['status' => $status] : []);
        $all = $this->em->getRepository(StaffRequest::class)->findBy($criteria, ['createdAt' => 'DESC', 'id' => 'DESC'], 300);
        $visible = array_values(array_filter($all, $this->canSee(...)));
        $me = $this->me();

        return $this->json([
            'requests' => array_map(fn (StaffRequest $r) => $this->view($r, $days), $visible),
            'canRequest' => $this->access->canRequest($me),
            'toDecide' => \count(array_filter($visible, fn (StaffRequest $r) => $this->access->isNextStep($me, $r))),
            'hasManager' => $this->access->hasManager($this->cafe()),
            'balance' => null === $me->getEmployee() ? null : $days->leaveBalance($me->getEmployee(), new \DateTimeImmutable('today')),
            'kinds' => array_map(static fn ($k, $l) => ['value' => $k, 'label' => $l], array_keys(StaffRequest::KINDS), StaffRequest::KINDS),
        ]);
    }

    /**
     * Nouvelle demande (JSON ou multipart avec « pages[] ») :
     * { kind, startDate?, endDate?, note?, employeeId? (le gérant, pour un employé) }
     */
    #[Route('', methods: ['POST'])]
    public function create(Request $request, DocumentStorage $storage, StaffDays $days, Mails $mails, UserRepository $users, PayrollController $payroll): JsonResponse
    {
        $in = 'json' === $request->getContentTypeFormat() ? Payload::fromRequest($request) : Payload::fromArray($request->request->all());
        $me = $this->me();
        if (!$this->access->canRequest($me)) {
            throw new BusinessRuleException(['Le propriétaire valide les demandes : seuls les employés et le gérant en envoient.']);
        }
        $kind = (string) $in->string('kind', '');
        if (!isset(StaffRequest::KINDS[$kind])) {
            throw new BusinessRuleException(['Type de demande attendu : congé, congé sans solde, arrêt maladie, document ou avance sur salaire.']);
        }
        $amount = null;
        if (StaffRequest::ADVANCE === $kind) {
            // Montant en DT ; l'avance est prise sur le salaire du mois en cours
            $amount = (int) round(($in->float('amount') ?? 0) * 1000);
            if ($amount <= 0) {
                throw new BusinessRuleException(['Indiquez le montant de l\'avance.']);
            }
        }

        // Pour qui ? Soi-même, ou un employé choisi par le gérant
        $employee = $me->getEmployee();
        $onBehalf = false;
        if (null !== $in->int('employeeId') && $in->int('employeeId') !== $employee?->getId()) {
            if (!$this->isGranted('ROLE_MANAGER')) {
                throw new BusinessRuleException(['Vous ne pouvez envoyer une demande que pour vous-même.']);
            }
            $employee = $this->own(Employee::class, $in->int('employeeId'));
            $onBehalf = true;
        }

        if (StaffRequest::ADVANCE === $kind) {
            if (null === $employee) {
                throw new BusinessRuleException(['Votre compte n\'est pas lié à une fiche de l\'équipe : demandez au propriétaire de vous verser l\'avance.']);
            }
            $month = (new \DateTimeImmutable('today'))->format('Y-m');
            // Le reste à payer part du net du bulletin (après CNSS et impôt), pas du brut de la fiche
            $this->salaryPayments->useBulletinNet($employee, $month, $payroll->netFor($employee, $month, $days));
            $remaining = $this->salaryPayments->remaining($employee, $month);
            if (null !== $remaining && $amount > $remaining) {
                throw new BusinessRuleException([sprintf('L\'avance dépasse ce qu\'il reste sur le salaire du mois (%s).', \App\Service\Money::format(max(0, $remaining)))]);
            }
            foreach ($this->em->getRepository(StaffRequest::class)->findBy(['cafe' => $this->cafe(), 'employee' => $employee, 'kind' => StaffRequest::ADVANCE, 'status' => StaffRequest::PENDING]) as $other) {
                throw new BusinessRuleException([sprintf('Une demande d\'avance de %s attend déjà une réponse.', \App\Service\Money::format((int) $other->getAmount()))]);
            }
        }

        [$start, $end] = [null, null];
        if (!\in_array($kind, [StaffRequest::DOCUMENT, StaffRequest::ADVANCE], true)) {
            $start = $in->date('startDate') ?? throw new BusinessRuleException(['Indiquez le premier jour.']);
            $end = $in->date('endDate') ?? $start;
            if ($end < $start) {
                throw new BusinessRuleException(['Le dernier jour est avant le premier.']);
            }
            if ($start->diff($end)->days > 120) {
                throw new BusinessRuleException(['Une demande couvre 120 jours au plus.']);
            }
            if (null !== $employee) {
                foreach ($this->em->getRepository(StaffRequest::class)->findBy(['cafe' => $this->cafe(), 'employee' => $employee]) as $other) {
                    if ($other->hasDays() && \in_array($other->getStatus(), [StaffRequest::PENDING, StaffRequest::APPROVED], true)
                        && $other->getStartDate() <= $end && $other->getEndDate() >= $start) {
                        throw new BusinessRuleException([sprintf('Ces jours sont déjà dans une demande (%s du %s au %s).', mb_strtolower(StaffRequest::KINDS[$other->getKind()]),
                            $other->getStartDate()->format('d/m'), $other->getEndDate()->format('d/m'))]);
                    }
                }
            }
        }
        $files = [] === $request->files->all('pages') && StaffRequest::DOCUMENT !== $kind || StaffRequest::ADVANCE === $kind ? [] : $this->storePages($request, $storage, $this->cafe()->getId());

        $name = $employee?->getName() ?? $me->getDisplayName();
        $staffRequest = new StaffRequest($this->cafe(), $me, $employee, $name, $kind, $start, $end, $in->string('note', null, 500) ?: null, $files);
        $staffRequest->setAmount($amount);
        if ($onBehalf) {
            // Saisie par le gérant : son avis est donné d'office, la demande part au propriétaire
            $staffRequest->review(StaffRequest::APPROVED, $me, 'Saisie par '.$me->getDisplayName());
        }
        $this->em->persist($staffRequest);
        $this->em->flush();

        // Prévenir celui qui agit maintenant : le gérant pour son avis, sinon le propriétaire
        $toManagers = $this->access->awaitsReview($staffRequest);
        $subject = sprintf('%s – %s : %s', $this->cafe()->getName(), $name, mb_strtolower(StaffRequest::KINDS[$kind]));
        $text = sprintf("%s%s : %s%s.\n%s\nOuvrez Mhasbi › Ressources humaines › Demandes du personnel pour répondre.",
            $name, $onBehalf ? ' (saisie par '.$me->getDisplayName().')' : ' a envoyé une demande', mb_strtolower(StaffRequest::KINDS[$kind]), self::period($staffRequest), $staffRequest->getNote() ?? '');
        $recipients = [];
        foreach ($users->findBy(['cafe' => $this->cafe(), 'active' => true]) as $user) {
            if ($user !== $me && ($toManagers ? AccountRole::Manager : AccountRole::Owner) === $user->getRole()) {
                $mails->send($user->getEmail(), $subject, $text, $me->getEmail());
                $recipients[] = $user;
            }
        }
        // Notification sur le téléphone ou l'ordinateur de qui doit répondre
        $this->push->notify($recipients, sprintf('Nouvelle demande de %s', $name),
            sprintf('%s%s. %s', StaffRequest::KINDS[$kind], self::period($staffRequest), $toManagers ? 'Donnez votre avis.' : 'À valider.'), '/app/staff-requests', 'request-'.$staffRequest->getId());

        return $this->json($this->view($staffRequest, $days), 201);
    }

    /** Ajouter une photo ou un PDF après coup (l'arrêt arrive le lendemain). */
    #[Route('/{id}/files', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function addFiles(int $id, Request $request, DocumentStorage $storage, StaffDays $days): JsonResponse
    {
        $staffRequest = $this->visible($id);
        if ($staffRequest->getAuthor() !== $this->me() && !$this->canDecide($staffRequest)) {
            throw new BusinessRuleException(['Seule la personne qui a envoyé la demande peut y ajouter un document.']);
        }
        if (StaffRequest::CANCELLED === $staffRequest->getStatus()) {
            throw new BusinessRuleException(['Cette demande est annulée.']);
        }
        $staffRequest->addFiles($this->storePages($request, $storage, $this->cafe()->getId()));
        $this->em->flush();

        return $this->json($this->view($staffRequest, $days));
    }

    #[Route('/{id}/files/{n}', methods: ['GET'], requirements: ['id' => '\d+', 'n' => '\d+'])]
    public function attachment(int $id, int $n, DocumentStorage $storage): Response
    {
        $key = $this->visible($id)->getFiles()[$n - 1] ?? throw $this->createNotFoundException();
        $type = match (pathinfo($key, \PATHINFO_EXTENSION)) {
            'png' => 'image/png',
            'webp' => 'image/webp',
            'pdf' => 'application/pdf',
            default => 'image/jpeg',
        };

        return new Response($storage->read($key), 200, InvoiceController::pageHeaders($type));
    }

    /** Étape 1, le gérant : { opinion: approved | refused, note? }. La demande part ensuite au propriétaire. */
    #[Route('/{id}/review', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function review(int $id, Request $request, StaffDays $days, Mails $mails, UserRepository $users): JsonResponse
    {
        $staffRequest = $this->visible($id);
        if (!$this->access->canReview($this->me(), $staffRequest)) {
            throw new BusinessRuleException(['Seul le gérant donne son avis, sur la demande d\'un employé qui attend encore.']);
        }
        $in = Payload::fromRequest($request);
        $opinion = (string) $in->string('opinion', '');
        if (!\in_array($opinion, [StaffRequest::APPROVED, StaffRequest::REFUSED], true)) {
            throw new BusinessRuleException(['Avis attendu : favorable (approved) ou défavorable (refused).']);
        }
        $staffRequest->review($opinion, $this->me(), $in->string('note', null, 300) ?: null);
        $this->em->flush();

        $text = sprintf("%s a donné un avis %s sur la demande de %s (%s%s).\n%s\nOuvrez Mhasbi › Ressources humaines › Demandes du personnel pour décider.",
            $this->me()->getDisplayName(), self::OPINIONS[$opinion], $staffRequest->getPersonName(), mb_strtolower(StaffRequest::KINDS[$staffRequest->getKind()]),
            self::period($staffRequest), $staffRequest->getReviewNote() ?? '');
        $owners = [];
        foreach ($users->findBy(['cafe' => $this->cafe(), 'active' => true]) as $owner) {
            if (AccountRole::Owner !== $owner->getRole()) {
                continue;
            }
            $mails->send($owner->getEmail(), sprintf('%s – demande de %s : avis du gérant', $this->cafe()->getName(), $staffRequest->getPersonName()), $text, $this->me()->getEmail());
            $owners[] = $owner;
        }
        // La demande arrive chez le propriétaire avec l'avis du gérant
        $this->push->notify($owners, sprintf('Demande de %s à valider', $staffRequest->getPersonName()),
            sprintf('%s%s. Avis %s de %s.', StaffRequest::KINDS[$staffRequest->getKind()], self::period($staffRequest), self::OPINIONS[$opinion], $this->me()->getDisplayName()), '/app/staff-requests', 'request-'.$staffRequest->getId());

        return $this->json($this->view($staffRequest, $days));
    }

    /** { status: approved | refused, answer? } */
    #[Route('/{id}/decision', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function decide(int $id, Request $request, StaffDays $days, Mails $mails, PayrollController $payroll): JsonResponse
    {
        $staffRequest = $this->visible($id);
        if (!$this->canDecide($staffRequest)) {
            throw new BusinessRuleException([$staffRequest->getAuthor() === $this->me()
                ? 'Vous ne pouvez pas répondre à votre propre demande.'
                : 'Seul le propriétaire valide les demandes.']);
        }
        if (StaffRequest::CANCELLED === $staffRequest->getStatus()) {
            throw new BusinessRuleException(['Cette demande a été annulée par la personne.']);
        }
        if (StaffRequest::PENDING !== $staffRequest->getStatus()) {
            throw new BusinessRuleException(['Cette demande a déjà une réponse : revenez d\'abord en arrière pour la changer.']);
        }
        $in = Payload::fromRequest($request);
        $status = (string) $in->string('status', '');
        if (!\in_array($status, [StaffRequest::APPROVED, StaffRequest::REFUSED], true)) {
            throw new BusinessRuleException(['Réponse attendue : acceptée (approved) ou refusée (refused).']);
        }
        if (StaffRequest::ADVANCE === $staffRequest->getKind() && StaffRequest::APPROVED === $status) {
            // Avance acceptée : elle est versée tout de suite (sortie d'argent « Salaires », retirée du reste à payer du mois)
            $method = \App\Enum\PaymentMethod::tryFrom((string) $in->string('paymentMethod', 'cash')) ?? throw new BusinessRuleException(['Mode de paiement inconnu.']);
            $employee = $staffRequest->getEmployee() ?? throw new BusinessRuleException(['Cette demande n\'est liée à aucune fiche de l\'équipe.']);
            $this->salaryPayments->useBulletinNet($employee, $staffRequest->getMonth(), $payroll->netFor($employee, $staffRequest->getMonth(), $days));
            $staffRequest->setSalaryPayment($this->salaryPayments->pay($employee, $staffRequest->getMonth(), \App\Entity\SalaryPayment::ADVANCE, $staffRequest->getAmount(),
                new \DateTimeImmutable('today'), $method, PayrollController::label($staffRequest->getMonth())));
        }
        $staffRequest->decide($status, $this->me(), $in->string('answer', null, 300) ?: null);
        $this->em->flush();
        $this->tell($staffRequest, $mails, mb_strtolower(StaffRequest::STATUSES[$status]), $staffRequest->getAnswer() ?? '');

        return $this->json($this->view($staffRequest, $days));
    }

    /** Le propriétaire revient sur sa réponse : la demande repasse « en attente » et sort de la paie. */
    #[Route('/{id}/reopen', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function reopen(int $id, StaffDays $days, Mails $mails): JsonResponse
    {
        $staffRequest = $this->visible($id);
        if (!$this->canDecide($staffRequest)) {
            throw new BusinessRuleException(['Seul le propriétaire peut revenir sur une réponse.']);
        }
        if (!\in_array($staffRequest->getStatus(), [StaffRequest::APPROVED, StaffRequest::REFUSED], true)) {
            throw new BusinessRuleException(['Cette demande n\'a pas de réponse à annuler.']);
        }
        if (null !== $staffRequest->getSalaryPayment()) {
            // L'avance versée est annulée avec la réponse (la sortie d'argent disparaît aussi)
            $this->em->remove($staffRequest->getSalaryPayment());
            $staffRequest->setSalaryPayment(null);
        }
        $staffRequest->reopen();
        $this->em->flush();
        $this->tell($staffRequest, $mails, 'remise en attente', 'Le responsable revoit sa réponse.');

        return $this->json($this->view($staffRequest, $days));
    }

    /** Prévenir la personne qui a envoyé la demande. */
    private function tell(StaffRequest $staffRequest, Mails $mails, string $what, string $more): void
    {
        $author = $staffRequest->getAuthor();
        if (null !== $author && $author !== $this->me()) {
            $mails->send($author->getEmail(), sprintf('%s – votre demande : %s', $this->cafe()->getName(), $what),
                sprintf("Votre demande (%s%s) est %s par %s.\n%s", mb_strtolower(StaffRequest::KINDS[$staffRequest->getKind()]), self::period($staffRequest),
                    $what, $this->me()->getDisplayName(), $more));
            // Notification sur le téléphone de la personne
            $this->push->notify([$author], sprintf('Votre demande est %s', $what),
                trim(sprintf('%s%s. %s', StaffRequest::KINDS[$staffRequest->getKind()], self::period($staffRequest), $more)), '/app/', 'my-request-'.$staffRequest->getId());
        }
    }

    /** La personne annule sa demande tant qu'elle n'a pas de réponse. */
    #[Route('/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function cancel(int $id): JsonResponse
    {
        $staffRequest = $this->visible($id);
        if ($staffRequest->getAuthor() !== $this->me()) {
            throw new BusinessRuleException(['Seule la personne qui a envoyé la demande peut l\'annuler.']);
        }
        if (StaffRequest::PENDING !== $staffRequest->getStatus()) {
            throw new BusinessRuleException(['Cette demande a déjà une réponse : demandez au responsable.']);
        }
        $staffRequest->cancel();
        $this->em->flush();

        return $this->json(null, 204);
    }

    // ---

    private function me(): User
    {
        $user = $this->getUser();
        if (!$user instanceof User) {
            throw $this->createAccessDeniedException();
        }

        return $user;
    }

    private function visible(int $id): StaffRequest
    {
        $staffRequest = $this->own(StaffRequest::class, $id);
        if (!$this->canSee($staffRequest)) {
            throw $this->createNotFoundException();
        }

        return $staffRequest;
    }

    private function canSee(StaffRequest $r): bool
    {
        return $this->access->canSee($this->me(), $r);
    }

    private function canDecide(StaffRequest $r): bool
    {
        return $this->access->canDecide($this->me(), $r);
    }

    private static function period(StaffRequest $r): string
    {
        if (StaffRequest::ADVANCE === $r->getKind()) {
            return ' de '.\App\Service\Money::format((int) $r->getAmount());
        }
        if (!$r->hasDays()) {
            return '';
        }

        return $r->getStartDate() == $r->getEndDate()
            ? ' le '.$r->getStartDate()->format('d/m/Y')
            : sprintf(' du %s au %s', $r->getStartDate()->format('d/m/Y'), $r->getEndDate()->format('d/m/Y'));
    }

    /** @return array<string, mixed> */
    private function view(StaffRequest $r, StaffDays $days): array
    {
        $me = $this->me();
        $mine = $this->access->isMine($me, $r);

        return [
            'id' => $r->getId(),
            'kind' => $r->getKind(),
            'kindLabel' => StaffRequest::KINDS[$r->getKind()],
            'status' => $r->getStatus(),
            'statusLabel' => StaffRequest::STATUSES[$r->getStatus()],
            'person' => $r->getPersonName(),
            'employeeId' => $r->getEmployee()?->getId(),
            'author' => $r->getAuthor()?->getDisplayName(),
            'mine' => $mine,
            'startDate' => $r->getStartDate()?->format('Y-m-d'),
            'endDate' => $r->getEndDate()?->format('Y-m-d'),
            'days' => $r->hasDays() ? $days->requestDays($r) : null,
            'note' => $r->getNote(),
            'amount' => $r->getAmount(),
            'paid' => null !== $r->getSalaryPayment(),
            'files' => \count($r->getFiles()),
            'fileTypes' => array_map(static fn (string $k) => pathinfo($k, \PATHINFO_EXTENSION), $r->getFiles()),
            'answer' => $r->getAnswer(),
            'decidedBy' => $r->getDecidedBy()?->getDisplayName(),
            'decidedAt' => $r->getDecidedAt()?->format(\DATE_ATOM),
            'createdAt' => $r->getCreatedAt()->format(\DATE_ATOM),
            'canDecide' => StaffRequest::PENDING === $r->getStatus() && $this->canDecide($r),
            'canCancel' => StaffRequest::PENDING === $r->getStatus() && $r->getAuthor() === $me,
            'review' => $r->getReview(),
            'reviewLabel' => null === $r->getReview() ? null : 'Avis '.self::OPINIONS[$r->getReview()],
            'reviewedBy' => $r->getReviewedBy()?->getDisplayName(),
            'reviewNote' => $r->getReviewNote(),
            'awaitsReview' => $this->access->awaitsReview($r),
            'canReview' => $this->access->canReview($me, $r),
            'nextStep' => $this->access->isNextStep($me, $r),
            'canReopen' => \in_array($r->getStatus(), [StaffRequest::APPROVED, StaffRequest::REFUSED], true) && $this->canDecide($r),
            // Pour décider d'un congé : ce qu'il reste à la personne cette année
            'balance' => StaffRequest::LEAVE === $r->getKind() && null !== $r->getEmployee() && !$mine
                ? $days->leaveBalance($r->getEmployee(), $r->getStartDate() ?? new \DateTimeImmutable('today')) : null,
            // Solde insuffisant : jours qui manquent (le reste peut passer en congé sans solde)
            'shortfall' => $shortfall = (StaffRequest::REFUSED === $r->getStatus() ? 0 : $days->leaveShortfall($r)),
            'shortfallMessage' => $shortfall > 0
                ? sprintf('Solde de congés insuffisant : il manque %d jour(s) à la date du congé. Le reste peut être pris en congé sans solde.', $shortfall) : null,
        ];
    }
}
