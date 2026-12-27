import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/bento.dart';
import '../ui/widgets.dart';
import 'catalog_screen.dart';
import 'expenses_screen.dart';
import 'leak_screen.dart';
import 'team_goals_screen.dart';

/// Décisions proposées : « je vous propose de faire ça », ce que ça rapporte, les chiffres utilisés,
/// et deux réponses (« Je le fais », « Pas maintenant »). Une décision répondue n'est plus proposée de la semaine.
class DecisionsTile extends StatefulWidget {
  const DecisionsTile({super.key, required this.decisions, required this.onOpen, this.title, this.intro});

  final List<Json> decisions;
  final void Function(String screen) onOpen;
  final String? title;

  /// Phrase au-dessus des propositions.
  final String? intro;

  @override
  State<DecisionsTile> createState() => _DecisionsTileState();
}

class _DecisionsTileState extends State<DecisionsTile> {
  final _answered = <String>{};

  static IconData _icon(String kind) => switch (kind) {
    'price' => Symbols.sell_rounded,
    'menu' => Symbols.star_rounded,
    'leak' => Symbols.shield_rounded,
    'charge' => Symbols.receipt_long_rounded,
    _ => Symbols.task_alt_rounded,
  };

  Future<void> _answer(Json d, String status) async {
    try {
      await SessionScope.api(context).post('/api/analytics/decisions', {'key': d['key'], 'status': status, 'title': d['title']});
      if (!mounted) return;
      setState(() => _answered.add(d['key'] as String));
      showDone(context, status == 'confirmed' ? tr('Noté : à faire cette semaine.') : tr('Écartée pour cette semaine.'));
    } on ApiException catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final list = widget.decisions.where((d) => !_answered.contains(d['key'])).toList();
    return BentoPanel(
      title: widget.title ?? tr('Que faire cette semaine'),
      icon: Symbols.task_alt_rounded,
      child: list.isEmpty
          ? BentoPositive(
              icon: Symbols.verified_rounded,
              title: tr('Rien d\'autre à décider cette semaine'),
              text: tr('Les prix, les ventes, la caisse et les charges ne montrent rien à corriger.'),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(widget.intro ?? tr('Je vous propose :'), style: TypeScale.small),
                const SizedBox(height: Space.xs),
                for (final (i, d) in list.indexed) ...[
                  if (i > 0) const Divider(height: Space.m),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: p.primary.withValues(alpha: 0.12),
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(color: p.primary, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: Space.s),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(_icon(d['kind'] as String), size: 18, color: p.primary),
                                const SizedBox(width: Space.xs),
                                Expanded(
                                  child: Text(trServer(d['title'] as String), style: const TextStyle(fontWeight: FontWeight.w600)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(trServer(d['why'] as String), style: TypeScale.small),
                            const SizedBox(height: Space.xs),
                            StatusPill(tr('≈ +{0} par semaine', [dt(d['gain'] as int)]), tone: PillTone.success, dense: true),
                            Theme(
                              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                              child: ExpansionTile(
                                tilePadding: EdgeInsets.zero,
                                dense: true,
                                title: Text(tr('Les chiffres utilisés'), style: TypeScale.small),
                                children: [
                                  for (final b in ((d['basis'] as List?) ?? const []).cast<Json>())
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 2),
                                      child: Row(
                                        children: [
                                          Expanded(child: Text(trServer(b['label'] as String), style: TypeScale.small)),
                                          Text(trServer(b['value'] as String), style: TypeScale.small.copyWith(fontWeight: FontWeight.w600)),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Wrap(
                              spacing: Space.xs,
                              runSpacing: Space.xs,
                              children: [
                                FilledButton.tonalIcon(onPressed: () => _answer(d, 'confirmed'), icon: const Icon(Symbols.check_rounded), label: Text(tr('Retenir'))),
                                TextButton(onPressed: () => _answer(d, 'dismissed'), child: Text(tr('Pas maintenant'))),
                                TextButton(onPressed: () => widget.onOpen((d['action'] as Json)['screen'] as String), child: Text(trServer((d['action'] as Json)['label'] as String))),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}

/// Ouvre l'écran où une décision se fait.
void openDecision(BuildContext context, String screen) {
  final page = switch (screen) {
    'catalog' || 'menu' => const CatalogScreen(),
    'leaks' => const LeakScreen(),
    'expenses' => const ExpensesScreen(),
    _ => null,
  };
  if (page != null) Navigator.push(context, MaterialPageRoute(builder: (_) => page));
}

/// Onglet « Décisions à confirmer » de l'analyse : l'objectif du jour à valider, puis les décisions de la semaine
/// avec leurs chiffres, et les dernières réponses.
class DecisionsBoard extends StatelessWidget {
  const DecisionsBoard({super.key});

  @override
  Widget build(BuildContext context) => Loader<Json>(
    key: const ValueKey('decisions-board'),
    load: () async {
      final api = SessionScope.api(context);
      final r = await Future.wait<dynamic>([api.get('/api/analytics/decisions'), api.get('/api/team-goals')]);
      return {'decisions': r[0], 'goals': r[1]};
    },
    builder: (context, data, reload) {
      final d = data['decisions'] as Json;
      final goals = data['goals'] as Json;
      final answered = ((d['answered'] as List?) ?? const []).cast<Json>();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionTitle(tr('Objectif du jour')),
          if (goals['day'] == null)
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Pas encore d\'objectif validé pour aujourd\'hui. Je vous propose les articles à vendre, d\'après les mêmes jours des semaines passées, et ceux à pousser pour faire mieux.'),
                  ),
                  const SizedBox(height: Space.s),
                  FilledButton.icon(
                    onPressed: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamGoalsScreen()));
                      reload();
                    },
                    icon: const Icon(Symbols.flag_rounded),
                    label: Text(tr('Voir et confirmer l\'objectif')),
                  ),
                ],
              ),
            )
          else ...[
            const TeamGoalsCard(),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamGoalsScreen()));
                  reload();
                },
                icon: const Icon(Symbols.edit_rounded),
                label: Text(tr('Modifier l\'objectif')),
              ),
            ),
          ],
          const SizedBox(height: Space.m),
          DecisionsTile(title: tr('Décisions de la semaine'), decisions: (d['decisions'] as List).cast<Json>(), onOpen: (s) => openDecision(context, s)),
          const SizedBox(height: Space.s),
          Text(trServer(d['notice'] as String), style: TypeScale.small),
          if (answered.isNotEmpty) ...[
            const SizedBox(height: Space.m),
            SectionTitle(tr('Déjà répondu')),
            for (final a in answered)
              ListTile(
                dense: true,
                leading: Icon(a['status'] == 'confirmed' ? Symbols.check_circle_rounded : Symbols.do_not_disturb_on_rounded, color: a['status'] == 'confirmed' ? Palette.current.success : null),
                title: Text(trServer(a['title'] as String)),
                subtitle: Text(tr('{0} · {1}', [a['status'] == 'confirmed' ? tr('À faire') : tr('Écartée'), a['decidedBy'] as String])),
              ),
          ],
        ],
      );
    },
  );
}
