<?php

namespace App\Service\Summary;

use App\Entity\Cafe;
use App\Entity\EveningSummaryLog;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\Feature;
use App\Service\Mail\Mails;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\DependencyInjection\Attribute\Autowire;

/**
 * Envoi du résumé du soir : WhatsApp d'abord, puis les canaux de secours (e-mail, carte dans l'app).
 * Chaque envoi est noté dans le journal ; l'envoi planifié n'a lieu qu'une fois par établissement et par jour.
 */
final class EveningSender
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly EveningDigest $digest,
        private readonly DailySummary $daily,
        private readonly WhatsAppClient $whatsapp,
        private readonly Mails $mails,
        #[Autowire(env: 'PUBLIC_BASE_URL')] private readonly string $baseUrl,
    ) {
    }

    /** Adresse de « Ma journée » dans l'application web. */
    public function link(): string
    {
        return rtrim($this->baseUrl ?: 'https://mhasbi-pjkj.onrender.com', '/').'/app/';
    }

    /**
     * Établissements dont l'heure du résumé est atteinte à $now et pas encore servis aujourd'hui.
     *
     * @return list<array{cafe: string, channels: list<array<string, string>>}>
     */
    public function sendDue(\DateTimeImmutable $now): array
    {
        $done = [];
        $today = $now->setTime(0, 0);
        /** @var list<Cafe> $cafes */
        $cafes = $this->em->getRepository(Cafe::class)->findAll();
        foreach ($cafes as $cafe) {
            $settings = $cafe->getEveningSummarySettings();
            $whatsapp = $settings['enabled'] && $cafe->hasFeature(Feature::EveningSummary);
            $emails = $this->emailRecipients($cafe);
            if ((!$whatsapp && [] === $emails) || $now->format('H:i') < $settings['time']) {
                continue;
            }
            if (!$this->claim($cafe, $today)) {
                continue;
            }
            $done[] = ['cafe' => $cafe->getName(), 'channels' => $this->send($cafe, $today, EveningSummaryLog::SCHEDULED)];
        }

        return $done;
    }

    /**
     * Envoie le résumé d'une journée sur tous les canaux prévus.
     *
     * @return list<array{channel: string, recipient: string, status: string, detail: string}>
     */
    public function send(Cafe $cafe, \DateTimeImmutable $day, string $kind = EveningSummaryLog::PREVIEW): array
    {
        $settings = $cafe->getEveningSummarySettings();
        $pro = $cafe->hasFeature(Feature::EveningSummary);
        $results = [];

        if ($pro && ($settings['enabled'] || EveningSummaryLog::PREVIEW === $kind)) {
            $d = $this->digest->build($cafe, $day, $settings);
            // « Seulement s'il y a une alerte » : rien d'envoyé une journée sans souci (l'aperçu part toujours)
            if (EveningSummaryLog::SCHEDULED === $kind && $settings['onlyAlerts'] && !$d['alert']) {
                $results[] = $this->log($cafe, $day, $kind, 'whatsapp', '', 'skipped', 'Aucune alerte aujourd\'hui');
            } else {
                $params = [$d['title'], implode("\n", array_column($d['lines'], 'text')), $this->link()];
                if ([] === $settings['phones']) {
                    $results[] = $this->log($cafe, $day, $kind, 'whatsapp', '', 'skipped', 'Aucun numéro enregistré');
                } elseif (!$this->whatsapp->configured()) {
                    $results[] = $this->log($cafe, $day, $kind, 'whatsapp', implode(', ', $settings['phones']), 'skipped', 'WhatsApp pas encore configuré sur le serveur');
                } else {
                    foreach ($settings['phones'] as $phone) {
                        $r = $this->whatsapp->sendTemplate($phone, $params);
                        $results[] = $this->log($cafe, $day, $kind, 'whatsapp', $phone, $r['ok'] ? 'sent' : 'failed', $r['detail']);
                    }
                }
                // Toujours visible dans l'application (carte « Résumé du soir » de Ma journée)
                $results[] = $this->log($cafe, $day, $kind, 'app', '', 'sent', null);
                if ($settings['email']) {
                    foreach ($this->owners($cafe) as $owner) {
                        $results[] = $this->mail($cafe, $day, $kind, $owner->getEmail(), $d['title'], $d['text']);
                    }
                }
            }
        }

        // Résumé par e-mail demandé dans « Mon compte » (toutes les formules), sans doublon avec ci-dessus
        if (EveningSummaryLog::SCHEDULED === $kind) {
            $already = array_column(array_filter($results, static fn ($r) => 'email' === $r['channel']), 'recipient');
            $legacy = null;
            foreach ($this->emailRecipients($cafe) as $user) {
                if (\in_array($user->getEmail(), $already, true)) {
                    continue;
                }
                $legacy ??= $this->daily->build($cafe, $day);
                $results[] = $this->mail($cafe, $day, $kind, $user->getEmail(), sprintf('%s – résumé du %s', $legacy['cafe'], DailySummary::longDate($day)), $legacy['text']);
            }
        }
        $this->em->flush();

        return $results;
    }

    /** Journal des derniers envois (sans la ligne technique « run »). */
    public function history(Cafe $cafe, int $limit = 30): array
    {
        $rows = $this->em->createQueryBuilder()->select('l')->from(EveningSummaryLog::class, 'l')
            ->where("l.cafe = :cafe AND l.channel <> 'run'")->setParameter('cafe', $cafe)
            ->orderBy('l.id', 'DESC')->setMaxResults($limit)->getQuery()->getResult();

        return array_map(static fn (EveningSummaryLog $l) => [
            'date' => $l->getBusinessDate()->format('Y-m-d'),
            'at' => $l->getCreatedAt()->format(\DATE_ATOM),
            'kind' => $l->getKind(),
            'channel' => $l->getChannel(),
            'recipient' => $l->getRecipient(),
            'status' => $l->getStatus(),
            'detail' => $l->getDetail(),
        ], $rows);
    }

    /** Réserve l'envoi du jour ; faux s'il a déjà été fait (index unique, sans doublon même en parallèle). */
    public function claim(Cafe $cafe, \DateTimeImmutable $day): bool
    {
        return 1 === $this->em->getConnection()->executeStatement(
            "INSERT INTO evening_summary_log (cafe_id, business_date, kind, channel, recipient, status, created_at) VALUES (?, ?, 'scheduled', 'run', '', 'sent', ?) ON CONFLICT (cafe_id, business_date) WHERE channel = 'run' DO NOTHING",
            [$cafe->getId(), $day->format('Y-m-d'), (new \DateTimeImmutable())->format('Y-m-d H:i:s')],
        );
    }

    /** @return list<User> */
    private function owners(Cafe $cafe): array
    {
        return array_values(array_filter($this->em->getRepository(User::class)->findBy(['cafe' => $cafe, 'active' => true]), static fn (User $u) => AccountRole::Owner === $u->getRole()));
    }

    /** @return list<User> */
    private function emailRecipients(Cafe $cafe): array
    {
        return $this->em->getRepository(User::class)->findBy(['cafe' => $cafe, 'eveningSummary' => true, 'active' => true]);
    }

    private function mail(Cafe $cafe, \DateTimeImmutable $day, string $kind, string $to, string $subject, string $text): array
    {
        if (!$this->mails->configured()) {
            return $this->log($cafe, $day, $kind, 'email', $to, 'skipped', 'E-mail pas configuré sur le serveur');
        }
        $ok = $this->mails->send($to, $subject, $text."\n\n".$this->link()."\n\n—\nMhasbi · vous pouvez arrêter ce résumé dans Réglages.");

        return $this->log($cafe, $day, $kind, 'email', $to, $ok ? 'sent' : 'failed', $ok ? null : 'Envoi refusé');
    }

    /** @return array{channel: string, recipient: string, status: string, detail: string} */
    private function log(Cafe $cafe, \DateTimeImmutable $day, string $kind, string $channel, string $recipient, string $status, ?string $detail): array
    {
        $this->em->persist(new EveningSummaryLog($cafe, $day, $kind, $channel, mb_substr($recipient, 0, 120), $status, $detail));

        return ['channel' => $channel, 'recipient' => $recipient, 'status' => $status, 'detail' => (string) $detail];
    }
}
