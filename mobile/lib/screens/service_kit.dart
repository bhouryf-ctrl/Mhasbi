/// Ce que partagent les écrans du service du jour : étapes du soir, écart du tiroir, boutons moins et plus, journée clôturée.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/article_image.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'stock_screen.dart' show ProductThumb;

// ---------------------------------------------------------------------------------------------
// Mots
// ---------------------------------------------------------------------------------------------

/// « Ventes du matin » quand le service porte un nom courant, « Ventes : Terrasse » sinon.
String salesOf(String service) => switch (service.trim().toLowerCase()) {
  'matin' => tr('Ventes du matin'),
  'midi' => tr('Ventes du midi'),
  'après-midi' => tr('Ventes de l\'après-midi'),
  'soir' => tr('Ventes du soir'),
  'nuit' => tr('Ventes de la nuit'),
  'journée' => tr('Ventes de la journée'),
  _ => tr('Ventes : {0}', [trServer(service)]),
};

String countSalesOf(String service) => switch (service.trim().toLowerCase()) {
  'matin' => tr('Compter le matin'),
  'soir' => tr('Compter le soir'),
  _ => tr('Compter : {0}', [trServer(service)]),
};

/// Le même geste, en entier, sur le grand bouton du salarié.
String countNow(String service) => switch (service.trim().toLowerCase()) {
  'matin' => tr('Compter les ventes du matin'),
  'soir' => tr('Compter les ventes du soir'),
  _ => tr('Compter les ventes : {0}', [trServer(service)]),
};

String savedOf(String service) => switch (service.trim().toLowerCase()) {
  'matin' => tr('Matin enregistré'),
  'soir' => tr('Soir enregistré'),
  _ => tr('Enregistré : {0}', [trServer(service)]),
};

String correctionOf(String service) => switch (service.trim().toLowerCase()) {
  'matin' => tr('Correction du matin'),
  'soir' => tr('Correction du soir'),
  _ => tr('Correction : {0}', [trServer(service)]),
};

String articles(num n) => n == 1 ? tr('1 article') : tr('{0} articles', [decimal(n)]);

String broken(int n) => n > 1 ? tr('{0} cassés', [n]) : tr('{0} cassé', [n]);

String noted(int n) => n > 1 ? tr('{0} produits notés', [n]) : tr('1 produit noté');

String gapText(int gap) => gap == 0 ? tr('Caisse juste') : (gap < 0 ? tr('Il manque {0}', [dt(-gap)]) : tr('{0} en trop', [dt(gap)]));

Color gapColor(int gap) => gap == 0 ? Palette.current.successInk : (gap < 0 ? Palette.current.dangerInk : Palette.current.warningInk);

/// Heure « 21:04 » d'une date du serveur.
String clock(String? iso) {
  final d = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
  return d == null ? '' : ltr('${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}');
}

/// « 12 min » ou « 1 h 05 ».
String waited(int minutes) => minutes < 60 ? tr('{0} min', [minutes]) : tr('{0} h {1}', [minutes ~/ 60, (minutes % 60).toString().padLeft(2, '0')]);

/// Pourquoi un montant est refusé ; null s'il est vide ou juste.
String? moneyError(String text) {
  if (text.trim().isEmpty) return null;
  if (RegExp(r'^\s*[-−]').hasMatch(text)) return tr('Le montant ne peut pas être négatif');
  return parseDt(text) == null ? tr('Écrivez un montant, par exemple 391,300') : null;
}

/// Pourquoi un nombre entier est refusé.
String? wholeError(String text) {
  final t = text.trim();
  if (t.isEmpty || RegExp(r'^\d+$').hasMatch(t)) return null;
  if (RegExp(r'^[-−]').hasMatch(t)) return tr('Pas de quantité négative');
  return RegExp(r'[.,]').hasMatch(t) ? tr('Nombre entier seulement') : tr('Écrivez un nombre');
}

// ---------------------------------------------------------------------------------------------
// Étapes du soir : la même liste pour l'accueil et la clôture
// ---------------------------------------------------------------------------------------------

enum StepKind { sales, leftovers, drawer }

class DayStep {
  const DayStep({
    required this.id,
    required this.kind,
    required this.title,
    required this.sub,
    required this.done,
    required this.go,
    this.started = false,
    this.service,
    this.data,
    this.gap,
    this.pending = false,
  });

  final String id;
  final StepKind kind;
  final String title;
  final String sub;
  final bool done;

  /// Une saisie attend sur l'appareil
  final bool started;

