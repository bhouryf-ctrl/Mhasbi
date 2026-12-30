<?php

namespace App\Service\Reading;

use Symfony\Component\Process\Exception\ExceptionInterface;
use Symfony\Component\Process\Process;

/**
 * Lecture des factures et des tickets sur notre propre serveur, sans service extérieur ni coût par photo :
 * le programme reader/lire.py (RapidOCR et Tesseract) lit les photos et vérifie les calculs.
 * Il est lancé pour un document puis s'arrête, ce qui rend sa mémoire au site. Les documents sont lus un par un,
 * par la file de tâches. Toute erreur lève ReadingFailed : le document passe alors en saisie manuelle.
 */
final class LocalDocumentReader implements DocumentReader, ReadsWithMenu
{
    /** Le serveur n'a qu'un demi-processeur, partagé avec le site */
    private const SECONDS_TO_START = 60;
    private const SECONDS_PER_PAGE = 60;

    /** @param list<string> $command programme à lancer */
    public function __construct(private readonly array $command)
    {
    }

    public function readInvoice(array $images): InvoiceReading
    {
        $data = $this->ask('invoice', $images);

        return new InvoiceReading(
            supplierName: self::field($data['supplierName']),
            supplierTaxId: self::field($data['supplierTaxId']),
            number: self::field($data['number']),
            issuedOn: self::field($data['issuedOn']),
            totalExclTax: self::field($data['totalExclTax']),
            totalTax: self::field($data['totalTax']),
            stampDuty: self::field($data['stampDuty']),
            totalInclTax: self::field($data['totalInclTax']),
            lines: array_map(static fn (array $l) => array_map(static fn (?array $f) => self::field($f) ?? new ReadField(null), $l), $data['lines']),
        );
    }

    public function readClosure(array $images): ClosureReading
    {
        return $this->readClosureWithMenu($images, []);
    }

    public function readClosureWithMenu(array $images, array $menu): ClosureReading
    {
        $data = $this->ask('ticket', $images, $menu);

        return new ClosureReading(
            businessDate: self::field($data['businessDate']),
            totalCollected: self::field($data['totalCollected']),
            cashAmount: self::field($data['cashAmount']),
            cardAmount: self::field($data['cardAmount']),
            lines: $data['lines'],
            ticketNumber: self::field($data['ticketNumber']),
            printedAt: self::field($data['printedAt']),
            gaps: $data['gaps'],
        );
    }

    public function readIdCard(array $images): IdCardReading
    {
        // Carte en arabe : seul le service extérieur sait la lire
        return (new ManualEntryReader())->readIdCard($images);
    }

    /**
     * @param list<string>       $images
     * @param array<string, int> $menu
     *
     * @return array<string, mixed>
     */
    private function ask(string $type, array $images, array $menu = []): array
    {
        if ([] === $images) {
            throw new ReadingFailed('Aucune page à lire.');
        }
        $files = [];
        try {
            foreach ($images as $bytes) {
                $files[] = $file = (string) tempnam(sys_get_temp_dir(), 'lecture');
                file_put_contents($file, $bytes);
            }
            $process = new Process($this->command, timeout: self::SECONDS_TO_START + self::SECONDS_PER_PAGE * \count($files));
            $process->setInput(json_encode(['type' => $type, 'pages' => $files, 'menu' => (object) $menu], \JSON_THROW_ON_ERROR));
            $process->run();
            if (!$process->isSuccessful()) {
                throw new ReadingFailed('Lecture sur le serveur impossible : '.mb_strcut(trim($process->getErrorOutput()) ?: 'code '.$process->getExitCode(), -500));
            }

            return json_decode($process->getOutput(), true, flags: \JSON_THROW_ON_ERROR);
        } catch (ExceptionInterface|\JsonException $e) {
            throw new ReadingFailed('Lecture sur le serveur impossible : '.$e->getMessage(), previous: $e);
        } finally {
            array_map('unlink', array_filter($files));
        }
    }

    private static function field(?array $read): ?ReadField
    {
        return null === $read ? null : new ReadField($read['value'], (float) $read['confidence']);
    }
}
