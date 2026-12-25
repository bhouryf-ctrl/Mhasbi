<?php

namespace App\Service\Document;

use App\Entity\Article;
use App\Entity\ArticleAlias;
use App\Entity\CashClosure;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Repository\ArticleAliasRepository;
use App\Repository\CashClosureRepository;
use App\Service\Stock\RecipeExploder;
use App\Entity\StockMovement;
use App\Service\Stock\StockLedger;
use App\Service\Text;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Validation d'une clôture : ventes × recettes → sorties de stock, puis apprentissage des libellés.
 */
final class ClosureValidator
{
    public function __construct(
        private readonly CashClosureRepository $closures,
        private readonly ArticleAliasRepository $aliases,
        private readonly RecipeExploder $exploder,
        private readonly StockLedger $ledger,
        private readonly EntityManagerInterface $em,
        private readonly \App\Service\Partners\Partners $partners,
        private readonly \App\Service\Accounting\DeclaredMonths $declared,
    ) {
    }

    public function validate(CashClosure $closure): void
    {
        $this->declared->assertOpen($closure->getCafe(), $closure->getBusinessDate(), 'cette vente');
        $this->createMissingArticles($closure);
        $this->assertValidatable($closure);

        // Remises partenaires du même jour et de la même caisse : la caisse attendue en tient compte
        $this->partners->syncClosure($closure);
        $this->em->wrapInTransaction(function () use ($closure): void {
            $date = $closure->getBusinessDate();
            foreach ($this->exploder->explode($closure->getLines()) as $consumption) {
                $this->ledger->sale($consumption['product'], $consumption['quantity'], $date, $closure);
            }

            $learned = [];
            foreach ($closure->getLines() as $line) {
                $article = $line->getArticle();
                \assert(null !== $article);
                $key = Text::key($line->getLabel());
                if ($key === Text::key($article->getName()) || isset($learned[$key])) {
                    continue;
                }
                $learned[$key] = true;
                $alias = $this->aliases->findFor($closure->getCafe(), $line->getLabel());
                if (null === $alias) {
                    $this->em->persist(new ArticleAlias($line->getLabel(), $article));
                } else {
                    $alias->setArticle($article);
                }
            }
            $closure->freezeVatRates();
            $closure->setStatus(DocumentStatus::Validated);
        });
    }

    /**
     * Réouverture pour correction : les mouvements de stock du document sont défaits
     * et il repasse « à vérifier ». Il faudra le valider à nouveau.
     */
    public function reopen(CashClosure $closure): void
    {
        $this->declared->assertOpen($closure->getCafe(), $closure->getBusinessDate(), 'cette vente');
        if (!$closure->isValidated()) {
            throw new BusinessRuleException(['Cette clôture n\'est pas validée.']);
        }

        $this->em->wrapInTransaction(function () use ($closure): void {
            foreach ($this->em->getRepository(StockMovement::class)->findBy(['closure' => $closure]) as $movement) {
                $this->ledger->cancel($movement);
            }
            $closure->setStatus(DocumentStatus::ToVerify);
        });
    }

    /**
     * Ventes que la carte ne connaît pas encore : chaque libellé du ticket devient un article,
     * au prix lu sur le ticket, rangé « À classer » et masqué du menu public en attendant d'être complété.
     */
    private function createMissingArticles(CashClosure $closure): void
    {
        if (DocumentStatus::ToVerify !== $closure->getStatus()) {
            return;
        }
        $created = [];
        foreach ($closure->getLines() as $line) {
            if (null !== $line->getArticle() || '' === trim($line->getLabel())) {
                continue;
            }
            $key = Text::key($line->getLabel());
            if (!isset($created[$key])) {
                $label = trim($line->getLabel());
                $name = mb_strtoupper(mb_substr($label, 0, 1)).mb_strtolower(mb_substr($label, 1));
                $price = null !== $line->getAmount() && $line->getQuantity() > 0 ? intdiv($line->getAmount(), $line->getQuantity()) : 0;
                $created[$key] = (new Article($closure->getCafe(), $name, $price))->setCategory('À classer')->setVisibleOnMenu(false);
                $this->em->persist($created[$key]);
            }
            $line->setArticle($created[$key]);
        }
    }

    private function assertValidatable(CashClosure $closure): void
    {
        $errors = [];
        if (DocumentStatus::ToVerify !== $closure->getStatus()) {
            $errors[] = $closure->isValidated()
                ? 'Cette clôture est déjà validée.'
                : 'La lecture de ce bordereau n\'est pas terminée.';
        }
        if (null === $closure->getBusinessDate()) {
            $errors[] = 'Indiquez la date de la clôture.';
        }
        if ($closure->getLines()->isEmpty()) {
            $errors[] = 'Le bordereau n\'a aucune vente.';
        }
        foreach (['total encaissé' => $closure->getTotalCollected(), 'espèces' => $closure->getCashAmount(), 'carte' => $closure->getCardAmount(), 'espèces comptées' => $closure->getCountedCash()] as $what => $amount) {
            if (null !== $amount && $amount < 0) {
                $errors[] = sprintf('Le montant « %s » ne peut pas être négatif.', $what);
            }
        }
        foreach ($closure->getLines() as $line) {
            $article = $line->getArticle();
            if (null === $article) {
                $errors[] = sprintf('« %s » : associez cet article de caisse.', $line->getLabel());
            }
            if ($line->getQuantity() < 0) {
                $errors[] = sprintf('« %s » : la quantité ne peut pas être négative.', $line->getLabel());
            }
            if (null !== $line->getAmount() && $line->getAmount() < 0) {
                $errors[] = sprintf('« %s » : le montant ne peut pas être négatif.', $line->getLabel());
            }
        }
        if ([] === $errors && null !== $this->closures->findDuplicate($closure)) {
            $errors[] = sprintf(
                'Doublon : un bordereau de la caisse « %s » est déjà validé pour le %s.',
                $closure->getRegister(),
                $closure->getBusinessDate()->format('d/m/Y'),
            );
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
    }
}