  /// Où se fait l'étape : count, till, orders, photo, handover, cash
  final String go;
  final String? service;

  /// Vente du service, ou calcul du tiroir
  final Json? data;
  final int? gap;

  /// Enregistré sur l'appareil, envoyé au retour du réseau
  final bool pending;

  String get action => started ? tr('Reprendre') : (kind == StepKind.leftovers ? tr('Noter') : (go == 'till' || go == 'orders' ? tr('Ouvrir') : tr('Compter')));
}

/// Lit la réponse de /api/day/finish.
class DayView {
  DayView(this.json, {this.drafts = const {}});

  final Json json;

  /// Articles déjà comptés sur l'appareil, pas encore enregistrés : service, ou « handover »
  final Map<String, int> drafts;

  Json get closing => json['closing'] as Json? ?? const {};
  bool get closed => closing['closed'] == true;
  String get closedAt => clock(closing['at'] as String?);
  int? get kept => closing['kept'] as int?;
  List<Json> get services => (json['services'] as List? ?? const []).cast<Json>();
  List<Json> get drawers => (json['drawers'] as List? ?? const []).cast<Json>();
  List<Json> get handovers => (json['handovers'] as List? ?? const []).cast<Json>();
  Json? step(String key) => (json['steps'] as List).cast<Json>().where((s) => s['key'] == key).firstOrNull;
  Json get salesStep => (json['steps'] as List).cast<Json>().first;

  /// Services des ventes : attendus ou déjà enregistrés.
  List<Json> get salesServices {
    final step = salesStep;
    final missing = (step['missing'] as List? ?? const []).cast<String>();
    final any = services.any((s) => s['done'] == true);
    return [
      for (final s in services)
        if (s['done'] == true || (step['key'] == 'count' && (missing.contains(s['label']) || (!any && s['planned'] == true)))) s,
    ];
  }

  int get sales => services.fold(0, (a, s) => a + (s['total'] as int? ?? 0));
  int get items => services.fold(0, (a, s) => a + (s['items'] as num? ?? 0).round());
  int? get gap => drawers.isEmpty || drawers.any((d) => d['gap'] == null) ? null : drawers.fold<int>(0, (a, d) => a + (d['gap'] as int));
  int? get counted => drawers.isEmpty || drawers.any((d) => d['counted'] == null) ? null : drawers.fold<int>(0, (a, d) => a + (d['counted'] as int));
  int? get expected => drawers.isEmpty ? null : drawers.fold<int>(0, (a, d) => a + (d['expected'] as int));

  static String serviceTitle(Json s) => switch (s['kind']) {
    'till' => tr('Ventes à la caisse'),
    'tables' => tr('Commandes des tables'),
    'ticket' when int.tryParse('${s['label']}') != null => tr('Ticket de la caisse {0}', [s['label']]),
    _ => salesOf(s['label'] as String),
  };

  String serviceSub(Json s) {
    if (s['done'] == true) {
      return [
        if (s['total'] != null) dt(s['total'] as int),
        articles(s['items'] as num? ?? 0),
        if (s['status'] == 'to_verify') tr('à vérifier'),
        if (s['status'] == 'reading') tr('lecture en cours'),
      ].join(' · ');
    }
    final n = drafts[s['label']] ?? 0;
    return n > 0 ? tr('{0} en cours', [articles(n)]) : (closed ? tr('Pas compté') : tr('À compter'));
  }

  late final List<DayStep> steps = _steps();

