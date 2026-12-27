<?php

namespace App\Service\Pastrami;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\PastramiMessage;
use App\Entity\PastramiQuestion;
use App\Entity\Product;
use App\Entity\Supplier;
use App\Entity\User;
use App\Enum\Feature;
use Doctrine\ORM\EntityManagerInterface;
use Psr\Log\LoggerInterface;
use Symfony\Component\DependencyInjection\Attribute\Autowire;

/**
 * Pastrami, le guide de l'application, qui parle en derja tunisienne.
 *
 * Il répond avec le modèle (outils de lecture et de navigation uniquement : il montre, il ne fait rien
 * à la place de l'utilisateur), ou sans modèle grâce à la carte de l'application : réponses rapides
 * fréquentes, quota du jour atteint, clé d'API absente (mode « hors service ») ou erreur du modèle.
 */
final class Pastrami
{
    public const DEFAULT_QUOTA = 50;
    private const HISTORY = 12;
    private const MAX_TURNS = 5;

    /** Réponses rapides de l'accueil, servies sans le modèle : écran ou visite. */
    private const STARTERS = [
        'nsajjel el bi3' => 'count', 'نسجل البيع' => 'count', 'تسجيل المبيعات' => 'count', 'enregistrer les ventes' => 'count',
        'nchouf el stock' => 'stock', 'نشوف الستوك' => 'stock', 'عرض المخزون' => 'stock', 'voir le stock' => 'stock',
        'nsakker el caisse' => 'closure', 'نسكر الكاسة' => 'closure', 'إغلاق الصندوق' => 'closure', 'fermer la caisse' => 'closure',
        'nfhem el app' => 'tour:first_day', 'نفهم التطبيقة' => 'tour:first_day', 'فهم التطبيق' => 'tour:first_day', 'comprendre l\'app' => 'tour:first_day',
    ];

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly PlatformMap $map,
        private readonly Indicators $indicators,
        PastramiModelFactory $models,
        private readonly LoggerInterface $logger,
        private readonly \App\Service\Billing\Subscriptions $subscriptions,
        #[Autowire('%kernel.project_dir%/config/pastrami/system_prompt.md')] private readonly string $promptPath,
        #[Autowire(env: 'int:default:pastrami_quota:PASTRAMI_DAILY_QUOTA')] private readonly int $dailyQuota = self::DEFAULT_QUOTA,
    ) {
        $this->model = $models->create();
    }

    private readonly ?PastramiModel $model;

    public function enabled(): bool
    {
        return null !== $this->model;
    }

    /** Messages envoyés au modèle aujourd'hui par l'établissement (les réponses locales ne comptent pas). */
    public function used(Cafe $cafe): int
    {
        return (int) $this->em->createQuery('SELECT COUNT(m.id) FROM '.PastramiMessage::class.' m WHERE m.cafe = :cafe AND m.role = :role AND m.local = false AND m.createdAt >= :today')
            ->setParameters(['cafe' => $cafe, 'role' => PastramiMessage::ASSISTANT, 'today' => new \DateTimeImmutable('today')])
            ->getSingleScalarResult();
    }

    public function remaining(Cafe $cafe): int
    {
        return max(0, $this->dailyQuota - $this->used($cafe));
    }

    /** @return list<PastramiMessage> */
    public function history(User $user, int $limit = 40): array
    {
        $rows = $this->em->getRepository(PastramiMessage::class)->findBy(['user' => $user], ['id' => 'DESC'], $limit);

        return array_reverse($rows);
    }

    /**
     * Conversation affichée à l'ouverture : les messages du jour (heure de Tunis) seulement, sans réponse
     * orpheline en tête (une réponse dont la question a été coupée). Une journée neuve commence par l'accueil.
     *
     * @return list<PastramiMessage>
     */
    public function conversation(User $user, ?\DateTimeImmutable $now = null): array
    {
        $tz = new \DateTimeZone('Africa/Tunis');
        $start = ($now ?? new \DateTimeImmutable('now', $tz))->setTimezone($tz)->setTime(0, 0);
        $rows = array_values(array_filter($this->history($user), static fn (PastramiMessage $m) => $m->getCreatedAt() >= $start));
        while ([] !== $rows && PastramiMessage::USER !== $rows[0]->getRole() && !$rows[0]->isBriefing()) {
            array_shift($rows);
        }

        return $rows;
    }

    public function clear(User $user): void
    {
        $this->em->createQuery('DELETE FROM '.PastramiMessage::class.' m WHERE m.user = :user')->setParameter('user', $user)->execute();
    }

    /**
     * @return array{text: string, actions: list<array<string, mixed>>, local: bool}
     */
    public function chat(User $user, Cafe $cafe, string $message, ?string $screen, string $lang): array
    {
        $message = mb_substr(trim($message), 0, 1000);
        $screens = $this->map->forUser($user, $cafe);
        $script = LocalGuide::scriptFor($message, $lang);
        $history = $this->history($user, self::HISTORY);
        $this->em->persist(new PastramiMessage($cafe, $user, PastramiMessage::USER, $message));

        $reply = $this->starter($message, $screens, $script, $user, $cafe)
            ?? match (true) {
                null === $this->model => $this->local($message, $screens, $script, 'off'),
                $this->remaining($cafe) <= 0 => $this->local($message, $screens, $script, 'quota'),
                default => $this->ask($user, $cafe, $message, $screen, $lang, $script, $screens, $history),
            };

        $this->em->persist(new PastramiMessage($cafe, $user, PastramiMessage::ASSISTANT, $reply['text'], $reply['actions'], $reply['local']));
        $this->em->flush();

        return $reply;
    }

    /** @return array{text: string, actions: list<array<string, mixed>>, local: bool}|null */
    private function starter(string $message, array $screens, string $script, User $user, Cafe $cafe): ?array
    {
        $target = self::STARTERS[mb_strtolower(trim($message))] ?? null;
        if (null === $target) {
            return null;
        }
        if (str_starts_with($target, 'tour:')) {
            $tour = $this->tourFor($user, $cafe, substr($target, 5));
            if (null === $tour) {
                return null;
            }

            return [
                'text' => match ($script) {
                    LocalGuide::ARABIC => 'يزي! نعملو دورة صغيرة في التطبيقة، خطوة بخطوة.',
                    LocalGuide::STANDARD => 'رائع! نقوم بجولة قصيرة في التطبيق، خطوة بخطوة.',
                    LocalGuide::FRENCH => 'Super ! On fait un petit tour de l\'app, étape par étape.',
                    default => 'Yezzi ! Na3mlou tour sghir fel app, étape b étape.',
                },
                'actions' => [['type' => 'tour', 'tour' => $tour['id'], 'label' => self::tourTitle($tour, $script)]],
                'local' => true,
            ];
        }
        $found = PlatformMap::find($screens, $target);
        if (null === $found) {
            return null;
        }
        $answer = LocalGuide::answer($found['words'][0].' '.$found['name'], [$found], $script);

        return ['text' => LocalGuide::say($script, 'found', $found['name']), 'actions' => $answer['actions'], 'local' => true];
    }

    /** @return array{text: string, actions: list<array<string, mixed>>, local: bool} */
    private function local(string $message, array $screens, string $script, ?string $prefix): array
    {
        // Hors service ou quota atteint : Pastrami reste en derja, en lettres latines ou arabes comme l'utilisateur
        if (null !== $prefix && LocalGuide::FRENCH === $script) {
            $script = LocalGuide::DERJA;
        }
        $answer = LocalGuide::answer($message, $screens, 'fr', null === $prefix ? null : $script);
        $text = null === $prefix ? $answer['text'] : LocalGuide::say($script, $prefix)."\n".$answer['text'];

        return ['text' => $text, 'actions' => $answer['actions'], 'local' => true];
    }

    /**
     * @param list<array<string, mixed>> $screens
     * @param list<PastramiMessage>      $history
     *
     * @return array{text: string, actions: list<array<string, mixed>>, local: bool}
     */
    private function ask(User $user, Cafe $cafe, string $message, ?string $screen, string $lang, string $script, array $screens, array $history): array
    {
        $messages = [];
        foreach ($history as $m) {
            $role = PastramiMessage::USER === $m->getRole() ? 'user' : 'assistant';
            if ([] === $messages && 'assistant' === $role) {
                continue;
            }
            $last = array_key_last($messages);
            if (null !== $last && $messages[$last]['role'] === $role) {
                $messages[$last]['content'] .= "\n".$m->getContent();
            } else {
                $messages[] = ['role' => $role, 'content' => $m->getContent()];
            }
        }
        $last = array_key_last($messages);
        if (null !== $last && 'user' === $messages[$last]['role']) {
            $messages[$last]['content'] .= "\n".$message;
        } else {
            $messages[] = ['role' => 'user', 'content' => $message];
        }

        $system = [
            ['type' => 'text', 'text' => $this->instructions($user, $cafe, $screens), 'cacheControl' => ['type' => 'ephemeral']],
            ['type' => 'text', 'text' => $this->context($user, $cafe, $screen, $lang, $screens)],
        ];
        $text = [];
        $actions = [];
        try {
            for ($turn = 0; $turn < self::MAX_TURNS; ++$turn) {
                $response = $this->model->reply($system, $messages, self::tools());
                if ('refusal' === $response['stop']) {
                    return $this->local($message, $screens, $script, null);
                }
                $results = [];
                foreach ($response['blocks'] as $block) {
                    if ('text' === $block['type']) {
                        $text[] = trim($block['text']);
                    } elseif ('tool_use' === $block['type']) {
                        [$result, $error, $action] = $this->runTool($block['name'], $block['input'] ?? [], $user, $cafe, $screens, $script, $screen);
                        if (null !== $action) {
                            $actions[] = $action;
                        }
                        $results[] = ['type' => 'tool_result', 'toolUseID' => $block['id'], 'content' => $result, 'isError' => $error];
                    }
                }
                if ('tool_use' !== $response['stop'] || [] === $results) {
                    break;
                }
                $messages[] = ['role' => 'assistant', 'content' => $response['raw']];
                $messages[] = ['role' => 'user', 'content' => $results];
            }
        } catch (\Throwable $e) {
            $this->logger->warning('Pastrami : le modèle ne répond pas ({error})', ['error' => $e->getMessage()]);

            return $this->local($message, $screens, $script, 'off');
        }

        $text = trim(implode("\n", array_filter($text)));
        if ('' === $text) {
            return $this->local($message, $screens, $script, null);
        }

        return ['text' => $text, 'actions' => self::unique($actions), 'local' => false];
    }

    /**
     * Exécute un outil. Lecture et navigation seulement ; les identifiants inconnus sont refusés.
     *
     * @return array{0: string, 1: bool, 2: array<string, mixed>|null} résultat pour le modèle, erreur ?, action pour l'application
     */
    private function runTool(string $name, array $input, User $user, Cafe $cafe, array $screens, string $script, ?string $current): array
    {
        $unknownScreen = static fn (string $id) => ['Écran inconnu ou non ouvert à ce compte : '.$id.'. Écrans possibles : '.implode(', ', array_column($screens, 'id')), true, null];
        switch ($name) {
            case 'ouvrir_ecran':
                $id = (string) ($input['id_ecran'] ?? '');
                $s = PlatformMap::find($screens, $id);
                if (null === $s) {
                    return $unknownScreen($id);
                }
                if ($s['locked']) {
                    return ['Cet écran n\'est pas dans la formule de l\'établissement : explique ce qu\'il apporte et propose l\'écran subscription.', true, null];
                }

                return ['Bouton « '.LocalGuide::label($script, 'go').' » affiché vers '.$s['name'].'.', false, ['type' => 'open', 'screen' => $id, 'label' => LocalGuide::label($script, 'go')]];
            case 'montrer_element':
                $id = (string) ($input['id_ecran'] ?? '');
                $guide = (string) ($input['guide_id'] ?? '');
                if (null === PlatformMap::find($screens, $id)) {
                    return $unknownScreen($id);
                }
                if (!PlatformMap::hasGuide($screens, $id, $guide)) {
                    return ['guide_id inconnu pour cet écran. Possibles : '.implode(', ', array_column(PlatformMap::find($screens, $id)['actions'], 'guide_id')), true, null];
                }
                $bubble = mb_substr(trim((string) ($input['texte'] ?? '')), 0, 160);

                return ['Bouton « '.LocalGuide::label($script, 'show').' » affiché.', false, ['type' => 'show', 'screen' => $id, 'guide_id' => $guide, 'text' => $bubble, 'label' => LocalGuide::label($script, 'show')]];
            case 'lancer_visite':
                $tour = $this->tourFor($user, $cafe, (string) ($input['id_visite'] ?? ''));
                if (null === $tour) {
                    return ['Visite inconnue. Possibles : '.implode(', ', array_column($this->map->toursForUser($user, $cafe), 'id')), true, null];
                }

                return ['Bouton de la visite affiché.', false, ['type' => 'tour', 'tour' => $tour['id'], 'label' => self::tourTitle($tour, $script)]];
            case 'lire_indicateurs':
                $names = array_values(array_filter((array) ($input['liste'] ?? []), 'is_string'));

                return [json_encode($this->indicators->read($user, $cafe, $names), \JSON_UNESCAPED_UNICODE), false, null];
            case 'chercher_dans_app':
                return [json_encode($this->search($user, $cafe, (string) ($input['texte'] ?? ''), $screens), \JSON_UNESCAPED_UNICODE), false, null];
            case 'proposer_reponses':
                $replies = array_slice(array_values(array_filter(array_map(static fn ($r) => mb_substr(trim((string) $r), 0, 40), (array) ($input['reponses'] ?? [])))), 0, 4);

                return [[] === $replies ? 'Aucune réponse.' : 'Réponses affichées.', [] === $replies, [] === $replies ? null : ['type' => 'replies', 'replies' => $replies]];
            case 'noter_question_sans_reponse':
                $question = trim((string) ($input['question'] ?? ''));
                if ('' !== $question) {
                    $this->em->persist(new PastramiQuestion($cafe, $question, $current));
                }

                return ['Question notée.', false, null];
            default:
                return ['Outil inconnu.', true, null];
        }
    }

    /** @return array<string, mixed> */
    private function search(User $user, Cafe $cafe, string $text, array $screens): array
    {
        $text = mb_substr(trim($text), 0, 60);
        $screen = LocalGuide::match($text, $screens);
        $out = ['ecran' => null === $screen ? null : ['id' => $screen['id'], 'name' => $screen['name']]];
        if ('employee' === PlatformMap::role($user) || mb_strlen($text) < 2) {
            return $out;
        }
        $like = '%'.addcslashes(mb_strtolower($text), '%_').'%';
        foreach (['articles' => Article::class, 'produits' => Product::class, 'fournisseurs' => Supplier::class] as $key => $class) {
            $out[$key] = array_column($this->em->createQuery('SELECT e.name FROM '.$class.' e WHERE e.cafe = :cafe AND LOWER(e.name) LIKE :q')
                ->setParameters(['cafe' => $cafe, 'q' => $like])->setMaxResults(5)->getArrayResult(), 'name');
        }
        $out['ou'] = ['articles' => 'catalog', 'produits' => 'stock', 'fournisseurs' => 'suppliers'];

        return $out;
    }

    /** @param array<string, mixed> $tour */
    private static function tourTitle(array $tour, string $script): string
    {
        return match ($script) {
            LocalGuide::ARABIC => $tour['title_ar'],
            LocalGuide::STANDARD => $tour['title_arb'],
            default => $tour['title'],
        };
    }

    private function tourFor(User $user, Cafe $cafe, string $id): ?array
    {
        foreach ($this->map->toursForUser($user, $cafe) as $tour) {
            if ($tour['id'] === $id) {
                return $tour;
            }
        }

        return null;
    }

    /** Partie stable du prompt (mise en cache) : personnalité, règles, carte, visites, formules. */
    private function instructions(User $user, Cafe $cafe, array $screens): string
    {
        $compact = array_map(static fn ($s) => array_filter([
            'id' => $s['id'], 'name' => $s['name'], 'space' => $s['space'] ?? null, 'group' => $s['group'], 'locked' => $s['locked'] ?: null,
            'purpose' => $s['purpose'], 'actions' => $s['actions'], 'tasks' => $s['tasks'], 'limits' => $s['limits'] ?: null, 'words' => $s['words'],
        ], static fn ($v) => null !== $v), $screens);
        $tours = array_map(static fn ($t) => ['id' => $t['id'], 'title' => $t['title']], $this->map->toursForUser($user, $cafe));
        $plans = [];
        foreach ($this->subscriptions->plansFor($cafe) as $plan) {
            $plans[] = [
                'name' => $plan->getName(),
                'prix' => ($plan->price('month', $cafe->getBusinessType()) / 1000).' DT TTC / mois, '.($plan->price('year', $cafe->getBusinessType()) / 1000).' DT TTC / an',
                'ouvre' => array_values(array_map(static fn (Feature $f) => $f->label($cafe->getBusinessType()), array_filter(Feature::forActivity($cafe->getBusinessType()), static fn (Feature $f) => $plan->includes($f, $cafe->getBusinessType())))),
            ];
        }

        return trim((string) file_get_contents($this->promptPath))
            ."\n\n# Navigation (sections du menu)\n".$this->map->navigation($cafe)
            ."\n\n# Carte de Mhasbi (écrans ouverts à ce compte ; id pour les outils)\n".json_encode($compact, \JSON_UNESCAPED_UNICODE)
            ."\n\n# Visites guidées (id pour lancer_visite)\n".json_encode($tours, \JSON_UNESCAPED_UNICODE)
            ."\n\n# Formules (Pastrami est inclus dans toutes)\n".json_encode($plans, \JSON_UNESCAPED_UNICODE);
    }

    /** Partie qui change à chaque message : écran actuel, langue, rôle, formule, quelques chiffres. */
    private function context(User $user, Cafe $cafe, ?string $screen, string $lang, array $screens): string
    {
        $current = null === $screen ? null : PlatformMap::find($screens, $screen);
        $role = PlatformMap::role($user);
        $plan = $cafe->getPlan();
        $quick = $this->indicators->read($user, $cafe, array_values(array_intersect(['stock_bas', 'a_verifier', 'fin_de_service_aujourdhui'], Indicators::allowed($user, $cafe))));
        $lines = [
            '# Contexte',
            'Écran actuel : '.(null === $current ? 'inconnu' : $current['name'].' (id '.$current['id'].')'),
            'Langue de l\'application : '.match ($lang) {
                LocalGuide::STANDARD => 'arabe standard. Si l\'utilisateur écrit en lettres arabes, réponds en arabe standard (fusha) simple, pas en derja',
                'ar' => 'arabe',
                default => 'français',
            },
            'Rôle : '.['owner' => 'propriétaire', 'manager' => 'gérant', 'employee' => 'employé'][$role],
            'Type d\'établissement : '.$cafe->getBusinessType()->label(),
            'Formule : '.($plan?->getName() ?? 'aucune').($cafe->isPlanTrial() ? ' (essai gratuit)' : ''),
            'Indicateurs (lecture seule) : '.json_encode($quick, \JSON_UNESCAPED_UNICODE),
            'Heure à Tunis : '.(new \DateTimeImmutable('now', new \DateTimeZone('Africa/Tunis')))->format('H:i'),
        ];

        return implode("\n", $lines);
    }

    /** @return list<array<string, mixed>> */
    public static function tools(): array
    {
        $schema = static fn (array $props, array $required) => ['type' => 'object', 'properties' => $props, 'required' => $required, 'additionalProperties' => false];

        return [
            ['name' => 'ouvrir_ecran', 'description' => 'Affiche le bouton « Wassalni lghadi » qui ouvre un écran de la carte. Seulement un id de la carte.', 'inputSchema' => $schema(['id_ecran' => ['type' => 'string', 'description' => 'id de l\'écran dans la carte']], ['id_ecran'])],
            ['name' => 'montrer_element', 'description' => 'Affiche le bouton « Warrini win » qui ouvre l\'écran et met en surbrillance un bouton ou un champ (guide_id de la carte), avec une bulle courte.', 'inputSchema' => $schema(['id_ecran' => ['type' => 'string'], 'guide_id' => ['type' => 'string'], 'texte' => ['type' => 'string', 'description' => 'bulle de 1 phrase, dans la langue de l\'utilisateur']], ['id_ecran', 'guide_id', 'texte'])],
            ['name' => 'lancer_visite', 'description' => 'Propose une visite guidée pas à pas (id de la liste des visites).', 'inputSchema' => $schema(['id_visite' => ['type' => 'string']], ['id_visite'])],
            ['name' => 'lire_indicateurs', 'description' => 'Lit des chiffres de l\'établissement autorisés pour ce compte. Noms : '.implode(', ', Indicators::ALL).'.', 'inputSchema' => $schema(['liste' => ['type' => 'array', 'items' => ['type' => 'string', 'enum' => Indicators::ALL]]], ['liste'])],
            ['name' => 'chercher_dans_app', 'description' => 'Cherche un écran, un article, un produit ou un fournisseur par son nom.', 'inputSchema' => $schema(['texte' => ['type' => 'string']], ['texte'])],
            ['name' => 'proposer_reponses', 'description' => 'Affiche 2 à 4 réponses rapides en boutons sous ton message.', 'inputSchema' => $schema(['reponses' => ['type' => 'array', 'items' => ['type' => 'string'], 'maxItems' => 4]], ['reponses'])],
            ['name' => 'noter_question_sans_reponse', 'description' => 'Note une question à laquelle tu ne sais pas répondre, reformulée sans nom ni chiffre, pour améliorer la carte.', 'inputSchema' => $schema(['question' => ['type' => 'string']], ['question'])],
        ];
    }

    /** @param list<array<string, mixed>> $actions */
    private static function unique(array $actions): array
    {
        $seen = [];
        $out = [];
        foreach ($actions as $a) {
            $key = json_encode($a);
            if (!isset($seen[$key])) {
                $seen[$key] = true;
                $out[] = $a;
            }
        }

        return $out;
    }
}
