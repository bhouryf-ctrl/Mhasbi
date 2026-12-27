import 'dart:typed_data';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'planning_screen.dart' show showNewHire;

Future<void> shareFile(Uint8List bytes, String name, String mime) async {
  if (mime == 'text/html' ? printHtml(bytes) : downloadFile(bytes, name, mime)) return;
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: mime, name: name)],
      fileNameOverrides: [name],
    ),
  );
}

/// Exports pour le comptable : déclaration CNSS du trimestre et retenues d'impôt (IRPP, CSS) de l'année.
class DeclarationsScreen extends StatefulWidget {
  const DeclarationsScreen({super.key});

  @override
  State<DeclarationsScreen> createState() => _DeclarationsScreenState();
}

class _DeclarationsScreenState extends State<DeclarationsScreen> {
  late int _year = DateTime.now().year;
  late int _quarter = (DateTime.now().month - 1) ~/ 3 + 1;
  var _loader = GlobalKey<LoaderState<Json>>();

  void _set(int year, int quarter) => setState(() {
    _year = year;
    _quarter = quarter;
    _loader = GlobalKey();
  });

  void _shiftQuarter(int delta) {
    final index = _year * 4 + _quarter - 1 + delta;
    _set(index ~/ 4, index % 4 + 1);
  }

  Future<void> _export(String kind, String format) async {
    final query = {'year': '$_year', if (kind == 'cnss') 'quarter': '$_quarter', 'format': format};
    final bytes = await SessionScope.api(context).bytes('/api/payroll/declarations/$kind', query);
    final name = kind == 'cnss' ? 'declaration-cnss-$_year-T$_quarter' : 'retenues-irpp-$_year';
    await shareFile(bytes, '$name.$format', format == 'csv' ? 'text/csv' : 'text/html');
  }