  List<DayStep> _steps() {
    final sales = salesStep;
    final rows = salesServices;
    final out = <DayStep>[
      for (final s in rows)
        DayStep(
          id: 'sales:${s['label']}',
          kind: StepKind.sales,
          title: serviceTitle(s),
          sub: serviceSub(s),
          done: s['done'] == true,
          started: (drafts[s['label']] ?? 0) > 0,
          service: s['label'] as String,
          data: s,
          pending: s['pend'] == true,
          go: switch (s['kind']) {
            'till' => 'till',
            'tables' => 'orders',
            'ticket' => 'photo',
            _ => 'count',
          },
        ),
      if (rows.isEmpty)
        DayStep(
          id: 'sales:',
          kind: StepKind.sales,
          title: trServer(sales['title'] as String),
          sub: closed ? tr('Aucune vente') : tr('Aucune vente pour l\'instant'),
          done: false,
          go: sales['key'] as String,
        ),
    ];
    final left = step('handover');
    if (left != null) {
      final last = handovers.where((h) => h['counted'] == true).lastOrNull ?? handovers.lastOrNull;
      final lines = (last?['rows'] as List? ?? const []).cast<Json>();
      final n = lines.where((r) => r['remaining'] != null).length;
      final b = lines.where((r) => (r['broken'] as int) > 0).length;
      final missing = (left['missing'] as List? ?? const []).cast<String>();
      final started = (drafts['handover'] ?? 0) > 0;
      out.add(
        DayStep(
          id: 'left',
          kind: StepKind.leftovers,
          title: tr('Restants et casse'),
          done: left['done'] == true,
          started: started && left['done'] != true,
          go: 'handover',
          pending: left['pend'] == true,
          sub: left['done'] == true
              ? [if (n > 0) noted(n), if (b > 0) broken(b)].join(' · ')
              : started
              ? tr('Restants commencés')
              : last != null && last['counted'] != true
              ? '${broken(b)} · ${tr('restants à noter')}'
              : missing.isNotEmpty && last != null
              ? tr('Reste à noter : {0}', [missing.map(trServer).join(', ')])
              : (closed ? tr('Pas noté') : tr('À noter')),
        ),
      );
    }
    final cash = step('cash')!;
    if (drawers.isEmpty) {
      out.add(
        DayStep(
          id: 'drawer',
          kind: StepKind.drawer,
          title: tr('Tiroir'),
          go: 'cash',
          done: cash['done'] == true,
          sub: cash['done'] == true ? tr('Tiroir compté') : (closed ? tr('Pas compté') : tr('À compter')),
        ),
      );
    }
    final waiting = rows.any((s) => s['done'] != true);
    for (final d in drawers) {
      final gap = d['gap'] as int?;
      final done = d['counted'] != null;
      out.add(
        DayStep(
          id: drawers.length == 1 ? 'drawer' : 'drawer:${d['closureId']}',
          kind: StepKind.drawer,
          title: drawers.length == 1
              ? tr('Tiroir')
              : tr('Tiroir : {0}', [
                  int.tryParse('${d['label']}') == null ? trServer(d['label'] as String) : tr('caisse {0}', [d['label']]),
                ]),
          go: 'cash',
          done: done,
          data: d,
          gap: gap,
          pending: d['pend'] == true,
          sub: !done ? (closed ? tr('Pas compté') : tr('À compter')) : [if (gap != null) gapText(gap) else tr('Tiroir compté'), if (waiting) tr('provisoire')].join(' · '),
        ),
      );
    }
    return out;
  }

  List<DayStep> get missing => [
    for (final s in steps)
      if (!s.done) s,
  ];
  DayStep? get next => closed ? null : missing.firstOrNull;
}

/// Saisies gardées sur l'appareil, par service : elles attendent « Enregistrer ».
abstract final class ServiceDrafts {
  static String countKey(String email) => 'count-draft:$email';
  static String leftoversKey(String email) => 'handover-draft:$email';

  /// Comptages commencés aujourd'hui : service → article → quantité.
  static Future<Map<String, Map<int, int>>> counts(Api api, String email, String day) async {
    final d = await _read(api, countKey(email));
    if (d == null || d['day'] != day) return {};
    final all = d['services'] as Json? ?? (d['service'] == null ? const {} : {d['service'] as String: d['counts']});
    return {
      for (final e in all.entries)
        e.key: {
          for (final q in (e.value as Json).entries)
            if ((q.value as int) > 0) int.parse(q.key): q.value as int,
        },
    };
  }

  /// Restants commencés aujourd'hui : service → { rest: produit → texte, broken: produit → nombre }.
  static Future<Json> leftovers(Api api, String email, String day) async {
    final d = await _read(api, leftoversKey(email));
    return d == null || d['day'] != day ? {} : d['services'] as Json;
  }

  static Future<Json?> _read(Api api, String key) async {
    final raw = await api.storage.read(key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Json;
    } catch (_) {
      return null;
    }
  }
}

/// La journée en cours, avec ce qui attend encore sur l'appareil (saisies commencées, envois hors connexion).
Future<DayView> loadDay(BuildContext context) async {
  final api = SessionScope.api(context);
  final email = SessionScope.of(context).me?.email ?? '';
  final json = _copy(await api.get('/api/day/finish') as Json);
  _applyPending(json, api);
  final day = json['date'] as String;
  final counts = await ServiceDrafts.counts(api, email, day);
  final left = await ServiceDrafts.leftovers(api, email, day);
  return DayView(json, drafts: {for (final e in counts.entries) e.key: e.value.values.fold(0, (a, b) => a + b), if (left.isNotEmpty) 'handover': 1});
}

