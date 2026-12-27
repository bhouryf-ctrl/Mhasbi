import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import '../ui/trend.dart';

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
      body: Loader<Json>(
        key: ValueKey('$_from-$_to'),
        load: () async => await api.get('/api/accounting/ledger', {'from': _from, 'to': _to}) as Json,
        builder: (context, data, reload) {
          final warnings = (data['warnings'] as List).cast<String>();
          return PageBody(
            bottom: Space.xxl,
            children: [
              PageHeader(
                title: tr('Comptabilité'),
                subtitle: tr('Tenue automatiquement à partir de vos ventes, factures, dépenses, paies et virements'),
                actions: [if (me?.has('exports') ?? true) FilledButton.icon(onPressed: _export, icon: const Icon(Symbols.send_rounded, size: 20), label: Text(tr('Envoyer au comptable')))],
              ),
              _Period(year: _year, label: _periodLabel, current: isCurrent, onYear: (v) => setState(() => _year = v), onShift: _shift, onCurrent: () => setState(() => _month = currentMonth())),
              const SizedBox(height: Space.l),
              _Result(income: (data['statements'] as Json)['income'] as Json),
              const SizedBox(height: Space.l),
              for (final w in warnings) _Warning(trServer(w)),
              if (warnings.isNotEmpty) const SizedBox(height: Space.m),
              PageTabs(
                labels: [
                  tr('Résultat et bilan'),
                  tr('Balance des comptes'),
                  tr('Journal des écritures ({0})', [data['entryCount']]),
                ],
                selected: _tab,
                onSelect: (i) => setState(() => _tab = i),
              ),
              const SizedBox(height: Space.l),
              if (_tab == 0)
                CardBox(
                  child: _Statements(data: data, period: _periodLabel, cafe: me?.cafe ?? ''),
                ),
              if (_tab == 1)
                CardBox(
                  child: _Balance(data: data, onAccount: (a) => _openAccount(a)),
                ),
              if (_tab == 2) ...[
                if ((data['entryCount'] as int) > (data['entries'] as List).length)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: Text(tr('Les {0} dernières écritures. Le dossier envoyé au comptable les contient toutes.', [(data['entries'] as List).length]), style: TypeScale.small),
                  ),
                CardBox(child: _Entries(entries: (data['entries'] as List).cast<Json>().reversed.toList())),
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
                Text(tr('{0} au débit, {1} au crédit · solde {2}', [dt(account['debit'] as int), dt(account['credit'] as int), dt(account['balance'] as int)]), style: TypeScale.small),
                const SizedBox(height: Space.m),
                RowsCard(
                  empty: tr('Aucun mouvement sur ce compte.'),
                  children: [
                    for (final (e, l, solde) in rows.reversed)
                      InfoRow(
                        label: trServer(e['label'] as String?),
                        sub: '${date(e['date'] as String)} · ${trServer(e['journalLabel'] as String?)}',
                        value: (l['debit'] as int) > 0 ? dt(l['debit'] as int, sign: true) : dt(-(l['credit'] as int), sign: true),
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

/// Année ou mois, et la période affichée, sur une ligne.
class _Period extends StatelessWidget {
  const _Period({required this.year, required this.label, required this.current, required this.onYear, required this.onShift, required this.onCurrent});

  final bool year;
  final String label;
  final bool current;
  final ValueChanged<bool> onYear;
  final ValueChanged<int> onShift;
  final VoidCallback onCurrent;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: Space.m,
    runSpacing: Space.xs,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: true, label: Text(tr('Année'))),
          ButtonSegment(value: false, label: Text(tr('Mois'))),
        ],
        selected: {year},
        onSelectionChanged: (v) => onYear(v.first),
      ),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(tooltip: year ? tr('Année précédente') : tr('Mois précédent'), onPressed: () => onShift(-1), icon: const Icon(Symbols.chevron_left_rounded)),
          Text(label, style: TypeScale.h3),
          IconButton(tooltip: year ? tr('Année suivante') : tr('Mois suivant'), onPressed: current ? null : () => onShift(1), icon: const Icon(Symbols.chevron_right_rounded)),
        ],
      ),
      if (!current) TextButton(onPressed: onCurrent, child: Text(tr('Revenir à aujourd\'hui'))),
    ],
  );
}

