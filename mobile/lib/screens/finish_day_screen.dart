import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'closure_screen.dart';
import 'count_screen.dart';
import 'day_screen.dart';
import 'handover_screen.dart';
import 'orders_screen.dart';
import 'scan_screen.dart';
import 'till_screen.dart';
import 'team_goals_screen.dart';

/// « Finir ma journée » : un seul bouton pour le soir. Les étapes s'enchaînent dans l'ordre
/// (ventes, ce qui reste et la casse, argent de la caisse, résumé) et chacune dit si elle est faite.
class FinishDayScreen extends StatefulWidget {
  const FinishDayScreen({super.key});

  @override
  State<FinishDayScreen> createState() => _FinishDayScreenState();
}

class _FinishDayScreenState extends State<FinishDayScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: Text(tr('Clôture de la journée'))),
    body: Loader<Json>(
      key: _loader,
      load: () async => await SessionScope.api(context).get('/api/day/finish') as Json,
      builder: (context, data, reload) {
        final steps = (data['steps'] as List).cast<Json>();
        final next = steps.indexWhere((s) => s['done'] != true);
        final summary = data['summary'] as Json?;
        return ScreenList(
          children: [
            Text(tr('Journée du {0}', [date(data['date'] as String, long: true, weekday: true)]), style: AppText.h2),
            if ((data['dayEndsAt'] as int? ?? 0) > 0) Text(tr('Les ventes faites avant {0} h comptent pour cette journée.', [data['dayEndsAt']]), style: TypeScale.small),
            const SizedBox(height: Space.m),
            const TeamGoalsCard(),
            for (final (i, s) in steps.indexed)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: Palette.current.border)),
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(vertical: Space.xs),
                  onTap: () => _open(s, data, reload),
                  leading: CircleAvatar(
                    backgroundColor: s['done'] == true ? AppColors.okSoft : (i == next ? AppColors.accent.withValues(alpha: .15) : null),
                    child: s['done'] == true ? Icon(Symbols.check_rounded, color: AppColors.ok) : Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  title: Text(trServer(s['title'] as String), style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trServer(s['detail'] as String)),
                      if (s['openWarning'] != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Notice(trServer(s['openWarning'] as String), tone: Tone.warn),
                        ),
                    ],
                  ),
                  trailing: i == next ? FilledButton(onPressed: () => _open(s, data, reload), child: Text(tr('Faire'))) : const Icon(Symbols.chevron_right_rounded),
                ),
              ),
            if (summary != null) ...[
              SectionTitle(tr('En chiffres')),
              Row(
                children: [
                  Expanded(
                    child: StatCard(label: tr('Ventes'), value: dt(summary['revenue'] as int), compact: true),
                  ),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: StatCard(label: tr('Sorties d\'argent'), value: dt(summary['cashOut'] as int), compact: true),
                  ),
                ],
              ),
              const SizedBox(height: Space.s),
              StatCard(label: tr('Ce qu\'il reste'), value: dt(summary['balance'] as int)),
              if ((summary['toVerify'] as int? ?? 0) > 0) Notice(tr('{0} vente(s) du jour à vérifier : les chiffres peuvent encore changer.', [summary['toVerify']])),
            ],
            if (next == -1) ...[const SizedBox(height: Space.m), Notice(tr('Tout est fait pour aujourd\'hui. Bonne soirée !'), tone: Tone.ok)],
          ],
        );
      },
    ),
  );

  Future<void> _open(Json step, Json data, Future<void> Function() reload) async {
    final me = SessionScope.of(context).me;
    final manager = me != null && !me.isEmployee;
    final Widget? screen = switch (step['key']) {
      'till' => const TillScreen(),
      'orders' => const OrdersScreen(),
      'count' => const CountScreen(),
      'photo' => const ScanScreen(initialKind: DocKind.closure),
      'handover' => const HandoverScreen(),
      'cash' when step['closureId'] != null && manager => ClosureScreen(closureId: step['closureId'] as int),
      'summary' when data['summary'] != null => const DayScreen(),
      _ => null,
    };
    if (step['key'] == 'cash' && screen == null) {
      if (step['closureId'] == null) {
        showError(context, tr('Enregistrez d\'abord les ventes du jour.'));
        return;
      }
      await _countCash(step['closureId'] as int);
    } else if (screen != null) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    } else {
      return;
    }
    await reload();
  }

  /// Comptage par un employé : fond de caisse et espèces du tiroir (le gérant corrige ensuite s'il le faut).
  Future<void> _countCash(int closureId) async {
    final me = SessionScope.of(context).me;
    final float = TextEditingController(text: (me?.cashFloat ?? 0) > 0 ? dtInput(me!.cashFloat) : '');
    final counted = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Argent de la caisse')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MoneyField(controller: float, label: tr('Fond de caisse du matin'), required: false),
            const SizedBox(height: Space.m),
            MoneyField(controller: counted, label: tr('Espèces comptées (tout le tiroir)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Plus tard'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    final f = parseDt(float.text);
    final c = parseDt(counted.text);
    float.dispose();
    counted.dispose();
    if (ok != true || c == null || !mounted) return;
    try {
      await SessionScope.api(context).post('/api/closures/$closureId/cash-count', {'countedCash': c, 'openingFloat': ?f});
      if (mounted) showDone(context, tr('Comptage enregistré.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }
}
