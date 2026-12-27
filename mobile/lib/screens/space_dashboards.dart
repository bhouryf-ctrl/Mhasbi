import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/band.dart' show BandAction;
import '../ui/bento.dart';
import '../ui/charts.dart';
import '../ui/widgets.dart';
import 'home_shell.dart';
import 'hr_screen.dart' show hireEmployee;
import 'payroll_campaign.dart';
import '../ui/trend.dart';

/// Tableau de bord de l'espace RH : paie, demandes, contrats, équipe (grille « bento »).
class HrDashboardScreen extends StatelessWidget {
  const HrDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final month = currentMonth();
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Loader<List<Json>>(
          load: () async {
            final r = await Future.wait([
              api.get('/api/payroll', {'month': month}),
              api.get('/api/staff-requests'),
              api.get('/api/alerts'),
              // Même source que la page « Retards et heures en plus »
              api.get('/api/attendance', {'from': '$month-01', 'to': isoDate(DateTime(int.parse(month.substring(0, 4)), int.parse(month.substring(5)) + 1, 0))}),
            ]);
            return r.cast<Json>();
          },
          builder: (context, data, reload) {
            final pay = data[0];
            final requests = data[1];
            final rows = (pay['employees'] as List).cast<Json>();
            final toPay = rows.fold<int>(0, (t, r) => t + (r['dueNow'] as int? ?? 0));
            final paid = pay['totalPaid'] as int? ?? 0;
            final total = pay['totalSalary'] as int? ?? 0;
            final pending = (requests['requests'] as List).cast<Json>().where((r) => r['status'] == 'pending').toList();
            final toDecide = requests['toDecide'] as int? ?? 0;
            final ending = ((data[2]['contractsEnding'] as List?) ?? const []).cast<Json>();
            final today = isoDate(businessToday());
            final away = (requests['requests'] as List).cast<Json>().where(
              (r) =>
                  r['status'] == 'approved' &&
                  ['leave', 'unpaid', 'sick'].contains(r['kind']) &&
                  (r['startDate'] as String? ?? '9').compareTo(today) <= 0 &&
                  (r['endDate'] as String? ?? '0').compareTo(today) >= 0,
            );
            final attendance = data[3];
            final latePeople = (attendance['people'] as List).cast<Json>().where((x) => (x['lates'] as int? ?? 0) > 0).toList();
            final lates = (attendance['totals'] as Json)['lates'] as int? ?? 0;
            final notClocked = (attendance['totals'] as Json)['notClocked'] as int? ?? 0;
            void go(String page) => HomeShell.open(context, page);
            final sentence = [
              if (toDecide > 0)
                tr('{0} demande(s) attendent votre réponse.', [toDecide])
              else if (pending.isNotEmpty)
                tr('{0} demande(s) en cours chez le gérant.', [pending.length])
              else
                tr('Aucune demande ne vous attend.'),
              if (ending.isNotEmpty) tr('{0} contrat(s) finissent dans les 30 jours.', [ending.length]),
              tr('Reste à payer ce mois : {0}.', [dt(toPay)]),
            ].join(' ');
            final sorted = [...rows]..sort((a, b) => (b['salary'] as int? ?? 0).compareTo(a['salary'] as int? ?? 0));
            final phone = bentoColumns(context) == 1;
            final roles = _countBy(rows, (r) => trServer(r['role'] as String?), tr('Sans poste'));
            final contracts = _countBy(rows, (r) => trServer(r['contractLabel'] as String?), tr('Sans contrat'));
            return SpaceBoard(
              top: (SessionScope.of(context).me?.isOwner ?? false) ? const HrAlertsCard(cafeOnly: true) : null,
              hero: SpaceHero(
                title: tr('Ressources humaines'),
                sentence: sentence,
                extra: [
                  BandAction(
                    icon: Symbols.person_add_rounded,
                    label: tr('Nouvelle embauche'),
                    sub: tr('Contrat et paie'),
                    primary: true,
                    onTap: () async {
                      if (await hireEmployee(context)) await reload();
                    },
                  ),
                ],
                share: total <= 0
                    ? null
                    : ShareGauge(value: (total - toPay) / total, label: tr('de la paie réglée'), semantics: tr('Paie du mois : {0} réglés sur {1}', [dt(total - toPay), dt(total)])),
              ),
              tiles: [
                (
                  id: 'pay',
                  span: 3,
                  child: BentoStat(icon: Symbols.payments_rounded, label: tr('À payer maintenant'), value: dt(toPay), note: tr('déjà versé {0}', [dt(paid)]), onTap: () => go('payroll')),
                ),
                (
                  id: 'requests',
                  span: 3,
                  child: BentoStat(
                    icon: Symbols.inbox_rounded,
                    label: tr('Demandes en attente'),
                    value: '${pending.length}',
                    note: toDecide > 0 ? tr('{0} attendent votre réponse', [toDecide]) : (pending.isNotEmpty ? tr('en attente de l\'avis du gérant') : tr('congés, avances, documents')),
                    alert: toDecide > 0,
                    onTap: () => go('staff_requests'),
                  ),
                ),
                (
                  id: 'contracts',
                  span: 3,
                  child: BentoStat(
                    icon: Symbols.event_busy_rounded,
                    label: tr('Contrats qui finissent'),
                    value: '${ending.length}',
                    note: tr('dans les 30 jours'),
                    alert: ending.isNotEmpty,
                    onTap: () => go('hr'),
                  ),
                ),
                (
                  id: 'team',
                  span: 3,
                  child: BentoStat(
                    icon: Symbols.groups_rounded,
                    label: tr('Équipe'),
                    value: '${rows.length}',
                    note: tr('{0} absent(s) aujourd\'hui (congé, maladie)', [away.length]),
                    onTap: () => go('hr'),
                  ),
                ),
                (
                  id: 'salaries',
                  span: 8,
                  child: BentoPanel(
                    title: tr('Paie du mois par salarié'),
                    icon: Symbols.bar_chart_rounded,
                    trailing: Text(dt(total), style: TypeScale.number.copyWith(fontSize: 14)),
                    onTap: () => go('payroll'),
                    child: sorted.isEmpty
                        ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Pas encore de salarié'))
                        : phone
                        // Couchées sur téléphone : les prénoms se lisent en entier
                        ? RankBars(
                            rows: [for (final r in sorted) ((r['name'] as String).split(' ').first, r['salary'] as int? ?? 0, null)],
                            color: Charts.blue,
                            label: 84,
                            semantics: tr('Paie du mois de {0} salariés, {1} en tout.', [sorted.length, dt(total)]),
                          )
                        : BarChart(
                            values: [for (final r in sorted) (r['salary'] as int? ?? 0).toDouble()],
                            labels: [for (final r in sorted) (r['name'] as String).split(' ').first],
                            tips: [for (final r in sorted) '${r['name']} (${trServer(r['role'] as String?)})'],
                            height: 170,
                            semantics: tr('Paie du mois de {0} salariés, {1} en tout.', [sorted.length, dt(total)]),
                          ),
                  ),
                ),
                (
                  id: 'lates',
                  span: 4,
                  child: BentoPanel(
                    title: tr('Retards du mois'),
                    icon: Symbols.schedule_rounded,
                    onTap: () => go('lateness'),
                    child: lates == 0 && notClocked == 0
                        ? BentoPositive(icon: Symbols.verified_rounded, title: tr('Aucun retard'), text: tr('Toute l\'équipe arrive à l\'heure ce mois.'))
                        : Column(
                            children: [
                              if (lates == 0) InfoRow(label: tr('Retards'), value: '0'),
                              for (final r in latePeople.take(5)) InfoRow(label: r['name'] as String, value: tr('{0} retard(s)', [r['lates']]), valueColor: AppColors.danger),
                              if (notClocked > 0) InfoRow(label: tr('Oublis de pointage'), sub: tr('à corriger avant la paie'), value: '$notClocked', valueColor: AppColors.warn),
                            ],
                          ),
                  ),
                ),
                if (rows.isNotEmpty) ...[
                  (id: 'roles', span: 4, child: _CountDonut(title: tr('Équipe par poste'), counts: roles, onTap: () => go('hr'))),
                  (id: 'kinds', span: 4, child: _CountDonut(title: tr('Équipe par contrat'), counts: contracts, onTap: () => go('contracts'))),
                ],
                if (pending.isNotEmpty)
                  (
                    id: 'pending',
                    span: 4,
                    child: BentoPanel(
                      title: tr('Demandes en attente'),
                      tone: BlockTone.rose,
                      icon: Symbols.inbox_rounded,
                      trailing: BentoCount(pending.length),
                      child: Column(
                        children: [
                          for (final r in pending.take(5))
                            InfoRow(
                              label: r['person'] as String? ?? '—',
                              sub: [trServer(r['kindLabel'] as String?), if (r['startDate'] != null) date(r['startDate'] as String)].join(' · '),
                              onTap: () => go('staff_requests'),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (ending.isNotEmpty)
                  (
                    id: 'ending',
                    span: 6,
                    child: BentoPanel(
                      title: tr('Contrats qui finissent bientôt'),
                      tone: BlockTone.sun,
                      icon: Symbols.event_busy_rounded,
                      child: Column(
                        children: [
                          for (final c in ending)
                            InfoRow(
                              label: c['name'] as String,
                              sub: trServer(c['contractLabel'] as String?),
                              value: tr('dans {0} j', [c['daysLeft']]),
                              valueSub: date(c['contractEnd'] as String),
                              valueColor: AppColors.danger,
                              onTap: () => go('hr'),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Tableau de bord de l'espace Réservations : aujourd'hui, demain, à confirmer, puis les statistiques sur une période.
/// Tableau de bord de l'espace Comptabilité : le résultat du mois, la TVA, les salaires,
/// les paies à clôturer, les déclarations et l'envoi au comptable.
class ComptaDashboardScreen extends StatelessWidget {
  const ComptaDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final me = SessionScope.of(context).me;
    final month = currentMonth();
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Loader<Json>(
          load: () async => await api.get('/api/reports/month', {'month': month}) as Json,
          builder: (context, report, _) {
            return _comptaBoard(context, report, me);
          },
        ),
      ),
    );
  }
}

Widget _comptaBoard(BuildContext context, Json report, Me? me) {
  final s = report['incomeStatement'] as Json;
  final result = s['result'] as int;
  final revenue = s['revenueExclTax'] as int;
  final vat = report['vat'] as Json;
  final vatDue = vat['due'] as int;
  final salaries = s['salaries'] as Json?;
  final salaryCost = (salaries?['employerCost'] as int?) ?? (salaries?['due'] as int? ?? 0);
  final overhead = (s['overhead'] as List? ?? const []).cast<Json>();
  void go(String page) => HomeShell.open(context, page);
  final sentence = [
    result >= 0 ? tr('Ce mois-ci, l\'établissement gagne {0} pour l\'instant.', [dt(result)]) : tr('Ce mois-ci, l\'établissement perd {0} pour l\'instant.', [dt(-result)]),
    vatDue > 0 ? tr('TVA à payer : {0}.', [dt(vatDue)]) : tr('Pas de TVA à payer ce mois-ci.'),
  ].join(' ');
  final spent = overhead.fold<int>(0, (t, o) => t + (o['amount'] as int));
  final top = [...overhead]..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
  return SpaceBoard(
    hero: SpaceHero(title: tr('Comptabilité'), sentence: sentence),
    top: (me?.isOwner ?? false) && (me?.has('payroll') ?? false) ? const HrAlertsCard(cafeOnly: true) : null,
    tiles: [
      (
        id: 'result',
        span: 3,
        child: BentoStat(
          icon: result < 0 ? Trend.down : Trend.up,
          label: tr('Résultat du mois'),
          value: dt(result),
          note: tr('en cours, d\'après les documents validés'),
          alert: result < 0,
          onTap: () => go('summary'),
        ),
      ),
      (
        id: 'revenue',
        span: 3,
        child: BentoStat(icon: Symbols.point_of_sale_rounded, label: tr('Ventes HT'), value: dt(revenue), note: tr('marge brute {0}', [dt(s['grossMargin'] as int)]), onTap: () => go('summary')),
      ),
      (
        id: 'vat',
        span: 3,
        child: BentoStat(
          icon: Symbols.receipt_long_rounded,
          label: vatDue >= 0 ? tr('TVA à payer') : tr('Crédit de TVA'),
          value: dt(vatDue.abs()),
          note: tr('collectée {0}', [dt(vat['collected'] as int)]),
          alert: vatDue > 0,
          onTap: () => go('summary'),
        ),
      ),
      (
        id: 'salaries',
        span: 3,
        child: BentoStat(
          icon: Symbols.badge_rounded,
          label: tr('Salaires du mois'),
          value: dt(salaryCost),
          note: tr('coût pour l\'établissement, CNSS comprise'),
          onTap: () => go(me?.has('payroll') ?? false ? 'payroll' : 'summary'),
        ),
      ),
      (
        id: 'costs',
        span: 6,
        child: BentoPanel(
          title: tr('Plus grosses dépenses du mois'),
          tone: BlockTone.rose,
          icon: Symbols.payments_rounded,
          onTap: () => go('summary'),
          child: top.isEmpty
              ? BentoPositive(icon: Symbols.verified_rounded, title: tr('Aucune dépense'), text: tr('Rien n\'est encore compté ce mois-ci.'))
              : DonutChart(
                  slices: [
                    for (final (i, o) in top.take(5).indexed) Slice(trServer(o['category'] as String), o['amount'] as int, Charts.series[i]),
                    if (top.length > 5) Slice(tr('Autres'), top.skip(5).fold<int>(0, (t, o) => t + (o['amount'] as int)), Palette.current.data),
                  ],
                  center: amountShort(spent),
                  centerLabel: 'DT',
                  format: (v) => dt(v.round()),
                  semantics: tr('Plus grosses dépenses du mois'),
                ),
        ),
      ),
      (
        id: 'path',
        span: 6,
        child: BentoPanel(
          title: tr('Des ventes au résultat'),
          onTap: () => go('summary'),
          child: RankBars(
            color: Charts.blue,
            rows: [
              (tr('Ventes HT'), revenue, Charts.blue),
              (tr('Marge brute'), s['grossMargin'] as int, Charts.sky),
              (tr('Dépenses'), spent, Charts.gold),
              (tr('Résultat'), result, result < 0 ? Charts.red : Charts.night),
            ],
            semantics: tr('Des ventes au résultat'),
          ),
        ),
      ),
      (
        id: 'accountant',
        span: 12,
        child: BentoPanel(
          title: tr('Pour le comptable'),
          tone: BlockTone.sun,
          icon: Symbols.send_rounded,
          onTap: () => go('accounting'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Journal des écritures, grand livre, balance des comptes, résultat et bilan : tout est prêt dans la page Comptabilité, avec le bouton « Envoyer au comptable ».'),
                style: TypeScale.small,
              ),
              const SizedBox(height: Space.s),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(onPressed: () => go('accounting'), icon: const Icon(Symbols.menu_book_rounded, size: 18), label: Text(tr('Ouvrir la comptabilité'))),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class ReservationsDashboardScreen extends StatefulWidget {
  const ReservationsDashboardScreen({super.key});

  @override
  State<ReservationsDashboardScreen> createState() => _ReservationsDashboardScreenState();
}

class _ReservationsDashboardScreenState extends State<ReservationsDashboardScreen> {
  int _days = 30;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final now = DateTime.now();
    final tomorrow = isoDate(now.add(const Duration(days: 1)));
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Loader<List<Json>>(
          key: ValueKey(_days),
          load: () async => (await Future.wait([
            api.get('/api/reservations'),
            api.get('/api/reservations', {'date': tomorrow}),
            api.get('/api/reservations/stats', {'days': '$_days'}),
          ])).cast<Json>(),
          builder: (context, data, _) {
            final today = data[0];
            final next = data[1];
            final st = data[2];
            final pending = (today['pending'] as List).cast<Json>();
            final reminders = (today['reminders'] as List).cast<Json>();
            final hhmm = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
            final coming = (today['reservations'] as List)
                .cast<Json>()
                .where((r) => ['pending', 'confirmed'].contains(r['status']) && (r['startsAt'] as String).substring(11).compareTo(hhmm) >= 0)
                .toList();
            final total = st['total'] as int;
            final online = st['online'] as int;
            final byStatus = {for (final b in (st['byStatus'] as List).cast<Json>()) b['status'] as String: b['count'] as int};
            final weekdays = (st['weekdays'] as List).cast<Json>();
            final hours = (st['hours'] as List).cast<Json>();
            final perDay = (st['perDay'] as List).cast<Json>();
            final next7 = st['next7Days'] as Json;
            final busiestDay = weekdays.fold<Json?>(null, (b, d) => (d['count'] as int) > ((b?['count'] as int?) ?? 0) ? d : b);
            final busiestHour = hours.fold<Json?>(null, (b, h) => (h['count'] as int) > ((b?['count'] as int?) ?? 0) ? h : b);
            final p = Palette.current;
            void go(String page) => HomeShell.open(context, page);
            final count = today['totals']['count'] as int;
            final sentence = [
              count == 0 ? tr('Aucune réservation aujourd\'hui.') : tr('{0} réservation(s) aujourd\'hui, {1} personne(s).', [count, today['totals']['people']]),
              if (pending.isNotEmpty) tr('{0} demande(s) à confirmer.', [pending.length]),
              if (coming.isNotEmpty) tr('Prochaine arrivée à {0}.', [(coming.first['startsAt'] as String).substring(11)]),
            ].join(' ');
            final range = SegmentedButton<int>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact),
              segments: [
                for (final d in const [7, 30, 90]) ButtonSegment(value: d, label: Text(tr('{0} j', [d]))),
              ],
              selected: {_days},
              onSelectionChanged: (v) => setState(() => _days = v.first),
            );
            return SpaceBoard(
              hero: SpaceHero(title: tr('Réservations'), sentence: sentence),
              tiles: [
                (
                  id: 'today',
                  span: 3,
                  child: BentoStat(icon: Symbols.today_rounded, label: tr('Aujourd\'hui'), value: '$count', note: tr('{0} personne(s)', [today['totals']['people']]), onTap: () => go('reservations')),
                ),
                (
                  id: 'pending',
                  span: 3,
                  child: BentoStat(
                    icon: Symbols.pending_actions_rounded,
                    label: tr('À confirmer'),
                    value: '${pending.length}',
                    note: tr('demandes en ligne'),
                    alert: pending.isNotEmpty,
                    onTap: () => go('reservations'),
                  ),
                ),
                (
                  id: 'tomorrow',
                  span: 3,
                  child: BentoStat(
                    icon: Symbols.event_rounded,
                    label: tr('Demain'),
                    value: '${next['totals']['count']}',
                    note: tr('{0} personne(s)', [next['totals']['people']]),
                    onTap: () => go('reservations'),
                  ),
                ),
                (
                  id: 'week',
                  span: 3,
                  child: BentoStat(
                    icon: Symbols.date_range_rounded,
                    label: tr('7 prochains jours'),
                    value: '${next7['count']}',
                    note: tr('{0} personne(s) · rappels à envoyer : {1}', [next7['people'], reminders.length]),
                    alert: reminders.isNotEmpty,
                    onTap: () => go('reservations_all'),
                  ),
                ),
                (
                  id: 'coming',
                  span: 4,
                  child: BentoPanel(
                    title: tr('Prochaines arrivées aujourd\'hui'),
                    tone: BlockTone.sun,
                    icon: Symbols.schedule_rounded,
                    child: coming.isEmpty
                        ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Plus de réservation prévue aujourd\'hui.'))
                        : Column(
                            children: [
                              for (final r in coming.take(6))
                                InfoRow(
                                  label: r['name'] as String,
                                  sub: tr('{0} personne(s)', [r['partySize']]),
                                  value: (r['startsAt'] as String).substring(11),
                                  valueSub: r['status'] == 'pending' ? tr('à confirmer') : null,
                                  onTap: () => go('reservations'),
                                ),
                            ],
                          ),
                  ),
                ),
                (
                  id: 'perday',
                  span: 8,
                  child: BentoPanel(
                    title: tr('Réservations par jour'),
                    icon: Symbols.bar_chart_rounded,
                    trailing: range,
                    child: total == 0
                        ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Pas encore de réservation sur cette période : les statistiques s\'afficheront ici.'))
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Wrap(
                                spacing: Space.l,
                                runSpacing: Space.xs,
                                children: [
                                  _Mini(label: tr('Réservations'), value: '$total'),
                                  _Mini(label: tr('Personnes attendues'), value: '${st['people']}'),
                                  _Mini(label: tr('Clients absents'), value: ltr('${st['noShowRate']} %'), alert: (st['noShowRate'] as int) >= 15),
                                  _Mini(label: tr('Reçues en ligne'), value: ltr(total == 0 ? '0 %' : '${(100 * online / total).round()} %')),
                                ],
                              ),
                              const SizedBox(height: Space.s),
                              _DayBars(days: perDay),
                            ],
                          ),
                  ),
                ),
                if (total > 0) ...[
                  (
                    id: 'status',
                    span: 4,
                    child: BentoPanel(
                      title: tr('Suivi des réservations'),
                      icon: Symbols.donut_large_rounded,
                      child: DonutChart(
                        slices: [
                          Slice(tr('Venus'), (byStatus['arrived'] ?? 0) + (byStatus['left'] ?? 0), Charts.night),
                          Slice(tr('À venir ou à confirmer'), (byStatus['confirmed'] ?? 0) + (byStatus['pending'] ?? 0), Charts.series.first),
                          Slice(tr('Absents'), byStatus['no_show'] ?? 0, Charts.gold),
                          Slice(tr('Annulées ou refusées'), (byStatus['cancelled'] ?? 0) + (byStatus['refused'] ?? 0), Charts.red),
                        ],
                        center: '$total',
                        centerLabel: tr('Total'),
                        format: (v) => '$v',
                        semantics: tr('Suivi des réservations'),
                      ),
                    ),
                  ),
                  (
                    id: 'weekdays',
                    span: 4,
                    child: BentoPanel(
                      title: tr('Jours les plus demandés'),
                      icon: Symbols.calendar_view_week_rounded,
                      child: BarChart(
                        values: [for (final d in weekdays) (d['count'] as int).toDouble()],
                        labels: [for (final d in weekdays) trServer(d['day'] as String).substring(0, 3)],
                        tips: [for (final d in weekdays) trServer(d['day'] as String)],
                        highlight: busiestDay == null ? null : weekdays.indexOf(busiestDay),
                        format: (v) => tr('{0} réservation(s)', [v.round()]),
                        short: (v) => '${v.round()}',
                        color: Charts.blue,
                        height: 130,
                      ),
                    ),
                  ),
                  (
                    id: 'hours',
                    span: 4,
                    child: BentoPanel(
                      title: tr('Heures les plus demandées'),
                      icon: Symbols.schedule_rounded,
                      trailing: busiestHour == null
                          ? null
                          : Text(
                              busiestHour['hour'] as String,
                              style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: p.accentInk),
                            ),
                      child: hours.isEmpty
                          ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Pas encore d\'heure à montrer'))
                          : BarChart(
                              values: [for (final h in hours) (h['count'] as int).toDouble()],
                              labels: [for (final h in hours) h['hour'] as String],
                              highlight: busiestHour == null ? null : hours.indexOf(busiestHour),
                              format: (v) => tr('{0} réservation(s)', [v.round()]),
                              short: (v) => '${v.round()}',
                              color: Charts.night,
                              height: 130,
                            ),
                    ),
                  ),
                ],
                if (today['onlineUrl'] != null)
                  (
                    id: 'link',
                    span: total > 0 ? 12 : 4,
                    child: BentoPanel(
                      title: tr('Page de réservation pour vos clients'),
                      tone: BlockTone.rose,
                      icon: Symbols.link_rounded,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            tr('Partagez ce lien (WhatsApp, Instagram, Facebook, Google) : vos clients réservent eux-mêmes, et vous recevez une notification pour confirmer.'),
                            style: AppText.small,
                          ),
                          const SizedBox(height: Space.xs),
                          SelectableText(today['onlineUrl'] as String, style: AppText.p.copyWith(fontWeight: FontWeight.w600)),
                          const SizedBox(height: Space.xs),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: OutlinedButton.icon(
                              icon: const Icon(Symbols.content_copy_rounded, size: 18),
                              label: Text(tr('Copier le lien')),
                              onPressed: () async {
                                await Clipboard.setData(ClipboardData(text: today['onlineUrl'] as String));
                                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Lien copié.'))));
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Combien de personnes par poste ou par contrat, du plus grand au plus petit.
List<(String, int)> _countBy(List<Json> rows, String? Function(Json) of, String none) {
  final by = <String, int>{};
  for (final r in rows) {
    final k = of(r)?.trim() ?? '';
    by.update(k.isEmpty ? none : k, (n) => n + 1, ifAbsent: () => 1);
  }
  return [for (final e in by.entries) (e.key, e.value)]..sort((a, b) => b.$2.compareTo(a.$2));
}

/// Répartition de l'équipe en anneau : les cinq premiers groupes, le reste en « Autres ».
class _CountDonut extends StatelessWidget {
  const _CountDonut({required this.title, required this.counts, required this.onTap});

  final String title;
  final List<(String, int)> counts;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rest = counts.skip(5).fold<int>(0, (t, c) => t + c.$2);
    return BentoPanel(
      title: title,
      onTap: onTap,
      child: DonutChart(
        slices: [for (final (i, c) in counts.take(5).indexed) Slice(c.$1, c.$2, Charts.series[i]), if (rest > 0) Slice(tr('Autres'), rest, Palette.current.data)],
        center: '${counts.fold<int>(0, (t, c) => t + c.$2)}',
        centerLabel: tr('Total'),
        format: (v) => '$v',
        semantics: title,
      ),
    );
  }
}

/// Petit chiffre avec son libellé, dans une tuile de statistiques.
class _Mini extends StatelessWidget {
  const _Mini({required this.label, required this.value, this.alert = false});

  final String label;
  final String value;
  final bool alert;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(value, style: TypeScale.bricolage(22, weight: 700).copyWith(color: alert ? Palette.current.terracottaInk : null)),
      Text(label, style: TypeScale.small),
    ],
  );
}

/// Tableau de bord de l'espace Configuration : formule, comptes, mode de vente, carte en ligne.
class ConfigDashboardScreen extends StatelessWidget {
  const ConfigDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final api = session.api;
    final me = session.me;
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Loader<(Json?, List<Json>)>(
          load: () async {
            final r = await Future.wait<Object?>([api.get('/api/subscription').catchError((_) => null), api.get('/api/accounts').catchError((_) => const <Object>[])]);
            return (r[0] as Json?, (r[1] as List).cast<Json>());
          },
          builder: (context, data, _) {
            final sub = data.$1?['current'] as Json?;
            final accounts = data.$2.where((a) => a['active'] == true).toList();
            final byRole = <String, int>{};
            for (final a in accounts) {
              final r = trServer(a['roleLabel'] as String? ?? '');
              byRole[r] = (byRole[r] ?? 0) + 1;
            }
            void go(String page) => HomeShell.open(context, page);
            final mode = switch (me?.salesMode) {
              'count' => tr('Comptage des ventes'),
              'tables' => tr('Tables et QR code'),
              'register' => tr('Caisse Mhasbi'),
              'room' => tr('Salle et caisse'),
              'ticket' => tr('J\'ai déjà une caisse'),
              _ => tr('Pas encore choisi'),
            };
            final daysLeft = sub?['daysLeft'] as int?;
            final sentence = [
              if (sub != null) (sub['trial'] == true ? tr('Essai de la formule {0}', [sub['planName']]) : tr('Formule {0}', [sub['planName']])),
              if (daysLeft != null) tr('{0} jour(s) restants.', [daysLeft]),
              tr('{0} compte(s) actif(s).', [accounts.length]),
            ].join(' · ');
            return SpaceBoard(
              hero: SpaceHero(title: tr('Configuration'), sentence: sentence),
              tiles: [
                (
                  id: 'plan',
                  span: 4,
                  child: BentoStat(
                    icon: Symbols.workspace_premium_rounded,
                    label: tr('Formule'),
                    value: sub?['planName'] as String? ?? '—',
                    note: sub == null ? null : (sub['endsOn'] == null ? null : tr('jusqu\'au {0}', [date(sub['endsOn'] as String)])),
                    alert: daysLeft != null && daysLeft <= 5,
                    onTap: () => go('subscription'),
                  ),
                ),
                (
                  id: 'accounts',
                  span: 4,
                  child: BentoPanel(
                    title: tr('Comptes et accès'),
                    tone: BlockTone.sun,
                    icon: Symbols.manage_accounts_rounded,
                    trailing: BentoCount(accounts.length),
                    onTap: () => go('accounts'),
                    child: byRole.isEmpty
                        ? EmptyState(compact: true, art: EmptyArt.notebook, title: tr('Aucun compte'))
                        : DonutChart(
                            slices: [for (final (i, e) in byRole.entries.indexed) Slice(e.key, e.value, Charts.series[i % Charts.series.length])],
                            center: '${accounts.length}',
                            centerLabel: tr('comptes'),
                            format: (v) => '$v',
                            semantics: tr('Comptes et accès'),
                          ),
                  ),
                ),
                (
                  id: 'mode',
                  span: 4,
                  child: BentoStat(icon: Symbols.point_of_sale_rounded, label: tr('Mode de vente'), value: mode, note: tr('à changer dans les réglages'), onTap: () => go('settings')),
                ),
                if (me?.menuUrl != null)
                  (
                    id: 'menu',
                    span: 12,
                    child: BentoPanel(
                      title: trade['onlineList'],
                      icon: Symbols.qr_code_2_rounded,
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: Space.s,
                        runSpacing: Space.xs,
                        children: [
                          SelectableText(me!.menuUrl!, style: AppText.p.copyWith(fontWeight: FontWeight.w600)),
                          OutlinedButton.icon(
                            icon: const Icon(Symbols.content_copy_rounded, size: 18),
                            label: Text(tr('Copier le lien')),
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: me.menuUrl!));
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Lien copié.'))));
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Une barre par jour de la période (composant de graphique commun).
class _DayBars extends StatelessWidget {
  const _DayBars({required this.days});

  final List<Json> days;

  @override
  Widget build(BuildContext context) {
    final step = days.length > 31 ? 14 : (days.length > 10 ? 7 : 1);
    return BarChart(
      values: [for (final d in days) (d['count'] as int).toDouble()],
      labels: [for (final (i, d) in days.indexed) i % step == 0 ? ltr('${DateTime.parse(d['date'] as String).day}') : ''],
      tips: [
        for (final d in days) '${date(d['date'] as String)} · ${tr('{0} personne(s)', [d['people']])}',
      ],
      format: (v) => tr('{0} réservation(s)', [v.round()]),
      short: (v) => '${v.round()}',
      height: 130,
      semantics: tr('Réservations par jour sur {0} jours.', [days.length]),
    );
  }
}

/// Toutes les réservations reçues : recherche, filtre par état, les plus récentes d'abord.
class AllReservationsScreen extends StatefulWidget {
  const AllReservationsScreen({super.key});

  @override
  State<AllReservationsScreen> createState() => _AllReservationsScreenState();
}

class _AllReservationsScreenState extends State<AllReservationsScreen> {
  String _status = '';
  String _q = '';
  Timer? _typing;

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  static Tone _tone(String status) => switch (status) {
    'pending' => Tone.warn,
    'confirmed' => Tone.info,
    'arrived' || 'left' => Tone.ok,
    'no_show' => Tone.danger,
    _ => Tone.info,
  };

  void _details(BuildContext context, Json r) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(r['name'] as String, style: AppText.h2),
            const SizedBox(height: Space.s),
            RowsCard(
              children: [
                InfoRow(label: tr('Jour et heure'), value: '${date(r['startsAt'] as String, weekday: true)} · ${(r['startsAt'] as String).substring(11)}'),
                InfoRow(label: tr('Personnes'), value: '${r['partySize']}'),
                InfoRow(label: tr('Téléphone'), value: r['phone'] as String),
                InfoRow(label: tr('État'), value: trServer(r['statusLabel'] as String)),
                InfoRow(label: tr('Table'), value: r['table'] as String? ?? tr('Sans table')),
                InfoRow(
                  label: tr('Reçue'),
                  value: '${date(r['createdAt'] as String)} · ${(r['createdAt'] as String).substring(11)} · ${r['source'] == 'online' ? tr('en ligne') : tr('par l\'équipe')}',
                ),
                if ((r['note'] as String?)?.isNotEmpty ?? false) InfoRow(label: tr('Note'), value: r['note'] as String),
                if ((r['reason'] as String?)?.isNotEmpty ?? false) InfoRow(label: tr('Motif'), value: r['reason'] as String),
              ],
            ),
            const SizedBox(height: Space.s),
            FilledButton.icon(
              icon: const Icon(Symbols.event_seat_rounded),
              label: Text(tr('Ouvrir le carnet')),
              onPressed: () {
                Navigator.pop(context);
                HomeShell.open(context, 'reservations');
              },
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: PageBar(title: Text(tr('Toutes les réservations'))),
      body: Loader<Json>(
        key: ValueKey('$_status|$_q'),
        load: () async => await api.get('/api/reservations/all', {if (_status.isNotEmpty) 'status': _status, if (_q.isNotEmpty) 'q': _q}) as Json,
        builder: (context, data, reload) {
          final list = (data['reservations'] as List).cast<Json>();
          final statuses = (data['statuses'] as List).cast<Json>();
          return ScreenList(
            children: [
              TextField(
                decoration: InputDecoration(hintText: tr('Chercher un nom ou un téléphone'), prefixIcon: const Icon(Symbols.search_rounded)),
                controller: TextEditingController(text: _q)..selection = TextSelection.collapsed(offset: _q.length),
                onChanged: (v) {
                  _typing?.cancel();
                  _typing = Timer(const Duration(milliseconds: 500), () => setState(() => _q = v.trim()));
                },
              ),
              const SizedBox(height: Space.s),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(label: Text(tr('Toutes')), selected: _status.isEmpty, onSelected: (_) => setState(() => _status = '')),
                  for (final st in statuses)
                    ChoiceChip(label: Text(trServer(st['label'] as String)), selected: _status == st['value'], onSelected: (_) => setState(() => _status = st['value'] as String)),
                ],
              ),
              SectionTitle(tr('{0} réservation(s) · du {1} au {2}', [list.length, date(data['from'] as String), date(data['to'] as String)])),
              RowsCard(
                empty: tr('Aucune réservation trouvée.'),
                children: [
                  for (final r in list)
                    InfoRow(
                      leading: Icon(r['source'] == 'online' ? Symbols.language_rounded : Symbols.support_agent_rounded, size: 20),
                      label: r['name'] as String,
                      sub: '${date(r['startsAt'] as String, weekday: true)} · ${(r['startsAt'] as String).substring(11)} · ${tr('{0} pers.', [r['partySize']])}',
                      value: trServer(r['statusLabel'] as String),
                      valueColor: switch (_tone(r['status'] as String)) {
                        Tone.ok => AppColors.ok,
                        Tone.warn => AppColors.warn,
                        Tone.danger => AppColors.danger,
                        _ => null,
                      },
                      valueSub: tr('reçue le {0}', [date(r['createdAt'] as String)]),
                      onTap: () => _details(context, r),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