Json _copy(Json j) => jsonDecode(jsonEncode(j)) as Json;

/// Ce qui a été fait hors connexion se voit déjà comme fait, « à envoyer ».
void _applyPending(Json day, Api api) {
  final steps = (day['steps'] as List).cast<Json>();
  for (final p in api.status.pending) {
    final body = p.body is Map ? (p.body as Map).cast<String, dynamic>() : const <String, dynamic>{};
    if ((body['date'] ?? body['businessDate'] ?? day['date']) != day['date']) continue;
    if (p.path == '/api/day/close') {
      day['closing'] = {'closed': true, 'at': DateTime.now().toIso8601String(), 'pend': true, 'taken': body['taken'], 'kept': body['kept']};
    } else if (p.path == '/api/closures/count') {
      for (final s in (day['services'] as List? ?? const []).cast<Json>()) {
        if (s['label'] == body['register']) {
          s.addAll({'done': true, 'kind': 'count', 'pend': true, 'total': body['clientTotal'], 'items': (body['lines'] as List).fold<int>(0, (a, l) => a + (l['quantity'] as int))});
          (steps.first['missing'] as List?)?.remove(s['label']);
        }
      }
    } else if (p.path == '/api/handover') {
      for (final s in steps.where((s) => s['key'] == 'handover')) {
        s.addAll({'pend': true, 'done': (body['counts'] as List).any((c) => c['remaining'] != null)});
      }
    } else {
      final id = RegExp(r'^/api/closures/(\d+)/cash-count$').firstMatch(p.path)?.group(1);
      for (final d in (day['drawers'] as List? ?? const []).cast<Json>()) {
        if ('${d['closureId']}' == id && body['countedCash'] != null) d.addAll({'counted': body['countedCash'], 'gap': (body['countedCash'] as int) - (d['expected'] as int), 'pend': true});
      }
    }
  }
}

/// Rond d'une étape : coché, à faire maintenant, ou à faire plus tard.
class StepDot extends StatelessWidget {
  const StepDot({super.key, required this.done, this.next = false});

  final bool done;
  final bool next;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Semantics(
      label: done ? tr('Fait') : (next ? tr('À faire maintenant') : tr('À faire')),
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: done ? p.success : p.surface,
          border: Border.all(color: done ? p.success : (next ? p.primary : p.borderStrong), width: 2),
        ),
        child: done
            ? const Icon(Symbols.check_rounded, size: 18, color: Colors.white)
            : next
            ? Center(
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: p.primary),
                ),
              )
            : null,
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Journée clôturée
// ---------------------------------------------------------------------------------------------

/// Exécute [then] tout de suite si la journée est ouverte ; sinon demande de la rouvrir (gérant ou propriétaire).
/// Hors connexion, la question ne se pose pas : le serveur tranchera à l'envoi.
Future<void> whenDayOpen(BuildContext context, Future<void> Function() then) async {
  final api = SessionScope.api(context);
  final employee = SessionScope.of(context).me?.isEmployee ?? false;
  bool closed;
  try {
    closed = ((await api.get('/api/day/closing')) as Json)['closed'] == true && api.status.online;
  } catch (_) {
    closed = false;
  }
  if (!context.mounted) return;
  if (!closed || await reopenDay(context, employee: employee)) await then();
}

/// Demande puis rouvre la journée. true : elle est ouverte.
Future<bool> reopenDay(BuildContext context, {bool employee = false}) async {
  if (employee) {
    await openSheet<void>(
      context,
      title: tr('Journée clôturée'),
      builder: (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Seul le gérant ou le propriétaire peut la rouvrir.'), style: Txt.body),
          const SizedBox(height: 14),
          OutlinedButton(onPressed: () => Navigator.pop(c), child: Text(tr('Fermer'))),
        ],
      ),
    );
    return false;
  }
  final ok = await confirmSheet(context, title: tr('La journée est clôturée. Rouvrir la journée ?'), text: tr('Il faudra recompter le tiroir et clôturer de nouveau.'), ok: tr('Rouvrir'));
  if (!ok || !context.mounted) return false;
  try {
    await SessionScope.api(context).post('/api/day/reopen');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

// ---------------------------------------------------------------------------------------------
// Petites pièces
// ---------------------------------------------------------------------------------------------

/// Moins, la quantité, plus. [name] sert aux lecteurs d'écran.
class Stepper3 extends StatelessWidget {
  const Stepper3({super.key, required this.name, required this.value, required this.onChanged, this.min = 0});

  final String name;
  final int value;
  final int min;

  /// Reçoit −1 ou +1
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    Widget button(int by, IconData icon, String label) => SizedBox(
      width: 44,
      height: 44,
      child: IconButton.outlined(
        tooltip: '$name, $label',
        style: IconButton.styleFrom(
          foregroundColor: p.isDark ? p.ink : p.primary,
          side: BorderSide(color: p.borderStrong),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: EdgeInsets.zero,
        ),
        onPressed: by < 0 && value <= min ? null : () => onChanged(by),
        icon: Icon(icon, size: 22),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(-1, Symbols.remove_rounded, tr('enlever 1')),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 40),
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: Txt.h2.copyWith(fontWeight: value > 0 ? FontWeight.w700 : FontWeight.w500, color: value > 0 ? null : p.inkSecondary),
          ),
        ),
        button(1, Symbols.add_rounded, tr('ajouter 1')),
      ],
    );
  }
}

