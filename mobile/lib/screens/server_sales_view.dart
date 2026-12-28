import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import 'service_kit.dart';
import '../ui/bento.dart';
import '../ui/pieces.dart' show Seg;
import '../ui/widgets.dart';
import 'analytics_tiles.dart';
import 'home_shell.dart';

/// Analyses, « Ventes par serveur » : le chiffre d'affaires des tables de chacun, par jour, semaine ou mois.
/// Les tables sans serveur et les ventes hors tables sont montrées à part, jamais attribuées.
class ServerSalesView extends StatefulWidget {
  const ServerSalesView({super.key});

  @override
  State<ServerSalesView> createState() => _ServerSalesViewState();
}

class _ServerSalesViewState extends State<ServerSalesView> {
  String _period = 'day';
  DateTime _day = businessToday();

  void _shift(int n) => setState(
    () => _day = switch (_period) {
      'month' => DateTime(_day.year, _day.month + n),
      'week' => DateTime(_day.year, _day.month, _day.day + 7 * n),
      _ => DateTime(_day.year, _day.month, _day.day + n),
    },
  );

  bool get _current {
    final t = businessToday();
    DateTime monday(DateTime d) => DateTime(d.year, d.month, d.day - d.weekday + 1);
    return switch (_period) {
      'month' => _day.year == t.year && _day.month == t.month,
      'week' => monday(_day) == monday(t),
      _ => isoDate(_day) == isoDate(t),
    };
  }

