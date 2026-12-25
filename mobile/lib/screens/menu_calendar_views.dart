import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/widgets.dart';

/// « Marge par plat » : chaque article vendu classé selon sa popularité et sa marge (matrice de la carte).
class MenuMatrixView extends StatelessWidget {
  const MenuMatrixView({super.key});

  static const _order = ['star', 'plowhorse', 'puzzle', 'dog'];

  static PillTone tone(String c) => switch (c) {
    'star' => PillTone.success,
    'plowhorse' => PillTone.warning,
    'puzzle' => PillTone.primary,
    _ => PillTone.danger,
  };

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<Json>(
      load: () async => await api.get('/api/analytics/menu-matrix') as Json,
      builder: (context, m, reload) {
        final rows = (m['articles'] as List).cast<Json>();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Du {0} au {1} · marge moyenne par vente {2}', [date(m['from'] as String), date(m['to'] as String), dt(m['averageMargin'] as int)]), style: TypeScale.small),
            const SizedBox(height: Space.s),
            if (rows.isEmpty) Notice((trade.hasRecipes ? tr('Aucun article avec recette vendu sur la période. Ajoutez les recettes pour calculer les marges.') : tr('Aucun article suivi en stock vendu sur la période. Activez le suivi du stock pour calculer les marges.')), tone: Tone.info),
            for (final c in _order)
              if (rows.any((r) => r['class'] == c)) ...[
                SectionTitle(trServer(rows.firstWhere((r) => r['class'] == c)['classLabel'] as String)),
                Text(trServer(rows.firstWhere((r) => r['class'] == c)['advice'] as String), style: TypeScale.small),
                const SizedBox(height: Space.xs),
                Surface(
                  child: Column(
                    children: [
                      for (final r in rows.where((r) => r['class'] == c))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(r['article'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                                    Text(
                                      tr('{0} vendus · {1} % des ventes de la famille « {3} » · coût {2} %', [r['quantitySold'], r['share'], r['costRate'] ?? '—', trServer(r['family'] as String)]),
                                      style: TypeScale.small,
                                    ),
                                  ],
                                ),
                              ),
                              StatusPill(tr('{0} / vente', [dt(r['margin'] as int)]), tone: tone(c), dense: true),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.m),
              ],
            if ((m['withoutRecipe'] as List).isNotEmpty) Notice((trade.hasRecipes ? tr('Sans recette, donc non classés : {0}', [(m['withoutRecipe'] as List).join(', ')]) : tr('Stock non suivi, donc non classés : {0}', [(m['withoutRecipe'] as List).join(', ')])), tone: Tone.warn),
            const SizedBox(height: Space.s),
            Text(trServer(m['notice'] as String), style: TypeScale.small),
          ],
        );
      },
    );
  }
}

/// « Calendrier tunisien » : Ramadan, Aïd, fériés et vacances à venir, l'effet sur vos ventes l'an dernier.
class TunisianCalendarView extends StatelessWidget {
  const TunisianCalendarView({super.key});

  static String change(Json? e) {
    final c = e?['change'];
    if (c == null) return tr('pas assez de ventes pour comparer');
    final n = (c as num).toDouble();
    return n >= 0 ? tr('+{0} % par jour', [n.toStringAsFixed(1).replaceAll('.', ',')]) : tr('{0} % par jour', [n.toStringAsFixed(1).replaceAll('.', ',')]);
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<Json>(
      load: () async => await api.get('/api/analytics/calendar') as Json,
      builder: (context, c, reload) {
        final upcoming = (c['upcoming'] as List).cast<Json>();
        final current = (c['current'] as List? ?? const []).cast<Json>();
        final past = (c['past'] as List).cast<Json>();
        String period(Json e) => e['from'] == e['to'] ? date(e['from'] as String) : tr('du {0} au {1}', [date(e['from'] as String), date(e['to'] as String)]);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (current.isNotEmpty) ...[
              SectionTitle(tr('En ce moment')),
              for (final e in current)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(trServer(e['name'] as String), style: const TextStyle(fontWeight: FontWeight.w600)),
                            ),
                            StatusPill(tr('jour {0}', [e['day']]), tone: PillTone.warning, dense: true),
                          ],
                        ),
                        Text(period(e) + tr(' · encore {0} j', [e['daysLeft']]), style: TypeScale.small),
                        if (e['effect'] != null) Text(tr('Depuis le début : {0}', [change(e['effect'] as Json)])),
                        if (e['lastYear'] != null) Text(tr('L\'an dernier : {0}', [change(e['lastYear'] as Json)])),
                        if (e['advice'] != null) Text(trServer(e['advice'] as String), style: TypeScale.small),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: Space.m),
            ],
            SectionTitle(tr('Dans les 3 prochains mois')),
            if (upcoming.isEmpty) Text(tr('Rien de particulier.'), style: TypeScale.small),
            for (final e in upcoming)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(trServer(e['name'] as String), style: const TextStyle(fontWeight: FontWeight.w600)),
                          ),
                          StatusPill(tr('dans {0} j', [e['inDays']]), tone: PillTone.primary, dense: true),
                        ],
                      ),
                      Text(period(e) + (e['approximate'] == true ? tr(' (date prévue)') : ''), style: TypeScale.small),
                      if (e['lastYear'] != null) Text(tr('L\'an dernier : {0}', [change(e['lastYear'] as Json)])),
                      if (e['advice'] != null) Text(trServer(e['advice'] as String), style: TypeScale.small),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: Space.m),
            SectionTitle(tr('Les 12 derniers mois')),
            Surface(
              child: Column(
                children: [
                  for (final e in past)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(trServer(e['name'] as String), style: const TextStyle(fontWeight: FontWeight.w600)),
                                Text(period(e), style: TypeScale.small),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(change(e['effect'] as Json?)),
                              if (e['lastYear'] != null) Text(tr('l\'an d\'avant : {0}', [change(e['lastYear'] as Json)]), style: TypeScale.small),
                            ],
                          ),
                        ],
                      ),
                    ),
                  if (past.isEmpty) Text(tr('Aucune période sur l\'année écoulée.'), style: TypeScale.small),
                ],
              ),
            ),
            const SizedBox(height: Space.s),
            Text(trServer(c['notice'] as String), style: TypeScale.small),
          ],
        );
      },
    );
  }
}