/// Lignes d'un calcul : libellé gris, montant à droite, trait fin entre elles ; la ligne [total] est soulignée et grasse.
class SumRow {
  const SumRow(this.label, this.value, {this.total = false, this.color, this.widget});

  final String label;
  final String value;
  final bool total;
  final Color? color;

  /// À la place du montant (bouton pour le changer)
  final Widget? widget;
}

class SumList extends StatelessWidget {
  const SumList(this.rows, {super.key, this.line});

  final List<SumRow> rows;

  /// Couleur des filets sur un bloc de couleur.
  final Color? line;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, r) in rows.indexed)
          Container(
            constraints: const BoxConstraints(minHeight: 40),
            decoration: i == 0
                ? null
                : BoxDecoration(
                    border: Border(top: BorderSide(color: r.total ? p.ink : line ?? p.border)),
                  ),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      r.label,
                      style: r.total ? Txt.strong.copyWith(fontWeight: FontWeight.w700) : Txt.body.copyWith(color: p.inkSecondary),
                    ),
                  ),
                ),
                const SizedBox(width: Space.m),
                r.widget ??
                    Text(
                      r.value,
                      textAlign: TextAlign.end,
                      style: Txt.body.copyWith(fontWeight: r.total ? FontWeight.w700 : FontWeight.w500, color: r.color),
                    ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Bouton de texte discret avec son icône (« Autre », « Ajouter une dépense »).
class QuietButton extends StatelessWidget {
  const QuietButton({super.key, required this.label, required this.onTap, this.icon});

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 10), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 5)],
        Flexible(child: Text(label)),
      ],
    ),
  );
}

/// Erreur d'un écran entier, avec « Réessayer ».
class FailNote extends StatelessWidget {
  const FailNote(this.text, {super.key, required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Note(text, mood: Mood.bad, action: tr('Réessayer'), onAction: onRetry);
}

/// Cette page n'est pas pour ce compte.
class ManagersOnly extends StatelessWidget {
  const ManagersOnly({super.key});

  @override
  Widget build(BuildContext context) => Blank(
    icon: Symbols.lock_rounded,
    title: tr('Réservé au gérant'),
    action: Navigator.canPop(context) ? OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('Revenir à mon service'))) : null,
  );
}

/// Coche devant un service déjà enregistré, dans le choix Matin / Soir.
String checked(String label, bool done) => done ? '✓ $label' : label;