  String get _label => switch (_period) {
    'month' => capitalize(monthLabel(isoDate(_day).substring(0, 7))),
    'week' => tr('Semaine du {0}', [date(isoDate(DateTime(_day.year, _day.month, _day.day - _day.weekday + 1)))]),
    _ => capitalize(date(isoDate(_day), weekday: true)),
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Seg<String>(options: [('day', tr('Jour')), ('week', tr('Semaine')), ('month', tr('Mois'))], value: _period, onPick: (v) => setState(() => _period = v)),
        ),
      ),
      PeriodSwitcher(
        label: _label,
        onPrev: () => _shift(-1),
        onNext: _current ? null : () => _shift(1),
        current: _current,
        currentLabel: tr('en cours'),
        onCurrent: () => setState(() => _day = businessToday()),
        backLabel: tr('Revenir à aujourd\'hui'),
        prevLabel: tr('Période précédente'),
        nextLabel: tr('Période suivante'),
        onTapLabel: () async {
          final d = parseDate(await pickDate(context, isoDate(_day)));
          if (d != null && mounted) setState(() => _day = d);
        },
      ),
      Loader<Json>(
        key: ValueKey('$_period${isoDate(_day)}'),
        load: () async => await SessionScope.api(context).get('/api/analytics/servers', {'period': _period, 'date': isoDate(_day)}) as Json,
        builder: (context, d, _) => _report(d),
      ),
    ],
  );

  Widget _report(Json d) {
    final servers = (d['servers'] as List).cast<Json>();
    final free = d['unassigned'] as Json;
    final freeRevenue = free['revenue'] as int, served = d['served'] as int, elsewhere = d['withoutTable'] as int;
    final guests = d['guests'] as Json? ?? const {};
    final perGuest = guests['average'] as int?, uncounted = guests['uncounted'] as int? ?? 0;
    final away = d['away'] as Json? ?? const {};
    final max = servers.fold<int>(1, (m, s) => (s['revenue'] as int) > m ? s['revenue'] as int : m);
    final best = served > 0 ? servers.first : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KpiStrip(
          items: [
            Kpi(label: tr('Ventes des serveurs'), money: served, icon: Symbols.room_service_rounded, note: tr('tables affectées')),
            Kpi(label: tr('En tête'), value: best == null ? '–' : shortName(best['name'] as String), icon: Symbols.trophy_rounded, note: best == null ? null : dt(best['revenue'] as int)),
            Kpi(
              label: tr('Tables sans serveur'),
              money: freeRevenue,
              icon: Symbols.table_restaurant_rounded,
              tone: freeRevenue > 0 ? PillTone.warning : PillTone.neutral,
              note: tr('comptées pour personne'),
            ),
            Kpi(label: tr('Ventes hors tables'), money: elsewhere, icon: Symbols.point_of_sale_rounded, note: tr('caisse et comptage')),
            if (perGuest != null)
              Kpi(
                label: tr('Dépense par client'),
                money: perGuest,
                icon: Symbols.group_rounded,
                note: [guestCount(guests['count'] as int), if (uncounted > 0) tr('tables pas comptées : {0}', [uncounted])].join(' · '),
              ),
          ],
        ),
        if (servers.isEmpty)
          EmptyState(
            title: d['current'] == true ? tr('Aucune table affectée') : tr('Aucune vente par serveur sur cette période'),
            message: tr('Donnez des tables à vos serveurs : leurs ventes se comptent à partir de ce moment-là.'),
            art: EmptyArt.notebook,
            action: tr('Affecter les serveurs'),
            onAction: () => HomeShell.open(context, 'tables'),
          )
        else
          BentoPanel(
            title: tr('Chiffre d\'affaires par serveur'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, s) in servers.indexed) _row(i, s, max)]),
          ),
        for (final (kind, title, icon) in [('takeaway', tr('À emporter'), Symbols.shopping_bag_rounded), ('delivery', tr('Livraisons'), Symbols.moped_rounded)])
          if (away[kind] case {'orders': final int n, 'revenue': final int sum} when n > 0)
            Padding(
              padding: const EdgeInsets.only(top: Space.m),
              child: KpiStrip(
                items: [
                  Kpi(label: title, money: sum, icon: icon, note: tr('{0} commande(s)', [n])),
                  Kpi(label: tr('Panier moyen'), money: (sum / n).round(), icon: Symbols.receipt_long_rounded, note: kind == 'delivery' ? tr('frais de livraison compris') : null),
                ],
              ),
            ),
        const SizedBox(height: Space.m),
        InfoHint(
          tr('Une vente compte pour le serveur affecté à la table au moment de la commande, même si un collègue la saisit. Montants aux prix de la carte, avant remise partenaire.'),
          icon: Symbols.info_rounded,
        ),
      ],
    );
  }

  static String shortName(String name) => name.trim().split(RegExp(r'\s+')).first;

  Widget _row(int i, Json s, int max) {
    final revenue = s['revenue'] as int, before = s['previous'] as int, tables = (s['tables'] as List).cast<String>();
    return Padding(
      padding: EdgeInsets.only(top: i == 0 ? 0 : Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GaugeRow(
            rank: i + 1,
            name: s['name'] as String,
            value: dt(revenue),
            ratio: revenue / max,
            sub: revenue == 0 ? tr('Rien vendu sur la période') : tr('{0} % · {1} commande(s) · {2} en moyenne', [decimal(s['share'] as num, digits: 0), s['orders'], dt(s['average'] as int)]),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 28),
            child: Wrap(
              spacing: Space.xs,
              runSpacing: Space.xxs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (before > 0) ...[
                  DeltaPill((revenue - before) / before * 100),
                  Text(switch (_period) {
                    'month' => tr('contre {0} le mois d\'avant', [dt(before)]),
                    'week' => tr('contre {0} la semaine d\'avant', [dt(before)]),
                    _ => tr('contre {0} le même jour, semaine d\'avant', [dt(before)]),
                  }, style: TypeScale.small),
                ],
                if (_period != 'day' && (s['days'] as int) > 0) Text(tr('{0} jour(s) avec des ventes', [s['days']]), style: TypeScale.small),
                if (tables.isNotEmpty) Text(tr('En ce moment : {0}', [tables.join(', ')]), style: TypeScale.small),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
