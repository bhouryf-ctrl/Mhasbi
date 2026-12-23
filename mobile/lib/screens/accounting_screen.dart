import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Comptabilité générale : écritures tirées des ventes, achats, dépenses, paies et virements,
/// balance des comptes, grand livre, état de résultat et bilan, et dossier à envoyer au comptable.
class AccountingScreen extends StatefulWidget {
  const AccountingScreen({super.key});

  @override
  State<AccountingScreen> createState() => _AccountingScreenState();
}

class _AccountingScreenState extends State<AccountingScreen> {
  bool _year = true;
  String _month = currentMonth();
  int _tab = 0;

  int get _yearValue => int.parse(_month.substring(0, 4));
  String get _from => _year ? '$_yearValue-01' : _month;
  String get _to {
    if (!_year) return _month;
    final now = currentMonth();
    return _yearValue == int.parse(now.substring(0, 4)) ? now : '$_yearValue-12';
  }

  String get _periodLabel {
    if (!_year) {
      final l = monthLabel(_month);
      return l[0].toUpperCase() + l.substring(1);
    }
    return tr('Année {0}', [_yearValue]);
  }

  Future<void> _export() async {
    final api = SessionScope.api(context);
    final bytes = await api.bytes('/api/exports/ledger', {'from': _from, 'to': _to});
    final name = 'mhasbi-grand-livre-$_from-$_to.zip';
    if (downloadFile(bytes, name, 'application/zip')) {
      if (mounted) showDone(context, tr('{0} enregistré dans vos téléchargements.', [name]));
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/zip', name: name)],
        fileNameOverrides: [name],
        subject: tr('Dossier comptable {0}', [_periodLabel]),
        text: tr('Journal des écritures, grand livre, balance des comptes, état de résultat et bilan ({0}).', [_periodLabel]),
      ),
    );
  }

  void _shift(int delta) => setState(() {
    _month = _year ? '${_yearValue + delta}-${_month.substring(5)}' : shiftMonth(_month, delta);
    if (_month.compareTo(currentMonth()) > 0) _month = currentMonth();
  });

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final me = SessionScope.of(context).me;
    final isCurrent = _year ? _yearValue == int.parse(currentMonth().substring(0, 4)) : _month == currentMonth();
    return Scaffold(
      appBar: Navigator.canPop(context) ? AppBar(toolbarHeight: 48) : null,
      body: Loader<Json>(
        key: ValueKey('$_from-$_to'),
        load: () async => await api.get('/api/accounting/ledger', {'from': _from, 'to': _to}) as Json,
        builder: (context, data, reload) {
          final warnings = (data['warnings'] as List).cast<String>();
          return ListView(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, 120),
            children: [
              PageHeader(
                title: tr('Comptabilité'),
                subtitle: tr('Tenue automatiquement à partir de vos ventes, factures, dépenses, paies et virements'),
                actions: [
                  if (me?.has('exports') ?? true)
                    FilledButton.icon(onPressed: _export, icon: const Icon(Symbols.send_rounded, size: 20), label: Text(tr('Envoyer au comptable'))),
                ],
              ),
              const SizedBox(height: Space.s),
              Wrap(
                spacing: Space.s,
                runSpacing: Space.s,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<bool>(
                    segments: [ButtonSegment(value: true, label: Text(tr('Année'))), ButtonSegment(value: false, label: Text(tr('Mois')))],
                    selected: {_year},
                    onSelectionChanged: (v) => setState(() => _year = v.first),
                  ),
                ],
              ),
              const SizedBox(height: Space.s),
              PeriodSwitcher(
                label: _periodLabel,
                prevLabel: _year ? tr('Année précédente') : tr('Mois précédent'),
                nextLabel: _year ? tr('Année suivante') : tr('Mois suivant'),
                onPrev: () => _shift(-1),
                onNext: isCurrent ? null : () => _shift(1),
                current: isCurrent,
                currentLabel: _year ? tr('Année en cours') : tr('Mois en cours'),
                backLabel: tr('Revenir à aujourd\'hui'),
                onCurrent: () => setState(() => _month = currentMonth()),
              ),
              const SizedBox(height: Space.s),
              for (final w in warnings) Notice(trServer(w)),
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final (i, label) in [
                    (0, tr('Résultat et bilan')),
                    (1, tr('Balance des comptes')),
                    (2, tr('Journal des écritures ({0})', [data['entryCount']])),
                  ])
                    ChoiceChip(label: Text(label), selected: _tab == i, onSelected: (_) => setState(() => _tab = i)),
                ],
              ),
              const SizedBox(height: Space.m),
              if (_tab == 0) _Statements(data: data),
              if (_tab == 1) _Balance(data: data, onAccount: (a) => _openAccount(a)),
              if (_tab == 2) ...[
                if ((data['entryCount'] as int) > (data['entries'] as List).length)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: Text(tr('Les {0} dernières écritures. Le dossier envoyé au comptable les contient toutes.', [(data['entries'] as List).length]), style: TypeScale.small),
                  ),
                _Entries(entries: (data['entries'] as List).cast<Json>().reversed.toList()),
              ],
              const SizedBox(height: Space.m),
              Text(trServer(data['notice'] as String?), style: TypeScale.small),
            ],
          );
        },
      ),
    );
  }

  void _openAccount(Json account) {
    final api = SessionScope.api(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.88,
        child: Loader<Json>(
          load: () async => await api.get('/api/accounting/ledger', {'from': _from, 'to': _to, 'account': account['account']}) as Json,
          builder: (context, data, _) {
            final code = account['account'] as String;
            final entries = (data['entries'] as List).cast<Json>();
            var running = 0;
            final rows = <(Json, Json, int)>[];
            for (final e in entries) {
              for (final l in (e['lines'] as List).cast<Json>()) {
                if (l['account'] != code) continue;
                running += (l['debit'] as int) - (l['credit'] as int);
                rows.add((e, l, running));
              }
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.xl),
              children: [
                Text(tr('Grand livre · compte {0}', [code]), style: TypeScale.label),
                Text(trServer(account['label'] as String?), style: TypeScale.h2),
                const SizedBox(height: Space.xs),
                Text(
                  tr('{0} au débit, {1} au crédit · solde {2}', [dt(account['debit'] as int), dt(account['credit'] as int), dt(account['balance'] as int)]),
                  style: TypeScale.small,
                ),
                const SizedBox(height: Space.m),
                RowsCard(
                  empty: tr('Aucun mouvement sur ce compte.'),
                  children: [
                    for (final (e, l, solde) in rows.reversed)
                      InfoRow(
                        label: trServer(e['label'] as String?),
                        sub: '${date(e['date'] as String)} · ${trServer(e['journalLabel'] as String?)}',
                        value: (l['debit'] as int) > 0 ? '+ ${dt(l['debit'] as int)}' : '− ${dt(l['credit'] as int)}',
                        valueSub: tr('solde {0}', [dt(solde)]),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// État de résultat et bilan simplifiés.
class _Statements extends StatelessWidget {
  const _Statements({required this.data});

  final Json data;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final st = data['statements'] as Json;
    final income = st['income'] as Json;
    final sheet = st['balanceSheet'] as Json;
    final result = income['result'] as int;
    List<Widget> rows(List items) => [
      for (final r in items.cast<Json>()) InfoRow(label: trServer(r['label'] as String?), sub: tr('compte {0}', [r['account']]), value: dt(r['amount'] as int)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          children: [
            SizedBox(width: 220, child: StatCard(label: tr('Produits (ventes HT)'), value: dt(income['revenue'] as int))),
            SizedBox(width: 220, child: StatCard(label: tr('Charges'), value: dt(income['totalCharges'] as int))),
            SizedBox(
              width: 220,
              child: StatCard(label: result >= 0 ? tr('Bénéfice comptable') : tr('Perte comptable'), value: dt(result), noteColor: result >= 0 ? p.success : p.danger, note: result >= 0 ? tr('le café gagne de l\'argent') : tr('le café perd de l\'argent')),
            ),
          ],
        ),
        const SizedBox(height: Space.s),
        Text(
          tr('Résultat comptable : les marchandises comptent le jour de la facture. Le « Bilan du mois » les compte quand elles sont utilisées : son résultat peut donc être un peu différent. Les salaires sont comptés pareil dans les deux pages.'),
          style: TypeScale.small,
        ),
        SectionTitle(tr('État de résultat')),
        RowsCard(
          children: [
            ...rows(income['products'] as List),
            InfoRow(label: tr('Total des produits'), value: dt(income['revenue'] as int), bold: true),
            ...rows(income['charges'] as List),
            InfoRow(label: tr('Total des charges'), value: dt(income['totalCharges'] as int), bold: true),
            InfoRow(label: result >= 0 ? tr('Résultat : bénéfice') : tr('Résultat : perte'), value: dt(result), bold: true, valueColor: result >= 0 ? p.success : p.danger),
          ],
        ),
        SectionTitle(tr('Bilan')),
        LayoutBuilder(
          builder: (context, c) {
            final assets = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Actif : ce que le café possède ou doit recevoir'), style: TypeScale.h3),
                const SizedBox(height: Space.xs),
                RowsCard(empty: '—', children: [...rows(sheet['assets'] as List), InfoRow(label: tr('Total actif'), value: dt(sheet['totalAssets'] as int), bold: true)]),
              ],
            );
            final liabilities = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Passif : ce que le café doit, et son résultat'), style: TypeScale.h3),
                const SizedBox(height: Space.xs),
                RowsCard(empty: '—', children: [...rows(sheet['liabilities'] as List), InfoRow(label: tr('Total passif'), value: dt(sheet['totalLiabilities'] as int), bold: true)]),
              ],
            );
            if (c.maxWidth < 760) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [assets, const SizedBox(height: Space.m), liabilities]);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: assets),
                const SizedBox(width: Space.m),
                Expanded(child: liabilities),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Balance : un compte par ligne, regroupés par classe ; touchez un compte pour son grand livre.
class _Balance extends StatelessWidget {
  const _Balance({required this.data, required this.onAccount});

  final Json data;
  final void Function(Json) onAccount;

  @override
  Widget build(BuildContext context) {
    final balance = (data['balance'] as List).cast<Json>();
    final classes = (data['classes'] as Map).cast<String, dynamic>();
    final totals = data['totals'] as Json;
    final groups = <String, List<Json>>{};
    for (final a in balance) {
      groups.putIfAbsent(a['class'] as String, () => []).add(a);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Touchez un compte pour voir tous ses mouvements (grand livre).'), style: TypeScale.small),
        for (final entry in groups.entries) ...[
          SectionTitle(tr('Classe {0} · {1}', [entry.key, trServer(classes[entry.key] as String?)])),
          RowsCard(
            children: [
              for (final a in entry.value)
                InfoRow(
                  label: '${a['account']}  ${trServer(a['label'] as String?)}',
                  sub: tr('débit {0} · crédit {1}', [dt(a['debit'] as int), dt(a['credit'] as int)]),
                  value: dt((a['balance'] as int).abs()),
                  valueSub: (a['balance'] as int) > 0 ? tr('solde débiteur') : (a['balance'] as int) < 0 ? tr('solde créditeur') : tr('soldé'),
                  onTap: () => onAccount(a),
                ),
            ],
          ),
        ],
        const SizedBox(height: Space.m),
        RowsCard(
          children: [
            InfoRow(
              label: tr('Total des débits = total des crédits'),
              value: dt(totals['debit'] as int),
              valueSub: totals['debit'] == totals['credit'] ? tr('équilibré') : tr('écart {0}', [dt((totals['debit'] as int) - (totals['credit'] as int))]),
              bold: true,
            ),
          ],
        ),
      ],
    );
  }
}

/// Journal : les écritures, les plus récentes d'abord.
class _Entries extends StatelessWidget {
  const _Entries({required this.entries});

  final List<Json> entries;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return Notice(tr('Aucune écriture sur cette période : validez des factures, des clôtures de caisse ou des dépenses.'), tone: Tone.info);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${date(e['date'] as String)} · ${trServer(e['journalLabel'] as String?)} · n° ${e['number']}', style: TypeScale.label),
                  const SizedBox(height: 2),
                  Text(trServer(e['label'] as String?), style: TypeScale.h3),
                  const SizedBox(height: Space.xs),
                  for (final l in (e['lines'] as List).cast<Json>())
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          SizedBox(width: 64, child: Text(l['account'] as String, style: TypeScale.small)),
                          Expanded(child: Text(trServer(l['accountLabel'] as String?), style: TypeScale.plex(14))),
                          SizedBox(width: 120, child: Text((l['debit'] as int) > 0 ? dt(l['debit'] as int) : '', textAlign: TextAlign.end, style: TypeScale.number)),
                          SizedBox(width: 120, child: Text((l['credit'] as int) > 0 ? dt(l['credit'] as int) : '', textAlign: TextAlign.end, style: TypeScale.number)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
