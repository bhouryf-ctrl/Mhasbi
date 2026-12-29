import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/band.dart' show BandAction, PageBand;
import '../ui/bento.dart' show SpaceHero;
import '../ui/charts.dart';
import '../ui/list_table.dart';
import '../ui/night.dart';
import '../ui/widgets.dart';
import 'departure_screen.dart';
import 'hr_extra_screens.dart';
import 'payroll_campaign.dart';
import 'payroll_screen.dart';
import 'planning_screen.dart' show showEmployeeEditor, showNewHire;
import 'staff_screen.dart';
import '../ui/trend.dart';

/// Ouvre la liste des salariés, là où se fait une embauche ; le gérant a la sienne, sans les salaires.
Future<void> openStaffList(BuildContext context) {
  final pay = SessionScope.of(context).me?.has('payroll') ?? true;
  return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => pay ? const HrScreen() : const TeamHrScreen()));
}

/// Nouvelle embauche, puis le dossier du salarié ouvert sur ses contrats.
Future<bool> hireEmployee(BuildContext context) async {
  final e = await showNewHire(context);
  if (e == null) return false;
  if (!context.mounted) return true;
  showDone(context, tr('{0} fait partie de l\'équipe. Il reste à faire son contrat.', [e['name']]));
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EmployeeHrScreen(employeeId: e['id'] as int, name: e['name'] as String, tab: 3)));
  return true;
}

/// Ressources humaines : l'équipe, ses contrats, ses bulletins, ses congés et ses demandes, au même endroit.
class HrScreen extends StatefulWidget {
  const HrScreen({super.key});

  @override
  State<HrScreen> createState() => _HrScreenState();
}

class _HrScreenState extends State<HrScreen> {
  var _loader = GlobalKey<LoaderState<Json>>();
  final _search = TextEditingController();

  /// Filtre de la liste : 0 tous, 1 en poste, 2 sortis
  var _filter = 1;

  /// Salarié montré à côté du tableau (grand écran).
  int? _picked;

