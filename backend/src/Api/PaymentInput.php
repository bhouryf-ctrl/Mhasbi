<?php

namespace App\Api;

use App\Entity\Expense;
use App\Entity\Invoice;
use App\Enum\PaymentMethod;
use App\Exception\BusinessRuleException;

/**
 * Applique un règlement envoyé par le client :
 * { paymentMethod: cash|transfer|card|cheque, paidOn?: AAAA-MM-JJ } ou { paid: false }.
 */
final class PaymentInput
{
    public static function apply(Invoice|Expense $payable, Payload $in): void
    {
        if (false === $in->bool('paid')) {
            $payable->markUnpaid();

            return;
        }
        if (!$in->has('paymentMethod')) {
            return;
        }
        $method = PaymentMethod::tryFrom((string) $in->string('paymentMethod'))
            ?? throw new BusinessRuleException(['Mode de paiement attendu : cash, transfer, card ou cheque.']);
        $payable->markPaid($in->date('paidOn') ?? new \DateTimeImmutable('today'), $method);
    }
}
