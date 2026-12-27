import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Relevé de la banque : chaque ligne est pointée avec un mouvement de Mhasbi, notée en dépense ou rangée.
class BankStatementScreen extends StatefulWidget {
  const BankStatementScreen({super.key});

  @override
  State<BankStatementScreen> createState() => _BankStatementScreenState();
}

class _BankStatementScreenState extends State<BankStatementScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();
  String _filter = 'todo';
  int _shown = 40;

  Api get _api => SessionScope.api(context);

  Future<void> _run(Future<dynamic> Function() action, {String? done}) async {
    try {
      await action();
      if (!mounted) return;
      if (done != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      await _loader.currentState?.reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _import() async {
    final f = (await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv'])).firstOrNull;
    if (f == null || !mounted) return;
    final bytes = await f.readAsBytes();
    final type = f.name.toLowerCase().endsWith('.csv') ? 'text/csv' : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    Json? r;
    await _run(() async => r = await _api.upload('/api/treasury/statement', [UploadPage(f.name, bytes, type)], const {}, 'file') as Json);
    if (r == null || !mounted) return;
    setState(() => _filter = 'todo');
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text((r!['known'] as int) > 0 ? tr('{0} lignes ajoutées, {1} déjà connues.', [r!['added'], r!['known']]) : tr('{0} lignes ajoutées.', [r!['added']]))));
  }

  Future<void> _write() async {
    final label = TextEditingController();
    final amount = TextEditingController();
    var out = true;
    String? day = isoDate(DateTime.now());
    final body = await _sheet<Json>(
      tr('Une ligne du relevé'),
      (context, setSheet) => [
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: true, label: Text(tr('Sortie'))),
            ButtonSegment(value: false, label: Text(tr('Entrée'))),
          ],
          selected: {out},
          onSelectionChanged: (v) => setSheet(() => out = v.first),
        ),
        const SizedBox(height: Space.s),
        DateField(label: tr('Date'), value: day, onChanged: (v) => setSheet(() => day = v)),
        const SizedBox(height: Space.s),
        TextField(
          controller: label,
          maxLength: 200,
          decoration: InputDecoration(labelText: tr('Libellé écrit par la banque'), counterText: ''),
        ),
        const SizedBox(height: Space.s),
        MoneyField(controller: amount, label: tr('Montant')),
        const SizedBox(height: Space.m),
        FilledButton(
          onPressed: () {
            final v = parseDt(amount.text) ?? 0;
            if (v > 0 && label.text.trim().isNotEmpty) Navigator.pop(context, {'date': day, 'label': label.text.trim(), 'amount': out ? -v : v});
          },
          child: Text(tr('Ajouter')),
        ),
      ],
    );
    if (body != null) await _run(() => _api.post('/api/treasury/statement', body));
  }

  Future<T?> _sheet<T>(String title, List<Widget> Function(BuildContext, StateSetter) children) => showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => StatefulBuilder(
      builder: (context, setSheet) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: TypeScale.h2),
              const SizedBox(height: Space.s),
              ...children(context, setSheet),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> _fee(int? current, int? measured) async {
    final rate = TextEditingController(text: current == null ? (measured == null ? '' : _pct(measured)) : _pct(current));
    final value = await _sheet<String>(
      tr('Commission sur les cartes'),
      (context, _) => [
        Text(tr('Ce que votre banque garde sur chaque paiement par carte. Elle est écrite dans le contrat du terminal de paiement.'), style: TypeScale.small),
        if (measured != null) Text(tr('D\'après les versements déjà pointés : {0} %', [_pct(measured)]), style: TypeScale.plex(14, weight: FontWeight.w600)),
        const SizedBox(height: Space.s),
        TextField(
          controller: rate,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: tr('Commission'), suffixText: '%'),
        ),
        const SizedBox(height: Space.m),
        FilledButton(onPressed: () => Navigator.pop(context, rate.text), child: Text(tr('Enregistrer'))),
      ],
    );
    if (value == null) return;
    final v = double.tryParse(value.trim().replaceAll(',', '.'));
    await _run(() => _api.put('/api/treasury/card-fee', {'rate': v == null ? null : (v * 100).round()}));
  }

  static String _pct(int rate) => (rate / 100).toStringAsFixed(rate % 10 == 0 ? 1 : 2).replaceAll('.', ',');

  Future<void> _match(Json line, List<String> keys) => _run(() => _api.post('/api/treasury/statement/${line['id']}', {'keys': keys}));

  /// Choix à la main : un ou plusieurs mouvements de Mhasbi dont la somme fait la ligne
  Future<void> _choose(Json line, List<Json> free) async {
    final amount = line['amount'] as int;
    final same = free.where((m) => ((m['amount'] as int) > 0) == (amount > 0)).toList()..sort((a, b) => ((a['amount'] as int) - amount).abs().compareTo(((b['amount'] as int) - amount).abs()));
    final picked = <String>{};
    final keys = await _sheet<List<String>>(tr('{0} · {1}', [trServer(line['label'] as String?), dt(amount, sign: true)]), (context, setSheet) {
      final sum = same.where((m) => picked.contains(m['key'])).fold<int>(0, (s, m) => s + (m['amount'] as int));
      final cards = picked.isNotEmpty && picked.every((k) => k.startsWith('card:'));
      final fee = sum - amount;
      final ok = picked.isNotEmpty && (fee == 0 || (cards && fee > 0 && fee <= sum * 0.05));
      return [
        if (same.isEmpty) Text(tr('Aucun mouvement de Mhasbi à rapprocher : notez cette ligne en dépense, ou rangez-la.')),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final m in same.take(60))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: picked.contains(m['key']),
                  onChanged: (v) => setSheet(() => v == true ? picked.add(m['key'] as String) : picked.remove(m['key'])),
                  title: Text(trServer(m['label'] as String)),
                  subtitle: Text(date(m['date'] as String, weekday: true)),
                  secondary: Text(dt(m['amount'] as int, sign: true), style: TypeScale.plex(14, weight: FontWeight.w600)),
                ),
            ],
          ),
        ),
        const SizedBox(height: Space.s),
        if (picked.isNotEmpty)
          Text(
            fee == 0
                ? tr('Le compte est bon.')
                : (ok ? tr('Commission de la banque : {0}, notée en frais bancaires.', [dt(fee)]) : tr('Choisi : {0}. Écart de {1} avec la banque.', [dt(sum, sign: true), dt(fee.abs())])),
            style: TypeScale.small,
          ),
        const SizedBox(height: Space.s),
        FilledButton(onPressed: ok ? () => Navigator.pop(context, picked.toList()) : null, child: Text(tr('Pointer'))),
      ];
    });
    if (keys != null) await _match(line, keys);
  }

  Future<void> _expense(Json line) async {
    final List<Json> categories;
    try {
      categories = (await _api.get('/api/expense-categories') as List).cast<Json>();
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (!mounted || categories.isEmpty) return;
    var category = (categories.where((c) => c['name'] == 'Frais bancaires').firstOrNull ?? categories.first)['id'] as int;
    final label = TextEditingController(text: line['label'] as String);
    final body = await _sheet<Json>(
      tr('Noter en dépense · {0}', [dt((line['amount'] as int).abs())]),
      (context, setSheet) => [
        DropdownButtonFormField<int>(
          initialValue: category,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('Catégorie')),
          items: [for (final c in categories) DropdownMenuItem(value: c['id'] as int, child: Text(trServer(c['name'] as String)))],
          onChanged: (v) => category = v!,
        ),
        const SizedBox(height: Space.s),
        TextField(
          controller: label,
          maxLength: 160,
          decoration: InputDecoration(labelText: tr('Libellé'), counterText: ''),
        ),
        const SizedBox(height: Space.m),
        FilledButton(onPressed: () => Navigator.pop(context, {'categoryId': category, 'label': label.text.trim()}), child: Text(tr('Enregistrer la dépense'))),
      ],
    );
    if (body != null) await _run(() => _api.post('/api/treasury/statement/${line['id']}', {'expense': body}), done: tr('Dépense notée et ligne pointée.'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async => await SessionScope.api(context).get('/api/treasury/statement') as Json,
        builder: (context, d, reload) {
          final lines = (d['lines'] as List).cast<Json>();
          final missing = (d['missing'] as List).cast<Json>();
          final free = (d['free'] as List).cast<Json>();
          final todo = d['todo'] as int, sure = d['sure'] as int;
          final balance = d['balance'] as Json?;
          final rate = d['cardFeeRate'] as int?, measured = d['measuredFeeRate'] as int?;
          final shown = lines.where((l) => _filter == 'all' || (_filter == 'todo') == (l['state'] == 'todo')).toList();
          return PageBody(
            children: [
              PageHeader(
                title: tr('Relevé bancaire'),
                subtitle: tr('Vérifiez que la banque et Mhasbi disent la même chose'),
                actions: [
                  OutlinedButton.icon(onPressed: _write, icon: const Icon(Symbols.add_rounded, size: 18), label: Text(tr('Une ligne'))),
                  FilledButton.icon(onPressed: _import, icon: const Icon(Symbols.upload_file_rounded, size: 18), label: Text(tr('Importer le relevé'))),
                ],
              ),
              if (lines.isEmpty)
                EmptyState(
                  title: tr('Aucun relevé pour l\'instant'),
                  message: tr('Téléchargez votre relevé depuis le site de votre banque (Excel ou CSV), puis importez-le ici. Mhasbi retrouve les lignes qu\'il connaît déjà.'),
                  action: tr('Importer le relevé'),
                  onAction: _import,
                )
              else ...[
                KpiStrip(
                  items: [
                    Kpi(label: tr('À pointer'), value: '$todo', icon: Symbols.rule_rounded, tone: todo > 0 ? PillTone.warning : PillTone.success, note: tr('sur {0} lignes', [lines.length])),
                    if (balance != null)
                      Kpi(
                        label: tr('Écart avec la banque'),
                        money: balance['gap'] as int,
                        icon: Symbols.balance_rounded,
                        tone: balance['gap'] == 0 ? PillTone.success : PillTone.danger,
                        note: tr('banque {0} · Mhasbi {1}, le {2}', [dt(balance['statement'] as int), dt(balance['mhasbi'] as int), date(balance['date'] as String)]),
                      ),
                    Kpi(
                      label: tr('Commission sur les cartes'),
                      value: rate == null ? tr('À indiquer') : '${_pct(rate)} %',
                      icon: Symbols.credit_card_rounded,
                      note: measured == null ? tr('toucher pour la régler') : tr('constatée : {0} %', [_pct(measured)]),
                      onTap: () => _fee(rate, measured),
                    ),
                  ],
                ),
                if (sure > 0)
                  Notice(
                    tr('{0} ligne(s) retrouvée(s) au millime près. Toucher ici pour les pointer d\'un coup.', [sure]),
                    tone: Tone.ok,
                    icon: Symbols.done_all_rounded,
                    onTap: () => _run(() => _api.post('/api/treasury/statement/match-sure', {})),
                  ),
                TwoPane(
                  main: [
                    Wrap(
                      children: [
                        FilterPill(label: tr('À pointer'), count: todo, selected: _filter == 'todo', onTap: () => setState(() => _filter = 'todo')),
                        FilterPill(label: tr('Pointées'), count: lines.length - todo, selected: _filter == 'done', onTap: () => setState(() => _filter = 'done')),
                        FilterPill(label: tr('Toutes'), count: lines.length, selected: _filter == 'all', onTap: () => setState(() => _filter = 'all')),
                      ],
                    ),
                    const SizedBox(height: Space.s),
                    if (shown.isEmpty) EmptyState(title: tr('Tout est pointé.'), art: EmptyArt.register, compact: true),
                    for (final l in shown.take(_shown))
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.xs),
                        child: _line(l, free),
                      ),
                    if (shown.length > _shown) TextButton(onPressed: () => setState(() => _shown += 60), child: Text(tr('Voir plus de lignes'))),
                  ],
                  side: [
                    SideCard(
                      title: tr('Dans Mhasbi, pas sur le relevé'),
                      icon: Symbols.search_off_rounded,
                      tone: missing.isEmpty ? PillTone.success : PillTone.warning,
                      children: [
                        if (missing.isEmpty)
                          Text(tr('Rien ne manque.'), style: TypeScale.small)
                        else ...[
                          Text(tr('Chèque pas encore encaissé, cartes pas encore versées, ou erreur de saisie.'), style: TypeScale.small),
                          for (final m in missing.take(12)) InfoRow(label: trServer(m['label'] as String), sub: date(m['date'] as String, weekday: true), value: dt(m['amount'] as int, sign: true)),
                          if (missing.length > 12) Text(tr('et {0} autres', [missing.length - 12]), style: TypeScale.small),
                        ],
                      ],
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

  Widget _line(Json l, List<Json> free) {
    final p = Palette.current;
    final amount = l['amount'] as int;
    final state = l['state'] as String;
    final s = l['suggestion'] as Json?;
    final remove = MoreItem(Symbols.delete_rounded, tr('Supprimer la ligne'), () => _run(() => _api.delete('/api/treasury/statement/${l['id']}')));
    final matches = (l['matches'] as List).cast<Json>();
    return Surface(
      padding: const EdgeInsets.all(Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trServer(l['label'] as String),
                      style: TypeScale.plex(15, weight: FontWeight.w600),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(date(l['date'] as String, weekday: true), style: TypeScale.small),
                  ],
                ),
              ),
              Text(
                dt(amount, sign: true),
                style: TypeScale.plex(15, weight: FontWeight.w600).copyWith(color: amount > 0 ? p.successInk : null),
              ),
            ],
          ),
          if (state != 'todo')
            Row(
              children: [
                Expanded(
                  child: state == 'done'
                      ? Text('✓ ${matches.map((m) => trServer(m['label'] as String?)).join(' + ')}', style: TypeScale.small.copyWith(color: p.successInk))
                      : Text(tr('Rangée sans pointage'), style: TypeScale.small),
                ),
                MoreMenu(items: [MoreItem(Symbols.undo_rounded, tr('Remettre à pointer'), () => _match(l, const [])), remove]),
              ],
            ),
          if (state == 'todo') ...[
            if (l['lost'] == true) Text(tr('Le mouvement pointé a été supprimé dans Mhasbi.'), style: TypeScale.small.copyWith(color: p.dangerInk)),
            const SizedBox(height: Space.xs),
            if (s != null)
              Text(
                [
                  tr('Sans doute : {0}', [_moves((s['moves'] as List).cast<Json>())]),
                  if ((s['fee'] as int) > 0) tr('commission {0}', [dt(s['fee'] as int)]),
                ].join(' · '),
                style: TypeScale.small,
              ),
            const SizedBox(height: Space.xs),
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                if (s != null) FilledButton.icon(onPressed: () => _match(l, (s['keys'] as List).cast<String>()), icon: const Icon(Symbols.done_rounded, size: 18), label: Text(tr('Confirmer'))),
                OutlinedButton(onPressed: () => _choose(l, free), child: Text(tr('Choisir'))),
                if (amount < 0 && s == null) OutlinedButton(onPressed: () => _expense(l), child: Text(tr('Noter en dépense'))),
                MoreMenu(
                  items: [
                    if (amount < 0 && s != null) MoreItem(Symbols.payments_rounded, tr('Noter en dépense'), () => _expense(l)),
                    MoreItem(Symbols.archive_rounded, tr('Ranger sans pointer'), () => _run(() => _api.post('/api/treasury/statement/${l['id']}', {'ignored': true}))),
                    remove,
                  ],
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static String _moves(List<Json> m) => m.length == 1
      ? '${trServer(m.first['label'] as String?)} (${date(m.first['date'] as String)})'
      : m.first['date'] == m.last['date']
      ? tr('ventes par carte du {0}', [date(m.first['date'] as String)])
      : tr('ventes par carte du {0} au {1}', [date(m.first['date'] as String), date(m.last['date'] as String)]);
}
