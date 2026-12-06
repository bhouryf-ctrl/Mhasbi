<?php

namespace App\Service\Document;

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
    ) {
    }

    public function validate(CashClosure $closure): void
    {
        $this->assertValidatable($closure);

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
            $closure->setStatus(DocumentStatus::Validated);
        });
    }

    /**
     * Réouverture pour correction : les mouvements de stock du document sont défaits
     * et il repasse « à vérifier ». Il faudra le valider à nouveau.
     */
    public function reopen(CashClosure $closure): void
    {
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
        foreach ($closure->getLines() as $line) {
            $article = $line->getArticle();
            if (null === $article) {
                $errors[] = sprintf('« %s » : associez cet article de caisse.', $line->getLabel());
            } elseif (!$article->hasRecipe()) {
                $errors[] = sprintf('« %s » : créez sa fiche recette avant de valider.', $article->getName());
            }
            if ($line->getQuantity() < 0) {
                $errors[] = sprintf('« %s » : la quantité ne peut pas être négative.', $line->getLabel());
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