String _fold(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[àâä]'), 'a')
    .replaceAll(RegExp('[éèêë]'), 'e')
    .replaceAll(RegExp('[îï]'), 'i')
    .replaceAll(RegExp('[ôö]'), 'o')
    .replaceAll(RegExp('[ùûü]'), 'u')
    .replaceAll('ç', 'c');

/// Ce qui est affiché de la carte : une recherche, ou une catégorie.
class MenuFilter {
  String? category;
  bool searching = false;
  final search = TextEditingController();

  static String categoryOf(Json a) => a['category'] as String? ?? tr('Autres');

  static List<String> categories(List<Json> articles) => {for (final a in articles) categoryOf(a)}.toList();

  List<Json> pick(List<Json> articles) {
    final q = _fold(search.text.trim());
    if (q.isNotEmpty) return articles.where((a) => _fold(a['name'] as String).contains(q)).toList();
    return category == null ? articles : articles.where((a) => categoryOf(a) == category).toList();
  }

  void reset() {
    searching = false;
    search.clear();
  }

  void dispose() => search.dispose();
}

/// Loupe et catégories sur une ligne ; la loupe ouvre le champ de recherche.
class MenuFinder extends StatelessWidget {
  const MenuFinder({super.key, required this.filter, required this.articles, required this.onChanged});

  final MenuFilter filter;
  final List<Json> articles;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    if (filter.searching) {
      return SizedBox(
        height: 50,
        child: TextField(
          controller: filter.search,
          autofocus: true,
          onChanged: (_) => onChanged(),
          decoration: InputDecoration(
            hintText: tr('Chercher'),
            prefixIcon: const Icon(Symbols.search_rounded, size: 22),
            suffixIcon: IconButton(
              tooltip: tr('Fermer la recherche'),
              icon: const Icon(Symbols.close_rounded, size: 22),
              onPressed: () {
                filter.reset();
                onChanged();
              },
            ),
          ),
        ),
      );
    }
    return Row(
      children: [
        IconButton.outlined(
          tooltip: tr('Chercher un article'),
          style: IconButton.styleFrom(
            minimumSize: const Size(44, 44),
            backgroundColor: p.surface,
            side: BorderSide(color: p.borderStrong),
          ),
          onPressed: () {
            filter.searching = true;
            onChanged();
          },
          icon: const Icon(Symbols.search_rounded, size: 22),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Choices<String?>(
            scroll: true,
            options: [(null, tr('Tout')), for (final c in MenuFilter.categories(articles)) (c, trServer(c))],
            value: filter.category,
            onPick: (c) {
              filter.category = c;
              onChanged();
            },
          ),
        ),
      ],
    );
  }
}

/// Cases de même taille : [phone] par ligne sous 600 px, puis autant que la largeur le permet.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.count, required this.builder, required this.height, required this.minWidth, this.phone = 2, this.gap = 8});

  final int count;
  final IndexedWidgetBuilder builder;
  final double height;
  final double minWidth;
  final int phone;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (count == 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text(tr('Aucun article trouvé'), style: Txt.muted),
      );
    }
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, box) {
        final n = MediaQuery.sizeOf(context).width < 600 ? phone : ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(1, 20);
        return Column(
          children: [
            for (var i = 0; i < count; i += n)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
                child: SizedBox(
                  height: height * (scale > 1 ? 1 + (scale - 1) * .7 : 1),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var k = i; k < i + n; k++) ...[if (k > i) SizedBox(width: gap), Expanded(child: k < count ? builder(context, k) : const SizedBox.shrink())],
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Pastille du nombre, posée sur la photo.
class CountBadge extends StatelessWidget {
  const CountBadge(this.value, {super.key});

  final int value;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 28),
    height: 28,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Palette.current.hero,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.white, width: 2),
    ),
    child: Text(
      '$value',
      textScaler: TextScaler.noScaling,
      style: Txt.strong.copyWith(color: Colors.white, fontSize: 15, height: 1, fontWeight: FontWeight.w700),
    ),
  );
}

/// Un article à toucher (+1) : photo carrée, nom, prix, nombre.
class CountTile extends StatelessWidget {
  const CountTile({super.key, required this.article, required this.count, required this.onTap, this.last = false, this.showPrice = true});

  final Json article;
  final int count;
  final bool last;
  final bool showPrice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final narrow = MediaQuery.sizeOf(context).width < 360;
    final side = narrow ? 40.0 : 52.0;
    final name = article['name'] as String;
    return Semantics(
      button: true,
      label: tr('{0}, ajouter 1, {1}', [name, count]),
      excludeSemantics: true,
      child: Material(
        color: last ? p.primarySoft : p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.card),
          side: BorderSide(color: count > 0 ? p.primary : p.border, width: count > 0 ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.all(narrow ? 6 : 8),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: side,
                          height: side,
                          child: ArticleImage(articleId: article['id'] as int, name: name, category: article['category'] as String?, hasPhoto: article['hasPhoto'] == true, iconSize: 26),
                        ),
                      ),
                      SizedBox(width: narrow ? 7 : 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Flexible(
                              child: Text(
                                name,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: Txt.strong.copyWith(fontSize: narrow ? 14 : 15, height: 1.2),
                              ),
                            ),
                            if (showPrice) Text(dt(article['salePrice'] as int), style: Txt.muted),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (count > 0) PositionedDirectional(top: 4, start: 4, child: CountBadge(count)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ligne d'un article compté ou au ticket : nom, précision, moins et plus.
class ItemLine extends StatelessWidget {
  const ItemLine({super.key, required this.name, required this.count, required this.onChanged, this.sub, this.min = 0});

  final String name;
  final String? sub;
  final int count;
  final int min;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: Txt.strong.copyWith(height: 1.25)),
              if (sub != null && sub!.isNotEmpty) Text(sub!, style: Txt.muted),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Stepper3(name: name, value: count, min: min, onChanged: onChanged),
      ],
    ),
  );
}