  void _reload() => setState(() => _loader = GlobalKey());

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    _reload();
  }

  Future<void> _hire() async {
    if (await hireEmployee(context) && mounted) _reload();
  }

  /// Recherche sans tenir compte des majuscules ni des accents : nom, poste, téléphone, contrat.
  static String _plain(String s) {
    const from = 'àâäáãèéêëìíîïòóôöõùúûüçñ';
    const to = 'aaaaaeeeeiiiiooooouuuucn';
    final lower = s.toLowerCase();
    final b = StringBuffer();
    for (final ch in lower.split('')) {
      final i = from.indexOf(ch);
      b.write(i < 0 ? ch : to[i]);
    }
    return b.toString();
  }

  bool _matches(Json p) {
    if (_filter == 1 && p['left'] == true) return false;
    if (_filter == 2 && p['left'] != true) return false;
    final q = _plain(_search.text.trim());
    if (q.isEmpty) return true;
    final hay = _plain([p['name'], p['role'], p['phone'], p['contractLabel']].whereType<String>().join(' '));
    return q.split(RegExp(r'\s+')).every(hay.contains);
  }

  /// La recherche, les filtres et le tableau, dans une même carte. [beside] : un appui montre la fiche à côté.
  Widget _list(List<Json> people, List<Json> shown, Map<Object?, Object?> salaries, int inPost, bool beside, int? picked) {
    final search = TextField(
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: tr('Nom, poste ou téléphone'),
        prefixIcon: const Icon(Symbols.search_rounded),
        suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: tr('Effacer'), icon: const Icon(Symbols.close_rounded), onPressed: () => setState(_search.clear)),
      ),
    );
    final filters = ViewTabs<int>(
      items: [
        (1, tr('En poste ({0})', [inPost])),
        (2, tr('Sortis ({0})', [people.length - inPost])),
        (0, tr('Tous ({0})', [people.length])),
      ],
      selected: _filter,
      onSelect: (i) => setState(() => _filter = i),
    );
    final empty = Notice(
      _search.text.trim().isEmpty ? tr('Aucun salarié dans cette liste.') : tr('Aucun salarié ne correspond à « {0} ».', [_search.text.trim()]),
      tone: Tone.info,
      icon: Symbols.search_off_rounded,
    );
    void open(Json p, int tab) => _open(EmployeeHrScreen(employeeId: p['employeeId'] as int, name: p['name'] as String, tab: tab));
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (box.maxWidth >= 700)
            Row(
              children: [
                Expanded(child: search),
                const SizedBox(width: Space.m),
                SizedBox(width: 360, child: filters),
              ],
            )
          else ...[
            search,
            const SizedBox(height: Space.s),
            Center(child: filters),
          ],
          const SizedBox(height: Space.s),
          if (shown.isEmpty)
            empty
          else
            _PeopleTable(
              // Une recherche ou un filtre ramène à la première page
              key: ValueKey('$_filter ${_search.text.trim()}'),
              rows: [for (final p in shown) {...p, 'salary': salaries[p['employeeId']] ?? p['monthlySalary']}],
              onTap: (p) => beside ? setState(() => _picked = p['employeeId'] as int) : open(p, 2),
              onOpen: open,
              wideFrom: beside ? 640 : 760,
              picked: picked,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async {
          final pay = await api.get('/api/payroll', {'month': currentMonth()}) as Json;
          final alerts = await api.get('/api/alerts') as Json;
          final requests = await api.get('/api/staff-requests') as Json;
          final people = await api.get('/api/payroll/people') as Json;
          return {...pay, 'people': people['employees'], 'contractsEnding': alerts['contractsEnding'] ?? const [], 'toDecide': requests['toDecide'] ?? 0};
        },
        builder: (context, data, reload) {
          final rows = (data['employees'] as List).cast<Json>();
          final ending = (data['contractsEnding'] as List).cast<Json>();
          final cdd = rows.where((r) => r['contractType'] != 'cdi').length;
          final people = (data['people'] as List).cast<Json>();
          final salaries = {for (final r in rows) r['employeeId']: r['salary']};
          final inPost = people.where((p) => p['left'] != true).length;
          final shown = people.where(_matches).toList();
          return PageBody(
            children: [
              SpaceHero(
                title: tr('Salariés et contrats'),
                sentence: tr('Contrats, bulletins de paie, congés et demandes de chaque salarié'),
                shortcuts: [
                  BandAction(icon: Symbols.person_add_rounded, label: tr('Nouvelle embauche'), sub: tr('Contrat et paie'), primary: true, onTap: _hire),
                  BandAction(icon: Symbols.contract_rounded, label: tr('Contrats'), onTap: () => _open(const ContractsScreen())),
                  BandAction(icon: Symbols.calculate_rounded, label: tr('Calculer la paie'), onTap: () => _open(const PayrollScreen())),
                  BandAction(icon: Symbols.inbox_rounded, label: tr('Demandes'), onTap: () => _open(const StaffRequestsScreen())),
                  BandAction(icon: Symbols.request_quote_rounded, label: tr('Déclarations'), onTap: () => _open(const DeclarationsScreen())),
                  BandAction(icon: Symbols.storefront_rounded, label: tr('Informations employeur'), onTap: () => showEmployerSheet(context)),
                  BandAction(icon: Symbols.table_chart_rounded, label: tr('Barème de la convention'), onTap: () => _open(const SalaryGridScreen())),
                ],
              ),
              BlueTiles(
                tiles: [
                  (icon: Symbols.groups_rounded, label: tr('Dans l\'équipe'), value: ltr('${rows.length}'), note: cdd > 0 ? tr('dont {0} en CDD ou stage', [cdd]) : null, onTap: null),
                  (
                    icon: Symbols.inbox_rounded,
                    label: tr('Demandes à valider'),
                    value: ltr('${data['toDecide']}'),
                    note: tr('celles qui attendent votre réponse'),
                    onTap: () => _open(const StaffRequestsScreen()),
                  ),
                  (
                    icon: Symbols.payments_rounded,
                    label: tr('Salaires du mois'),
                    value: dt(data['totalSalary'] as int? ?? 0),
                    note: tr('reste à payer {0}', [dt(data['totalRemaining'] as int? ?? 0)]),
                    onTap: null,
                  ),
                  (
                    icon: Symbols.contract_rounded,
                    label: tr('Contrats à suivre'),
                    value: ltr('${ending.length}'),
                    note: ending.isEmpty ? null : tr('jusqu\'au {0}', [_day(ending.first['contractEnd'] as String)]),
                    onTap: () => _open(const ContractsScreen()),
                  ),
                ],
              ),
              const SizedBox(height: Space.m),
              for (final c in ending) ...[
                Notice(
                  contractNotice(c),
                  tone: Tone.warn,
                  icon: Symbols.event_busy_rounded,
                  onTap: () => _open(EmployeeHrScreen(employeeId: c['employeeId'] as int, name: c['name'] as String)),
                ),
                const SizedBox(height: Space.s),
              ],
              const SizedBox(height: Space.xs),
              if (people.isEmpty)
                Notice(tr('Aucun salarié pour l\'instant. Touchez ici pour faire votre première embauche.'), tone: Tone.info, icon: Symbols.person_add_rounded, onTap: _hire)
              else ...[
                LayoutBuilder(
                  builder: (context, box) {
                    final beside = box.maxWidth >= 1020;
                    final person = shown.where((x) => x['employeeId'] == _picked).firstOrNull ?? shown.where((x) => ending.any((c) => c['employeeId'] == x['employeeId'])).firstOrNull ?? shown.firstOrNull;
                    final list = _list(people, shown, salaries, inPost, beside, beside ? (person ?? const {})['employeeId'] as int? : null);
                    if (!beside || person == null) return list;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: list),
                        const SizedBox(width: Space.m),
                        SizedBox(
                          width: 252,
                          child: _PersonCard(
                            row: {...person, 'salary': salaries[person['employeeId']] ?? person['monthlySalary']},
                            onOpen: (tab) => _open(EmployeeHrScreen(employeeId: person['employeeId'] as int, name: person['name'] as String, tab: tab)),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
              const SizedBox(height: Space.m),
              HrAlertsCard(
                onOpen: (id) {
                  final p = people.firstWhere((x) => x['employeeId'] == id, orElse: () => {'employeeId': id, 'name': ''});
                  _open(EmployeeHrScreen(employeeId: id, name: p['name'] as String));
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

String contractNotice(Json c) {
  final days = c['daysLeft'] as int;
  final end = date(c['contractEnd'] as String);
  if (days < 0) return tr('Le contrat de {0} est terminé depuis le {1} : prolongez-le ou clôturez-le.', [c['name'], end]);
  if (days == 0) return tr('Le contrat de {0} se termine aujourd\'hui : prolongez-le si la personne continue.', [c['name']]);
  return tr('Le contrat de {0} se termine le {1} (dans {2} jour(s)) : pensez à le prolonger.', [c['name'], end, days]);
}

/// « 8 mois », « 3 ans », « 3 ans 8 mois ».
String _duration(int months) {
  final years = months ~/ 12, rest = months % 12;
  return [if (years > 0) years == 1 ? tr('1 an') : tr('{0} ans', [years]), if (rest > 0 || years == 0) tr('{0} mois', [rest])].join(' ');
}

/// Date avec son année : un contrat ou une entrée peuvent dater de plusieurs années.
String _day(String iso) => '${date(iso)} ${iso.substring(0, 4)}';

/// L'état d'un salarié : en poste, contrat à renouveler dans les 30 jours, ou sorti.
({String text, PillTone tone, int rank}) _statusOf(Json row) {
  final end = row['contractEnd'] as String?;
  if (row['left'] == true) return (text: tr('Sorti'), tone: PillTone.danger, rank: 2);
  if (end != null && DateTime.parse(end).difference(DateTime.now()).inDays <= 30) return (text: tr('À renouveler'), tone: PillTone.warning, rank: 1);
  return (text: tr('En poste'), tone: PillTone.success, rank: 0);
}

/// La liste des salariés en tableau. Sur téléphone : le nom et le poste, le contrat et le salaire, l'état.
class _PeopleTable extends StatelessWidget {
  const _PeopleTable({super.key, required this.rows, required this.onTap, required this.onOpen, required this.wideFrom, this.picked});

  final List<Json> rows;
  final void Function(Json row) onTap;
  final double wideFrom;

  /// Salarié montré à côté.
  final int? picked;

  /// Ouvre la fiche sur un onglet.
  final void Function(Json row, int tab) onOpen;

  static final _strong = TypeScale.table.copyWith(fontWeight: FontWeight.w600);

  static Widget _two(String top, String? sub, {bool bold = false, int lines = 1}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(top, maxLines: 2, overflow: TextOverflow.ellipsis, style: bold ? _strong : TypeScale.table),
      if (sub != null && sub.isNotEmpty) Text(sub, maxLines: lines, overflow: TextOverflow.ellipsis, style: TypeScale.small),
    ],
  );

  static String _salary(Json r) => r['salary'] == null ? tr('à renseigner') : dt(r['salary'] as int);

  static String _name(Json r) => (r['name'] as String).toLowerCase();

  static Widget _person(Json r, String? sub, double size) => Row(
    children: [
      InitialsAvatar(r['name'] as String, size: size),
      const SizedBox(width: Space.xs),
      Expanded(child: _two(r['name'] as String, sub, bold: true)),
    ],
  );

  static Widget _status(Json r) {
    final s = _statusOf(r);
    final on = r['leftOn'] as String?;
    final reason = r['exitReasonLabel'] as String?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        StatusPill(s.text, tone: s.tone, dense: true),
        if (r['left'] == true && (on != null || reason != null))
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text([if (on != null) _day(on), if (reason != null) trServer(reason)].join(' · '), style: TypeScale.small),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    String? until(Json r) => r['contractEnd'] == null || r['left'] == true ? null : tr('jusqu\'au {0}', [_day(r['contractEnd'] as String)]);
    // Au plus court sur téléphone : « fin 15/01/27 »
    String? shortEnd(Json r) {
      if (until(r) == null) return null;
      final [y, m, d] = (r['contractEnd'] as String).split('-');
      return tr('fin {0}', [ltr('$d/$m/${y.substring(2)}')]);
    }

    return ListTable<Json>(
      rows: rows,
      onTap: onTap,
      wideFrom: wideFrom,
      selected: (r) => r['employeeId'] == picked,
      columns: [
        ListColumn(tr('Salarié'), flex: 27, sort: _name, cell: (r) => _person(r, r['phone'] == null ? null : ltr(r['phone'] as String), 36)),
        ListColumn(tr('Poste'), flex: 17, sort: (r) => (r['role'] as String?)?.toLowerCase(), cell: (r) => _two(r['role'] == null ? '—' : trServer(r['role'] as String), null)),
        ListColumn(tr('Contrat'), flex: 18, sort: (r) => trServer(r['contractLabel'] as String?), cell: (r) => _two(trServer(r['contractLabel'] as String?), until(r))),
        ListColumn(tr('Date d\'entrée'), flex: 15, sort: (r) => r['hiredOn'] as String?, cell: (r) => _two(r['hiredOn'] == null ? '—' : _day(r['hiredOn'] as String), null)),
        ListColumn(tr('Salaire'), flex: 15, sort: (r) => r['salary'] as int?, cell: (r) => _two(_salary(r), null)),
        ListColumn(tr('État'), flex: 16, sort: (r) => _statusOf(r).rank, cell: _status),
      ],
      compact: [
        ListColumn(tr('Salarié'), flex: 46, sort: _name, cell: (r) => _person(r, r['role'] == null ? null : trServer(r['role'] as String), 32)),
        ListColumn(
          tr('Contrat'),
          flex: 28,
          sort: (r) => trServer(r['contractLabel'] as String?),
          cell: (r) => _two(trServer(r['contractLabel'] as String?), [?shortEnd(r), _salary(r)].join('\n'), lines: 2),
        ),
        ListColumn(tr('État'), flex: 28, sort: (r) => _statusOf(r).rank, cell: _status),
      ],
      menu: (r) => PopupMenuButton<int>(
        tooltip: tr('Actions'),
        icon: const Icon(Symbols.more_vert_rounded),
        onSelected: (tab) => onOpen(r, tab),
        itemBuilder: (_) => [
          for (final (tab, icon, label) in [
            (2, Symbols.badge_rounded, tr('Fiche et salaire')),
            (3, Symbols.contract_rounded, tr('Contrats')),
            (0, Symbols.receipt_long_rounded, tr('Bulletins de paie')),
            (1, Symbols.beach_access_rounded, tr('Congés et demandes')),
          ])
            PopupMenuItem(
              value: tab,
              child: Row(children: [Icon(icon, size: 20), const SizedBox(width: Space.s), Text(label)]),
            ),
        ],
      ),
    );
  }
}

/// La fiche courte d'un salarié, à côté du tableau : qui, son contrat, son salaire, et les pages de son dossier.
class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.row, required this.onOpen});

  final Json row;

  /// Ouvre le dossier sur un onglet.
  final void Function(int tab) onOpen;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final phone = row['phone'] as String?;
    final end = row['left'] == true ? null : row['contractEnd'] as String?;
    final days = end == null ? null : DateTime.parse(end).difference(DateTime.parse(isoDate(DateTime.now()))).inDays;
    Widget pair(String label, String value) => Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TypeScale.small),
          const SizedBox(width: Space.s),
          Expanded(child: Text(value, textAlign: TextAlign.end, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600))),
        ],
      ),
    );
    return CardBox(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 92,
            child: Stack(
              children: [
                const Positioned.fill(bottom: 32, child: DecoratedBox(decoration: BoxDecoration(gradient: Palette.nightGradient))),
                PositionedDirectional(
                  start: Space.m,
                  bottom: 0,
                  child: Container(
                    width: 62,
                    height: 62,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Palette.yellow,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.surface, width: 3),
                    ),
                    child: Text(InitialsAvatar.initials(row['name'] as String), style: TypeScale.plex(19, weight: FontWeight.w700).copyWith(color: Palette.onYellow, height: 1)),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(row['name'] as String, style: TypeScale.h2),
                Text([if (row['role'] != null) trServer(row['role'] as String), if (phone != null) ltr(phone)].join(tr(', ')), style: TypeScale.small),
                const SizedBox(height: Space.s),
                Row(
                  spacing: Space.xs,
                  children: [
                    for (final (tab, icon, label) in [
                      (2, Symbols.badge_rounded, tr('Fiche et salaire')),
                      (3, Symbols.contract_rounded, tr('Contrats')),
                      (0, Symbols.receipt_long_rounded, tr('Bulletins de paie')),
                      (1, Symbols.beach_access_rounded, tr('Congés et demandes')),
                    ])
                      Expanded(
                        child: IconButton(tooltip: label, onPressed: () => onOpen(tab), style: PageBand.square(), icon: Icon(icon, size: 20, fill: 1)),
                      ),
                  ],
                ),
                const SizedBox(height: Space.xs),
                pair(tr('Contrat'), trServer(row['contractLabel'] as String?)),
                if (end != null) pair(tr('Fin'), _day(end)),
                if (row['hiredOn'] != null) pair(tr('Date d\'entrée'), _day(row['hiredOn'] as String)),
                pair(tr('Salaire'), _PeopleTable._salary(row)),
                if (days != null && days >= 0 && days <= 30)
                  Container(
                    margin: const EdgeInsets.only(top: Space.s),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: p.warningSoft, borderRadius: BorderRadius.circular(12)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Il reste {0} jours', [days]), style: TypeScale.table.copyWith(fontWeight: FontWeight.w700, color: p.warningInk)),
                        Text(tr('Prolonger le contrat ou préparer le départ.'), style: TypeScale.small.copyWith(color: p.warningInk)),
                      ],
                    ),
                  ),
                const SizedBox(height: Space.s),
                FilledButton(onPressed: () => onOpen(2), child: Text(tr('Ouvrir la fiche'))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Fiche RH d'un salarié : bulletins des 12 derniers mois, congés et demandes, contrat et primes.
class EmployeeHrScreen extends StatefulWidget {
  const EmployeeHrScreen({super.key, required this.employeeId, required this.name, this.tab = 2});

  /// Onglet ouvert à l'arrivée.
  final int tab;

  final int employeeId;
  final String name;

  @override
  State<EmployeeHrScreen> createState() => _EmployeeHrScreenState();
}

class _EmployeeHrScreenState extends State<EmployeeHrScreen> {
  var _loader = GlobalKey<LoaderState<Json>>();

  /// Onglet ouvert : 3 contrats (en premier), 0 bulletins, 1 congés et demandes, 2 contrat et primes
  late var _tab = widget.tab;

  void _reload() => setState(() => _loader = GlobalKey());

  Future<void> _printHtml(Uint8List bytes, String name) => openHtmlDocument(bytes, name);

  Future<void> _certificate() async {
    final bytes = await SessionScope.api(context).bytes('/api/payroll/${widget.employeeId}/certificate');
    await _printHtml(bytes, 'attestation-${widget.employeeId}.html');
  }

  /// Certificat de retenue à la source de l'année passée (ou de l'année en cours en janvier, s'il le faut)
  Future<void> _withholding() async {
    final year = DateTime.now().year - 1;
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Certificat de retenue de {0}', [widget.name])),
        children: [
          for (final y in [year, year + 1])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, y),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(tr('Année {0}', [y]))),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    try {
      final bytes = await SessionScope.api(context).bytes('/api/payroll/${widget.employeeId}/withholding-certificate', {'year': '$chosen'});
      await _printHtml(bytes, 'certificat-retenue-${widget.employeeId}-$chosen.html');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _extend(Json hr) async {
    final months = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Prolonger le contrat de {0}', [widget.name])),
        children: [
          for (final m in const [1, 3, 6, 12])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, m),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(tr('{0} mois de plus', [m]))),
            ),
        ],
      ),
    );
    if (months == null || !mounted) return;
    final r = await SessionScope.api(context).post('/api/payroll/${widget.employeeId}/extend', {'months': months}) as Json;
    if (!mounted) return;
    showDone(context, tr('Contrat prolongé jusqu\'au {0}. Pensez à faire signer l\'avenant.', [_day(r['contractEnd'] as String)]));
    _reload();
  }

  Future<void> _toCdi() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Passer {0} en CDI ?', [widget.name])),
        content: Text(tr('Le contrat n\'aura plus de date de fin. Faites ensuite le nouveau contrat de travail (bouton « Contrat de travail ») et faites-le signer.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Passer en CDI'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await SessionScope.api(context).post('/api/payroll/${widget.employeeId}/to-cdi', {});
    if (!mounted) return;
    showDone(context, tr('{0} est maintenant en CDI.', [widget.name]));
    _reload();
  }

  Future<void> _departure() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DepartureScreen(employeeId: widget.employeeId, name: widget.name),
      ),
    );
    if (done == true) _reload();
  }

  Future<void> _receipt() async {
    final bytes = await SessionScope.api(context).bytes('/api/payroll/${widget.employeeId}/departure/receipt');
    await _printHtml(bytes, 'solde-de-tout-compte-${widget.employeeId}.html');
  }

  Future<void> _cancelDeparture() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Annuler le départ de {0} ?', [widget.name])),
        content: Text(tr('{0} revient dans l\'équipe. Le salaire du mois de départ reste à vérifier dans la paie.', [widget.name])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Non'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Annuler le départ'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await SessionScope.api(context).delete('/api/payroll/${widget.employeeId}/departure');
    if (!mounted) return;
    showDone(context, tr('Départ annulé.'));
    _reload();
  }

  Future<void> _contract(Json hr) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ContractFormScreen(hr: hr)));
    _reload();
  }

  /// Informations du salarié : nom, poste, téléphone, salaire, enfants à charge, chef de famille, n° CNSS…
  Future<void> _editInfo() async {
    if (await showEmployeeEditor(context, widget.employeeId) && mounted) {
      showDone(context, tr('Informations enregistrées.'));
      _reload();
    }
  }

  Future<void> _openSlip(String month) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PayslipScreen(employeeId: widget.employeeId, name: widget.name, month: month),
      ),
    );
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async {
          final hr = await api.get('/api/payroll/${widget.employeeId}/hr') as Json;
          final contracts = await api.get('/api/payroll/contracts', {'employeeId': '${widget.employeeId}'}) as Json;
          return {...hr, 'savedContracts': contracts['contracts']};
        },
        builder: (context, hr, reload) {
          final e = hr['employee'] as Json;
          final end = e['contractEnd'] as String?;
          final daysLeft = end == null ? null : DateTime.parse(end).difference(DateTime.parse(isoDate(DateTime.now()))).inDays;
          return PageBody(
            children: [
              PageHeader(
                title: widget.name,
                subtitle: [
                  if (e['role'] != null) trServer(e['role'] as String),
                  if (e['category'] != null) trServer(e['category'] as String),
                  trServer(e['contractLabel'] as String?),
                  if (e['hiredOn'] != null) tr('depuis le {0}', [_day(e['hiredOn'] as String)]),
                ].join(' · '),
                actions: [
                  FilledButton.icon(onPressed: _editInfo, icon: const Icon(Symbols.edit_rounded, size: 20), label: Text(tr('Modifier ses informations'))),
                  OutlinedButton.icon(onPressed: () => _contract(hr), icon: const Icon(Symbols.contract_edit_rounded, size: 20), label: Text(tr('Nouveau contrat'))),
                  if (e['leftOn'] == null && e['monthlySalary'] != null)
                    OutlinedButton.icon(onPressed: () => _openSlip(currentMonth()), icon: const Icon(Symbols.calculate_rounded, size: 20), label: Text(tr('Paie du mois'))),
                  PopupMenuButton<String>(
                    tooltip: tr('Autres actions'),
                    icon: const Icon(Symbols.more_horiz_rounded),
                    onSelected: (v) => switch (v) {
                      'certificate' => _certificate(),
                      'withholding' => _withholding(),
                      _ => _departure(),
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'certificate', child: Text(e['leftOn'] == null ? tr('Attestation de travail') : tr('Certificat de travail'))),
                      PopupMenuItem(value: 'withholding', child: Text(tr('Certificat de retenue (impôt de l\'année)'))),
                      if (e['leftOn'] == null) PopupMenuItem(value: 'departure', child: Text(tr('Départ et solde de tout compte'))),
                    ],
                  ),
                ],
              ),
              if (e['leftOn'] != null) ...[
                Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Symbols.logout_rounded, color: Colors.orange),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(tr('Parti le {0} · {1}', [_day(e['leftOn'] as String), trServer(e['exitReasonLabel'] as String?)]), style: TypeScale.plex(15, weight: FontWeight.w600)),
                          ),
                        ],
                      ),
                      const SizedBox(height: Space.s),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(onPressed: _receipt, icon: const Icon(Symbols.receipt_long_rounded, size: 20), label: Text(tr('Reçu pour solde de tout compte'))),
                          OutlinedButton.icon(
                            onPressed: () => _openSlip((e['leftOn'] as String).substring(0, 7)),
                            icon: const Icon(Symbols.description_rounded, size: 20),
                            label: Text(tr('Bulletin de sortie')),
                          ),
                          TextButton(onPressed: _cancelDeparture, child: Text(tr('Annuler le départ'))),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s),
              ],
              if (end != null && daysLeft != null && daysLeft <= 30) ...[
                Surface(
                  child: Row(
                    children: [
                      const Icon(Symbols.event_busy_rounded, color: Colors.orange),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          daysLeft < 0 ? tr('Contrat terminé depuis le {0}.', [date(end)]) : tr('Le contrat se termine le {0} (dans {1} jour(s)).', [date(end), daysLeft]),
                          style: TypeScale.plex(15, weight: FontWeight.w600),
                        ),
                      ),
                      if (e['cdiRequired'] != true) FilledButton.icon(onPressed: () => _extend(hr), icon: const Icon(Symbols.update_rounded, size: 20), label: Text(tr('Prolonger'))),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s),
              ],
              if (e['cdiRequired'] == true) ...[
                Surface(
                  child: Row(
                    children: [
                      const Icon(Symbols.gavel_rounded, color: Colors.orange),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          tr('Un CDD ne peut pas dépasser 4 ans, renouvellements compris (au plus jusqu\'au {0}). Pour continuer, {1} doit passer en CDI.', [
                            date(e['cddLimit'] as String),
                            widget.name,
                          ]),
                          style: TypeScale.plex(15, weight: FontWeight.w600),
                        ),
                      ),
                      FilledButton.icon(onPressed: _toCdi, icon: const Icon(Symbols.verified_rounded, size: 20), label: Text(tr('Passer en CDI'))),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s),
              ],
              _overview(hr),
              const SizedBox(height: Space.m),
              SegmentTabs(
                selected: _tab,
                onSelect: (i) => setState(() => _tab = i),
                items: [
                  (2, Symbols.badge_rounded, tr('Fiche et salaire')),
                  (3, Symbols.contract_rounded, tr('Contrats ({0})', [(hr['savedContracts'] as List).length])),
                  (0, Symbols.receipt_long_rounded, tr('Bulletins de paie')),
                  (1, Symbols.beach_access_rounded, tr('Congés et demandes')),
                ],
              ),
              const SizedBox(height: Space.m),
              if (_tab == 3)
                ContractList(
                  contracts: (hr['savedContracts'] as List).cast<Json>(),
                  showName: false,
                  empty: tr('Aucun contrat gardé pour {0}. Les prochains contrats préparés avec « Nouveau contrat » seront gardés ici.', [widget.name]),
                ),
              if (_tab == 0) _slips(hr),
              if (_tab == 1) _leave(hr),
              if (_tab == 2) _details(hr),
            ],
          );
        },
      ),
    );
  }

  Widget _slips(Json hr) {
    final e = hr['employee'] as Json;
    final months = (hr['months'] as List).cast<Json>();
    final totals = hr['yearTotals'] as Json;
    if (e['monthlySalary'] == null) {
      return Notice(tr('Renseignez le salaire convenu (onglet Fiche et salaire) pour calculer les bulletins.'), tone: Tone.warn, icon: Symbols.payments_rounded);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KpiStrip(
          items: [
            Kpi(label: tr('Net {0}', [totals['year']]), money: totals['net'] as int, icon: Symbols.payments_rounded, big: true, note: tr('cumul de l\'année')),
            Kpi(label: tr('Brut {0}', [totals['year']]), money: totals['gross'] as int, icon: Symbols.request_quote_rounded),
            Kpi(label: tr('Coût employeur'), money: totals['employerCost'] as int, icon: Symbols.account_balance_rounded),
            Kpi(label: tr('Déjà versé'), money: totals['paid'] as int, icon: Symbols.price_check_rounded),
          ],
        ),
        Text(tr('Touchez un mois pour ouvrir son bulletin, l\'imprimer ou ajouter des heures supplémentaires et une prime.'), style: TypeScale.small),
        const SizedBox(height: Space.s),
        ListTable<Json>(
          rows: months,
          pageSize: 12,
          wideFrom: 620,
          onTap: (m) => _openSlip(m['month'] as String),
          columns: [
            ListColumn(tr('Mois'), flex: 3, sort: (m) => m['month'] as String, cell: (m) => Text(capitalize(trServer(m['label'] as String)), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600))),
            ListColumn(tr('Brut'), flex: 2, sort: (m) => m['gross'] as int?, cell: (m) => Text(_money(m['gross']), style: TypeScale.table)),
            ListColumn(tr('Net à payer'), flex: 2, sort: (m) => m['net'] as int?, cell: (m) => Text(_money(m['net']), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600))),
            ListColumn(tr('Déjà versé'), flex: 2, sort: (m) => m['paid'] as int?, cell: (m) => Text(_money(m['paid']), style: TypeScale.table)),
            ListColumn(tr('État'), flex: 3, cell: _slipState),
          ],
          compact: [
            ListColumn(tr('Mois'), flex: 30, sort: (m) => m['month'] as String, cell: (m) => Text(capitalize(trServer(m['label'] as String)), style: TypeScale.table.copyWith(fontWeight: FontWeight.w600))),
            ListColumn(tr('Net à payer'), flex: 34, sort: (m) => m['net'] as int?, cell: (m) => Text(_money(m['net']), style: TypeScale.table)),
            ListColumn(tr('État'), flex: 36, cell: _slipState),
          ],
        ),
      ],
    );
  }

  static String _money(Object? v) => v == null ? '—' : dt(v as int);

  static Widget _slipState(Json m) {
    final paid = m['paid'] as int;
    final net = m['net'] as int?;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        if (paid > 0 && net != null && paid >= net) Badge2(tr('Payé'), tone: Tone.ok),
        if (paid > 0 && net != null && paid < net) Badge2(tr('Versé {0}', [dt(paid)]), tone: Tone.info),
        if ((m['unpaidDays'] as int) > 0) Badge2(tr('{0} j non payés', [m['unpaidDays']]), tone: Tone.warn),
        if ((m['extrasTotal'] as int) > 0) Badge2(tr('+ primes'), tone: Tone.info),
      ],
    );
  }

  /// L'essentiel d'un salarié, visible quel que soit l'onglet.
  Widget _overview(Json hr) {
    final e = hr['employee'] as Json;
    final salary = e['monthlySalary'] as int?;
    final last = (hr['months'] as List).cast<Json>().where((m) => m['net'] != null).fold<Json?>(null, (a, m) => a == null || (m['month'] as String).compareTo(a['month'] as String) > 0 ? m : a);
    final leave = hr['leaveBalance'] as Json;
    final months = e['seniorityMonths'] as int?;
    final status = _statusOf({'left': e['leftOn'] != null, 'contractEnd': e['contractEnd']});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardBox(
          child: Row(
            children: [
              InitialsAvatar(e['name'] as String, size: 52),
              const SizedBox(width: Space.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e['name'] as String, style: TypeScale.h2),
                    Text([if (e['role'] != null) trServer(e['role'] as String), if (e['phone'] != null) ltr(e['phone'] as String)].whereType<String>().join(' · '), style: TypeScale.small),
                  ],
                ),
              ),
              const SizedBox(width: Space.xs),
              StatusPill(status.text, tone: status.tone),
            ],
          ),
        ),
        const SizedBox(height: Space.m),
        KpiStrip(
          bottom: 0,
          items: [
            Kpi(
              label: tr('Salaire convenu'),
              value: salary == null ? '—' : dt(salary),
              icon: Symbols.payments_rounded,
              note: salary == null ? tr('à renseigner') : (e['salaryBasis'] == 'gross' ? tr('en brut') : tr('en net')),
              onTap: () => setState(() => _tab = 2),
            ),
            Kpi(
              label: tr('Dernier bulletin'),
              value: last == null ? '—' : dt(last['net'] as int),
              icon: Symbols.receipt_long_rounded,
              note: last == null ? null : capitalize(last['label'] as String),
              onTap: () => setState(() => _tab = 0),
            ),
            Kpi(
              label: tr('Congés restants'),
              value: tr('{0} j', [leave['remaining']]),
              icon: Symbols.beach_access_rounded,
              note: tr('{0} j pris', [leave['taken']]),
              onTap: () => setState(() => _tab = 1),
            ),
            Kpi(
              label: tr('Ancienneté'),
              value: months == null ? '—' : _duration(months),
              icon: Symbols.workspace_premium_rounded,
              note: e['hiredOn'] == null ? null : tr('depuis le {0}', [_day(e['hiredOn'] as String)]),
            ),
          ],
        ),
      ],
    );
  }

  Widget _leave(Json hr) {
    final b = hr['leaveBalance'] as Json;
    final requests = (hr['requests'] as List).cast<Json>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KpiStrip(
          items: [
            Kpi(label: tr('Congés restants'), value: tr('{0} j', [b['remaining']]), icon: Symbols.beach_access_rounded, big: true, note: tr('année {0}', [b['year']])),
            Kpi(label: tr('Acquis'), value: tr('{0} j', [b['acquired']]), icon: Symbols.add_circle_rounded),
            Kpi(label: tr('Pris'), value: tr('{0} j', [b['taken']]), icon: Symbols.remove_circle_rounded),
            Kpi(label: tr('En attente'), value: tr('{0} j', [b['pending']]), icon: Symbols.hourglass_top_rounded),
          ],
        ),
        SectionTitle(tr('Demandes du personnel')),
        RowsCard(
          empty: tr('Aucune demande pour l\'instant.'),
          children: [
            for (final r in requests)
              InfoRow(
                leading: Icon(staffKind(r['kind'] as String?).icon, color: AppColors.navy),
                label: staffKind(r['kind'] as String?).label,
                sub: [
                  if (r['startDate'] != null)
                    r['endDate'] == r['startDate'] || r['endDate'] == null ? date(r['startDate'] as String) : tr('du {0} au {1}', [date(r['startDate'] as String), date(r['endDate'] as String)]),
                  tr('envoyée le {0}', [date((r['createdAt'] as String).substring(0, 10))]),
                ].join(' · '),
                trailing: StatusPill(
                  trServer(r['statusLabel'] as String?),
                  dense: true,
                  tone: switch (r['status']) {
                    'approved' => PillTone.success,
                    'pending' => PillTone.warning,
                    'refused' => PillTone.danger,
                    _ => PillTone.neutral,
                  },
                ),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StaffRequestsScreen())),
              ),
          ],
        ),
      ],
    );
  }

  Widget _details(Json hr) {
    final e = hr['employee'] as Json;
    final smig = hr['smig'] as int;
    final salary = e['monthlySalary'] as int?;
    final slips = [...(hr['months'] as List).cast<Json>()]..sort((x, y) => (x['month'] as String).compareTo(y['month'] as String));
    final paid = slips.where((m) => m['net'] != null).toList();
    Future<void> editContract() async {
      final saved = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _DetailsSheet(hr: hr, api: SessionScope.api(context)),
      );
      if (saved == true) _reload();
    }

    const gap = SizedBox(height: Space.m);
    final about = _FactCard(
      title: tr('Informations du salarié'),
      onEdit: _editInfo,
      facts: [
        (tr('Poste'), e['role'] == null ? '—' : trServer(e['role'] as String), null),
        (tr('Téléphone'), e['phone'] == null ? '—' : ltr(e['phone'] as String), null),
        (tr('N° CNSS'), e['cnssNumber'] as String? ?? tr('à renseigner'), null),
        (tr('Situation'), e['headOfFamily'] == true ? tr('Chef de famille') : tr('Non chef de famille'), tr('{0} enfant(s) à charge', [e['children']])),
        (tr('Fin de la période d\'essai'), e['trialEnd'] == null ? '—' : _day(e['trialEnd'] as String), null),
        (tr('Certificat ou visite médicale'), e['medicalDue'] == null ? '—' : _day(e['medicalDue'] as String), tr('date à laquelle le renouveler')),
      ],
    );
    final contract = _FactCard(
      title: tr('Contrat et salaire'),
      onEdit: editContract,
      editHint: tr('Modifier le contrat, les primes et les dates de suivi'),
      facts: [
        (tr('Contrat'), trServer(e['contractLabel'] as String?), e['contractEnd'] == null ? null : tr('jusqu\'au {0}', [_day(e['contractEnd'] as String)])),
        (tr('Catégorie'), e['category'] == null ? '—' : trServer(e['category'] as String), null),
        (tr('Date d\'entrée'), e['hiredOn'] == null ? '—' : _day(e['hiredOn'] as String), e['seniorityMonths'] == null ? null : tr('{0} mois d\'ancienneté', [e['seniorityMonths']])),
        (tr('Salaire convenu'), salary == null ? '—' : dt(salary), e['salaryBasis'] == 'gross' ? tr('en brut') : tr('en net')),
        (tr('Horaire'), e['weeklyHours'] == null ? '—' : tr('{0} h par semaine', [e['weeklyHours']]), null),
        (tr('Indemnité de transport'), dt(e['transportAllowance'] as int), tr('par mois, au prorata des jours payés')),
        (tr('Prime de présence'), dt(e['attendanceBonus'] as int), tr('perdue en cas d\'absence non justifiée')),
      ],
      notes: [
        if (hr['gridWarning'] != null) Notice(trServer(hr['gridWarning'] as String?), tone: Tone.warn, icon: Symbols.table_chart_rounded),
        if (salary != null && e['salaryBasis'] == 'gross' && salary < smig) Notice(tr('Le salaire brut est sous le SMIG de référence ({0}). Vérifiez le contrat.', [dt(smig)]), tone: Tone.warn, icon: Symbols.warning_rounded),
      ],
    );
    final chart = paid.length < 2
        ? null
        : CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(header: true, child: Text(tr('Net à payer, mois par mois'), style: TypeScale.h2)),
                const SizedBox(height: Space.s),
                TrendChart(
                  values: [for (final m in paid) (m['net'] as int).toDouble()],
                  labels: [for (final m in paid) date('${m['month']}-01').split(' ').last],
                  tips: [for (final m in paid) capitalize(trServer(m['label'] as String))],
                  height: 150,
                  semantics: tr('Net à payer, mois par mois'),
                ),
              ],
            ),
          );
    final month = _MonthVariables(employee: e, onChanged: _reload);
    final raises = _SalaryChanges(hr: hr, onChanged: _reload);
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 900
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [about, gap, contract, gap, if (chart != null) ...[chart, gap], month, gap, raises],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [about, gap, contract]),
                ),
                const SizedBox(width: Space.m),
                Expanded(
                  flex: 2,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (chart != null) ...[chart, gap], month, gap, raises]),
                ),
              ],
            ),
    );
  }
}

