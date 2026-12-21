<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Cafe;
use App\Entity\EveningSummaryLog;
use App\Enum\AccountRole;
use App\Enum\Feature;
use App\Service\Summary\EveningDigest;
use App\Service\Summary\EveningSender;
use App\Service\Summary\WhatsAppClient;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Résumé du soir (propriétaire) : carte de Ma journée, réglages, aperçu envoyé tout de suite, journal.
 * Formules Pro et Premium ; en Essentiel, la carte répond « locked » et l'app montre un aperçu flouté.
 */
#[Route('/api/evening-summary')]
final class EveningSummaryController extends ApiController
{
    /** Le résumé d'une journée (aujourd'hui par défaut), avec le lien de partage WhatsApp. */
    #[Route('', methods: ['GET'])]
    public function today(Request $request, EveningDigest $digest, EveningSender $sender, WhatsAppClient $whatsapp): JsonResponse
    {
        $this->owner();
        $cafe = $this->cafe();
        $locked = !$cafe->hasFeature(Feature::EveningSummary);
        $day = Payload::fromArray($request->query->all())->date('date') ?? new \DateTimeImmutable('today');
        $d = $digest->build($cafe, $day);
        $text = $d['text']."\n\n".$sender->link();

        return $this->json([
            'locked' => $locked,
            'settings' => $cafe->getEveningSummarySettings(),
            'whatsappConfigured' => $whatsapp->configured(),
            'summary' => $locked ? null : $d + ['share' => 'https://wa.me/?text='.rawurlencode($text)],
            'history' => $locked ? [] : $sender->history($cafe),
        ]);
    }

    /** Réglages : { enabled?, time?, phones?, language?, items?, onlyAlerts?, email? } */
    #[Route('/settings', methods: ['PUT'])]
    public function settings(Request $request): JsonResponse
    {
        $this->owner();
        $cafe = $this->cafe();
        $in = Payload::fromRequest($request);
        $current = $cafe->getEveningSummarySettings();
        $errors = [];

        if ($in->has('enabled')) {
            $current['enabled'] = (bool) $in->bool('enabled');
        }
        if ($in->has('time')) {
            $time = (string) $in->string('time', '', 5);
            if (1 !== preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', $time)) {
                $errors[] = 'Heure attendue au format HH:MM.';
            } else {
                $current['time'] = $time;
            }
        }
        if ($in->has('phones')) {
            $phones = [];
            foreach ((array) $request->toArray()['phones'] as $raw) {
                $phone = WhatsAppClient::normalizePhone((string) $raw);
                if (null === $phone) {
                    $errors[] = sprintf('Numéro non reconnu : %s', mb_substr((string) $raw, 0, 30));
                } elseif (!\in_array($phone, $phones, true)) {
                    $phones[] = $phone;
                }
            }
            if (\count($phones) > 3) {
                $errors[] = 'Trois numéros au plus.';
            }
            $current['phones'] = \array_slice($phones, 0, 3);
        }
        if ($in->has('language')) {
            $lang = (string) $in->string('language', 'derja', 5);
            if (!\in_array($lang, ['derja', 'fr', 'ar'], true)) {
                $errors[] = 'Langue attendue : derja, fr ou ar.';
            } else {
                $current['language'] = $lang;
            }
        }
        if ($in->has('items')) {
            $items = (array) $request->toArray()['items'];
            foreach (Cafe::SUMMARY_ITEMS as $item) {
                if (\array_key_exists($item, $items)) {
                    $current['items'][$item] = (bool) $items[$item];
                }
            }
        }
        foreach (['onlyAlerts', 'email'] as $flag) {
            if ($in->has($flag)) {
                $current[$flag] = (bool) $in->bool($flag);
            }
        }
        if ([] !== $errors) {
            return $this->json(['errors' => $errors], 422);
        }
        $cafe->setEveningSummarySettings($current);
        $this->em->flush();

        return $this->json($cafe->getEveningSummarySettings());
    }

    /** « Recevoir un aperçu maintenant » : le résumé d'aujourd'hui, envoyé tout de suite. */
    #[Route('/preview', methods: ['POST'])]
    public function preview(EveningSender $sender, EveningDigest $digest): JsonResponse
    {
        $this->owner();
        $cafe = $this->cafe();
        $today = new \DateTimeImmutable('today');
        $results = $sender->send($cafe, $today, EveningSummaryLog::PREVIEW);

        return $this->json(['results' => $results, 'text' => $digest->build($cafe, $today)['text'], 'history' => $sender->history($cafe)]);
    }

    private function owner(): void
    {
        $user = $this->getUser();
        if (!$user instanceof \App\Entity\User || AccountRole::Owner !== $user->getRole()) {
            throw $this->createAccessDeniedException('Réservé au propriétaire.');
        }
    }
}
