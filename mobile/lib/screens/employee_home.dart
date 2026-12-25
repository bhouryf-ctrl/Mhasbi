import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/pastrami.dart';
import '../ui/widgets.dart';
import 'accounts_screen.dart';
import 'count_screen.dart';
import 'finish_day_screen.dart';
import 'hr_daily_screens.dart';
import 'my_hr_screen.dart';
import 'orders_screen.dart';
import 'planning_screen.dart';
import 'scan_screen.dart';
import 'staff_screen.dart';
import 'team_goals_screen.dart';
import 'till_screen.dart';

/// Application d'un employé : envoyer les tickets et factures, compter la caisse, voir son planning.
class EmployeeHome extends StatefulWidget {
  const EmployeeHome({super.key});

  @override
  State<EmployeeHome> createState() => _EmployeeHomeState();
}

class _EmployeeHomeState extends State<EmployeeHome> {
  int _tab = 0;
  final _screen = ValueNotifier<String?>(null);
  List<String> _ids = const [];

  @override
  void dispose() {
    _screen.dispose();
    super.dispose();
  }

  /// Ouvre un écran demandé par Pastrami (le guide) : un onglet, ou une page par-dessus.
  Future<void> _open(String id) async {
    // La fin de service se fait maintenant dans « Finir ma journée »
    final i = _ids.indexOf(id == 'handover' ? 'finish' : id);
    if (i >= 0) {
      setState(() => _tab = i);
    } else if (id == 'planning' || id == 'staff_requests') {
      _screen.value = id;
      unawaited(
        Navigator.push(context, MaterialPageRoute(builder: (_) => id == 'planning' ? const MyPlanningScreen() : const StaffRequestsScreen())).then((_) {
          if (mounted) _screen.value = _ids[_tab.clamp(0, _ids.length - 1)];
        }),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    // Comptage des ventes, caisse : seulement si le propriétaire les a ouverts à ce compte
    final counts = me?.canCountSales ?? false;
    final orders = me?.has('express_order') ?? false;
    final till = (me?.has('register') ?? false) && (me?.canUseTill ?? false);
    final pages = [
      if (orders) const OrdersScreen(),
      if (till) const TillScreen(),
      if (counts) const CountScreen(),
      const FinishDayScreen(),
      const ScanScreen(initialKind: DocKind.closure),
      const _Me(),
    ];
    _ids = [if (orders) 'orders', if (till) 'till', if (counts) 'count', 'finish', 'closure', 'me'];
    final current = _ids[_tab.clamp(0, _ids.length - 1)];
    if (_screen.value != current) WidgetsBinding.instance.addPostFrameCallback((_) => _screen.value = current);
    return PastramiHost(
      screen: _screen,
      openScreen: _open,
      bottomInset: 80,
      child: Scaffold(
        body: pages[_tab.clamp(0, pages.length - 1)],
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab.clamp(0, pages.length - 1),
          onDestinationSelected: (i) => setState(() => _tab = i),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            if (orders) NavigationDestination(icon: const Icon(Symbols.room_service_rounded), selectedIcon: const Icon(Symbols.room_service_rounded), label: tr('Commandes')),
            if (counts) NavigationDestination(icon: const Icon(Symbols.calculate_rounded), selectedIcon: const Icon(Symbols.calculate_rounded), label: tr('Compter')),
            if (till) NavigationDestination(icon: const Icon(Symbols.point_of_sale_rounded), label: tr('Caisse')),
            NavigationDestination(icon: const Icon(Symbols.bedtime_rounded), label: tr('Finir')),
            NavigationDestination(icon: const Icon(Symbols.photo_camera_rounded), selectedIcon: const Icon(Symbols.photo_camera_rounded), label: tr('Photo')),
            NavigationDestination(icon: const Icon(Symbols.person_rounded), selectedIcon: const Icon(Symbols.person_rounded), label: tr('Moi')),
          ],
        ),
      ),
    );
  }
}

/// « Moi » : mon planning, mon compte, se déconnecter.
class _Me extends StatelessWidget {
  const _Me();

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    return Scaffold(
      appBar: HeroBar(title: Text(me?.displayName ?? tr('Moi'))),
      body: ScreenList(
        children: [
          const TeamGoalsCard(),
          if (me?.has('planning') ?? true) const ClockCard(),
          RowsCard(
            children: [
              if (me?.has('planning') ?? true)
                ListTile(
                  leading: const Icon(Symbols.calendar_month_rounded),
                  title: Text(tr('Mon planning')),
                  subtitle: Text(tr('Mes services de la semaine')),
                  trailing: const Icon(Symbols.chevron_right_rounded),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyPlanningScreen())),
                ),
              ListTile(
                leading: const Icon(Symbols.inbox_rounded),
                title: Text(tr('Mes demandes')),
                subtitle: Text(tr('Congé, arrêt maladie, avance, document')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StaffRequestsScreen())),
              ),
              ListTile(
                leading: const Icon(Symbols.volunteer_activism_rounded),
                title: Text(tr('Mes pourboires')),
                subtitle: Text(tr('Ma part des pourboires du mois')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyTipsScreen())),
              ),
              ListTile(
                leading: const Icon(Symbols.receipt_long_rounded),
                title: Text(tr('Mes bulletins')),
                subtitle: Text(tr('Bulletins de paie des mois clôturés')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyHrScreen())),
              ),
              ListTile(
                leading: const Icon(Symbols.beach_access_rounded),
                title: Text(tr('Mes congés')),
                subtitle: Text(tr('Jours acquis, pris et qui restent')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyHrScreen(leaveOnly: true))),
              ),
              ListTile(
                leading: const Icon(Symbols.manage_accounts_rounded),
                title: Text(tr('Mon compte')),
                subtitle: Text(tr('Nom, mot de passe, langue')),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyAccountScreen())),
              ),
              ListTile(leading: const Icon(Symbols.logout_rounded), title: Text(tr('Se déconnecter')), onTap: () => SessionScope.of(context).logout()),
            ],
          ),
        ],
      ),
    );
  }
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
      appBar: HeroBar(title: Text(tr('Mon planning'))),
      body: Column(
        children: [
          PeriodBar(
            children: [
              IconButton(tooltip: tr('Semaine précédente'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => _shiftWeek(-1)),
              Expanded(
                child: Text(
                  tr('Semaine du {0}', [date(week)]),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
              IconButton(tooltip: tr('Semaine suivante'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: () => _shiftWeek(1)),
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
                      Notice(
                        tr('Votre compte n\'est pas encore relié au planning. Demandez au propriétaire de vous associer dans « Comptes et accès ».'),
                        tone: Tone.info,
                        icon: Symbols.link_off_rounded,
                      ),
                    ],
                  );
                }
                final shifts = (w['shifts'] as List).cast<Json>();
                final today = isoDate(businessToday());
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