/// Bénéfice (ou perte), produits et charges de la période.
class _Result extends StatelessWidget {
  const _Result({required this.income});

  final Json income;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final result = income['result'] as int;
    final gain = result >= 0;
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(gain ? tr('Bénéfice comptable') : tr('Perte comptable'), style: TypeScale.h3),
        const SizedBox(height: Space.xxs),
        MainAmount(result, color: gain ? null : p.danger),
        const SizedBox(height: Space.xxs),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(gain ? Trend.up : Trend.down, size: 20, color: gain ? p.success : p.danger),
            const SizedBox(width: Space.xs),
            Flexible(
              child: Text(gain ? tr('l\'établissement gagne de l\'argent') : tr('l\'établissement perd de l\'argent'), style: TypeScale.table.copyWith(color: gain ? p.success : p.danger)),
            ),
          ],
        ),
      ],
    );
    final revenue = FigureBlock(label: tr('Produits (ventes HT)'), amount: income['revenue'] as int);
    final charges = FigureBlock(label: tr('Charges'), amount: income['totalCharges'] as int);
    if (MediaQuery.sizeOf(context).width < Breakpoints.desktop) {
      return CardBox(
        tone: BlockTone.sun,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            main,
            const SizedBox(height: Space.m),
            const Divider(),
            const SizedBox(height: Space.s),
            revenue,
            const SizedBox(height: Space.s),
            const Divider(),
            const SizedBox(height: Space.s),
            charges,
          ],
        ),
      );
    }
    Widget line() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.l),
      child: VerticalDivider(width: 1, color: p.sunLine),
    );
    return CardBox(
      tone: BlockTone.sun,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 5, child: main),
            line(),
            Expanded(flex: 4, child: revenue),
            line(),
            Expanded(flex: 4, child: charges),
          ],
        ),
      ),
    );
  }
}

/// Un point à vérifier : une icône et une phrase, sans aplat de couleur.
class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Space.xxs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Symbols.warning_rounded, size: 20, color: AppColors.warn),
        const SizedBox(width: Space.xs),
        Expanded(
          child: Text(text, style: TypeScale.table.copyWith(color: AppColors.warn)),
        ),
      ],
    ),
  );
}

/// Une ligne d'un document comptable : compte, libellé, montant. Sur téléphone, le compte passe sous le libellé.
class _DocLine extends StatelessWidget {
  const _DocLine({required this.label, this.account, this.amount, this.header = false, this.total = false, this.result = false, this.color});

