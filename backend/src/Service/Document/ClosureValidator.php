<?php

namespace App\Service\Document;

use App\Entity\Article;
use App\Entity\ArticleAlias;
use App\Entity\CashClosure;
use App\Entity\PlanningRules;
use App\Entity\SaleLine;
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
        private readonly \App\Service\Coffee\CoffeeMachine $coffee,
    ) {
    }

    public function validate(CashClosure $closure): void
    {
        $this->declared->assertOpen($closure->getCafe(), $closure->getBusinessDate(), 'cette vente');
        $this->fillTotalLine($closure);
        $this->createMissingArticles($closure);
        $this->assertValidatable($closure);

        // Remises partenaires du même jour et de la même caisse : la caisse attendue en tient compte
        $this->partners->syncClosure($closure);
        $this->em->wrapInTransaction(function () use ($closure): void {
            $date = $closure->getBusinessDate();
            $counted = $this->countedAfter($closure);
            $given = array_map(static fn (array $g) => $g + ['given' => true], $this->coffee->givenAway($closure));
            foreach ([...$this->exploder->explode($closure->getLines()), ...$given] as $consumption) {
                // Ce qui reste a été compté avant l'enregistrement des ventes : elles sont déjà dans le comptage.
                // L'écart noté à ce moment-là est réduit d'autant, et le stock reste ce qui a été compté.
                if (null !== $service = $counted[$consumption['product']->getId()] ?? null) {
                    $this->ledger->adjustTo($consumption['product'], $consumption['product']->getQuantity() + $consumption['quantity'], $date, "Passation · $service")?->setClosure($closure);
                }
                if ($consumption['given'] ?? false) {
                    $this->ledger->loss($consumption['product'], $consumption['quantity'], $date, 'Cafés offerts, ratés ou bus par l\'équipe')->setClosure($closure);
                } else {
                    $this->ledger->sale($consumption['product'], $consumption['quantity'], $date, $closure);
                }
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
            $counted = $this->countedAfter($closure);
            $back = [];
            foreach ($this->em->getRepository(StockMovement::class)->findBy(['closure' => $closure]) as $movement) {
                $product = $movement->getProduct();
                $back[$product->getId()] = [$product, ($back[$product->getId()][1] ?? 0) - $movement->getQuantity()];
                $this->ledger->cancel($movement);
            }
            // Compté depuis : le stock reste ce qui a été compté, l'écart du comptage reprend ces ventes
            foreach ($back as $id => [$product, $quantity]) {
                if (0 !== $quantity && isset($counted[$id])) {
                    $this->ledger->adjustTo($product, $product->getQuantity() - $quantity, $closure->getBusinessDate(), "Passation · {$counted[$id]}");
                }
            }
            // Vente au total : sa ligne unique est refaite à la validation, d'après le total corrigé
            if ($closure->isTotalOnly()) {
                $closure->clearLines();
            }
            $closure->setStatus(DocumentStatus::ToVerify);
        });
    }

    /**
     * Produits comptés en fin de service, ce jour-là, pour le service de cette vente ou un service suivant.
     *
     * @return array<int, string> produit => premier service compté qui contient ces ventes
     */
    private function countedAfter(CashClosure $closure): array
    {
        $key = static fn (string $s) => mb_strtolower(trim($s));
        $counts = $this->em->createQuery('SELECT s FROM App\Entity\StockCount s WHERE s.cafe = :cafe AND s.countedOn = :day AND s.service IS NOT NULL ORDER BY s.id ASC')
            ->setParameter('cafe', $closure->getCafe())->setParameter('day', $closure->getBusinessDate(), 'date_immutable')->getResult();
        if ([] === $counts) {
            return [];
        }
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $closure->getCafe()]) ?? new PlanningRules($closure->getCafe());
        $order = array_flip(array_map(static fn (array $s) => $key((string) $s['label']), array_values($rules->getShifts())));
        $sold = $key($closure->getRegister());
        $found = [];
        foreach ($counts as $c) {
            $service = $key((string) $c->getService());
            $rank = $order[$service] ?? 0;
            if ($service !== $sold && (!isset($order[$service], $order[$sold]) || $rank < $order[$sold])) {
                continue;
            }
            $id = $c->getProduct()->getId();
            if (!isset($found[$id]) || $rank < $found[$id][0]) {
                $found[$id] = [$rank, (string) $c->getService()];
            }
        }

        return array_map(static fn (array $f) => $f[1], $found);
    }

    /**
     * Ticket sans détail (total, espèces, carte) : toute la vente va sur un seul article, « Ventes de la caisse »,
     * dont le taux de TVA sert à la déclaration. Il ne touche pas le stock.
     */
    private function fillTotalLine(CashClosure $closure): void
    {
        $total = $closure->getTotalCollected() ?? 0;
        if (DocumentStatus::ToVerify !== $closure->getStatus() || !$closure->getLines()->isEmpty() || $total <= 0) {
            return;
        }
        $cafe = $closure->getCafe();
        $article = $this->aliases->findFor($cafe, CashClosure::TOTAL_LINE)?->getArticle()
            ?? $this->em->getRepository(Article::class)->findOneBy(['cafe' => $cafe, 'name' => CashClosure::TOTAL_LINE]);
        if (null === $article) {
            $article = (new Article($cafe, CashClosure::TOTAL_LINE, 0))->setCategory('Ticket de caisse')->setVisibleOnMenu(false);
            $this->em->persist($article);
            // Reconnu même si le gérant le renomme
            $this->em->persist(new ArticleAlias(CashClosure::TOTAL_LINE, $article));
        }
        $closure->addLine((new SaleLine(CashClosure::TOTAL_LINE, 1, $total))->setArticle($article));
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
            $errors[] = 'Écrivez le total du ticket, ou au moins une vente.';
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
