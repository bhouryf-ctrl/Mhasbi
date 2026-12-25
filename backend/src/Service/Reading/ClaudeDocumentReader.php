<?php

namespace App\Service\Reading;

use Anthropic\Client;

/**
 * Lecture des photos de factures et de tickets de clôture par Claude (vision).
 *
 * Les pages (JPEG, PNG, WebP ou PDF) sont envoyées telles quelles ; Claude renvoie un JSON
 * conforme au schéma demandé, avec pour chaque valeur une confiance entre 0 et 1.
 * Les montants sont demandés en dinars puis convertis ici en millimes.
 * Toute erreur (réseau, refus, réponse incomplète) lève ReadingFailed : le document
 * passe alors en saisie manuelle, rien n'est perdu.
 */
final class ClaudeDocumentReader implements DocumentReader
{
    public const DEFAULT_MODEL = 'claude-opus-5-5';

    private const IMAGE_TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/gif'];

    private const INSTRUCTIONS = <<<'TXT'
        Tu lis des documents de commerces tunisiens (cafés, restaurants, boulangeries, épiceries, boutiques),
        photographiés au téléphone par le gérant. Tu recopies ce qui est imprimé ou écrit, sans rien inventer.

        Règles :
        - Montants en dinars tunisiens (DT), sous forme de nombre décimal : « 12,500 » ou « 12.500 DT » → 12.5 ;
          « 1 234,750 » → 1234.75. Le dinar a 3 décimales (millimes).
        - Dates au format AAAA-MM-JJ.
        - Valeur illisible, absente ou douteuse : value = null.
        - confidence : ta certitude entre 0 et 1 que la valeur est exactement celle du document.
          Mets moins de 0,85 dès qu'un chiffre est flou, raturé, masqué ou deviné.
        - Si plusieurs pages, elles forment un seul document, dans l'ordre.
        - readable = false si la photo n'est pas le document attendu ou est inexploitable.
        TXT;

    public function __construct(
        private readonly Client $client,
        private readonly string $model = self::DEFAULT_MODEL,
    ) {
    }

    public function readInvoice(array $images): InvoiceReading
    {
        $data = $this->ask($images, <<<'TXT'
            Voici une facture fournisseur. Relève le fournisseur (nom et matricule fiscal), le numéro,
            la date, chaque ligne d'article (désignation, quantité, unité telle qu'imprimée : kg, L, pièce,
            carton…, prix unitaire HT, total HT de la ligne) et les totaux : total HT, total TVA,
            droit de timbre, total TTC (net à payer).
            TXT, self::invoiceSchema());
        if (!$data['readable']) {
            return new InvoiceReading();
        }