/// Quantité, article, montant : le détail de ce qui a été vendu, le plus gros d'abord.
class SoldLines extends StatelessWidget {
  const SoldLines(this.lines, {super.key, this.money = true});

  final List<Json> lines;
  final bool money;

  @override
  Widget build(BuildContext context) {
    final sorted = [...lines]..sort((a, b) => (b['amount'] as int? ?? 0).compareTo(a['amount'] as int? ?? 0));
    return Lines(
      children: [
        for (final l in sorted)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 40),
                  child: Text(decimal(l['quantity'] as num), style: Txt.strong),
                ),
                Expanded(child: Text(l['label'] as String, style: Txt.body)),
                if (money) ...[const SizedBox(width: 10), Text(dt(l['amount'] as int?), style: Txt.body)],
              ],
            ),
          ),
      ],
    );
  }
}

/// Montant et précision au début d'une barre du bas.
class BarSum extends StatelessWidget {
  const BarSum({super.key, required this.value, required this.sub, this.color, this.onTap, this.link});

  final String value;
  final String sub;
  final Color? color;
  final VoidCallback? onTap;

  /// Mots soulignés qui ouvrent le détail
  final String? link;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final body = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(value, style: Txt.h2.copyWith(fontSize: 20, fontWeight: FontWeight.w700, height: 1.25)),
              ),
              if (onTap != null && link == null) const Icon(Symbols.expand_less_rounded, size: 22),
            ],
          ),
          Text.rich(
            TextSpan(
              text: sub,
              children: [
                if (link != null && onTap != null) ...[
                  const TextSpan(text: ' · '),
                  TextSpan(
                    text: link,
                    style: const TextStyle(decoration: TextDecoration.underline),
                  ),
                ],
              ],
            ),
            style: Txt.muted.copyWith(height: 1.25, color: color ?? p.inkSecondary),
          ),
        ],
      ),
    );
    return Semantics(
      liveRegion: true,
      button: onTap != null,
      child: onTap == null ? body : InkWell(onTap: onTap, child: body),
    );
  }
}

/// En-tête d'une carte enregistrée : coche, titre, auteur et heure.
class SavedHead extends StatelessWidget {
  const SavedHead({super.key, required this.title, this.by, this.at, this.pending = false});

  final String title;
  final String? by;
  final String? at;
  final bool pending;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(Symbols.check_circle_rounded, size: 28, color: Palette.current.success),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(title, style: Txt.h2),
                if (pending) Tag(tr('À envoyer'), mood: Mood.warn),
              ],
            ),
            if (at != null) Text(by == null ? tr('À {0}', [clock(at)]) : tr('Par {0} à {1}', [by, clock(at)]), style: Txt.muted),
          ],
        ),
      ),
    ],
  );
}

/// Demande un montant dans une feuille ; null : rien n'a changé.
Future<int?> askMoney(BuildContext context, {required String title, required int value, int? max}) async {
  final c = TextEditingController(text: value > 0 ? dtInput(value) : '');
  final result = await openSheet<int>(
    context,
    title: title,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, set) {
        final v = c.text.trim().isEmpty ? 0 : parseDt(c.text);
        final error = moneyError(c.text) ?? (max != null && v != null && v > max ? tr('Plus que le total, {0}', [dt(max)]) : null);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Field(label: tr('Montant'), controller: c, unit: currency, hint: '0,000', decimal: true, autofocus: true, error: error, onChanged: (_) => set(() {})),
            const SizedBox(height: 14),
            FilledButton(onPressed: error == null && v != null ? () => Navigator.pop(sheet, v) : null, child: Text(tr('Enregistrer'))),
          ],
        );
      },
    ),
  );
  Future<void>.delayed(const Duration(seconds: 1), c.dispose);
  return result;
}

/// Petit champ de quantité au bout d'une ligne.
class SmallField extends StatelessWidget {
  const SmallField({super.key, required this.controller, required this.name, required this.onChanged, this.hint = '–', this.unit, this.decimal = false, this.bad = false, this.focusNode});

  final TextEditingController controller;

