import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/bento.dart';
import '../ui/widgets.dart';
import 'hr_extra_screens.dart';
import 'home_shell.dart';
import '../ui/trend.dart';

/// Une étape de la campagne de paie.
class _Step {
  const _Step(this.title, this.status, {required this.done, this.actions = const []});

  final String title;
  final String status;
  final bool done;
  final List<Widget> actions;
}

/// La paie du mois en 5 étapes, toujours visibles : préparer, calculer, contrôler, valider, clôturer et déclarer.
class PayrollCampaignCard extends StatelessWidget {
  const PayrollCampaignCard({super.key, required this.campaign, required this.onCompute, required this.onClose, required this.onChanged, required this.onPayslips});

  final Json campaign;
  final Future<void> Function() onCompute;
  final Future<void> Function() onClose;
  final Future<void> Function() onChanged;
  final VoidCallback onPayslips;

  String _when(Json? step) {
    if (step == null) return '';
    final at = DateTime.tryParse(step['at'] as String? ?? '')?.toLocal();
    final day = at == null ? '' : '${at.day.toString().padLeft(2, '0')}/${at.month.toString().padLeft(2, '0')} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    return step['by'] == null ? day : tr('{0} par {1}', [day, step['by']]);
  }

  @override
  Widget build(BuildContext context) {
    final c = campaign;
    final month = c['month'] as String;
    final closed = c['closed'] != null;
    final computed = c['computed'] != null;
    final validated = c['validated'] != null;
    final checks = (c['checks'] as List).cast<Json>();
    final warnings = checks.where((x) => x['level'] == 'warn').length;
    final past = month.compareTo(currentMonth()) <= 0;
    final upcoming = (c['upcomingChanges'] as List).length;

    final steps = <_Step>[
      _Step(
        tr('Préparer'),
        tr('Primes, heures supplémentaires, augmentations'),
        done: computed || closed,
        actions: [
          if (!closed)
            _small(Symbols.redeem_rounded, tr('Prime pour tous'), () async {
              if (await showBonusAllDialog(context, month) == true) await onChanged();
            }),
          _small(Trend.up, upcoming > 0 ? tr('Augmentations prévues ({0})', [upcoming]) : tr('Augmentations prévues'), () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => UpcomingChangesScreen(changes: (c['upcomingChanges'] as List).cast<Json>())));
          }),
        ],
      ),
      _Step(
        tr('Calculer'),
        computed ? tr('Fait le {0}', [_when(c['computed'] as Json?)]) : tr('{0} bulletin(s) à calculer', [c['count']]),
        done: computed || closed,
        actions: [if (!closed) _main(Symbols.calculate_rounded, computed ? tr('Recalculer') : tr('Calculer'), onCompute, primary: !computed)],
      ),
      _Step(
        tr('Contrôler'),
        checks.isEmpty ? tr('Aucun problème trouvé') : tr('{0} point(s) à vérifier', [checks.length]),
        done: (computed && validated) || closed,
        actions: [
          _small(Symbols.receipt_long_rounded, tr('Bulletins'), () async => onPayslips()),
          if (checks.isNotEmpty) _small(Symbols.rule_rounded, tr('Points à vérifier'), () => showChecks(context, checks)),
        ],
      ),
      _Step(
        tr('Valider'),
        validated ? tr('Validée le {0}', [_when(c['validated'] as Json?)]) : (c['secondPerson'] == true ? tr('Par un autre propriétaire, avec mot de passe') : tr('Avec votre mot de passe')),
        done: validated || closed,
        actions: [
          if (!closed && !validated)
            _main(
              Symbols.verified_rounded,
              tr('Valider'),
              () async {
                if (await showValidateDialog(context, month, warnings) == true) await onChanged();
              },
              primary: computed,
              enabled: computed,
            ),
        ],
      ),
      _Step(
        tr('Clôturer et déclarer'),
        closed ? tr('Clôturée le {0}', [_when(c['closed'] as Json?)]) : (past ? tr('Fige les bulletins du mois') : tr('Possible une fois le mois commencé')),
        done: closed,
        actions: [
          if (!closed) _main(Symbols.lock_rounded, tr('Clôturer'), onClose, primary: validated, enabled: validated && past),
          _small(Symbols.account_balance_rounded, tr('Écriture comptable'), () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PayrollJournalScreen(month: month)));
          }),
          _small(Symbols.description_rounded, tr('Déclarations'), () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DeclarationsScreen()));
          }),
        ],
      ),
    ];
    final current = steps.indexWhere((s) => !s.done);
    final rates = c['rates'] as Json;

    return Surface(
      framed: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(tr('Campagne de paie'), style: TypeScale.plex(17, weight: FontWeight.w600)),
              ),
              Badge2(closed ? tr('Clôturée') : (validated ? tr('Validée') : (computed ? tr('Calculée') : tr('À préparer'))), tone: closed || validated ? Tone.ok : (computed ? Tone.info : Tone.warn)),
            ],
          ),
          const SizedBox(height: 4),
          InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PayrollRatesScreen(month: month))),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(Symbols.balance_rounded, size: 16, color: AppColors.muted),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(tr('Barème : {0} (en vigueur depuis {1})', [rates['label'], rates['sinceLabel']]), style: TypeScale.small.copyWith(decoration: TextDecoration.underline)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.m),
          LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 900;
              final tiles = [for (var i = 0; i < steps.length; i++) _StepTile(number: i + 1, step: steps[i], current: i == current, wide: wide)];
              if (!wide) return Column(children: tiles);
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final t in tiles) Expanded(child: t)],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  static Widget _small(IconData icon, String label, Future<void> Function() onTap) => TextButton.icon(
    onPressed: onTap,
    icon: Icon(icon, size: 18),
    label: Text(label, textAlign: TextAlign.start),
    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), visualDensity: VisualDensity.compact, alignment: AlignmentDirectional.centerStart),
  );

  static Widget _main(IconData icon, String label, Future<void> Function() onTap, {bool primary = true, bool enabled = true}) => primary
      ? FilledButton.icon(onPressed: enabled ? onTap : null, icon: Icon(icon, size: 18), label: Text(label))
      : OutlinedButton.icon(onPressed: enabled ? onTap : null, icon: Icon(icon, size: 18), label: Text(label));
}