  final String label;
  final String? account;
  final int? amount;
  final bool header;
  final bool total;
  final bool result;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.tablet;
    final strong = total || result;
    final style = header ? TypeScale.small : TypeScale.table.copyWith(fontWeight: strong ? FontWeight.w600 : FontWeight.w400, color: color);
    return Container(
      constraints: BoxConstraints(minHeight: header ? 36 : (phone ? 48 : 40)),
      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
      decoration: BoxDecoration(
        border: Border(
          top: strong ? BorderSide(color: p.ink, width: result ? 2 : 1) : BorderSide.none,
          bottom: strong ? BorderSide.none : BorderSide(color: p.border),
        ),
      ),
      child: Row(
        children: [
          if (!phone)
            SizedBox(
              width: 72,
              child: Text(header ? tr('Compte') : (account ?? ''), style: header ? style : TypeScale.table.copyWith(color: p.inkSecondary)),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: style),
                if (phone && account != null) Text(tr('compte {0}', [account]), style: TypeScale.small),
              ],
            ),
          ),
          const SizedBox(width: Space.m),
          SizedBox(
            width: phone ? 128 : 160,
            child: Text(
              textAlign: TextAlign.right,
              header ? tr('Montant (DT)') : (amount == null ? '' : dtPlain(amount!)),
              style: header ? style : TypeScale.number.copyWith(fontWeight: strong ? FontWeight.w600 : FontWeight.w400, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// État de résultat et bilan simplifiés, présentés comme des documents comptables.
class _Statements extends StatelessWidget {
  const _Statements({required this.data, required this.period, required this.cafe});

  final Json data;
  final String period;
  final String cafe;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final st = data['statements'] as Json;
    final income = st['income'] as Json;
    final sheet = st['balanceSheet'] as Json;
    final result = income['result'] as int;
    List<Widget> rows(List items) => [for (final r in items.cast<Json>()) _DocLine(account: '${r['account']}', label: trServer(r['label'] as String?), amount: r['amount'] as int)];
    Widget title(String text) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(text, style: TypeScale.h2)),
        Text([if (cafe.isNotEmpty) cafe, period].join(' · '), style: TypeScale.small),
        const SizedBox(height: Space.m),
      ],
    );
    final assets = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DocLine(header: true, label: tr('Actif : ce que l\'établissement possède ou doit recevoir')),
        ...rows(sheet['assets'] as List),
        _DocLine(label: tr('Total actif'), amount: sheet['totalAssets'] as int, total: true),
      ],
    );
    final liabilities = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DocLine(header: true, label: tr('Passif : ce que l\'établissement doit, et son résultat')),
        ...rows(sheet['liabilities'] as List),
        _DocLine(label: tr('Total passif'), amount: sheet['totalLiabilities'] as int, total: true),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title(tr('État de résultat')),
        _DocLine(header: true, label: tr('Libellé')),
        ...rows(income['products'] as List),
        _DocLine(label: tr('Total des produits'), amount: income['revenue'] as int, total: true),
        const SizedBox(height: Space.m),
        ...rows(income['charges'] as List),
        _DocLine(label: tr('Total des charges'), amount: income['totalCharges'] as int, total: true),
        const SizedBox(height: Space.m),
        _DocLine(label: result >= 0 ? tr('Résultat : bénéfice') : tr('Résultat : perte'), amount: result, result: true, color: result >= 0 ? p.success : p.danger),
        const SizedBox(height: Space.m),
        Text(
          tr(
            'Résultat comptable : les marchandises comptent le jour de la facture. Le « Bilan du mois » les compte quand elles sont utilisées : son résultat peut donc être un peu différent. Les salaires sont comptés pareil dans les deux pages.',
          ),
          style: TypeScale.small,
        ),
        const SizedBox(height: Space.xxl),
        title(tr('Bilan')),
        LayoutBuilder(
          builder: (context, c) => c.maxWidth < 900
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    assets,
                    const SizedBox(height: Space.xl),
                    liabilities,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: assets),
                    const SizedBox(width: Space.xl),
                    Expanded(child: liabilities),
                  ],
                ),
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
                  valueSub: (a['balance'] as int) > 0
                      ? tr('solde débiteur')
                      : (a['balance'] as int) < 0
                      ? tr('solde créditeur')
                      : tr('soldé'),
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
            padding: const EdgeInsets.only(bottom: Space.m),
            child: Container(
              padding: const EdgeInsets.only(bottom: Space.m),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: Palette.current.border)),
              ),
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
                          SizedBox(
                            width: 120,
                            child: Text((l['debit'] as int) > 0 ? dt(l['debit'] as int) : '', textAlign: TextAlign.right, style: TypeScale.number),
                          ),
                          SizedBox(
                            width: 120,
                            child: Text((l['credit'] as int) > 0 ? dt(l['credit'] as int) : '', textAlign: TextAlign.right, style: TypeScale.number),
                          ),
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
