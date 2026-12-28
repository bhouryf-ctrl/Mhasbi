import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/document_widgets.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'service_kit.dart';

/// Établissement qui a déjà sa caisse : le comptage de la journée et le ticket final, côte à côte.
/// On relie les noms inconnus, puis on garde le comptage ou on le corrige d'après le ticket.
class TicketCheckView extends StatefulWidget {
  const TicketCheckView({super.key, required this.closure, required this.articles, required this.onChanged, required this.onEdit, required this.onDelete, required this.onCreate, required this.onAddPhoto, required this.onReadAgain});

  final Closure closure;
  final List<Article> articles;

  /// Réponse du serveur après un geste
  final void Function(Json closure) onChanged;

  /// Corriger ce qui a été lu sur le ticket
  final VoidCallback onEdit;

  /// Enlever le ticket, sans toucher au comptage
  final VoidCallback onDelete;

  /// Crée l'article d'une ligne du ticket
  final Future<Article?> Function(SaleLine line) onCreate;

  /// Photo d'un morceau du ticket qui manquait : tout est relu
  final Future<void> Function() onAddPhoto;
  final Future<void> Function() onReadAgain;

  @override
  State<TicketCheckView> createState() => _TicketCheckViewState();
}

class _TicketCheckViewState extends State<TicketCheckView> {
  bool _busy = false;
  bool _all = false;

  Closure get _c => widget.closure;
  Json get _check => _c.check!;
  String get _path => '/api/closures/${_c.id}';
  List<Json> get _rows => (_check['rows'] as List).cast<Json>();
  int get _counted => _check['countedTotal'] as int;
  int? get _ticket => _check['ticketTotal'] as int?;
  int? get _gap => _check['gap'] as int?;
  bool get _match => _check['match'] == true;
  bool get _detailed => _check['detailed'] == true;
  bool get _pending => !_c.validated;