  /// « J'ai payé » : le paiement solde la dette envers l'État dans la comptabilité, sans compter une charge de plus.
  Future<void> _paid(String kind, String title, int? suggested, String period) async {
    final amount = TextEditingController(text: suggested == null || suggested <= 0 ? '' : dtInput(suggested));
    var method = 'transfer';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: tr('Montant payé (DT)')),
              ),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'transfer', label: Text(tr('Banque'))),
                  ButtonSegment(value: 'cash', label: Text(tr('Espèces'))),
                ],
                selected: {method},
                onSelectionChanged: (v) => setDialog(() => method = v.first),
              ),
              const SizedBox(height: 12),
              Text(tr('La dette envers l\'État baisse d\'autant dans la comptabilité. Ne saisissez pas ce paiement une seconde fois dans les sorties d\'argent.'), style: TypeScale.small),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Enregistrer'))),
          ],
        ),
      ),
    );
    final value = parseDt(amount.text);
    amount.dispose();
    if (ok != true || !mounted) return;
    if (value == null || value <= 0) {
      showDone(context, tr('Montant attendu.'));
      return;
    }
    try {
      await SessionScope.api(context).post('/api/state-payments', {'kind': kind, 'amount': value, 'paymentMethod': method, 'period': period});
      if (mounted) showDone(context, tr('Paiement enregistré.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final now = DateTime.now();
    final isCurrent = _year == now.year && _quarter == (now.month - 1) ~/ 3 + 1;
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async => {
          'cnss': await api.get('/api/payroll/declarations/cnss', {'year': '$_year', 'quarter': '$_quarter'}) as Json,
          'irpp': await api.get('/api/payroll/declarations/irpp', {'year': '$_year'}) as Json,
        },
        builder: (context, d, _) {
          final cnss = d['cnss'] as Json;
          final irpp = d['irpp'] as Json;
          final cTotals = cnss['totals'] as Json;
          final iTotals = irpp['totals'] as Json;
          return PageBody(
            children: [
              PageHeader(title: tr('Déclarations pour le comptable'), subtitle: tr('CNSS du trimestre et impôts retenus sur les salaires, à imprimer ou à ouvrir dans un tableur')),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(tooltip: tr('Trimestre précédent'), icon: const Icon(Symbols.chevron_left_rounded), onPressed: () => _shiftQuarter(-1)),
                  Text(tr('{0}e trimestre {1}', [_quarter, _year]), style: AppText.h2),
                  IconButton(tooltip: tr('Trimestre suivant'), icon: const Icon(Symbols.chevron_right_rounded), onPressed: isCurrent ? null : () => _shiftQuarter(1)),
                ],
              ),
              SectionTitle(tr('Déclaration CNSS du trimestre')),
              if (cnss['final'] != true) Notice(tr('Provisoire : clôturez les trois mois du trimestre (Paie du mois) pour figer les montants.'), tone: Tone.warn, icon: Symbols.pending_rounded),
              RowsCard(
                children: [
                  InfoRow(label: tr('Salariés déclarés'), value: ltr('${(cnss['rows'] as List).length}')),
                  InfoRow(label: tr('Salaires bruts déclarés'), value: dt(cTotals['total'] as int)),
                  InfoRow(label: tr('Part salarié (retenue sur les salaires)'), value: dt(cTotals['employee'] as int)),
                  InfoRow(label: tr('Part employeur'), value: dt(cTotals['employer'] as int)),
                  InfoRow(label: tr('Total à payer à la CNSS'), value: dt((cTotals['employee'] as int) + (cTotals['employer'] as int)), bold: true),
                ],
              ),
              for (final n in (cnss['notes'] as List).cast<String>().take(2))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(trServer(n), style: TypeScale.small),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(onPressed: () => _export('cnss', 'html'), icon: const Icon(Symbols.print_rounded), label: Text(tr('Imprimer'))),
                  OutlinedButton.icon(onPressed: () => _export('cnss', 'csv'), icon: const Icon(Symbols.table_view_rounded), label: Text(tr('Tableur (Excel)'))),
                  OutlinedButton.icon(
                    onPressed: () => _paid('cnss', tr('Paiement de la CNSS'), (cTotals['employee'] as int) + (cTotals['employer'] as int), tr('{0}e trimestre {1}', [_quarter, _year])),
                    icon: const Icon(Symbols.task_alt_rounded),
                    label: Text(tr('Marquer comme payé')),
                  ),
                ],
              ),
              SectionTitle(tr('Impôts retenus sur les salaires en {0}', [_year])),
              RowsCard(
                children: [
                  for (final m in (irpp['months'] as List).cast<Json>())
                    InfoRow(
                      label: capitalizeFirst(trServer(m['label'] as String)),
                      sub: m['closed'] == true ? tr('IRPP {0} · CSS {1}', [dt(m['irpp'] as int), dt(m['css'] as int)]) : tr('provisoire'),
                      value: dt((m['irpp'] as int) + (m['css'] as int)),
                      valueSub: tr('à reverser'),
                    ),
                  InfoRow(label: tr('Total de l\'année'), value: dt((iTotals['irpp'] as int) + (iTotals['css'] as int)), bold: true),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(onPressed: () => _export('irpp', 'html'), icon: const Icon(Symbols.print_rounded), label: Text(tr('Imprimer'))),
                  OutlinedButton.icon(onPressed: () => _export('irpp', 'csv'), icon: const Icon(Symbols.table_view_rounded), label: Text(tr('Tableur (Excel)'))),
                  OutlinedButton.icon(
                    onPressed: () => _paid('withholding', tr('Paiement des impôts retenus (IRPP, CSS)'), null, '$_year'),
                    icon: const Icon(Symbols.task_alt_rounded),
                    label: Text(tr('Marquer comme payé')),
                  ),
                ],
              ),
              SectionTitle(tr('Autres paiements à l\'État')),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(onPressed: () => _paid('vat', tr('Paiement de la TVA'), null, ''), icon: const Icon(Symbols.task_alt_rounded), label: Text(tr('Paiement de la TVA'))),
                  OutlinedButton.icon(
                    onPressed: () => _paid('tfp', tr('Paiement de la TFP et du FOPROLOS'), null, ''),
                    icon: const Icon(Symbols.task_alt_rounded),
                    label: Text(tr('Paiement de la TFP et du FOPROLOS')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(tr('Ces récapitulatifs sont à remettre à votre comptable. Ce ne sont pas les fichiers officiels de télédéclaration.'), style: TypeScale.small),
            ],
          );
        },
      ),
    );
  }
}