class _StepTile extends StatelessWidget {
  const _StepTile({required this.number, required this.step, required this.current, required this.wide});

  final int number;
  final _Step step;
  final bool current;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final color = step.done ? AppColors.ok : (current ? AppColors.accent : AppColors.muted);
    final soft = step.done ? AppColors.okSoft : (current ? AppColors.accentSoft : AppColors.card);
    return Container(
      margin: wide ? const EdgeInsets.symmetric(horizontal: 4) : const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: soft,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: current ? AppColors.accent : AppColors.line, width: current ? 1.6 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: step.done
                    ? const Icon(Symbols.check_rounded, size: 18, color: Colors.white)
                    : Text(
                        '$number',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(step.title, style: TypeScale.plex(15, weight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(step.status, style: TypeScale.small),
          if (step.actions.isNotEmpty) ...[const SizedBox(height: 8), Wrap(spacing: 4, runSpacing: 4, children: step.actions)],
        ],
      ),
    );
  }
}

/// Prime pour toute l'équipe : montant brut et libellé (ex. « Prime de l'Aïd »).
Future<bool?> showBonusAllDialog(BuildContext context, String month) {
  final amount = TextEditingController();
  final label = TextEditingController(text: tr('Prime de l\'Aïd'));
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Prime pour tous')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('La même prime brute est ajoutée au bulletin de {0} de chaque salarié payé ce mois-ci. Elle est soumise à la CNSS et à l\'impôt.', [monthLabel(month)])),
            const SizedBox(height: Space.m),
            TextField(
              controller: label,
              decoration: InputDecoration(labelText: tr('Libellé sur le bulletin')),
            ),
            const SizedBox(height: Space.s),
            MoneyField(controller: amount, label: tr('Montant brut par salarié (DT)')),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
        FilledButton(
          onPressed: () async {
            final m = parseDt(amount.text);
            if (m == null || m <= 0) {
              showError(ctx, tr('Indiquez le montant de la prime.'));
              return;
            }
            try {
              final r = await SessionScope.api(ctx).post('/api/payroll/bonus-all', {'month': month, 'amount': m / 1000, 'label': label.text.trim()}) as Json;
              if (!ctx.mounted) return;
              Navigator.pop(ctx, true);
              showDone(context, tr('{0} ajoutée à {1} salarié(s) : {2} en tout.', [r['label'], (r['employees'] as List).length, dt(r['total'] as int)]));
            } catch (e) {
              if (ctx.mounted) showError(ctx, e);
            }
          },
          child: Text(tr('Ajouter à tous')),
        ),
      ],
    ),
  );
}