/// Carte d'informations : le libellé au-dessus de la valeur, deux ou trois par ligne, et « Modifier » dans le coin.
class _FactCard extends StatelessWidget {
  const _FactCard({required this.title, required this.facts, required this.onEdit, this.editHint, this.notes = const []});

  final String title;

  /// Libellé, valeur, précision.
  final List<(String, String, String?)> facts;
  final VoidCallback onEdit;
  final String? editHint;
  final List<Widget> notes;

  @override
  Widget build(BuildContext context) => CardBox(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(header: true, child: Text(title, style: TypeScale.h2)),
            ),
            Tooltip(
              message: editHint ?? tr('Modifier'),
              child: TextButton.icon(onPressed: onEdit, icon: const Icon(Symbols.edit_rounded, size: 18), label: Text(tr('Modifier'))),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        LayoutBuilder(
          builder: (context, box) {
            final columns = box.maxWidth >= 560 ? 3 : 2;
            final width = (box.maxWidth - Space.m * (columns - 1)) / columns;
            return Wrap(
              spacing: Space.m,
              runSpacing: Space.m,
              children: [
                for (final (label, value, sub) in facts)
                  SizedBox(
                    width: width,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: TypeScale.small),
                        Text(value, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
                        if (sub != null) Text(sub, style: TypeScale.small),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        for (final n in notes) ...[const SizedBox(height: Space.s), n],
      ],
    ),
  );
}

/// Éléments variables du mois : heures supplémentaires et prime exceptionnelle, ajoutées au bulletin.
class _MonthVariables extends StatelessWidget {
  const _MonthVariables({required this.employee, required this.onChanged});

  final Json employee;
  final VoidCallback onChanged;

  Future<void> _edit(BuildContext context) async {
    final api = SessionScope.api(context);
    var month = currentMonth();
    final hoursCtl = TextEditingController();
    final bonusCtl = TextEditingController();
    final labelCtl = TextEditingController();
    Future<void> load(String m) async {
      final slip = await api.get('/api/payroll/${employee['id']}/payslip', {'month': m}) as Json;
      final extra = (slip['extra'] as Json?) ?? const {};
      final minutes = extra['overtimeMinutes'] as int? ?? 0;
      hoursCtl.text = minutes == 0 ? '' : decimal(minutes / 60, digits: 2);
      bonusCtl.text = (extra['bonus'] as int? ?? 0) == 0 ? '' : dtInput(extra['bonus'] as int);
      labelCtl.text = extra['bonusLabel'] as String? ?? '';
    }

    try {
      await load(month);
    } catch (_) {}
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(tr('Éléments variables du mois')),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await pickMonth(ctx, month);
                    if (picked == null) return;
                    try {
                      await load(picked);
                    } catch (_) {}
                    setLocal(() => month = picked);
                  },
                  icon: const Icon(Symbols.calendar_month_rounded, size: 18),
                  label: Text(tr('Mois : {0}', [monthLabel(month)])),
                ),
                const SizedBox(height: Space.s),
                TextField(
                  controller: hoursCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Heures supplémentaires du mois'), helperText: tr('payées 125 % (75 % de plus au-delà de 48 h)')),
                ),
                const SizedBox(height: Space.s),
                MoneyField(controller: bonusCtl, label: tr('Prime du mois (DT brut)'), required: false),
                const SizedBox(height: Space.s),
                TextField(
                  controller: labelCtl,
                  decoration: InputDecoration(labelText: tr('Nom de la prime'), hintText: tr('ex. Prime de rendement')),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
            FilledButton(
              onPressed: () async {
                try {
                  await api.put('/api/payroll/${employee['id']}/extras', {
                    'month': month,
                    'overtimeHours': double.tryParse(hoursCtl.text.trim().replaceAll(',', '.')) ?? 0,
                    'bonus': (parseDt(bonusCtl.text) ?? 0) / 1000,
                    'bonusLabel': labelCtl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (err) {
                  if (ctx.mounted) showError(ctx, err);
                }
              },
              child: Text(tr('Enregistrer')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      if (context.mounted) showDone(context, tr('Éléments du mois enregistrés : le bulletin est recalculé.'));
      onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (employee['leftOn'] != null || (employee['monthlySalary'] == null && employee['dailyRate'] == null)) return const SizedBox.shrink();
    return Surface(
      child: Row(
        children: [
          Icon(Symbols.add_card_rounded, color: AppColors.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Éléments variables du mois'), style: TypeScale.plex(16, weight: FontWeight.w600)),
                Text(tr('Heures supplémentaires et primes, ajoutées au bulletin du mois choisi.'), style: TypeScale.small),
              ],
            ),
          ),
          TextButton.icon(onPressed: () => _edit(context), icon: const Icon(Symbols.edit_rounded, size: 18), label: Text(tr('Renseigner'))),
        ],
      ),
    );
  }
}

/// Récapitulatif du coût d'une augmentation : ce que touche le salarié et ce que paie le café.
class _RaiseCost extends StatelessWidget {
  const _RaiseCost({required this.cost});

  final Json cost;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final d = cost['diff'] as Json;
    final before = cost['before'] as Json;
    final after = cost['after'] as Json;
    final grossRate = (before['gross'] as int) == 0 ? null : 100 * (d['gross'] as int) / (before['gross'] as int);
    Widget header() => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          const Expanded(child: SizedBox()),
          for (final h in [tr('Aujourd\'hui'), tr('Avec la hausse'), tr('Différence')])
            Expanded(
              child: Text(
                h,
                textAlign: TextAlign.right,
                style: TypeScale.small.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
    Widget section(String title, String sub) => Padding(
      padding: const EdgeInsets.only(top: Space.m, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: p.primary),
          ),
          Text(sub, style: TypeScale.small),
        ],
      ),
    );
    Widget line(String label, String key, {bool bold = false, Color? color, String sign = '+'}) {
      final v = d[key] as int;
      final style = TypeScale.plex(14, weight: bold ? FontWeight.w600 : FontWeight.w400);
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.border)),
        ),
        child: Row(
          children: [
            Expanded(child: Text(label, style: style)),
            Expanded(
              child: Text(dt(before[key] as int), textAlign: TextAlign.right, style: style),
            ),
            Expanded(
              child: Text(dt(after[key] as int), textAlign: TextAlign.right, style: style),
            ),
            Expanded(
              child: Text(
                v == 0 ? '—' : '${v > 0 ? sign : '−'}${dt(v.abs())}',
                textAlign: TextAlign.right,
                style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: v == 0 ? null : color),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // L'essentiel en trois chiffres
        ResponsiveGrid(
          children: [
            StatCard(label: tr('Coût en plus par mois'), value: dt(d['employerCost'] as int), note: tr('pour l\'établissement, charges comprises'), noteColor: AppColors.danger),
            StatCard(label: tr('Par jour'), value: dt(cost['perDay'] as int), note: tr('sur 26 jours travaillés')),
            StatCard(label: tr('Par an'), value: dt(cost['perYear'] as int), note: tr('12 mois')),
          ],
        ),
        const SizedBox(height: Space.m),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Le calcul complet'), style: TypeScale.plex(17, weight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(tr('La paie de {0}{1}, refaite avec le nouveau salaire.', [cost['referenceLabel'], cost['referenceClosed'] == true ? tr(' (bulletin clôturé)') : '']), style: TypeScale.small),
              const SizedBox(height: Space.s),
              header(),
              section(tr('Le salaire'), tr('Ce que le contrat prévoit et ce que touche le salarié')),
              line(tr('Salaire brut'), 'gross'),
              line(tr('Net touché par le salarié'), 'net', bold: true, color: AppColors.ok),
              section(tr('Retenues sur le salaire'), tr('Prises sur le brut, versées par l\'employeur à la CNSS et aux impôts')),
              line(tr('CNSS salarié'), 'cnss'),
              line(tr('Impôt sur le revenu (IRPP)'), 'irpp'),
              line(tr('Contribution sociale (CSS)'), 'css'),
              section(tr('Charges de l\'employeur'), tr('Payées en plus du brut par l\'employeur')),
              line(tr('CNSS employeur'), 'cnssEmployer', color: AppColors.danger),
              line(tr('Accident du travail'), 'workAccident', color: AppColors.danger),
              line(tr('Formation professionnelle (TFP)'), 'tfp', color: AppColors.danger),
              line(tr('Logement social (FOPROLOS)'), 'foprolos', color: AppColors.danger),
              const SizedBox(height: Space.s),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: Space.s),
                decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(Radii.field)),
                child: line(tr('Coût total pour l\'établissement'), 'employerCost', bold: true, color: AppColors.danger),
              ),
              const SizedBox(height: Space.m),
              Text(
                [
                  tr('Le salarié touche {0} de plus par mois ; l\'établissement paie {1} de plus.', [dt(d['net'] as int), dt(d['employerCost'] as int)]),
                  if (grossRate != null) tr('Hausse du brut : {0} %.', [grossRate.toStringAsFixed(1).replaceAll('.', ',')]),
                ].join(' '),
                style: TypeScale.plex(14, weight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  trServer(cost['note'] as String?),
                  if (cost['rates'] != null) tr('Barème : {0}.', [cost['rates']]),
                ].join(' '),
                style: TypeScale.small,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Augmentations prévues d'un salarié : le nouveau salaire s'applique tout seul le mois venu.
class _SalaryChanges extends StatelessWidget {
  const _SalaryChanges({required this.hr, required this.onChanged});

  final Json hr;
  final VoidCallback onChanged;

  Future<void> _add(BuildContext context) async {
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _RaiseScreen(employee: hr['employee'] as Json)));
    if (ok == true) onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final e = hr['employee'] as Json;
    final changes = ((hr['salaryChanges'] as List?) ?? const []).cast<Json>();
    if (e['leftOn'] != null || e['dailyRate'] != null || e['monthlySalary'] == null) return const SizedBox.shrink();
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Trend.up, color: AppColors.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tr('Augmentations'), style: TypeScale.plex(16, weight: FontWeight.w600)),
              ),
              TextButton.icon(onPressed: () => _add(context), icon: const Icon(Symbols.add_rounded, size: 18), label: Text(tr('Prévoir'))),
            ],
          ),
          if (changes.isEmpty)
            Text(tr('Prévoyez un nouveau salaire à une date : il s\'appliquera tout seul à la paie de ce mois-là.'), style: TypeScale.small)
          else
            for (final c in changes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(c['applied'] == true ? Symbols.check_circle_rounded : Symbols.schedule_rounded, color: c['applied'] == true ? AppColors.ok : AppColors.warn),
                title: Text('${dt(c['previousSalary'] as int? ?? 0)} → ${dt(c['salary'] as int)}'),
                subtitle: Text(
                  [
                    c['applied'] == true ? tr('appliqué depuis {0}', [c['monthLabel']]) : tr('à partir de {0}', [c['monthLabel']]),
                    if (c['note'] != null) c['note'] as String,
                  ].join(' · '),
                ),
                trailing: c['applied'] == true
                    ? null
                    : IconButton(
                        tooltip: tr('Supprimer'),
                        icon: const Icon(Symbols.delete_rounded, size: 20),
                        onPressed: () async {
                          await SessionScope.api(context).delete('/api/payroll/salary-changes/${c['id']}');
                          onChanged();
                        },
                      ),
              ),
        ],
      ),
    );
  }
}

String capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class _DetailsSheet extends StatefulWidget {
  const _DetailsSheet({required this.hr, required this.api});

  final Json hr;
  final Api api;

  @override
  State<_DetailsSheet> createState() => _DetailsSheetState();
}

class _DetailsSheetState extends State<_DetailsSheet> {
  late final Json _e = widget.hr['employee'] as Json;
  late final _category = TextEditingController(text: _e['category'] as String? ?? '');
  late final _transport = TextEditingController(text: dtInput(_e['transportAllowance'] as int));
  late final _presence = TextEditingController(text: dtInput(_e['attendanceBonus'] as int));
  late String _type = _e['contractType'] as String;
  late String? _end = _e['contractEnd'] as String?;
  late String? _trialEnd = _e['trialEnd'] as String?;
  late String? _medicalDue = _e['medicalDue'] as String?;
  bool _applyGrid = false;
  late final List<Json> _grid = ((widget.hr['salaryGrid'] as List?) ?? const []).cast<Json>();

  Json? get _gridRow {
    final code = _category.text.trim().toLowerCase();
    for (final g in _grid) {
      if ((g['code'] as String).toLowerCase() == code) return g;
    }
    return null;
  }

  @override
  void dispose() {
    _category.dispose();
    _transport.dispose();
    _presence.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final saved = await widget.api.put('/api/payroll/${_e['id']}/details', {
      'category': _category.text.trim(),
      'contractType': _type,
      'contractEnd': _type == 'cdi' ? null : _end,
      'transportAllowance': double.tryParse(_transport.text.replaceAll(',', '.').replaceAll(' ', '')) ?? 0,
      'attendanceBonus': double.tryParse(_presence.text.replaceAll(',', '.').replaceAll(' ', '')) ?? 0,
      'applyGrid': _applyGrid && _gridRow != null,
      'trialEnd': _trialEnd,
      'medicalDue': _medicalDue,
    }) as Json;
    if (!mounted) return;
    final warnings = ((saved['warnings'] as List?) ?? const []).cast<String>();
    showDone(context, warnings.isEmpty ? tr('Fiche enregistrée.') : trServer(warnings.first));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final contracts = (widget.hr['contracts'] as List).cast<Json>();
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Contrat et primes'), style: AppText.h2),
            const SizedBox(height: 12),
            Text(tr('Type de contrat'), style: TypeScale.small),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in contracts) ChoiceChip(label: Text(trServer(c['label'] as String?)), selected: _type == c['value'], onSelected: (_) => setState(() => _type = c['value'] as String)),
              ],
            ),
            if (_type != 'cdi') ...[const SizedBox(height: 12), DateField(label: tr('Fin du contrat'), value: _end, onChanged: (v) => setState(() => _end = v), clearable: true)],
            const SizedBox(height: 12),
            TextField(
              controller: _category,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: tr('Catégorie / qualification (sur le bulletin)'), hintText: tr('ex. Vendeur – catégorie 3')),
            ),
            if (_grid.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in _grid)
                    ChoiceChip(
                      label: Text([g['code'], if ((g['label'] as String).isNotEmpty) trServer(g['label'] as String)].join(' · ')),
                      selected: identical(_gridRow, g),
                      onSelected: (_) => setState(() {
                        _category.text = g['code'] as String;
                        _applyGrid = true;
                      }),
                    ),
                ],
              ),
              if (_gridRow != null)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _applyGrid,
                  onChanged: (v) => setState(() => _applyGrid = v ?? false),
                  title: Text(tr('Appliquer les primes du barème (transport {0}, présence {1})', [dt(_gridRow!['transportAllowance'] as int), dt(_gridRow!['attendanceBonus'] as int)])),
                  subtitle: Text(tr('Minimum de la catégorie : {0} brut', [dt(_gridRow!['minGross'] as int)])),
                ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _transport,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Indemnité de transport par mois (DT)'), helperText: tr('Convention des cafés et restaurants : souvent 36,112 DT')),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _presence,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Prime de présence par mois (DT)')),
            ),
            const SizedBox(height: 12),
            DateField(label: tr('Fin de la période d\'essai'), value: _trialEnd, onChanged: (v) => setState(() => _trialEnd = v), clearable: true),
            const SizedBox(height: 12),
            DateField(label: tr('Certificat ou visite médicale à renouveler le'), value: _medicalDue, onChanged: (v) => setState(() => _medicalDue = v), clearable: true),
            const SizedBox(height: 4),
            Text(tr('Mhasbi vous prévient 30 jours avant ces dates.'), style: TypeScale.small),
            const SizedBox(height: 16),
            ActionButton(label: tr('Enregistrer'), icon: Symbols.check_rounded, onPressed: _save),
          ],
        ),
      ),
    );
  }
}

