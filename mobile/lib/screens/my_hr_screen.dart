import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'staff_screen.dart';

/// Espace salarié : mes bulletins remis (mois clôturés) et mon solde de congés.
class MyHrScreen extends StatelessWidget {
  const MyHrScreen({super.key, this.leaveOnly = false});

  /// « Mes congés » : seulement le solde ; sinon « Mes bulletins ».
  final bool leaveOnly;

  Future<void> _open(BuildContext context, Json slip) async {
    final month = slip['month'] as String;
    final bytes = await SessionScope.api(context).bytes('/api/my-payslips/$month', {'format': 'html'});
    if (printHtml(bytes)) return;
    final name = 'bulletin-$month.html';
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
        fileNameOverrides: [name],
        subject: tr('Bulletin de paie {0}', [monthLabel(month)]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: PageBar(title: Text(leaveOnly ? tr('Mes congés') : tr('Mes bulletins'))),
      body: Loader<Json>(
        load: () async => await api.get('/api/my-payslips') as Json,
        builder: (context, d, _) {
          if (d['linked'] != true) {
            return ScreenList(
              children: [
                Notice(
                  tr('Votre compte n\'est pas encore relié à votre fiche de salarié. Demandez au propriétaire de vous associer dans « Comptes et accès ».'),
                  tone: Tone.info,
                  icon: Symbols.link_off_rounded,
                ),
              ],
            );
          }
          final leave = d['leave'] as Json;
          final slips = (d['payslips'] as List).cast<Json>();
          return ScreenList(
            children: [
              if (leaveOnly) ...[
                StatCard(label: tr('Jours de congé qui vous restent en {0}', [leave['year']]), value: tr('{0} j', [leave['remaining']])),
                const SizedBox(height: 8),
                RowsCard(
                  children: [
                    InfoRow(
                      label: tr('Acquis cette année'),
                      sub: tr('1 jour par mois travaillé, compté à la fin du mois'),
                      value: tr('{0} j', [(leave['acquired'] as int) - (leave['seniority'] as int)]),
                    ),
                    if ((leave['seniority'] as int) > 0) InfoRow(label: tr('Jours d\'ancienneté'), sub: tr('1 jour de plus par 5 ans de service'), value: tr('{0} j', [leave['seniority']])),
                    if ((leave['carried'] as int) > 0) InfoRow(label: tr('Reportés de l\'an dernier'), value: tr('{0} j', [leave['carried']])),
                    InfoRow(label: tr('Déjà pris'), value: tr('{0} j', [leave['taken']])),
                    if ((leave['pending'] as int) > 0) InfoRow(label: tr('Demandés, en attente de réponse'), value: tr('{0} j', [leave['pending']])),
                  ],
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StaffRequestsScreen())),
                  icon: const Icon(Symbols.beach_access_rounded),
                  label: Text(tr('Demander un congé')),
                ),
              ] else
                RowsCard(
                  empty: tr('Aucun bulletin pour l\'instant. Il apparaît ici quand le propriétaire clôture le mois.'),
                  children: [
                    for (final s in slips)
                      InfoRow(
                        leading: const Icon(Symbols.receipt_long_rounded),
                        label: trServer(s['label'] as String),
                        sub: tr('Brut {0}', [dt(s['gross'] as int?)]),
                        value: dt(s['net'] as int?),
                        valueSub: tr('net à payer'),
                        onTap: () => _open(context, s),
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