  Future<void> _run(Future<void> Function() send) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await send();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _keep(String which) => whenDayOpen(context, () async {
    final doubts = _c.doubts;
    final fromTicket = which == 'ticket';
    final unknown = _check['unknown'] as int;
    if (!_match || doubts.isNotEmpty) {
      final ok = await confirmSheet(
        context,
        title: fromTicket ? tr('Corriger le comptage ?') : tr('Garder le comptage ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final d in doubts)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Note(trServer(d.message), mood: Mood.warn),
              ),
            SumList([
              SumRow(tr('Comptage'), dt(_counted)),
              SumRow(tr('Ticket de la caisse'), _ticket == null ? '–' : dt(_ticket)),
              SumRow(tr('Ventes enregistrées'), dt(fromTicket ? _ticket ?? _counted : _counted), total: true),
            ]),
            if (fromTicket && unknown > 0)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Note(
                  unknown == 1
                      ? tr('1 nom inconnu deviendra un nouvel article. S\'il existe déjà, reliez-le d\'abord.')
                      : tr('{0} noms inconnus deviendront de nouveaux articles. S\'ils existent déjà, reliez-les d\'abord.', [unknown]),
                  mood: Mood.warn,
                ),
              ),
          ],
        ),
        ok: fromTicket ? tr('Corriger d\'après le ticket') : tr('Garder le comptage'),
        cancel: tr('Revenir'),
      );
      if (!ok || !mounted) return;
    }
    await _run(() async {
      final done = await SessionScope.api(context).post('$_path/check', {'keep': which, if (doubts.isNotEmpty) 'confirm': true}) as Json;
      if (!mounted) return;
      widget.onChanged(done);
      showDone(context, fromTicket ? tr('Comptage corrigé d\'après le ticket') : tr('Comptage vérifié'));
      await showStockWarnings(context, done['stockWarnings']);
    });
  });

  /// « EXP » du ticket est l'article « Express » : retenu pour les prochains tickets.
  Future<void> _link(Json row, {int? guess}) async {
    final label = (row['labels'] as List).first as String;
    final search = TextEditingController();
    final articles = _likely(row);
    final picked = guess ?? await openSheet<int>(
      context,
      title: tr('« {0} », c\'est quel article ?', [label]),
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final words = search.text.trim().toLowerCase();
          final found = [
            for (final a in articles)
              if (words.isEmpty || a.name.toLowerCase().contains(words)) a,
          ];
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Field(label: tr('Chercher un article'), controller: search, onChanged: (_) => set(() {})),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .42),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: found.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) => Line(title: found[i].name, value: dt(found[i].salePrice), arrow: false, onTap: () => Navigator.pop(c, found[i].id)),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(onPressed: () => Navigator.pop(c, -1), icon: const Icon(Symbols.add_rounded, size: 20), label: Text(tr('Nouvel article'))),
            ],
          );
        },
      ),
    );
    Future<void>.delayed(const Duration(seconds: 1), search.dispose);
    if (picked == null || !mounted) return;
    var id = picked;
    if (picked == -1) {
      final t = row['ticket'] as Json;
      final created = await widget.onCreate(SaleLine(label: label, quantity: t['quantity'] as int, amount: t['amount'] as int?));
      if (created == null || !mounted) return;
      id = created.id;
    }
    await _run(() async {
      final json = await SessionScope.api(context).post('$_path/link', {'label': label, 'articleId': id}) as Json;
      if (mounted) widget.onChanged(json);
    });
  }

  /// Les articles les plus probables en tête : même début de nom, même prix, compté mais absent du ticket.
  List<Article> _likely(Json row) => [for (final (a, _) in _scored(row)) a];

  /// Presque sûr : même début de nom et un autre indice, sans concurrent. Proposé en un geste, jamais relié tout seul.
  Article? _guess(Json row) {
    final all = _scored(row);
    if (all.isEmpty || all.first.$2 < 5 || (all.length > 1 && all[1].$2 == all.first.$2)) return null;
    return all.first.$1;
  }

  List<(Article, int)> _scored(Json row) {
    final label = (row['name'] as String).toLowerCase();
    final t = row['ticket'] as Json;
    final amount = t['amount'] as int?;
    final n = t['quantity'] as int;
    final alone = {
      for (final r in _rows)
        if (r['state'] == 'onlyCount') r['articleId'],
    };
    int score(Article a) =>
        (label.length >= 3 && a.name.length >= 3 && a.name.toLowerCase().startsWith(label.substring(0, 3)) ? 4 : 0) +
        (alone.contains(a.id) ? 2 : 0) +
        (amount != null && n > 0 && a.salePrice > 0 && amount == a.salePrice * n ? 1 : 0);
    final all = [for (final a in widget.articles) (a, score(a))]..sort((x, y) => y.$2 != x.$2 ? y.$2.compareTo(x.$2) : x.$1.name.toLowerCase().compareTo(y.$1.name.toLowerCase()));
    return all;
  }

  /// Somme des lignes lues ; null dès qu'un montant n'est pas imprimé.
  int? get _linesSum => _c.lines.any((l) => l.amount == null) ? null : _c.lines.fold<int>(0, (a, l) => a + l.amount!);

  /// Lignes du ticket lues sans certitude.
  Set<String> get _unsure => {
    for (final i in _c.issues)
      if (i.line case final n? when n < _c.lines.length && !i.field.endsWith('.article')) _c.lines[n].label,
  };

  static String _signed(int n) => ltr('${n > 0 ? '+' : '−'}${n.abs()}');

  String _side(Object? side) => side == null ? '0' : '${(side as Json)['quantity']}';

  Widget _row(Json r) {
    final counted = r['counted'] as Json?;
    final ticket = r['ticket'] as Json?;
    final state = r['state'] as String;
    final diff = ((ticket?['quantity'] as int?) ?? 0) - ((counted?['quantity'] as int?) ?? 0);
    final labels = (r['labels'] as List).cast<String>().where((l) => l.toLowerCase() != (r['name'] as String).toLowerCase()).join(', ');
    final unsure = _pending && (r['labels'] as List).any(_unsure.contains);
    if (state == 'unknown') {
      final guess = _pending ? _guess(r) : null;
      final line = Line(
        title: r['name'] as String,
        sub: [
          [
            tr('Ticket : {0}', [_side(ticket)]),
            if (ticket?['amount'] != null) dt(ticket!['amount'] as int),
          ].join(' · '),
          if (unsure) tr('Lecture incertaine'),
        ].join('\n'),
        trailing: _pending ? OutlinedButton(onPressed: _busy ? null : () => _link(r), child: Text(tr('Relier'))) : Tag(tr('Nom inconnu'), mood: Mood.warn),
      );
      if (guess == null) return line;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line,
          QuietButton(icon: Symbols.check_rounded, label: tr('Oui, c\'est {0}', [guess.name]), onTap: _busy ? null : () => _link(r, guess: guess.id)),
        ],
      );
    }
    final money = state == 'amount';
    return Line(
      title: r['name'] as String,
      sub: [
        money ? tr('Compté {0} · Ticket {1}', [dt(counted!['amount'] as int?), dt(ticket!['amount'] as int?)]) : tr('Compté {0} · Ticket {1}', [_side(counted), _side(ticket)]),
        if (labels.isNotEmpty) tr('« {0} » sur le ticket', [labels]),
        if (unsure) tr('Lecture incertaine'),
      ].join('\n'),
      trailing: state == 'same'
          ? Icon(Symbols.check_rounded, size: 22, color: Palette.current.success, semanticLabel: tr('Pareil'))
          : Tag(money ? tr('Prix différent') : _signed(diff), mood: Mood.warn),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final different = [
      for (final r in _rows)
        if (r['state'] != 'same') r,
    ];
    final same = [
      for (final r in _rows)
        if (r['state'] == 'same') r,
    ];
    final services = (_check['services'] as List).cast<Json>();
    final gap = _gap;
    final sum = _linesSum;
    // Le doute qu'une photo de plus peut lever : un morceau manquant d'abord, sinon une somme trop petite
    final photo = _c.pageCount == 0
        ? null
        : _c.doubts.where((d) => d.field == 'photoGap').firstOrNull ??
              (sum != null && _c.totalCollected != null && sum < _c.totalCollected! ? _c.doubts.where((d) => d.field == 'totalCollected').firstOrNull : null);
    final kept = _check['kept'] as String?;
    final Widget verdict = !_pending
        ? Note(
            [
              kept == 'ticket' ? tr('Comptage corrigé d\'après le ticket') : tr('Comptage vérifié'),
              if (_check['keptBy'] != null) tr('par {0}', [_check['keptBy']]),
            ].join(' '),
            mood: Mood.ok,
          )
        : _match
        ? Note(tr('Le comptage et le ticket sont d\'accord.'), mood: Mood.ok)
        : _ticket == null
        ? Note(tr('Le total du ticket n\'a pas été lu. Écrivez-le.'), mood: Mood.warn, action: tr('Écrire le total'), onAction: widget.onEdit)
        : Note(
            gap == 0 || gap == null
                ? tr('Le total est juste, mais des articles sont différents.')
                : gap > 0
                ? tr('Le ticket a {0} de plus que le comptage.', [dt(gap)])
                : tr('Le ticket a {0} de moins que le comptage.', [dt(-gap)]),
            mood: Mood.warn,
          );
    return BandPage(
      title: tr('Comptage et ticket'),
      sub: _c.businessDate == null ? null : date(_c.businessDate, long: true, weekday: true),
      actions: [
        if (_pending) BandAction(icon: Symbols.edit_rounded, label: tr('Corriger la lecture'), onTap: widget.onEdit),
        BandAction(icon: Symbols.delete_rounded, label: tr('Enlever le ticket'), onTap: widget.onDelete),
        if (!_pending)
          BandAction(
            icon: Symbols.lock_open_rounded,
            label: tr('Refaire la vérification'),
            onTap: () => _run(() async {
              final json = await SessionScope.api(context).post('$_path/reopen') as Json;
              if (mounted) widget.onChanged(json);
            }),
          ),
      ],
      bar: !_pending
          ? null
          : _match || !_detailed
          ? FilledButton.icon(
              onPressed: _busy || _ticket == null ? null : () => _keep('count'),
              icon: const Icon(Symbols.check_rounded, size: 20),
              label: Text(_match ? tr('Confirmer') : tr('Garder le comptage')),
            )
          : Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _keep('count'),
                    child: Text(tr('Garder le comptage'), textAlign: TextAlign.center),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: _busy ? null : () => _keep('ticket'),
                    child: Text(tr('Suivre le ticket'), textAlign: TextAlign.center),
                  ),
                ),
              ],
            ),
      children: [
        if (_pending) ReadingFailedBox(error: _c.readingError, onRetry: widget.onReadAgain),
        verdict,
        if (_pending)
          for (final d in _c.doubts)
            Note(
              trServer(d.message),
              mood: Mood.warn,
              action: d == photo ? tr('Ajouter une photo') : null,
              onAction: d == photo ? () => _run(widget.onAddPhoto) : null,
            ),
        Panel(
          children: [
            SumList([
              for (final s in services) SumRow(salesOf(s['label'] as String), dt(s['total'] as int)),
              if (services.length > 1) SumRow(tr('Comptage'), dt(_counted)),
              SumRow(tr('Ticket de la caisse'), _ticket == null ? '–' : dt(_ticket)),
              SumRow(
                tr('Écart'),
                gap == null ? '–' : (gap == 0 ? dt(0) : ltr('${gap > 0 ? '+' : '−'}${dt(gap.abs())}')),
                total: true,
                color: gap == null || gap == 0 ? null : p.warningInk,
              ),
            ]),
          ],
        ),
        if (_detailed && _c.lines.length > 1 && sum != null && _c.totalCollected != null && (sum - _c.totalCollected!).abs() <= 10)
          Note(tr('{0} lignes lues. Leur somme est égale au total du ticket.', [_c.lines.length]), mood: Mood.ok),
        if (!_detailed)
          Note(tr('Ce ticket donne seulement le total. Pour un détail, corrigez le comptage puis revenez ici.'))
        else if (different.isNotEmpty)
          Panel(
            title: different.length == 1 ? tr('1 article différent') : tr('{0} articles différents', [different.length]),
            children: [
              Lines(children: [for (final r in different) _row(r)]),
            ],
          ),
        if (same.isNotEmpty)
          Panel(
            title: same.length == 1 ? tr('1 article pareil') : tr('{0} articles pareils', [same.length]),
            trailing: QuietButton(label: _all ? tr('Cacher') : tr('Voir'), onTap: () => setState(() => _all = !_all)),
            children: [
              if (_all) Lines(children: [for (final r in same) _row(r)]),
            ],
          ),
        if (_c.pageCount > 0)
          Panel(
            title: tr('Photos'),
            children: [
              isWide(context)
                  ? SizedBox(
                      height: 420,
                      child: Row(
                        children: [
                          for (var i = 1; i <= _c.pageCount; i++)
                            Expanded(
                              child: InteractiveViewer(
                                child: PageImage(path: '$_path/pages/$i', fit: BoxFit.contain),
                              ),
                            ),
                        ],
                      ),
                    )
                  : PagesStrip(basePath: _path, count: _c.pageCount),
            ],
          ),
      ],
    );
  }
}
