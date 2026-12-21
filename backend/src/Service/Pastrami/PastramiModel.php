<?php

namespace App\Service\Pastrami;

/**
 * Le modèle de langage derrière Pastrami. Une réponse : raison d'arrêt, blocs lisibles
 * (texte, appels d'outils) et contenu brut à renvoyer tel quel dans la suite de l'échange.
 */
interface PastramiModel
{
    /**
     * @param list<array<string, mixed>> $system   blocs du prompt système
     * @param list<array<string, mixed>> $messages
     * @param list<array<string, mixed>> $tools
     *
     * @return array{stop: string, blocks: list<array{type: string, text?: string, id?: string, name?: string, input?: array<string, mixed>}>, raw: mixed}
     */
    public function reply(array $system, array $messages, array $tools): array;
}