/// Informations de l'employeur portées sur les bulletins, les attestations et les contrats.
Future<void> showEmployerSheet(BuildContext context) async {
  final api = SessionScope.api(context);
  final data = await api.get('/api/payroll/employer') as Json;
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _EmployerSheet(data: data, api: api),
  );
}

class _EmployerSheet extends StatefulWidget {
  const _EmployerSheet({required this.data, required this.api});

  final Json data;
  final Api api;

  @override
  State<_EmployerSheet> createState() => _EmployerSheetState();
}

class _EmployerSheetState extends State<_EmployerSheet> {
  late final _address = TextEditingController(text: widget.data['address'] as String? ?? '');
  late final _cnss = TextEditingController(text: widget.data['employerCnss'] as String? ?? '');
  late final _tax = TextEditingController(text: widget.data['taxId'] as String? ?? '');
  late final _at = TextEditingController(text: widget.data['workAccidentRate']?.toString().replaceAll('.', ',') ?? '');

  @override
  void dispose() {
    for (final c in [_address, _cnss, _tax, _at]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final rate = _at.text.trim().isEmpty ? null : double.tryParse(_at.text.trim().replaceAll(',', '.'));
    await widget.api.put('/api/payroll/employer', {'address': _address.text.trim(), 'employerCnss': _cnss.text.trim(), 'taxId': _tax.text.trim(), 'workAccidentRate': rate});
    if (!mounted) return;
    showDone(context, tr('Informations employeur enregistrées.'));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Informations employeur'), style: AppText.h2),
          const SizedBox(height: 4),
          Text(tr('Elles apparaissent sur les bulletins de paie, les attestations et les contrats.'), style: TypeScale.small),
          const SizedBox(height: 12),
          TextField(
            controller: _address,
            decoration: InputDecoration(labelText: tr('Adresse de l\'établissement')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tax,
            decoration: InputDecoration(labelText: tr('Matricule fiscal')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _cnss,
            decoration: InputDecoration(labelText: tr('N° d\'affiliation CNSS employeur')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _at,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: tr('Taux accident du travail (%)'),
              helperText: tr('Laissez vide pour le taux moyen de {0} %. Votre taux figure sur vos déclarations CNSS.', [decimal(widget.data['defaultWorkAccidentRate'] as num)]),
            ),
          ),
          const SizedBox(height: 16),
          ActionButton(label: tr('Enregistrer'), icon: Symbols.check_rounded, onPressed: _save),
        ],
      ),
    ),
  );
}

