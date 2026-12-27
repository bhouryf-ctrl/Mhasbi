import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/list_table.dart';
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

  static int _hue(String c) => switch (c) {
    'star' => 1,
    'plowhorse' => 2,
    'puzzle' => 0,
    _ => 3,
  };

  static Color _color(String c) => switch (c) {
    'star' => Charts.green,
    'plowhorse' => Charts.orange,
    'puzzle' => Charts.blue,
    _ => Charts.pink,
  };

  static IconData _icon(String c) => switch (c) {
    'star' => Symbols.star_rounded,
    'plowhorse' => Symbols.sell_rounded,
    'puzzle' => Symbols.campaign_rounded,
    _ => Symbols.edit_note_rounded,
  };

  static String _action(String c) => switch (c) {
    'star' => tr('à garder'),
    'plowhorse' => tr('prix ou coût à revoir'),
    'puzzle' => tr('à proposer plus'),
    _ => tr('à changer ou à retirer'),
  };

  static String _question(String c) => switch (c) {
    'star' => tr('Que faut-il garder en avant ?'),
    'plowhorse' => tr('Quel prix ou quel coût revoir ?'),
    'puzzle' => tr('Que faut-il proposer plus souvent ?'),
    _ => tr('Que faut-il changer ou retirer ?'),
  };

  Widget _table(List<Json> rows) {
    final name = ListColumn<Json>(
      tr('Article'),
      flex: 4,
      sort: (r) => (r['article'] as String).toLowerCase(),
      cell: (r) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r['article'] as String, maxLines: 2, overflow: TextOverflow.ellipsis, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
          Text(tr('{0} % des ventes de la famille « {1} »', [r['share'], trServer(r['family'] as String)]), style: TypeScale.small),
        ],
      ),
    );
    final margin = ListColumn<Json>(
      tr('Marge par vente'),
      flex: 3,
      end: true,
      sort: (r) => r['margin'] as int,
      cell: (r) => Text(dt(r['margin'] as int), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
    );
    final kind = ListColumn<Json>(tr('Classement'), flex: 3, sort: (r) => _order.indexOf(r['class'] as String), cell: (r) => StatusPill(trServer(r['classLabel'] as String), tone: tone(r['class'] as String), dense: true));
    return ListTable<Json>(
      rows: rows,
      pageSize: 12,
      columns: [
        name,
        kind,
        ListColumn(tr('Vendus'), flex: 2, end: true, sort: (r) => r['quantitySold'] as num, cell: (r) => Text(ltr('${r['quantitySold']}'), style: TypeScale.table)),
        ListColumn(tr('Coût'), flex: 2, end: true, sort: (r) => r['costRate'] as num?, cell: (r) => Text(percent(r['costRate'] as num?), style: TypeScale.table)),
        margin,
      ],
      compact: [
        ListColumn(
          tr('Article'),
          flex: 5,
          sort: (r) => (r['article'] as String).toLowerCase(),
          cell: (r) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(r['article'] as String, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              StatusPill(trServer(r['classLabel'] as String), tone: tone(r['class'] as String), dense: true),
              const SizedBox(height: 2),
              Text(tr('{0} vendus · coût {1}', [r['quantitySold'], percent(r['costRate'] as num?)]), style: TypeScale.small),
            ],
          ),
        ),
        margin,
      ],
    );
  }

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
            if (rows.isNotEmpty) ...[
              Bento(
                columns: bentoColumns(context),
                tiles: [
                  for (final c in _order)
                    if (rows.where((r) => r['class'] == c).toList() case final group when group.isNotEmpty)
                      (id: 'n-$c', span: 3, child: HuedStat(index: _hue(c), stat: BentoStat(icon: _icon(c), label: trServer(group.first['classLabel'] as String), value: ltr('${group.length}'), note: _action(c)))),
                  for (final c in _order)
                    if (rows.where((r) => r['class'] == c).toList() case final group when group.isNotEmpty)
                      (
                        id: c,
                        span: 6,
                        child: BentoPanel(
                          title: _question(c),
                          trailing: Text(tr('marge par vente'), style: TypeScale.small),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              RankBars(color: _color(c), label: 140, rows: [for (final r in group.take(6)) (r['article'] as String, r['margin'] as int, null)], semantics: _question(c)),
                              Verdict(trServer(group.first['advice'] as String), good: c == 'star' ? true : (c == 'dog' ? false : null)),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
              SectionTitle(tr('Tous les articles')),
              _table(rows),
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

  static Widget _effect(Json? e) {
    final v = e?['change'] as num?;
    if (v == null) return Text(tr('pas assez de ventes'), style: TypeScale.small);
    return StatusPill(ltr('${v >= 0 ? '+' : ''}${decimal(v)} %'), tone: v.abs() < 3 ? PillTone.neutral : (v > 0 ? PillTone.success : PillTone.danger), dense: true);
  }

  /// Une fête : quand, ce qu'elle a changé, ce qu'il faut prévoir.
  static Widget _event(Json e, String when, String badge, PillTone tone) {
    final last = (e['lastYear'] as Json?)?['change'] as num?;
    return BentoPanel(
      title: trServer(e['name'] as String),
      trailing: StatusPill(badge, tone: tone, dense: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(when, style: TypeScale.small),
          if (e['effect'] != null) Text(tr('Depuis le début : {0}', [change(e['effect'] as Json)]), style: TypeScale.table),
          if (e['lastYear'] != null) Text(tr('L\'an dernier : {0}', [change(e['lastYear'] as Json)]), style: TypeScale.table),
          if (e['advice'] != null) Verdict(trServer(e['advice'] as String), good: last == null || last.abs() < 5 ? null : last > 0),
        ],
      ),
    );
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
        // Les périodes qui ont vraiment changé les ventes, de la plus forte hausse à la plus forte baisse
        final moves = [
          for (final e in past)
            if (((e['effect'] as Json?)?['change'] as num?) case final v? when v.abs() >= 3) (trServer(e['name'] as String), v),
        ]..sort((a, b) => b.$2.compareTo(a.$2));
        String period(Json e) => e['from'] == e['to'] ? date(e['from'] as String) : tr('du {0} au {1}', [date(e['from'] as String), date(e['to'] as String)]);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (current.isNotEmpty)
              Bento(
                columns: bentoColumns(context),
                tiles: [
                  for (final (i, e) in current.indexed) (id: 'now$i', span: current.length == 1 ? 12 : 6, child: _event(e, period(e) + tr(' · encore {0} j', [e['daysLeft']]), tr('jour {0}', [e['day']]), PillTone.warning)),
                ],
              ),
            if (moves.isNotEmpty) ...[
              const SizedBox(height: Space.m),
              BentoPanel(
                title: tr('Quelles fêtes changent vos ventes ?'),
                trailing: Text(tr('12 derniers mois'), style: TypeScale.small),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RankBars(
                      color: Charts.green,
                      label: 190,
                      format: (v) => ltr('${v >= 0 ? '+' : ''}${decimal(v, digits: 0)} %'),
                      rows: [for (final (n, v) in moves) (n, v, v >= 0 ? Charts.green : Charts.pink)],
                      semantics: tr('Quelles fêtes changent vos ventes ?'),
                    ),
                    Verdict(
                      moves.first.$2 > 0
                          ? tr('« {0} » vous fait vendre le plus : {1} % par jour. Prévoyez l\'équipe et le stock.', [moves.first.$1, '+${decimal(moves.first.$2, digits: 0)}'])
                          : tr('Aucune fête ne vous a fait vendre plus : prévoyez moins de stock ces jours-là.'),
                    ),
                  ],
                ),
              ),
            ],
            SectionTitle(tr('Dans les 3 prochains mois')),
            if (upcoming.isEmpty)
              Text(tr('Rien de particulier.'), style: TypeScale.small)
            else
              Bento(
                columns: bentoColumns(context),
                tiles: [for (final (i, e) in upcoming.indexed) (id: 'next$i', span: 6, child: _event(e, period(e) + (e['approximate'] == true ? tr(' (date prévue)') : ''), tr('dans {0} j', [e['inDays']]), PillTone.primary))],
              ),
            SectionTitle(tr('Les 12 derniers mois')),
            if (past.isEmpty)
              Text(tr('Aucune période sur l\'année écoulée.'), style: TypeScale.small)
            else
              ListTable<Json>(
                rows: past,
                pageSize: 8,
                columns: [
                  ListColumn(tr('Fête ou vacances'), flex: 4, sort: (e) => trServer(e['name'] as String), cell: (e) => Text(trServer(e['name'] as String), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600))),
                  ListColumn(tr('Dates'), flex: 3, sort: (e) => e['from'] as String, cell: (e) => Text(period(e), style: TypeScale.table)),
                  ListColumn(tr('Vos ventes par jour'), flex: 3, sort: (e) => (e['effect'] as Json?)?['change'] as num?, cell: (e) => _effect(e['effect'] as Json?)),
                  ListColumn(tr('L\'an d\'avant'), flex: 3, sort: (e) => (e['lastYear'] as Json?)?['change'] as num?, cell: (e) => e['lastYear'] == null ? Text('—', style: TypeScale.small) : _effect(e['lastYear'] as Json)),
                ],
                compact: [
                  ListColumn(
                    tr('Fête ou vacances'),
                    flex: 3,
                    cell: (e) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(trServer(e['name'] as String), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
                        Text(period(e), style: TypeScale.small),
                        if (e['lastYear'] != null) Text(tr('l\'an d\'avant : {0}', [change(e['lastYear'] as Json)]), style: TypeScale.small),
                      ],
                    ),
                  ),
                  ListColumn(tr('Vos ventes'), flex: 2, end: true, sort: (e) => (e['effect'] as Json?)?['change'] as num?, cell: (e) => _effect(e['effect'] as Json?)),
                ],
              ),
            const SizedBox(height: Space.s),
            Text(trServer(c['notice'] as String), style: TypeScale.small),
          ],
        );
      },
    );
  }
}
