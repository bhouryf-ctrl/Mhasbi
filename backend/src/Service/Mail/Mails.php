<?php

namespace App\Service\Mail;

use Psr\Log\LoggerInterface;
use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\Mailer\MailerInterface;
use Symfony\Component\Mime\Address;
use Symfony\Component\Mime\Email;

/**
 * Envoi d'un e-mail texte simple. Sans serveur d'envoi réglé (MAILER_DSN à null://), rien ne part
 * et l'appelant le sait : l'appli propose alors de partager le message autrement (WhatsApp, SMS).
 */
final class Mails
{
    public function __construct(
        private readonly MailerInterface $mailer,
        private readonly LoggerInterface $logger,
        #[Autowire('%env(MAILER_DSN)%')] private readonly string $dsn,
        #[Autowire('%env(MAILER_FROM)%')] private readonly string $from,
    ) {
    }

    public function configured(): bool
    {
        return '' !== $this->dsn && !str_starts_with($this->dsn, 'null://');
    }

    /** @return bool vrai si l'e-mail est parti */
    public function send(string $to, string $subject, string $text, ?string $replyTo = null): bool
    {
        if (!$this->configured()) {
            return false;
        }
        try {
            $email = (new Email())->from(new Address($this->from, 'Mhasbi'))->to($to)->subject($subject)->text($text);
            if (null !== $replyTo) {
                $email->replyTo($replyTo);
            }
            $this->mailer->send($email);

            return true;
        } catch (\Throwable $e) {
            $this->logger->warning('E-mail non envoyé : '.$e->getMessage());

            return false;
        }
    }
}