/// Formulaire du contrat de travail : employeur, salarié, durée, poste, horaire et salaire → document à signer, en arabe ou en français.
class ContractFormScreen extends StatefulWidget {
  const ContractFormScreen({super.key, required this.hr});

  final Json hr;

  @override
  State<ContractFormScreen> createState() => _ContractFormScreenState();
}

class _ContractFormScreenState extends State<ContractFormScreen> {
  late final Json _e = widget.hr['employee'] as Json;
  late final Json _employer = widget.hr['employer'] as Json;
  final _c = <String, TextEditingController>{};
  final _d = <String, String?>{};
  String _type = 'cdd';
  int _months = 3;
  bool _renewable = true;
  bool _representative = false;
  int _hours = 48;
  String _basis = 'net';
  String? _cddReason;
  bool _reading = false;
  List<String> _uncertain = const [];

  /// Langue du contrat choisie à la main ; sinon celle de l'écriture du nom du salarié
  String? _langChoice;
  String get _lang => _langChoice ?? (RegExp(r'[\u0600-\u06FF]').hasMatch(_field('employeeName').text) ? 'ar' : 'fr');
  late String _shownLang;

  /// Valeurs par défaut qui suivent la langue du contrat (laissées si on les a changées)
  static const _defaults = {'employeeNationality': ('تونسي', 'tunisienne'), 'court': ('تونس', 'Tunis'), 'signPlace': ('تونس', 'Tunis')};

  void _followLanguage() {
    final lang = _lang;
    if (lang == _shownLang) return;
    for (final e in _defaults.entries) {
      final c = _field(e.key);
      final (ar, fr) = e.value;
      if (c.text == (lang == 'ar' ? fr : ar)) c.text = lang == 'ar' ? ar : fr;
    }
    setState(() => _shownLang = lang);
  }

  TextEditingController _field(String key, [String? initial]) => _c.putIfAbsent(key, () => TextEditingController(text: initial ?? ''));