/// Validation de la paie : le mot de passe est redemandé.
Future<bool?> showValidateDialog(BuildContext context, String month, int warnings) {
  final password = TextEditingController();
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Valider la paie de {0}', [monthLabel(month)])),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (warnings > 0) Notice(tr('{0} point(s) à vérifier restent ouverts. Validez seulement si vous les avez regardés.', [warnings]), tone: Tone.warn),
            Text(tr('Vous confirmez que les bulletins sont justes. Pour la sécurité, tapez votre mot de passe.')),
            const SizedBox(height: Space.s),
            TextField(
              controller: password,
              autofocus: true,
              obscureText: true,
              decoration: InputDecoration(labelText: tr('Mot de passe'), prefixIcon: const Icon(Symbols.lock_rounded)),
              onSubmitted: (_) {},
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
        FilledButton(
          onPressed: () async {
            try {
              await SessionScope.api(ctx).post('/api/payroll/validate', {'month': month, 'password': password.text});
              if (!ctx.mounted) return;
              Navigator.pop(ctx, true);
              showDone(context, tr('Paie de {0} validée.', [monthLabel(month)]));
            } catch (e) {
              if (ctx.mounted) showError(ctx, e);
            }
          },
          child: Text(tr('Valider')),
        ),
      ],
    ),
  );
}

/// Les points à vérifier avant de valider.
Future<void> showChecks(BuildContext context, List<Json> checks) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (ctx) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
        children: [
          Text(tr('Points à vérifier ({0})', [checks.length]), style: TypeScale.plex(17, weight: FontWeight.w600)),
          const SizedBox(height: Space.s),
          for (final c in checks)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(c['level'] == 'warn' ? Symbols.warning_amber_rounded : Symbols.info_rounded, color: c['level'] == 'warn' ? AppColors.warn : AppColors.accent),
              title: Text(c['name'] as String? ?? tr('L\'établissement')),
              subtitle: Text(c['message'] as String),
            ),
        ],
      ),
    ),
  ),
);

/// Augmentations prévues : elles s'appliquent toutes seules le mois venu.
class UpcomingChangesScreen extends StatelessWidget {
  const UpcomingChangesScreen({super.key, required this.changes});

  final List<Json> changes;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: Text(tr('Augmentations prévues'))),
    body: ScreenList(
      children: [
        PageHeader(title: tr('Augmentations prévues'), subtitle: tr('Le nouveau salaire s\'applique tout seul à la paie du mois prévu.')),
        if (changes.isEmpty)
          Notice(tr('Aucune augmentation prévue. Pour en prévoir une, ouvrez le dossier du salarié (Salariés et contrats).'), tone: Tone.info, icon: Symbols.info_rounded)
        else
          PayTableLike(
            rows: [
              for (final c in changes)
                (c['name'] as String, c['note'] as String? ?? '', tr('à partir de {0}', [c['monthLabel']]), '${dt(c['previousSalary'] as int? ?? 0)} → ${dt(c['salary'] as int)}'),
            ],
          ),
      ],
    ),
  );
}

/// Liste simple : nom, détail, date, montant.
class PayTableLike extends StatelessWidget {
  const PayTableLike({super.key, required this.rows});

  final List<(String, String, String, String)> rows;

  @override
  Widget build(BuildContext context) => Surface(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (final (i, r) in rows.indexed) ...[
          if (i > 0) Divider(height: 1, color: AppColors.line),
          ListTile(
            title: Text(r.$1, style: TypeScale.plex(15, weight: FontWeight.w600)),
            subtitle: Text([r.$3, if (r.$2.isNotEmpty) r.$2].join(' · ')),
            trailing: Text(r.$4, style: TypeScale.plex(15, weight: FontWeight.w600)),
          ),
        ],
      ],
    ),
  );
}

