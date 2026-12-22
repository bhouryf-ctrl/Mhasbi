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

/// Tableau de bord de l'espace Réservations : aujourd'hui, demain, à confirmer, rappels.
class ReservationsDashboardScreen extends StatelessWidget {
  const ReservationsDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final now = DateTime.now();
    final tomorrow = isoDate(now.add(const Duration(days: 1)));
    return Scaffold(
      appBar: AppBar(title: Text(tr('Réservations'))),
      body: Loader<List<Json>>(
        load: () async => (await Future.wait([
          api.get('/api/reservations'),
          api.get('/api/reservations', {'date': tomorrow}),
        ])).cast<Json>(),
        builder: (context, data, _) {
          final today = data[0];
          final next = data[1];
          final pending = (today['pending'] as List).cast<Json>();
          final reminders = (today['reminders'] as List).cast<Json>();
          final hhmm = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
          final coming = (today['reservations'] as List)
              .cast<Json>()
              .where((r) => ['pending', 'confirmed'].contains(r['status']) && (r['startsAt'] as String).substring(11).compareTo(hhmm) >= 0)
              .toList();
          final tables = (today['tables'] as List).cast<Json>();
          final held = tables.where((t) => t['heldBy'] != null).length;
          return ScreenList(
            children: [
              _grid(context, [
                _Tile(label: tr('Aujourd\'hui'), value: '${today['totals']['count']}', note: tr('{0} personne(s)', [today['totals']['people']]), page: 'reservations'),
                _Tile(label: tr('À confirmer'), value: '${pending.length}', note: tr('demandes en ligne'), page: 'reservations', alert: pending.isNotEmpty),
                _Tile(label: tr('Demain'), value: '${next['totals']['count']}', note: tr('{0} personne(s)', [next['totals']['people']]), page: 'reservations'),
                _Tile(label: tr('Tables gardées'), value: '$held / ${tables.length}', note: tr('rappels à envoyer : {0}', [reminders.length]), page: 'reservations', alert: reminders.isNotEmpty),
              ]),
              SectionTitle(tr('Aller vite')),
              _shortcuts(context, [(Symbols.event_seat_rounded, tr('Carnet de réservations'), 'reservations'), (Symbols.table_restaurant_rounded, tr('Tables et QR codes'), 'tables')]),
              SectionTitle(tr('Prochaines arrivées aujourd\'hui')),
              RowsCard(
                empty: tr('Plus de réservation prévue aujourd\'hui.'),
                children: [
                  for (final r in coming.take(8))
                    InfoRow(
                      label: r['name'] as String,
                      sub: tr('{0} personne(s)', [r['partySize']]),
                      value: (r['startsAt'] as String).substring(11),
                      valueSub: r['status'] == 'pending' ? tr('à confirmer') : null,
                      onTap: () => HomeShell.open(context, 'reservations'),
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