  @override
  void initState() {
    super.initState();
    _field('cafeName', _employer['name'] as String? ?? '');
    _field('cafeAddress', _employer['address'] as String? ?? '');
    _field('employeeName', _e['name'] as String? ?? '');
    _field('employeeNationality', 'تونسي');
    _field('job', _e['role'] as String? ?? '');
    _field('employeeCategory', _e['category'] as String? ?? '');
    _field('salary', _e['monthlySalary'] == null ? '' : dtInput(_e['monthlySalary'] as int));
    _field('noticeDays', '3');
    _field('restDays', '1');
    _field('court', 'تونس');
    _field('signPlace', 'تونس');
    _hours = (_e['weeklyHours'] as int?) == 40 ? 40 : 48;
    _basis = _e['salaryBasis'] as String? ?? 'net';
    // Nouveau contrat : aujourd'hui ; renouvellement : le lendemain de la fin du contrat en cours
    final end = parseDate(_e['contractEnd'] as String?);
    final today = DateTime.now();
    _d['startDate'] = isoDate(end != null && !end.isBefore(DateTime(today.year, today.month, today.day).subtract(const Duration(days: 31))) ? end.add(const Duration(days: 1)) : today);
    if (_e['contractType'] == 'cdi') _type = 'cdi';
    _shownLang = 'ar';
    _followLanguage();
    _field('employeeName').addListener(_followLanguage);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final name = _field('employerName');
    if (name.text.isEmpty) name.text = SessionScope.of(context).me?.displayName ?? '';
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? get _end {
    final start = parseDate(_d['startDate']);
    if (start == null) return null;
    final end = DateTime(start.year, start.month + _months, start.day).subtract(const Duration(days: 1));
    return isoDate(end);
  }

  Future<void> _pick(String key, {int firstYear = 1940}) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: parseDate(_d[key]) ?? (key.contains('Birth') ? DateTime(now.year - 25) : now),
      firstDate: DateTime(firstYear),
      lastDate: DateTime(now.year + 3),
      locale: const Locale('fr'),
    );
    if (picked != null) setState(() => _d[key] = isoDate(picked));
  }

  Future<void> _generate() async {
    String? t(String k) => _c[k]?.text.trim().isEmpty ?? true ? null : _c[k]!.text.trim();
    final body = <String, Object?>{
      'contractType': _type,
      'cddReason': _type == 'cdd' ? _cddReason : null,
      'startDate': _d['startDate'],
      'endDate': _type == 'cdd' ? _end : null,
      'renewable': _renewable,
      'weeklyHours': _hours,
      'salary': double.tryParse((t('salary') ?? '').replaceAll(',', '.').replaceAll(' ', '')),
      'salaryBasis': _basis,
      'trialMonths': int.tryParse(t('trialMonths') ?? '') ?? 0,
      'restDays': int.tryParse(t('restDays') ?? '') ?? 1,
      'noticeDays': int.tryParse(t('noticeDays') ?? '') ?? 3,
      'signDate': _d['signDate'] ?? isoDate(DateTime.now()),
      'language': _lang,
      for (final k in _c.keys) k: t(k),
      for (final k in _d.keys) k: _d[k],
    };
    body['salary'] = double.tryParse((t('salary') ?? '').replaceAll(',', '.').replaceAll(' ', ''));
    body['trialMonths'] = int.tryParse(t('trialMonths') ?? '') ?? 0;
    body['restDays'] = int.tryParse(t('restDays') ?? '') ?? 1;
    body['noticeDays'] = int.tryParse(t('noticeDays') ?? '') ?? 3;
    body['endDate'] = _type == 'cdd' ? _end : null;
    body['cddReason'] = _type == 'cdd' ? _cddReason : null;
    if (!_representative) {
      body.removeWhere((k, _) => k.startsWith('representative'));
    }
    final bytes = await SessionScope.api(context).postBytes('/api/payroll/${_e['id']}/contract', body);
    if (!mounted) return;
    showDone(context, _type == 'cdd' ? tr('Contrat prêt. La fin du contrat ({0}) est notée : vous serez prévenu 30 jours avant.', [date(_end)]) : tr('Contrat prêt.'));
    if (printHtml(bytes)) return;
    final name = 'contrat-${_e['id']}.html';
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
        fileNameOverrides: [name],
      ),
    );
  }

  /// Photo du recto (obligatoire) ou du verso (facultatif) : appareil photo ou image déjà prise.
  Future<UploadPage?> _shoot(String title, {bool optional = false}) async {
    final source = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(title, style: Theme.of(ctx).textTheme.titleMedium, textAlign: TextAlign.center),
            ),
            ListTile(leading: const Icon(Symbols.photo_camera_rounded), title: Text(tr('Prendre la photo')), onTap: () => Navigator.pop(ctx, ImageSource.camera)),
            ListTile(leading: const Icon(Symbols.image_rounded), title: Text(tr('Choisir une photo déjà prise')), onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
            if (optional) ListTile(leading: const Icon(Symbols.arrow_forward_rounded), title: Text(tr('Pas de verso : lire seulement le recto')), onTap: () => Navigator.pop(ctx, 'skip')),
          ],
        ),
      ),
    );
    if (source is! ImageSource) return null;
    try {
      final f = await ImagePicker().pickImage(source: source, imageQuality: 90, maxWidth: 2400);
      if (f == null) return null;
      final name = f.name.toLowerCase();
      final type = f.mimeType ?? (name.endsWith('.png') ? 'image/png' : (name.endsWith('.webp') ? 'image/webp' : 'image/jpeg'));
      return UploadPage(f.name, await f.readAsBytes(), type);
    } catch (_) {
      if (mounted) showError(context, ApiException(0, [tr('Impossible d\'ouvrir l\'appareil photo. Vérifiez l\'autorisation dans les réglages du téléphone.')]));
      return null;
    }
  }

  static const _cardLabels = {
    'name': 'Nom et prénom',
    'cin': 'N° carte d\'identité',
    'cinDate': 'Délivrée le',
    'cinPlace': 'Délivrée à',
    'birthDate': 'Date de naissance',
    'address': 'Adresse',
    'nationality': 'Nationalité',
  };

  /// Lit la carte d'identité du salarié et remplit sa partie du formulaire. Les photos ne sont pas gardées.
  Future<void> _readIdCard() async {
    final api = SessionScope.api(context);
    // Loi 2004-63 sur les données personnelles : le salarié est prévenu et donne son accord avant l'envoi de la photo
    final agreed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Accord du salarié')),
        content: Text(
          tr(
            'Les photos de la carte d\'identité sont envoyées à un service de lecture automatique situé hors de Tunisie, puis oubliées : rien n\'est gardé dans Mhasbi. Montrez ce message au salarié et demandez-lui son accord. Sans accord, remplissez le formulaire à la main.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Pas d\'accord : saisie à la main'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Le salarié est d\'accord'))),
        ],
      ),
    );
    if (agreed != true || !mounted) return;
    final front = await _shoot(tr('1/2 · Recto de la carte (le côté avec la photo)'));
    if (front == null || !mounted) return;
    final back = await _shoot(tr('2/2 · Verso de la carte (adresse et date de délivrance)'), optional: true);
    if (!mounted) return;
    setState(() => _reading = true);
    try {
      final r = await api.upload('/api/payroll/${_e['id']}/contract/id-card', [front, ?back], {'consent': '1'}) as Json;
      final f = r['fields'] as Json;
      var filled = 0;
      setState(() {
        for (final entry in {'name': 'employeeName', 'cin': 'employeeCin', 'cinPlace': 'employeeCinPlace', 'address': 'employeeAddress'}.entries) {
          final v = f[entry.key] as String?;
          if (v != null && v.isNotEmpty) {
            _field(entry.value).text = v;
            filled++;
          }
        }
        final nationality = f['nationality'] as String?;
        if (nationality != null && !nationality.startsWith('تونس')) _field('employeeNationality').text = nationality;
        for (final entry in {'birthDate': 'employeeBirthDate', 'cinDate': 'employeeCinDate'}.entries) {
          final v = f[entry.key] as String?;
          if (v != null) {
            _d[entry.value] = v;
            filled++;
          }
        }
        _uncertain = [for (final k in (r['uncertain'] as List? ?? const [])) tr(_cardLabels[k] ?? k as String)];
      });
      if (!mounted) return;
      showDone(
        context,
        filled == 0 ? tr('Rien n\'a pu être lu : remplissez le formulaire à la main.') : tr('Carte lue : {0} informations remplies. Vérifiez-les avant de préparer le contrat.', [filled]),
      );
    } on ApiException catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Widget _idCardReader() => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: _reading ? null : _readIdCard,
          icon: _reading ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Symbols.id_card_rounded),
          label: Text(_reading ? tr('Lecture de la carte…') : tr('Prendre en photo la carte d\'identité du salarié')),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            tr('Mhasbi lit la carte et remplit les cases ci-dessous. La photo n\'est pas gardée.'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.muted),
            textAlign: TextAlign.center,
          ),
        ),
        if (_uncertain.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Notice(tr('À vérifier, lu avec un doute : {0}.', [_uncertain.join(', ')]), tone: Tone.warn, icon: Symbols.visibility_rounded),
          ),
      ],
    ),
  );

  Widget _text(String key, String label, {String? hint, bool rtl = false, TextInputType? keyboard}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: _field(key),
      keyboardType: keyboard,
      textDirection: rtl && _lang == 'ar' ? TextDirection.rtl : null,
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );

  Widget _date(String key, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: InkWell(
      onTap: () => _pick(key),
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Symbols.calendar_month_rounded)),
        child: Text(_d[key] == null ? '—' : date(_d[key], long: true)),
      ),
    ),
  );

  Widget _person(String prefix, {bool birth = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _text('${prefix}Name', tr('Nom et prénom (comme sur la carte d\'identité)'), rtl: true),
      if (birth) ...[_text('${prefix}Nationality', tr('Nationalité'), rtl: true), _date('${prefix}BirthDate', tr('Date de naissance'))],
      Row(
        children: [
          Expanded(child: _text('${prefix}Cin', tr('N° carte d\'identité'), keyboard: TextInputType.number)),
          const SizedBox(width: 12),
          Expanded(child: _date('${prefix}CinDate', tr('Délivrée le'))),
        ],
      ),
      _text('${prefix}CinPlace', tr('Délivrée à'), hint: 'تونس', rtl: true),
      _text('${prefix}Address', tr('Adresse'), rtl: true),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: Text(tr('Contrat de travail'))),
    body: PageBody(
      children: [
        PageHeader(title: tr('Contrat de {0}', [_e['name']]), subtitle: tr('Remplissez le formulaire : Mhasbi prépare le contrat, prêt à imprimer et à signer.')),
        Notice(
          tr('Les numéros de carte d\'identité servent seulement à remplir le document : ils ne sont pas enregistrés. Écrivez les noms, les adresses et le poste dans la langue du contrat.'),
          tone: Tone.info,
          icon: Symbols.lock_rounded,
        ),
        SectionTitle(tr('Langue du contrat')),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'ar', label: Text(tr('En arabe'))),
                  ButtonSegment(value: 'fr', label: Text(tr('En français'))),
                ],
                selected: {_lang},
                onSelectionChanged: (v) {
                  _langChoice = v.first;
                  _followLanguage();
                },
              ),
              const SizedBox(height: 6),
              Text(
                _langChoice == null
                    ? tr('Choisie d\'après l\'écriture du nom du salarié : nom en arabe, contrat en arabe ; nom en français, contrat en français.')
                    : tr('Choisie à la main. Le texte du contrat est le même dans les deux langues.'),
                style: TypeScale.small,
              ),
            ],
          ),
        ),
        SectionTitle(tr('1. Durée du contrat')),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(label: Text(tr('Durée déterminée (CDD)')), selected: _type == 'cdd', onSelected: (_) => setState(() => _type = 'cdd')),
                  ChoiceChip(label: Text(tr('Durée indéterminée (CDI)')), selected: _type == 'cdi', onSelected: (_) => setState(() => _type = 'cdi')),
                ],
              ),
              const SizedBox(height: 12),
              _date('startDate', tr('Début du contrat')),
              if (_type == 'cdd') ...[
                Text(tr('Durée'), style: TypeScale.small),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in const [1, 3, 6, 12, 24]) ChoiceChip(label: Text(tr('{0} mois', [m])), selected: _months == m, onSelected: (_) => setState(() => _months = m)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(tr('Fin du contrat : {0}. Vous serez prévenu 30 jours avant pour le prolonger.', [date(_end, long: true)]), style: TypeScale.plex(14, weight: FontWeight.w600)),
                SwitchListTile(contentPadding: EdgeInsets.zero, value: _renewable, onChanged: (v) => setState(() => _renewable = v), title: Text(tr('Renouvelable pour la même durée'))),
                Text(tr('Motif du CDD (obligatoire)'), style: TypeScale.small),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final r in ((widget.hr['cddReasons'] as List?) ?? const []).cast<Json>())
                      ChoiceChip(label: Text(trServer(r['label'] as String?)), selected: _cddReason == r['value'], onSelected: (_) => setState(() => _cddReason = r['value'] as String)),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              _text('trialMonths', tr('Période d\'essai (mois, facultatif, 6 au plus)'), keyboard: TextInputType.number),
            ],
          ),
        ),
        SectionTitle(tr('2. L\'employeur')),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _person('employer'),
              _text('cafeName', tr('Nom de l\'établissement (comme sur la patente)'), rtl: true),
              Row(
                children: [
                  Expanded(child: _text('cafeCategory', tr('Catégorie de l\'établissement'), hint: '1')),
                  const SizedBox(width: 12),
                  Expanded(flex: 2, child: _text('cafeAddress', tr('Adresse de l\'établissement'), rtl: true)),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _representative,
                onChanged: (v) => setState(() => _representative = v),
                title: Text(tr('Représenté par une autre personne (procuration)')),
              ),
              if (_representative) _person('representative'),
            ],
          ),
        ),
        SectionTitle(tr('3. Le salarié')),
        Surface(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_idCardReader(), _person('employee', birth: true)]),
        ),
        SectionTitle(tr('4. Poste, horaire et salaire')),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _text('job', tr('Poste'), hint: _lang == 'ar' ? 'نادل، قهواجي، طباخ…' : '${trade.list('posts').map((x) => x.toLowerCase()).join(', ')}…', rtl: true),
              _text('employeeCategory', tr('Catégorie dans la convention collective (facultatif)'), hint: '3'),
              _text('duties', tr('Tâches (facultatif)'), hint: _lang == 'ar' ? 'تحضير وتقديم المشروبات، تنظيف المحل…' : tr('accueillir les clients, tenir le poste propre…'), rtl: true),
              Text(tr('Heures par semaine'), style: TypeScale.small),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final h in const [48, 40]) ChoiceChip(label: Text(tr('{0} h', [h])), selected: _hours == h, onSelected: (_) => setState(() => _hours = h)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _text('salary', tr('Salaire mensuel (DT)'), keyboard: const TextInputType.numberWithOptions(decimal: true))),
                  const SizedBox(width: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(label: Text(tr('Net')), selected: _basis == 'net', onSelected: (_) => setState(() => _basis = 'net')),
                      ChoiceChip(label: Text(tr('Brut')), selected: _basis == 'gross', onSelected: (_) => setState(() => _basis = 'gross')),
                    ],
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(tr('Le salaire brut doit atteindre au moins le SMIG pour cet horaire : sinon le contrat est refusé.'), style: TypeScale.small),
              ),
              _text(
                'salaryGrid',
                tr('Référence à la grille des salaires (facultatif)'),
                hint: _lang == 'ar' ? 'لجدول الأجور الملحق بالاتفاقية المشتركة القطاعية للمقاهي' : tr('la grille des salaires annexée à la convention collective des cafés'),
                rtl: true,
              ),
              Row(
                children: [
                  Expanded(child: _text('restDays', tr('Jours de repos par semaine'), keyboard: TextInputType.number)),
                  const SizedBox(width: 12),
                  Expanded(child: _text('noticeDays', tr('Préavis de départ (jours)'), keyboard: TextInputType.number)),
                ],
              ),
            ],
          ),
        ),
        SectionTitle(tr('5. Signature')),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: _text('signPlace', tr('Fait à'), rtl: true)),
                  const SizedBox(width: 12),
                  Expanded(child: _date('signDate', tr('Le'))),
                ],
              ),
              _text('court', tr('Tribunal compétent (ville)'), rtl: true),
            ],
          ),
        ),
        const SizedBox(height: Space.m),
        ActionButton(label: tr('Préparer le contrat à imprimer'), icon: Symbols.print_rounded, onPressed: _generate),
        const SizedBox(height: 6),
        Text(tr('Imprimez-le en deux exemplaires, signés par les deux parties. Faites-le légaliser à la municipalité si besoin.'), style: TypeScale.small, textAlign: TextAlign.center),
      ],
    ),
  );
}