        return new InvoiceReading(
            supplierName: self::text($data['supplierName']),
            supplierTaxId: self::text($data['supplierTaxId']),
            number: self::text($data['number']),
            issuedOn: self::date($data['issuedOn']),
            totalExclTax: self::money($data['totalExclTax']),
            totalTax: self::money($data['totalTax']),
            stampDuty: self::money($data['stampDuty']),
            totalInclTax: self::money($data['totalInclTax']),
            lines: array_values(array_filter(array_map(static fn (array $l) => null === $l['designation']['value'] ? null : [
                'designation' => self::text($l['designation']),
                'quantity' => self::field($l['quantity'], static fn ($v) => (float) ($v ?? 1)),
                // Unité souvent absente des factures : pas un défaut de lecture
                'unit' => self::text($l['unit']) ?? new ReadField(null),
                'unitPrice' => self::field($l['unitPrice'], static fn ($v) => self::millimes($v) ?? 0),
                'total' => self::field($l['total'], static fn ($v) => self::millimes($v) ?? 0),
            ], $data['lines']))),
        );
    }

    public function readClosure(array $images): ClosureReading
    {
        $data = $this->ask($images, <<<'TXT'
            Voici un ticket ou bordereau de clôture de caisse (ticket Z, rapport de fin de journée).
            Relève la date de la journée, le total encaissé, la part en espèces, la part par carte,
            et chaque ligne de vente : libellé de l'article, quantité vendue, montant de la ligne.
            TXT, self::closureSchema());
        if (!$data['readable']) {
            return new ClosureReading();
        }

        return new ClosureReading(
            businessDate: self::date($data['businessDate']),
            totalCollected: self::money($data['totalCollected']),
            cashAmount: self::money($data['cashAmount']),
            cardAmount: self::money($data['cardAmount']),
            lines: array_values(array_filter(array_map(static fn (array $l) => null === $l['label']['value'] ? null : [
                'label' => self::text($l['label']),
                'quantity' => self::field($l['quantity'], static fn ($v) => (int) round((float) ($v ?? 1))),
                'amount' => self::money($l['amount']),
            ], $data['lines']))),
        );
    }

    public function readIdCard(array $images): IdCardReading
    {
        $data = $this->ask($images, <<<'TXT'
            Voici la photo d'une carte d'identité nationale tunisienne (بطاقة التعريف الوطنية) : le recto,
            et parfois le verso en seconde image. Relève, en recopiant l'écriture arabe telle qu'imprimée :
            - name : le nom complet de la personne, prénom puis filiation (بن / بنت …) puis nom de famille (اللقب),
              par exemple « محمد بن علي الطرابلسي » ;
            - cin : le numéro de la carte, 8 chiffres ;
            - birthDate : la date de naissance ;
            - address : l'adresse (au verso) ;
            - cinDate : la date de délivrance (au verso, après « في ») ; cinPlace : le lieu de délivrance (au verso, avant « في ») ;
            - nationality : « تونسية » pour une carte tunisienne.
            readable = false si ce n'est pas une carte d'identité ou si elle est inexploitable.
            TXT, self::idCardSchema());
        if (!$data['readable']) {
            return new IdCardReading();
        }
        $fields = [];
        foreach (IdCardReading::FIELDS as $key) {
            $fields[$key] = \in_array($key, ['birthDate', 'cinDate'], true) ? self::date($data[$key]) : self::text($data[$key]);
        }
        if (null !== $fields['cin'] && !preg_match('/^\d{8}$/', (string) $fields['cin']->value)) {
            $fields['cin'] = new ReadField(preg_replace('/\D/', '', (string) $fields['cin']->value), min(0.5, $fields['cin']->confidence));
        }

        return new IdCardReading(true, $fields);
    }

    /**
     * @param list<string> $images contenus binaires des pages
     *
     * @return array<string, mixed>
     */
    private function ask(array $images, string $task, array $schema): array
    {
        if ([] === $images) {
            throw new ReadingFailed('Aucune page à lire.');
        }
        $content = array_map(self::page(...), $images);
        $content[] = ['type' => 'text', 'text' => $task];

        try {
            $message = $this->client->beta->messages->create(
                model: $this->model,
                maxTokens: 16000,
                system: self::INSTRUCTIONS,
                messages: [['role' => 'user', 'content' => $content]],
                outputConfig: ['effort' => 'medium', 'format' => ['type' => 'json_schema', 'schema' => $schema]],
                // En cas de refus par le modèle, nouvel essai côté serveur sur un modèle de repli
                fallbacks: 'default',
                betas: ['server-side-fallback-2026-07-01'],
            );
        } catch (\Anthropic\Core\Exceptions\AnthropicException $e) {
            throw new ReadingFailed('Service de lecture indisponible : '.$e->getMessage(), previous: $e);
        }

        $stop = (string) ($message->stopReason ?? '');
        if ('end_turn' !== $stop) {
            throw new ReadingFailed(sprintf('Lecture interrompue (%s).', $stop ?: 'raison inconnue'));
        }
        $json = null;
        foreach ($message->content as $block) {
            if ('text' === $block->type) {
                $json = $block->text; // dernier bloc texte : la réponse finale
            }
        }
        $data = null === $json ? null : json_decode($json, true);
        if (!\is_array($data)) {
            throw new ReadingFailed('Réponse du service de lecture illisible.');
        }

        return $data;
    }

    /** Bloc image ou PDF, selon le contenu réel du fichier. */
    private static function page(string $bytes): array
    {
        $type = (new \finfo(\FILEINFO_MIME_TYPE))->buffer($bytes) ?: '';
        if (str_starts_with($type, 'image/')) {
            [$bytes, $type] = PhotoPreparer::prepare($bytes, $type);
        }
        $source = ['type' => 'base64', 'mediaType' => $type, 'data' => base64_encode($bytes)];
        if ('application/pdf' === $type) {
            return ['type' => 'document', 'source' => $source];
        }
        if (!\in_array($type, self::IMAGE_TYPES, true)) {
            throw new ReadingFailed(sprintf('Format de page non pris en charge (%s).', $type));
        }

        return ['type' => 'image', 'source' => $source];
    }

    // --- Conversion des champs lus ---

    private static function field(array $read, callable $convert): ReadField
    {
        $confidence = max(0.0, min(1.0, (float) $read['confidence']));

        return new ReadField($convert($read['value']), null === $read['value'] ? 0.0 : $confidence);
    }

    private static function text(array $read): ?ReadField
    {
        $value = null === $read['value'] ? null : trim((string) $read['value']);

        return null === $value || '' === $value ? null : self::field($read, static fn () => $value);
    }

    private static function money(array $read): ?ReadField
    {
        return null === $read['value'] ? null : self::field($read, self::millimes(...));
    }

    private static function date(array $read): ?ReadField
    {
        $value = $read['value'];
        if (!\is_string($value) || false === \DateTimeImmutable::createFromFormat('!Y-m-d', $value)) {
            return null;
        }

        return self::field($read, static fn () => $value);
    }

    private static function millimes(mixed $dinars): ?int
    {
        return null === $dinars ? null : (int) round((float) $dinars * 1000);
    }

    // --- Schémas de réponse (sorties structurées) ---

    private static function read(string|array $type, string $description): array
    {
        return [
            'type' => 'object',
            'description' => $description,
            'properties' => [
                'value' => ['type' => \is_array($type) ? [...$type, 'null'] : [$type, 'null']],
                'confidence' => ['type' => 'number'],
            ],
            'required' => ['value', 'confidence'],
            'additionalProperties' => false,
        ];
    }

    private static function object(array $properties): array
    {
        return ['type' => 'object', 'properties' => $properties, 'required' => array_keys($properties), 'additionalProperties' => false];
    }

    public static function invoiceSchema(): array
    {
        return self::object([
            'readable' => ['type' => 'boolean'],
            'supplierName' => self::read('string', 'Raison sociale du fournisseur'),
            'supplierTaxId' => self::read('string', 'Matricule fiscal du fournisseur'),
            'number' => self::read('string', 'Numéro de facture'),
            'issuedOn' => self::read('string', 'Date de facture, AAAA-MM-JJ'),
            'totalExclTax' => self::read('number', 'Total HT en dinars'),
            'totalTax' => self::read('number', 'Total TVA en dinars'),
            'stampDuty' => self::read('number', 'Droit de timbre en dinars'),
            'totalInclTax' => self::read('number', 'Total TTC / net à payer en dinars'),
            'lines' => ['type' => 'array', 'items' => self::object([
                'designation' => self::read('string', 'Désignation de l\'article'),
                'quantity' => self::read('number', 'Quantité facturée'),
                'unit' => self::read('string', 'Unité imprimée (kg, L, pièce, carton…)'),
                'unitPrice' => self::read('number', 'Prix unitaire HT en dinars'),
                'total' => self::read('number', 'Total HT de la ligne en dinars'),
            ])],
        ]);
    }

    public static function idCardSchema(): array
    {
        return self::object([
            'readable' => ['type' => 'boolean'],
            'name' => self::read('string', 'Nom complet en arabe : prénom, filiation, nom de famille'),
            'cin' => self::read('string', 'Numéro de la carte (8 chiffres)'),
            'birthDate' => self::read('string', 'Date de naissance, AAAA-MM-JJ'),
            'address' => self::read('string', 'Adresse'),
            'cinDate' => self::read('string', 'Date de délivrance, AAAA-MM-JJ'),
            'cinPlace' => self::read('string', 'Lieu de délivrance'),
            'nationality' => self::read('string', 'Nationalité'),
        ]);
    }

    public static function closureSchema(): array
    {
        return self::object([
            'readable' => ['type' => 'boolean'],
            'businessDate' => self::read('string', 'Date de la journée, AAAA-MM-JJ'),
            'totalCollected' => self::read('number', 'Total encaissé en dinars'),
            'cashAmount' => self::read('number', 'Encaissé en espèces, en dinars'),
            'cardAmount' => self::read('number', 'Encaissé par carte, en dinars'),
            'lines' => ['type' => 'array', 'items' => self::object([
                'label' => self::read('string', 'Libellé de l\'article vendu'),
                'quantity' => self::read('number', 'Quantité vendue'),
                'amount' => self::read('number', 'Montant de la ligne en dinars'),
            ])],
        ]);
    }
}