String capitalizeFirst(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Barème de la convention collective : catégories, salaire minimum brut et primes, saisis une fois par le propriétaire.
class SalaryGridScreen extends StatefulWidget {
  const SalaryGridScreen({super.key});

  @override
  State<SalaryGridScreen> createState() => _SalaryGridScreenState();
}

class _GridRow {
  _GridRow([Json? r])
    : code = TextEditingController(text: r?['code'] as String? ?? ''),
      label = TextEditingController(text: r?['label'] as String? ?? ''),
      minGross = TextEditingController(text: r == null ? '' : dtInput(r['minGross'] as int)),
      transport = TextEditingController(text: r == null ? '' : dtInput(r['transportAllowance'] as int)),
      presence = TextEditingController(text: r == null ? '' : dtInput(r['attendanceBonus'] as int));

  final TextEditingController code, label, minGross, transport, presence;

  List<TextEditingController> get all => [code, label, minGross, transport, presence];
}

class _SalaryGridScreenState extends State<SalaryGridScreen> {
  List<_GridRow>? _rows;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_rows == null) _load();
  }

  Future<void> _load() async {
    final data = await SessionScope.api(context).get('/api/payroll/salary-grid') as Json;
    if (!mounted) return;
    final grid = (data['grid'] as List).cast<Json>();
    setState(() => _rows = [for (final r in grid) _GridRow(r), if (grid.isEmpty) _GridRow()]);
  }

  @override
  void dispose() {
    for (final r in _rows ?? const <_GridRow>[]) {
      for (final c in r.all) {
        c.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await SessionScope.api(context).put('/api/payroll/salary-grid', {
        'grid': [
          for (final r in _rows!)
            if (r.code.text.trim().isNotEmpty)
              {
                'code': r.code.text.trim(),
                'label': r.label.text.trim(),
                'minGross': r.minGross.text.trim(),
                'transportAllowance': r.transport.text.trim().isEmpty ? '0' : r.transport.text.trim(),
                'attendanceBonus': r.presence.text.trim().isEmpty ? '0' : r.presence.text.trim(),
              },
        ],
      });
      if (!mounted) return;
      showDone(context, tr('Barème enregistré.'));
      Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(TextEditingController c, String label, {bool number = false, String? hint}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextField(
      controller: c,
      keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
      decoration: InputDecoration(labelText: label, hintText: hint, isDense: true),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      body: rows == null
          ? const Center(child: CircularProgressIndicator())
          : PageBody(
              children: [
                PageHeader(title: tr('Barème de la convention'), subtitle: tr('Le salaire minimum et les primes de chaque catégorie, d\'après votre convention collective')),
                Notice(
                  tr(
                    'Recopiez les montants de la grille en vigueur (convention hôtellerie-restauration-cafés ou celle de votre établissement), ou demandez-les à votre comptable. Mhasbi vous prévient ensuite si un salaire est sous le minimum de sa catégorie.',
                  ),
                  tone: Tone.info,
                  icon: Symbols.info_rounded,
                ),
                const SizedBox(height: 12),
                for (final (i, r) in rows.indexed)
                  Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(child: _field(r.code, tr('Catégorie'), hint: '4')),
                            const SizedBox(width: 8),
                            Expanded(flex: 2, child: _field(r.label, tr('Postes concernés'), hint: tr('ex. le poste tenu'))),
                            IconButton(tooltip: tr('Retirer'), icon: const Icon(Symbols.delete_rounded), onPressed: () => setState(() => rows.removeAt(i))),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(child: _field(r.minGross, tr('Salaire minimum brut (DT)'), number: true)),
                            const SizedBox(width: 8),
                            Expanded(child: _field(r.transport, tr('Transport (DT)'), number: true)),
                            const SizedBox(width: 8),
                            Expanded(child: _field(r.presence, tr('Présence (DT)'), number: true)),
                          ],
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(onPressed: () => setState(() => rows.add(_GridRow())), icon: const Icon(Symbols.add_rounded), label: Text(tr('Ajouter une catégorie'))),
                const SizedBox(height: 16),
                ActionButton(label: tr('Enregistrer le barème'), icon: Symbols.check_rounded, onPressed: _saving ? null : _save),
              ],
            ),
    );
  }
}

/// « Mon équipe » du gérant : contrats, fins de contrat, congés et demandes, sans aucun salaire.
class TeamHrScreen extends StatelessWidget {
  const TeamHrScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      body: Loader<Json>(
        load: () async => await api.get('/api/team-hr') as Json,
        builder: (context, d, reload) {
          final people = (d['employees'] as List).cast<Json>();
          return PageBody(
            children: [
              PageHeader(
                title: tr('Mon équipe'),
                subtitle: tr('Contrats, congés et demandes de chaque salarié'),
                actions: [
                  FilledButton.icon(
                    onPressed: () async {
                      final e = await showNewHire(context);
                      if (e == null) return;
                      if (context.mounted) showDone(context, tr('{0} fait partie de l\'équipe.', [e['name']]));
                      await reload();
                    },
                    icon: const Icon(Symbols.person_add_rounded, size: 20),
                    label: Text(tr('Nouvelle embauche')),
                  ),
                ],
              ),
              for (final p in people.where((p) => p['endsSoon'] == true)) ...[
                Notice(tr('Le contrat de {0} se termine le {1} : prévenez le propriétaire.', [p['name'], date(p['contractEnd'] as String)]), tone: Tone.warn, icon: Symbols.event_busy_rounded),
                const SizedBox(height: 8),
              ],
              RowsCard(
                empty: tr('Aucun salarié pour l\'instant.'),
                children: [
                  for (final p in people)
                    InfoRow(
                      label: p['name'] as String,
                      sub: [
                        if (p['role'] != null) trServer(p['role'] as String),
                        trServer(p['contractLabel'] as String?),
                        if (p['contractEnd'] != null) tr('jusqu\'au {0}', [date(p['contractEnd'] as String)]),
                        if ((p['pendingRequests'] as int) > 0) tr('{0} demande(s) en attente', [p['pendingRequests']]),
                      ].join(' · '),
                      value: tr('{0} j', [(p['leave'] as Json)['remaining']]),
                      valueSub: tr('de congé restant'),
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