/// Barème de paie en vigueur pour le mois : taux datés, tranches de l'impôt.
class PayrollRatesScreen extends StatelessWidget {
  const PayrollRatesScreen({super.key, required this.month});

  final String month;

  static String _num(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2).replaceAll('.', ',');

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: PageBar(title: Text(tr('Barème de paie'))),
      body: Loader<Json>(
        load: () async => await api.get('/api/payroll/rates', {'month': month}) as Json,
        builder: (context, r, _) => ScreenList(
          children: [
            PageHeader(title: tr('Barème de {0}', [r['monthLabel']]), subtitle: tr('{0} · en vigueur depuis {1}', [r['label'], r['sinceLabel']])),
            Notice(
              tr('Chaque bulletin se calcule avec les taux de son mois : un ancien bulletin garde ses taux, même après une réforme. À faire valider par votre comptable.'),
              tone: Tone.info,
              icon: Symbols.info_rounded,
            ),
            SectionTitle(tr('Cotisations et déductions')),
            PayTableLike(rows: [for (final x in (r['rates'] as List).cast<Json>()) (x['label'] as String, '', '', '${_num(x['value'] as num)} ${x['unit']}')]),
            SectionTitle(tr('Impôt sur le revenu (IRPP), barème annuel')),
            PayTableLike(
              rows: [
                for (final b in (r['brackets'] as List).cast<Json>())
                  (b['to'] == null ? tr('Au-delà de {0} DT', [b['from']]) : tr('De {0} à {1} DT', [b['from'], b['to']]), '', '', '${_num(b['rate'] as num)} %'),
              ],
            ),
            SectionTitle(tr('Historique des barèmes')),
            PayTableLike(
              rows: [
                for (final h in (r['history'] as List).cast<Json>()) (h['label'] as String, '', tr('depuis {0}', [h['sinceLabel']]), ''),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Écriture comptable de la paie : équilibrée, ventilée par poste, à remettre au comptable.
class PayrollJournalScreen extends StatelessWidget {
  const PayrollJournalScreen({super.key, required this.month});

  final String month;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    Future<void> export(String format) async {
      final bytes = await api.bytes('/api/payroll/journal', {'month': month, 'format': format});
      await shareFile(bytes, 'ecriture-paie-$month.$format', format == 'csv' ? 'text/csv' : 'text/html');
    }

    return Scaffold(
      appBar: PageBar(title: Text(tr('Écriture comptable'))),
      body: Loader<Json>(
        load: () async => await api.get('/api/payroll/journal', {'month': month}) as Json,
        builder: (context, j, _) {
          final lines = (j['lines'] as List).cast<Json>();
          return ScreenList(
            children: [
              PageHeader(title: tr('Écriture de paie – {0}', [j['monthLabel']]), subtitle: tr('Journal {0} · pièce {1}', [j['journal'], j['reference']])),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(onPressed: () => export('csv'), icon: const Icon(Symbols.table_view_rounded, size: 20), label: Text(tr('Fichier pour le comptable (Excel)'))),
                  OutlinedButton.icon(onPressed: () => export('html'), icon: const Icon(Symbols.print_rounded, size: 20), label: Text(tr('Imprimer'))),
                ],
              ),
              const SizedBox(height: Space.s),
              Notice(
                j['balanced'] == true ? tr('Écriture équilibrée : total débit = total crédit.') : tr('Écriture non équilibrée : vérifiez les bulletins.'),
                tone: j['balanced'] == true ? Tone.ok : Tone.danger,
              ),
              if (j['closed'] != true) Notice(tr('Paie pas encore clôturée : ces montants peuvent encore changer.'), tone: Tone.warn),
              if (lines.isEmpty)
                Notice(tr('Aucun bulletin ce mois-ci.'), tone: Tone.info, icon: Symbols.info_rounded)
              else
                _JournalTable(lines: lines, debit: j['totalDebit'] as int, credit: j['totalCredit'] as int),
              const SizedBox(height: Space.s),
              Text(j['note'] as String, style: TypeScale.small),
            ],
          );
        },
      ),
    );
  }
}

class _JournalTable extends StatelessWidget {
  const _JournalTable({required this.lines, required this.debit, required this.credit});

  final List<Json> lines;
  final int debit;
  final int credit;

  @override
  Widget build(BuildContext context) {
    TextStyle head = TypeScale.small.copyWith(fontWeight: FontWeight.w600);
    Widget amount(int v, {bool bold = false}) => Text(
      v == 0 ? '' : dt(v),
      textAlign: TextAlign.right,
      style: TypeScale.plex(14, weight: bold ? FontWeight.w600 : FontWeight.w500),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 640;
        Widget row(Widget a, Widget b, Widget c, Widget d, {Color? bg}) => Container(
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              SizedBox(width: 56, child: a),
              Expanded(child: b),
              SizedBox(width: wide ? 120 : 92, child: c),
              SizedBox(width: wide ? 120 : 92, child: d),
            ],
          ),
        );
        return Surface(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              row(
                Text(tr('Compte'), style: head),
                Text(tr('Libellé'), style: head),
                Text(tr('Débit'), style: head, textAlign: TextAlign.right),
                Text(tr('Crédit'), style: head, textAlign: TextAlign.right),
                bg: AppColors.accentSoft,
              ),
              for (final l in lines) ...[
                Divider(height: 1, color: AppColors.line),
                row(
                  Text(l['account'] as String, style: TypeScale.plex(14, weight: FontWeight.w600)),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l['label'] as String, style: TypeScale.plex(14)),
                      if (l['service'] != null) Text(tr('Service : {0}', [l['service']]), style: TypeScale.small),
                    ],
                  ),
                  amount(l['debit'] as int),
                  amount(l['credit'] as int),
                ),
              ],
              Divider(height: 1, color: AppColors.line),
              row(
                const SizedBox(),
                Text(tr('Total'), style: TypeScale.plex(14, weight: FontWeight.w600)),
                amount(debit, bold: true),
                amount(credit, bold: true),
                bg: AppColors.okSoft,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Alertes RH : fin de période d'essai, fin de contrat, visite médicale, n° CNSS manquant.
class HrAlertsCard extends StatelessWidget {
  const HrAlertsCard({super.key, this.onOpen, this.cafeOnly = false});

  final void Function(int employeeId)? onOpen;

  /// Seulement la paie à clôturer et les déclarations (accueil, Lancer la paie)
  final bool cafeOnly;

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Loader<Json>(
      load: () async => await api.get('/api/payroll/alerts') as Json,
      builder: (context, a, _) {
        final alerts = (a['alerts'] as List).cast<Json>().where((x) => !cafeOnly || x['employeeId'] == null).toList();
        if (alerts.isEmpty) return const SizedBox.shrink();
        IconData icon(String kind) => switch (kind) {
          'payroll_open' => Symbols.lock_open_rounded,
          'declaration' => Symbols.account_balance_rounded,
          'trial' => Symbols.hourglass_bottom_rounded,
          'contract' => Symbols.event_busy_rounded,
          'medical' => Symbols.medical_services_rounded,
          _ => Symbols.badge_rounded,
        };
        Widget row(Json x) => ListTile(
          contentPadding: EdgeInsets.zero,
          onTap: x['employeeId'] == null ? () => HomeShell.open(context, x['kind'] == 'declaration' ? 'declarations' : 'payroll') : (onOpen == null ? null : () => onOpen!(x['employeeId'] as int)),
          leading: Icon(icon(x['kind'] as String), color: x['urgent'] == true ? AppColors.danger : AppColors.warn),
          title: Text(trServer(x['name'] as String), style: TypeScale.table.copyWith(fontWeight: FontWeight.w500)),
          subtitle: Text(trServer(x['message'] as String), style: TypeScale.small),
          trailing: x['date'] == null ? null : Text(date(x['date'] as String), style: TypeScale.small),
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.m),
          child: BentoPanel(
            title: tr('À surveiller ({0})', [alerts.length]),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final x in alerts.take(3)) row(x),
                if (alerts.length > 3)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    shape: const Border(),
                    title: Text(tr('Voir les {0} autres', [alerts.length - 3]), style: TypeScale.table),
                    children: [for (final x in alerts.skip(3)) row(x)],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