/// Ouvre un document HTML (contrat, attestation, reçu) : impression dans le navigateur, sinon partage.
Future<void> openHtmlDocument(Uint8List bytes, String name) async {
  if (printHtml(bytes)) return;
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
      fileNameOverrides: [name],
    ),
  );
}

/// Tous les contrats de l'équipe : recherche par nom ou poste, filtre en cours / terminés.
class ContractsScreen extends StatefulWidget {
  const ContractsScreen({super.key});

  @override
  State<ContractsScreen> createState() => _ContractsScreenState();
}

class _ContractsScreenState extends State<ContractsScreen> {
  var _loader = GlobalKey<LoaderState<Json>>();
  final _search = TextEditingController();

  /// 0 tous, 1 en cours, 2 terminés ou remplacés
  var _filter = 0;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(Json c) {
    final current = c['status'] == 'current' || c['status'] == 'upcoming';
    if (_filter == 1 && !current) return false;
    if (_filter == 2 && current) return false;
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    final hay = [c['name'], c['job'], c['typeLabel']].whereType<String>().join(' ').toLowerCase();
    return q.split(RegExp(r'\s+')).every(hay.contains);
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async => await api.get('/api/payroll/contracts') as Json,
        builder: (context, data, reload) {
          final all = (data['contracts'] as List).cast<Json>();
          final current = all.where((c) => c['status'] == 'current' || c['status'] == 'upcoming').length;
          final shown = all.where(_matches).toList();
          return PageBody(
            children: [
              PageHeader(title: tr('Tous les contrats'), subtitle: tr('Les contrats préparés dans Mhasbi, pour toute l\'équipe')),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: tr('Chercher : nom du salarié, poste, CDI, CDD'),
                  prefixIcon: const Icon(Symbols.search_rounded),
                  suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: tr('Effacer'), icon: const Icon(Symbols.close_rounded), onPressed: () => setState(_search.clear)),
                ),
              ),
              const SizedBox(height: Space.s),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, label) in [
                    tr('Tous ({0})', [all.length]),
                    tr('En cours ({0})', [current]),
                    tr('Terminés ({0})', [all.length - current]),
                  ].indexed)
                    ChoiceChip(label: Text(label), selected: _filter == i, onSelected: (_) => setState(() => _filter = i)),
                ],
              ),
              const SizedBox(height: Space.m),
              ContractList(
                contracts: shown,
                showName: true,
                empty: all.isEmpty
                    ? tr('Aucun contrat gardé pour l\'instant. Préparez un contrat depuis la fiche d\'un salarié (« Nouveau contrat ») : il sera gardé ici.')
                    : tr('Aucun contrat ne correspond.'),
                onOpenEmployee: (c) async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EmployeeHrScreen(employeeId: c['employeeId'] as int, name: c['name'] as String),
                    ),
                  );
                  setState(() => _loader = GlobalKey());
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Liste de contrats gardés : type, poste, dates, salaire, statut ; bouton pour relire ou réimprimer.
class ContractList extends StatelessWidget {
  const ContractList({super.key, required this.contracts, required this.showName, required this.empty, this.onOpenEmployee});

  final List<Json> contracts;
  final bool showName;
  final String empty;
  final void Function(Json contract)? onOpenEmployee;

  Future<void> _view(BuildContext context, Json c) async {
    final bytes = await SessionScope.api(context).bytes('/api/payroll/contracts/${c['id']}/document');
    await openHtmlDocument(bytes, 'contrat-${c['employeeId']}-${c['startDate']}.html');
  }

  static Tone _tone(String status) => switch (status) {
    'current' => Tone.ok,
    'upcoming' => Tone.info,
    'ended' => Tone.danger,
    _ => Tone.warn,
  };

  @override
  Widget build(BuildContext context) {
    if (contracts.isEmpty) return Notice(empty, tone: Tone.info, icon: Symbols.contract_rounded);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in contracts) ...[
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Symbols.contract_rounded, color: AppColors.navy),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(showName ? '${c['name']} · ${trServer(c['typeLabel'] as String?)}' : trServer(c['typeLabel'] as String?), style: TypeScale.plex(16, weight: FontWeight.w600)),
                    ),
                    Badge2(trServer(c['statusLabel'] as String?), tone: _tone(c['status'] as String)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    if (c['job'] != null) trServer(c['job'] as String),
                    c['endDate'] == null
                        ? tr('depuis le {0}, sans date de fin', [date(c['startDate'] as String)])
                        : tr('du {0} au {1}', [date(c['startDate'] as String), date(c['endDate'] as String)]),
                    tr('salaire {0}', [dt(c['salary'] as int)]),
                    c['language'] == 'ar' ? tr('en arabe') : tr('en français'),
                  ].join(' · '),
                  style: TypeScale.small,
                ),
                if (showName && c['left'] == true) ...[const SizedBox(height: 4), Text(tr('Salarié sorti'), style: TypeScale.small.copyWith(color: AppColors.terracotta))],
                const SizedBox(height: Space.s),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(onPressed: () => _view(context, c), icon: const Icon(Symbols.visibility_rounded, size: 20), label: Text(tr('Voir le contrat'))),
                    if (onOpenEmployee != null)
                      OutlinedButton.icon(onPressed: () => onOpenEmployee!(c), icon: const Icon(Symbols.folder_open_rounded, size: 20), label: Text(tr('Dossier du salarié'))),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.s),
        ],
        Text(tr('À la réimpression, les lignes de la carte d\'identité restent à compléter à la main : Mhasbi ne les garde pas.'), style: TypeScale.small),
      ],
    );
  }
}

/// Prévoir une augmentation, sur une page entière : à gauche le montant et la date,
/// à droite tout le calcul (net, retenues du salarié, charges du café, coût total).
class _RaiseScreen extends StatefulWidget {
  const _RaiseScreen({required this.employee});

  final Json employee;

  @override
  State<_RaiseScreen> createState() => _RaiseScreenState();
}

class _RaiseScreenState extends State<_RaiseScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  var _month = shiftMonth(currentMonth(), 1);
  var _byIncrease = true;
  Json? _cost;
  String? _costFor;
  Object? _error;
  var _saving = false;

  Json get _e => widget.employee;
  int get _current => _e['monthlySalary'] as int? ?? 0;
  String get _basis => _e['salaryBasis'] == 'gross' ? tr('brut') : tr('net');

  int? get _next {
    final typed = parseDt(_amount.text);
    return typed == null ? null : (_byIncrease ? _current + typed : typed);
  }

  void _refresh() {
    final next = _next;
    final key = next == null || next <= 0 ? null : '$next@$_month';
    setState(() {});
    if (key == _costFor) return;
    _costFor = key;
    setState(() => (_cost = null, _error = null));
    if (key == null) return;
    // Petite pause : on attend que la saisie soit finie avant de calculer
    Future<void>.delayed(const Duration(milliseconds: 350), () async {
      if (!mounted || _costFor != key) return;
      try {
        final r = await SessionScope.api(context).post('/api/payroll/${_e['id']}/salary-simulation', {'month': _month, 'salary': next! / 1000});
        if (mounted && _costFor == key) setState(() => _cost = r as Json);
      } catch (err) {
        if (mounted && _costFor == key) setState(() => _error = err);
      }
    });
  }

  Future<void> _save() async {
    final next = _next;
    if (next == null || next <= 0) return;
    final diff = next - _current;
    final reason = _note.text.trim().isNotEmpty ? _note.text.trim() : (_byIncrease ? tr('Augmentation de {0} par mois', [dt(diff)]) : '');
    setState(() => _saving = true);
    try {
      await SessionScope.api(context).post('/api/payroll/${_e['id']}/salary-changes', {'month': _month, 'salary': next / 1000, 'note': reason});
      if (!mounted) return;
      showDone(context, tr('Augmentation prévue à partir du 1er {0}.', [monthLabel(_month)]));
      Navigator.pop(context, true);
    } catch (err) {
      if (mounted) showError(context, err);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final next = _next;
    final diff = next == null ? null : next - _current;
    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('1. Le nouveau salaire'), style: TypeScale.plex(16, weight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(tr('Salaire actuel : {0} {1} par mois, soit {2} par jour (sur 26 jours).', [dt(_current), _basis, dt((_current / 26).round())]), style: TypeScale.small),
              const SizedBox(height: Space.m),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, label: Text(tr('Montant de l\'augmentation'))),
                  ButtonSegment(value: false, label: Text(tr('Nouveau salaire'))),
                ],
                selected: {_byIncrease},
                onSelectionChanged: (v) {
                  _byIncrease = v.first;
                  _amount.clear();
                  _refresh();
                },
              ),
              const SizedBox(height: Space.s),
              MoneyField(
                controller: _amount,
                label: _byIncrease ? tr('Augmentation par mois ({0}, en DT)', [_basis]) : tr('Nouveau salaire par mois ({0}, en DT)', [_basis]),
                onChanged: (_) => _refresh(),
              ),
              const SizedBox(height: Space.m),
              Text(tr('2. À partir de quand'), style: TypeScale.plex(16, weight: FontWeight.w600)),
              const SizedBox(height: Space.xs),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await pickMonth(context, _month);
                  if (picked != null && picked.compareTo(currentMonth()) > 0) {
                    _month = picked;
                    _refresh();
                  }
                },
                icon: const Icon(Symbols.calendar_month_rounded, size: 18),
                label: Text(tr('À partir du 1er {0}', [monthLabel(_month)])),
              ),
              const SizedBox(height: Space.m),
              TextField(
                controller: _note,
                decoration: InputDecoration(labelText: tr('Motif (facultatif)'), hintText: tr('ex. Augmentation annuelle')),
              ),
            ],
          ),
        ),
        if (next != null && diff != null) ...[
          const SizedBox(height: Space.s),
          Notice(
            tr('Nouveau salaire : {0} {1} par mois à partir du 1er {2}. Augmentation : {3} par mois, soit {4} par jour (sur 26 jours).', [
              dt(next),
              _basis,
              monthLabel(_month),
              dt(diff),
              dt((diff / 26).round()),
            ]),
            tone: diff >= 0 ? Tone.ok : Tone.warn,
            icon: Trend.up,
          ),
        ],
        const SizedBox(height: Space.m),
        FilledButton.icon(onPressed: next == null || next <= 0 || _saving ? null : _save, icon: const Icon(Symbols.check_rounded), label: Text(tr('Valider l\'augmentation'))),
      ],
    );
    final Widget result = _cost != null
        ? _RaiseCost(cost: _cost!)
        : Surface(
            child: Padding(
              padding: const EdgeInsets.all(Space.m),
              child: Text(
                _error != null
                    ? (_error is ApiException ? _error.toString() : tr('Une erreur est survenue. Réessayez.'))
                    : (next != null && next > 0
                          ? tr('Calcul du coût pour l\'établissement…')
                          : tr('Tapez le montant : le calcul complet s\'affiche ici (net, retenues, charges de l\'employeur, coût total).')),
                style: TypeScale.small,
              ),
            ),
          );
    return Scaffold(
      appBar: PageBar(title: Text(tr('Augmentation de {0}', [_e['name']]))),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) {
            final wide = c.maxWidth >= 980;
            return SingleChildScrollView(
              padding: const EdgeInsets.all(Space.m),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1200),
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 400, child: form),
                            const SizedBox(width: Space.l),
                            Expanded(child: result),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            form,
                            const SizedBox(height: Space.m),
                            result,
                          ],
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
