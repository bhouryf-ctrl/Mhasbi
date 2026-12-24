<?php

namespace App\Service\Summary;

/**
 * Envoi par l'API WhatsApp Cloud de Meta, avec un modèle de message approuvé (template).
 * Lit WHATSAPP_TOKEN, WHATSAPP_PHONE_NUMBER_ID et WHATSAPP_TEMPLATE_RESUME ; sans eux,
 * rien n'est envoyé et le résumé passe par les autres canaux (app, e-mail, bouton de partage).
 */
class WhatsAppClient
{
    private const API = 'https://graph.facebook.com/v21.0/%s/messages';

    /** @param string $template variable qui donne le nom du modèle (résumé du soir par défaut, ou rappel de réservation) */
    public function configured(string $template = 'WHATSAPP_TEMPLATE_RESUME'): bool
    {
        return '' !== self::env('WHATSAPP_TOKEN') && '' !== self::env('WHATSAPP_PHONE_NUMBER_ID') && '' !== self::env($template);
    }

    /**
     * Envoie le modèle à un numéro (format international, ex. 21698123456).
     *
     * @param list<string> $params variables {{1}}, {{2}}… du modèle, une ligne chacune
     *
     * @return array{ok: bool, detail: string}
     */
    public function sendTemplate(string $phone, array $params, string $template = 'WHATSAPP_TEMPLATE_RESUME'): array
    {
        if (!$this->configured($template)) {
            return ['ok' => false, 'detail' => 'WhatsApp non configuré'];
        }
        $body = [
            'messaging_product' => 'whatsapp',
            'to' => $phone,
            'type' => 'template',
            'template' => [
                'name' => self::env($template),
                'language' => ['code' => self::env('WHATSAPP_TEMPLATE_LANG') ?: 'fr'],
                'components' => [[
                    'type' => 'body',
                    'parameters' => array_map(static fn (string $p) => ['type' => 'text', 'text' => self::param($p)], $params),
                ]],
            ],
        ];
        $context = stream_context_create(['http' => [
            'method' => 'POST',
            'header' => "Content-Type: application/json\r\nAuthorization: Bearer ".self::env('WHATSAPP_TOKEN')."\r\n",
            'content' => json_encode($body, \JSON_UNESCAPED_UNICODE),
            'timeout' => 15,
            'ignore_errors' => true,
        ]]);
        $response = @file_get_contents(sprintf(self::API, rawurlencode(self::env('WHATSAPP_PHONE_NUMBER_ID'))), false, $context);
        if (false === $response) {
            return ['ok' => false, 'detail' => 'WhatsApp injoignable'];
        }
        $json = json_decode($response, true);
        if (isset($json['messages'][0]['id'])) {
            return ['ok' => true, 'detail' => 'Message '.$json['messages'][0]['id']];
        }

        return ['ok' => false, 'detail' => mb_substr((string) ($json['error']['message'] ?? 'Réponse inattendue de WhatsApp'), 0, 250)];
    }

    /** Une variable de modèle ne peut contenir ni retour à la ligne ni tabulation, ni plus de 4 espaces de suite. */
    public static function param(string $text): string
    {
        $text = preg_replace('/\s*\n\s*/u', ' · ', trim($text)) ?? $text;
        $text = preg_replace('/[\t ]{4,}/u', '   ', str_replace("\t", ' ', $text)) ?? $text;

        return '' === $text ? '–' : mb_substr($text, 0, 1000);
    }

    /** Numéro au format international sans « + » : 98 123 456 → 21698123456 */
    public static function normalizePhone(string $phone): ?string
    {
        $digits = preg_replace('/\D/', '', $phone) ?? '';
        if (str_starts_with($digits, '00')) {
            $digits = substr($digits, 2);
        }
        if (8 === \strlen($digits)) {
            $digits = '216'.$digits;
        }

        return \strlen($digits) >= 10 && \strlen($digits) <= 15 ? $digits : null;
    }

    private static function env(string $name): string
    {
        return (string) ($_SERVER[$name] ?? $_ENV[$name] ?? getenv($name) ?: '');
    }
}
