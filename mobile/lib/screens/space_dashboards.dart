import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'home_shell.dart';

/// Une carte chiffrée qu'on touche pour ouvrir la page qui va avec.
class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value, required this.page, this.note, this.alert = false});

  final String label;
  final String value;
  final String? note;
  final String page;
  final bool alert;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(16),
    onTap: () => HomeShell.open(context, page),
    child: StatCard(label: label, value: value, note: note, noteColor: alert ? AppColors.danger : null, compact: true),
  );
}

Widget _grid(BuildContext context, List<Widget> tiles) {
  final columns = MediaQuery.sizeOf(context).width >= 900 ? 4 : 2;
  final rows = <Widget>[];
  for (var i = 0; i < tiles.length; i += columns) {
    rows.add(
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var j = i; j < i + columns; j++) ...[if (j > i) const SizedBox(width: 10), Expanded(child: j < tiles.length ? tiles[j] : const SizedBox())],
          ],
        ),
      ),
    );
  }
  return Column(children: rows);
}

Widget _shortcuts(BuildContext context, List<(IconData, String, String)> links) => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [for (final (icon, label, page) in links) OutlinedButton.icon(icon: Icon(icon, size: 18), label: Text(label), onPressed: () => HomeShell.open(context, page))],
);

/// Tableau de bord de l'espace RH : paie, demandes, contrats, équipe.
class HrDashboardScreen extends StatelessWidget {
  const HrDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final month = currentMonth();
    return Scaffold(
      appBar: AppBar(title: Text(tr('Ressources humaines'))),
      body: Loader<List<Json>>(
        load: () async {
          final r = await Future.wait([
            api.get('/api/payroll', {'month': month}),
            api.get('/api/staff-requests'),
            api.get('/api/alerts'),
          ]);
          return r.cast<Json>();
        },
        builder: (context, data, _) {
          final pay = data[0];
          final requests = data[1];
          final rows = (pay['employees'] as List).cast<Json>();
          final toPay = rows.fold<int>(0, (t, r) => t + (r['dueNow'] as int? ?? 0));
          final pending = (requests['requests'] as List).cast<Json>().where((r) => r['status'] == 'pending').toList();
          final ending = ((data[2]['contractsEnding'] as List?) ?? const []).cast<Json>();
          final today = isoDate(DateTime.now());
          final away = (requests['requests'] as List).cast<Json>().where(
            (r) =>
                r['status'] == 'approved' &&
                ['leave', 'unpaid', 'sick'].contains(r['kind']) &&
                (r['startDate'] as String? ?? '9').compareTo(today) <= 0 &&
                (r['endDate'] as String? ?? '0').compareTo(today) >= 0,
          );
          return ScreenList(
            children: [
              _grid(context, [
                _Tile(label: tr('À payer maintenant'), value: dt(toPay), note: tr('déjà donné {0}', [dt(pay['totalPaid'] as int)]), page: 'payroll'),
                _Tile(
                  label: tr('Demandes en attente'),
                  value: '${pending.length}',
                  note: (requests['toDecide'] as int? ?? 0) > 0 ? tr('{0} attendent votre réponse', [requests['toDecide']]) : tr('congés, avances, documents'),
                  page: 'staff_requests',
                  alert: (requests['toDecide'] as int? ?? 0) > 0,
                ),
                _Tile(label: tr('Contrats qui finissent'), value: '${ending.length}', note: tr('dans les 30 jours'), page: 'hr', alert: ending.isNotEmpty),
                _Tile(label: tr('Équipe'), value: '${rows.length}', note: tr('{0} absent(s) aujourd\'hui (congé, maladie)', [away.length]), page: 'hr'),
              ]),
              SectionTitle(tr('Aller vite')),
              _shortcuts(context, [
                (Symbols.badge_rounded, tr('Paie du mois'), 'payroll'),
                (Symbols.calendar_month_rounded, tr('Planning'), 'planning'),
                (Symbols.inbox_rounded, tr('Demandes'), 'staff_requests'),
                (Symbols.diversity_3_rounded, tr('Salariés et contrats'), 'hr'),
              ]),
              if (pending.isNotEmpty) ...[
                SectionTitle(tr('Demandes en attente')),
                RowsCard(
                  children: [
                    for (final r in pending.take(6))
                      InfoRow(
                        label: r['person'] as String? ?? '—',
                        sub: [trServer(r['kindLabel'] as String?), if (r['startDate'] != null) date(r['startDate'] as String)].join(' · '),
                        onTap: () => HomeShell.open(context, 'staff_requests'),
                      ),
                  ],
                ),
              ],
              if (ending.isNotEmpty) ...[
                SectionTitle(tr('Contrats qui finissent bientôt')),
                RowsCard(
                  children: [
                    for (final c in ending)
                      InfoRow(
                        label: c['name'] as String,
                        sub: trServer(c['contractLabel'] as String?),
                        value: tr('dans {0} j', [c['daysLeft']]),
                        valueSub: date(c['contractEnd'] as String),
                        valueColor: AppColors.danger,
                        onTap: () => HomeShell.open(context, 'hr'),
                      ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Tableau de bord de l'espace Réservations : aujourd'hui, demain, à confirmer, puis les statistiques sur une période.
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
      appBar: AppBar(title: Text(tr('Réservations'))),
      body: Loader<List<Json>>(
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
          final next7 = st['next7Days'] as Json;
          final busiestDay = weekdays.fold<Json?>(null, (b, d) => (d['count'] as int) > ((b?['count'] as int?) ?? 0) ? d : b);
          final busiestHour = hours.fold<Json?>(null, (b, h) => (h['count'] as int) > ((b?['count'] as int?) ?? 0) ? h : b);
          final p = Palette.current;
          return ScreenList(
            children: [
              _grid(context, [
                _Tile(label: tr('Aujourd\'hui'), value: '${today['totals']['count']}', note: tr('{0} personne(s)', [today['totals']['people']]), page: 'reservations'),
                _Tile(label: tr('À confirmer'), value: '${pending.length}', note: tr('demandes en ligne'), page: 'reservations', alert: pending.isNotEmpty),
                _Tile(label: tr('Demain'), value: '${next['totals']['count']}', note: tr('{0} personne(s)', [next['totals']['people']]), page: 'reservations'),
                _Tile(
                  label: tr('7 prochains jours'),
                  value: '${next7['count']}',
                  note: tr('{0} personne(s) · rappels à envoyer : {1}', [next7['people'], reminders.length]),
                  page: 'reservations_all',
                  alert: reminders.isNotEmpty,
                ),
              ]),
              SectionTitle(tr('Aller vite')),
              _shortcuts(context, [
                (Symbols.event_seat_rounded, tr('Carnet du jour'), 'reservations'),
                (Symbols.list_alt_rounded, tr('Toutes les réservations'), 'reservations_all'),
                (Symbols.table_restaurant_rounded, tr('Tables et QR codes'), 'tables'),
              ]),
              if (today['onlineUrl'] != null) ...[
                SectionTitle(tr('Page de réservation pour vos clients')),
                Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr('Partagez ce lien (WhatsApp, Instagram, Facebook, Google) : vos clients réservent eux-mêmes, et vous recevez une notification pour confirmer.'), style: AppText.small),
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
              ],
              SectionTitle(tr('Prochaines arrivées aujourd\'hui')),
              RowsCard(
                empty: tr('Plus de réservation prévue aujourd\'hui.'),
                children: [
                  for (final r in coming.take(6))
                    InfoRow(
                      label: r['name'] as String,
                      sub: tr('{0} personne(s)', [r['partySize']]),
                      value: (r['startsAt'] as String).substring(11),
                      valueSub: r['status'] == 'pending' ? tr('à confirmer') : null,
                      onTap: () => HomeShell.open(context, 'reservations'),
                    ),
                ],
              ),
              SectionTitle(
                tr('Statistiques'),
                trailing: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [
                    for (final d in const [7, 30, 90]) ButtonSegment(value: d, label: Text(tr('{0} j', [d]))),
                  ],
                  selected: {_days},
                  onSelectionChanged: (v) => setState(() => _days = v.first),
                ),
              ),
              _grid(context, [
                StatCard(label: tr('Réservations'), value: '$total', note: tr('prévues sur les {0} derniers jours', [_days]), compact: true),
                StatCard(label: tr('Personnes attendues'), value: '${st['people']}', note: tr('{0} par table en moyenne', [st['averageParty']]), compact: true),
                StatCard(
                  label: tr('Clients pas venus'),
                  value: '${st['noShowRate']} %',
                  note: tr('{0} réservation(s)', [byStatus['no_show'] ?? 0]),
                  noteColor: (st['noShowRate'] as int) >= 15 ? AppColors.danger : null,
                  compact: true,
                ),
                StatCard(label: tr('Reçues en ligne'), value: total == 0 ? '0 %' : '${(100 * online / total).round()} %', note: tr('{0} par la carte en ligne', [online]), compact: true),
              ]),
              if (total == 0)
                Notice(tr('Pas encore de réservation sur cette période : les statistiques s\'afficheront ici.'), tone: Tone.info, icon: Symbols.insights_rounded)
              else ...[
                SectionTitle(tr('Réservations par jour')),
                Surface(child: _DayBars(days: (st['perDay'] as List).cast<Json>())),
                SectionTitle(tr('Ce que deviennent les réservations')),
                Surface(
                  child: DonutChart(
                    slices: [
                      Slice(tr('Venus'), (byStatus['arrived'] ?? 0) + (byStatus['left'] ?? 0), AppColors.ok),
                      Slice(tr('À venir ou à confirmer'), (byStatus['confirmed'] ?? 0) + (byStatus['pending'] ?? 0), p.primary),
                      Slice(tr('Pas venus'), byStatus['no_show'] ?? 0, AppColors.danger),
                      Slice(tr('Annulées ou refusées'), (byStatus['cancelled'] ?? 0) + (byStatus['refused'] ?? 0), AppColors.muted),
                    ],
                    center: Text('$total', style: AppText.h2),
                  ),
                ),
                SectionTitle(tr('Les moments les plus demandés')),
                Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (busiestDay != null)
                        Text(
                          tr('Jour le plus chargé : {0} · Heure la plus demandée : {1}', [trServer(busiestDay['day'] as String), busiestHour?['hour'] ?? '—']),
                          style: AppText.p.copyWith(fontWeight: FontWeight.w600),
                        ),
                      const SizedBox(height: Space.s),
                      for (final d in weekdays) _HBar(label: trServer(d['day'] as String), value: d['count'] as int, max: (busiestDay?['count'] as int?) ?? 1),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Barres verticales simples : une par jour de la période.
class _DayBars extends StatelessWidget {
  const _DayBars({required this.days});

  final List<Json> days;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final max = days.fold<int>(1, (m, d) => (d['count'] as int) > m ? d['count'] as int : m);
    final step = days.length > 31 ? 14 : (days.length > 10 ? 7 : 1);
    return Column(
      children: [
        SizedBox(
          height: 140,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final d in days)
                Expanded(
                  child: Tooltip(
                    message: '${date(d['date'] as String)} : ${tr('{0} réservation(s), {1} personne(s)', [d['count'], d['people']])}',
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      height: (d['count'] as int) == 0 ? 2 : 140 * (d['count'] as int) / max,
                      decoration: BoxDecoration(
                        color: (d['count'] as int) == 0 ? p.border : p.primary,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < days.length; i++)
              Expanded(
                child: i % step == 0
                    ? Text(date(days[i]['date'] as String), style: AppText.small.copyWith(fontSize: 10.5), maxLines: 1, overflow: TextOverflow.visible, softWrap: false)
                    : const SizedBox(),
              ),
          ],
        ),
      ],
    );
  }
}

/// Une barre horizontale avec son libellé et son nombre.
class _HBar extends StatelessWidget {
  const _HBar({required this.label, required this.value, required this.max});

  final String label;
  final int value;
  final int max;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 92, child: Text(label, style: AppText.small)),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: max <= 0 ? 0 : value / max, minHeight: 10, backgroundColor: p.surfaceAlt, color: p.primary),
            ),
          ),
          SizedBox(
            width: 36,
            child: Text(
              '$value',
              textAlign: TextAlign.end,
              style: AppText.small.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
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
      appBar: AppBar(title: Text(tr('Toutes les réservations'))),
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
