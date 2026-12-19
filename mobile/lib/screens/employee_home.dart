import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'accounts_screen.dart';
import 'count_screen.dart';
import 'orders_screen.dart';
import 'planning_screen.dart';
import 'scan_screen.dart';

/// Application d'un employé : envoyer les tickets et factures, compter la caisse, voir son planning.
class EmployeeHome extends StatefulWidget {
  const EmployeeHome({super.key});

  @override
  State<EmployeeHome> createState() => _EmployeeHomeState();
}

class _EmployeeHomeState extends State<EmployeeHome> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    // Comptage des ventes : seulement si le propriétaire l'a ouvert à ce compte
    final counts = SessionScope.of(context).me?.canCountSales ?? false;
    final planning = SessionScope.of(context).me?.has('planning') ?? true;
    final orders = SessionScope.of(context).me?.has('express_order') ?? false;
    final pages = [if (orders) const OrdersScreen(), if (counts) const CountScreen(), const ScanScreen(initialKind: DocKind.closure), if (planning) const MyPlanningScreen(), const _Account()];
    return Scaffold(
      body: pages[_tab.clamp(0, pages.length - 1)],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab.clamp(0, pages.length - 1),
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          if (orders) NavigationDestination(icon: const Icon(Icons.room_service_outlined), selectedIcon: const Icon(Icons.room_service), label: tr('Commandes')),
          if (counts) NavigationDestination(icon: const Icon(Icons.calculate_outlined), selectedIcon: const Icon(Icons.calculate), label: tr('Compter')),
          NavigationDestination(icon: Icon(Icons.document_scanner_outlined), selectedIcon: Icon(Icons.document_scanner), label: tr('Envoyer')),
          if (planning) NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: tr('Mon planning')),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: tr('Mon compte')),
        ],
      ),
    );
  }
}

class _Account extends StatelessWidget {
  const _Account();

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const MyAccountScreen(),
      Positioned(
        right: 8,
        top: MediaQuery.paddingOf(context).top + 4,
        child: IconButton(tooltip: tr('Se déconnecter'), icon: const Icon(Icons.logout), onPressed: () => SessionScope.of(context).logout()),
      ),
    ],
  );
}

/// Mes services de la semaine.
class MyPlanningScreen extends StatefulWidget {
  const MyPlanningScreen({super.key});

  @override
  State<MyPlanningScreen> createState() => _MyPlanningScreenState();
}

class _MyPlanningScreenState extends State<MyPlanningScreen> {
  DateTime _monday = mondayOf(DateTime.now());
  var _loader = GlobalKey<LoaderState<Json>>();

  void _shiftWeek(int delta) => setState(() {
    _monday = DateTime(_monday.year, _monday.month, _monday.day + 7 * delta);
    _loader = GlobalKey();
  });

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final week = isoDate(_monday);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Mon planning'))),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Semaine précédente'), icon: const Icon(Icons.chevron_left), onPressed: () => _shiftWeek(-1)),
              Expanded(
                child: Text(
                  tr('Semaine du {0}', [date(week)]),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
              IconButton(tooltip: tr('Semaine suivante'), icon: const Icon(Icons.chevron_right), onPressed: () => _shiftWeek(1)),
            ],
          ),
          Expanded(
            child: Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/my-planning', {'week': week}) as Json,
              builder: (context, w, _) {
                if (w['linked'] != true) {
                  return ScreenList(
                    children: [
                      Notice(tr('Votre compte n\'est pas encore relié au planning. Demandez au propriétaire de vous associer dans « Comptes et accès ».'), tone: Tone.info, icon: Icons.link_off),
                    ],
                  );
                }
                final shifts = (w['shifts'] as List).cast<Json>();
                final today = isoDate(DateTime.now());
                return ScreenList(
                  children: [
                    StatCard(
                      // Le titre suit la semaine affichée
                      label: !DateTime.now().isBefore(_monday) && DateTime.now().difference(_monday).inDays < 7
                          ? tr('Heures prévues cette semaine')
                          : tr('Heures prévues la semaine du {0}', [date(week)]),
                      value: hours(w['totalMinutes'] as int),
                    ),
                    const SizedBox(height: 8),
                    RowsCard(
                      empty: tr('Aucun service prévu cette semaine.'),
                      children: [
                        for (final s in shifts)
                          InfoRow(
                            label: date(s['date'] as String, weekday: true) + (s['date'] == today ? tr(' · aujourd\'hui') : ''),
                            sub: s['note'] as String?,
                            value: ltr('${s['start']} – ${s['end']}'),
                            valueSub: s['overnight'] == true ? tr('fin le lendemain') : hours(s['minutes'] as int),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