  /// Pour les lecteurs d'écran
  final String name;
  final ValueChanged<String> onChanged;
  final String hint;
  final String? unit;
  final bool decimal;
  final bool bad;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    OutlineInputBorder edge(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(Radii.field),
      borderSide: BorderSide(color: c, width: w),
    );
    return Semantics(
      label: name,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        onTap: () => controller.selection = TextSelection(baseOffset: 0, extentOffset: controller.text.length),
        textAlign: TextAlign.center,
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        inputFormatters: [LengthLimitingTextInputFormatter(9)],
        style: Txt.h2,
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: p.surface,
          hintText: hint,
          hintStyle: Txt.h2.copyWith(color: p.inkSecondary, fontWeight: FontWeight.w400),
          suffixText: unit,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 13),
          enabledBorder: edge(bad ? p.danger : p.borderStrong),
          focusedBorder: edge(bad ? p.danger : p.primary, 2),
        ),
      ),
    );
  }
}

/// Restants et casse d'un service, déjà notés : deux listes, l'écart sous le nom pour le gérant.
class LeftoverLines extends StatelessWidget {
  const LeftoverLines(this.handover, {super.key, this.title = false});

  final Json handover;

  /// Nom du service au-dessus, quand plusieurs services se suivent
  final bool title;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final rows = (handover['rows'] as List).cast<Json>();
    Widget row(Json r, int value, {int gap = 0}) => Line(
      lead: ProductThumb(r['product'] as String, size: 44),
      title: r['product'] as String,
      subWidget: gap == 0
          ? null
          : Text(
              gap < 0 ? tr('Il manque {0}', [quantity(-gap, r['unit'] as String)]) : tr('{0} en trop', [quantity(gap, r['unit'] as String)]),
              style: Txt.muted.copyWith(color: gap < 0 ? p.dangerInk : p.warningInk),
            ),
      value: r['unit'] == 'u' ? decimal(value) : quantity(value, r['unit'] as String),
    );
    final rest = [
      for (final r in rows)
        if (r['remaining'] != null) row(r, r['remaining'] as int, gap: r['gap'] as int? ?? 0),
    ];
    final lost = [
      for (final r in rows)
        if ((r['broken'] as int) > 0) row(r, r['broken'] as int),
    ];
    Widget block(String name, List<Widget> lines, String empty) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: Txt.h3),
        const SizedBox(height: 6),
        if (lines.isEmpty) Text(empty, style: Txt.muted) else Lines(children: lines),
      ],
    );
    final blocks = [if (rest.isNotEmpty) block(tr('Ce qui reste'), rest, ''), block(tr('Cassé ou perdu'), lost, tr('Rien de cassé'))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(trServer(handover['service'] as String), style: Txt.h2),
          ),
        LayoutBuilder(
          builder: (context, box) => box.maxWidth < 620 || blocks.length == 1
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, b) in blocks.indexed) ...[if (i > 0) const SizedBox(height: 18), b],
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: blocks[0]),
                    const SizedBox(width: 36),
                    Expanded(child: blocks[1]),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Saisie reprise : ce qui est déjà là, et « Effacer ma saisie » au bout de la ligne.
class KeptNote extends StatelessWidget {
  const KeptNote(this.text, {super.key, required this.onErase});

  final String text;
  final VoidCallback onErase;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 8, 8),
      decoration: BoxDecoration(color: p.primarySoft, borderRadius: BorderRadius.circular(Radii.card)),
      child: Row(
        children: [
          Icon(Symbols.info_rounded, size: 22, color: p.isDark ? p.ink : p.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: Txt.strong.copyWith(fontSize: 15, height: 1.25))),
          QuietButton(label: tr('Effacer ma saisie'), onTap: onErase),
        ],
      ),
    );
  }
}

/// Repli d'une carte : ce qui sert moins souvent, un toucher plus loin.
class Fold extends StatefulWidget {
  const Fold({super.key, required this.title, required this.builder});

  final String title;
  final WidgetBuilder builder;

  @override
  State<Fold> createState() => _FoldState();
}

class _FoldState extends State<Fold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        button: true,
        expanded: _open,
        child: InkWell(
          onTap: () => setState(() => _open = !_open),
          borderRadius: BorderRadius.circular(Radii.card),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Expanded(child: Text(widget.title, style: Txt.h2)),
                  Icon(_open ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, size: 24, color: Palette.current.inkSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
      if (_open) Padding(padding: const EdgeInsets.only(top: 8), child: widget.builder(context)),
    ],
  );
}

/// Contour en pointillés : une place vide ou une saisie commencée.
class DashedBorder extends CustomPainter {
  const DashedBorder(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(.5), const Radius.circular(Radii.card)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke;
    for (final m in path.computeMetrics()) {
      for (var at = 0.0; at < m.length; at += 7) {
        canvas.drawPath(m.extractPath(at, at + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorder old) => old.color != color;
}
