import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/xlsx.dart';
import '../ui/widgets.dart';
import 'leak_screen.dart' show LockedPreview;

/// Jours de la semaine, du lundi (1) au dimanche (7).
List<String> _dayNames() => [tr('Lun'), tr('Mar'), tr('Mer'), tr('Jeu'), tr('Ven'), tr('Sam'), tr('Dim')];

/// « Lun–Ven · 08:00–12:00 · plafond 5,000 DT · 1 fois par jour » : les conditions d'un partenaire en une ligne.
String partnerConditions(Json p) {
  final days = (p['days'] as List? ?? const []).cast<int>();
  final names = _dayNames();
  final parts = <String>[
    days.isEmpty ? tr('Tous les jours') : days.map((d) => names[d - 1]).join(', '),
    if (p['startTime'] != null) '${p['startTime']}–${p['endTime']}',
    if (p['cap'] != null) tr('plafond {0}', [dt(p['cap'] as int)]),
    if (p['usesPerDay'] != null) tr('{0} fois par jour', [p['usesPerDay']]),
    if (p['membersOnly'] == true) tr('membres seulement'),
  ];
  return parts.join(' · ');
}

String _scopeLabel(Json p) => switch (p['scope']) {
  'categories' => tr('Sur : {0}', [(p['scopeItems'] as List).map((c) => trServer(c as String)).join(', ')]),
  'articles' => tr('Sur {0} article(s)', [(p['scopeItems'] as List).length]),
  _ => tr('Sur toute la carte'),
};

/// Exemple flouté en formule Essentiel.
final Json _sample = {
  'kpis': {'active': 3, 'monthDiscount': 184500, 'monthUses': 96, 'weekUses': 21, 'toCollect': 420000},
  'partners': [
    {
      'id': 1,
      'name': 'Orange Tunisie',
      'label': '−20 %',
      'code': 'ORANGE20',
      'payment': 'discounted',
      'scope': 'all',
      'scopeItems': [],
      'days': [1, 2, 3, 4, 5],
      'startTime': '08:00',
      'endTime': '18:00',
      'active': true,
      'members': 120,
      'month': {'uses': 54, 'discount': 98200, 'normal': 491000},
      'toCollect': 0,
    },
    {
      'id': 2,
      'name': 'Club de tennis',
      'label': '−2,000 DT',
      'code': 'TENNIS',
      'payment': 'monthly',
      'scope': 'all',
      'scopeItems': [],
      'days': [],
      'active': true,
      'members': 40,
      'month': {'uses': 30, 'discount': 60000, 'normal': 480000},
      'toCollect': 420000,
    },
    {
      'id': 3,
      'name': 'École Pasteur',
      'label': '−10 %',
      'code': 'PASTEUR',
      'payment': 'discounted',
      'scope': 'categories',
      'scopeItems': ['Boissons chaudes'],
      'days': [],
      'active': true,
      'members': 0,
      'month': {'uses': 12, 'discount': 26300, 'normal': 263000},
      'toCollect': 0,
    },
  ],
  'toCollect': [],
  'categories': [],
  'articles': [],
};

/// Enregistre (navigateur) ou partage (téléphone) un fichier fait par le serveur ou sur l'appareil.
Future<void> _saveFile(BuildContext context, Uint8List bytes, String name, String type, String subject) async {
  if (type == 'text/html' && printHtml(bytes)) return;
  if (downloadFile(bytes, name, type)) {
    if (context.mounted) showDone(context, tr('{0} enregistré dans vos téléchargements.', [name]));
    return;
  }
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: type, name: name)],
      fileNameOverrides: [name],
      subject: subject,
    ),
  );
}

/// Partenaires et remises (Carte et salle) : conventions avec des entreprises, clubs ou écoles.
/// Propriétaire et gérant ; l'équipe applique les remises depuis « Compter les ventes ».
class PartnersScreen extends StatelessWidget {
  const PartnersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final api = SessionScope.api(context);
    final locked = !(me?.has('partners') ?? true);
    return Scaffold(
      appBar: Navigator.canPop(context) ? AppBar(toolbarHeight: 48) : null,
      body: locked
          ? LockedPreview(plan: 'Pro', feature: 'partners', child: _content(context, _sample, () async {}))
          : Loader<Json>(load: () async => await api.get('/api/partners') as Json, builder: _content),
    );
  }

  Widget _content(BuildContext context, Json data, Future<void> Function() reload) {
    final kpis = data['kpis'] as Json;
    final partners = (data['partners'] as List).cast<Json>();
    final collect = (data['toCollect'] as List).cast<Json>();
    final active = partners.where((p) => p['active'] == true).toList();

    Future<void> open(Widget screen) async {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
      await reload();
    }

    Future<void> pick(String title, Widget Function(Json) screen) async {
      if (partners.isEmpty) {
        showDone(context, tr('Créez d\'abord un partenaire.'));
        return;
      }
      final chosen = partners.length == 1
          ? partners.first
          : await showModalBottomSheet<Json>(
              context: context,
              showDragHandle: true,
              builder: (sheet) => SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xs),
                      child: Text(title, style: TypeScale.h3),
                    ),
                    for (final p in partners)
                      ListTile(leading: _Logo(p, size: 36), title: Text(p['name'] as String), subtitle: Text('${p['label']} · ${p['code']}'), onTap: () => Navigator.pop(sheet, p)),
                  ],
                ),
              ),
            );
      if (chosen != null) await open(screen(chosen));
    }

    final tiles = [
      ActionCard(
        icon: Symbols.handshake_rounded,
        title: tr('Nouveau partenaire'),
        sub: tr('Entreprise, club, école : la remise en 4 étapes'),
        guideId: 'partners.new',
        onTap: () => open(PartnerEditor(data: data)),
      ),
      ActionCard(
        icon: Symbols.badge_rounded,
        title: tr('Cartes membres'),
        sub: tr('Importer les membres, imprimer les cartes QR'),
        tone: PillTone.accent,
        guideId: 'partners.cards',
        onTap: () => pick(tr('Cartes membres de…'), (p) => PartnerScreen(partner: p, data: data, tab: 1)),
      ),
      ActionCard(
        icon: Symbols.summarize_rounded,
        title: tr('Rapport du mois'),
        sub: tr('Passages, remises, relevé PDF et Excel'),
        tone: PillTone.success,
        guideId: 'partners.report',
        onTap: () => pick(tr('Rapport de…'), (p) => PartnerScreen(partner: p, data: data)),
      ),
    ];

    return PageBody(
      children: [
        PageHeader(
          title: tr('Partenaires et remises'),
          subtitle: tr('Conventions avec des entreprises, clubs ou écoles. Les remises sont retirées de la caisse attendue : jamais comptées comme une fuite.'),
          crumbs: [tr('Carte et salle')],
        ),
        KpiStrip(
          items: [
            Kpi(label: tr('Partenaires actifs'), value: '${kpis['active']}', icon: Symbols.handshake_rounded),
            Kpi(label: tr('Remises du mois'), money: kpis['monthDiscount'] as int, icon: Symbols.sell_rounded, tone: PillTone.accent),
            Kpi(label: tr('Passages du mois'), value: '${kpis['monthUses']}', note: tr('{0} ces 7 jours', [kpis['weekUses']]), icon: Symbols.group_rounded),
            Kpi(
              label: tr('À encaisser'),
              money: kpis['toCollect'] as int,
              icon: Symbols.request_quote_rounded,
              tone: (kpis['toCollect'] as int) > 0 ? PillTone.warning : PillTone.neutral,
              note: tr('Factures mensuelles'),
            ),
          ],
        ),
        const SizedBox(height: Space.l),
        LayoutBuilder(
          builder: (context, box) {
            final columns = box.maxWidth >= 900 ? 3 : (box.maxWidth >= 600 ? 2 : 1);
            return _Grid(columns: columns, children: tiles);
          },
        ),
        const SizedBox(height: Space.l),
        TwoPane(
          main: [
            Text(tr('Partenaires'), style: TypeScale.h2),
            const SizedBox(height: Space.s),
            if (partners.isEmpty)
              EmptyState(
                art: EmptyArt.notebook,
                title: tr('Aucun partenaire'),
                message: tr('Une entreprise voisine, un club, une école : proposez une remise à leurs membres et suivez ce qu\'elle vous rapporte.'),
                action: tr('Nouveau partenaire'),
                onAction: () => open(PartnerEditor(data: data)),
              )
            else
              LayoutBuilder(
                builder: (context, box) => _Grid(
                  columns: box.maxWidth >= 640 ? 2 : 1,
                  children: [
                    for (final p in partners)
                      _PartnerCard(
                        p,
                        onTap: () => open(PartnerScreen(partner: p, data: data)),
                      ),
                  ],
                ),
              ),
          ],
          side: [
            SideCard(
              title: tr('À encaisser'),
              icon: Symbols.request_quote_rounded,
              tone: collect.isEmpty ? PillTone.success : PillTone.warning,
              children: [
                if (collect.isEmpty)
                  Text(tr('Rien à encaisser : aucun partenaire facturé au mois n\'a de passage en attente.'), style: TypeScale.small)
                else
                  for (final c in collect)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(c['name'] as String, style: TypeScale.h3),
                      subtitle: Text(tr('{0} passages depuis le {1}', [c['uses'], date(c['since'] as String)])),
                      trailing: Text(dt(c['amount'] as int), style: TypeScale.number),
                      onTap: () {
                        final p = partners.where((x) => x['id'] == c['partnerId']).firstOrNull;
                        if (p != null) open(PartnerScreen(partner: p, data: data));
                      },
                    ),
              ],
            ),
            const SizedBox(height: Space.m),
            InfoHint(
              tr(
                'L\'équipe applique la remise dans « Compter les ventes », bouton « Vente partenaire » : carte membre, code (ex. ORANGE20) ou téléphone. Sur la carte en ligne, le client coche « J\'ai une remise partenaire ».',
              ),
              title: tr('Comment ça marche'),
            ),
            if (active.length < partners.length) ...[
              const SizedBox(height: Space.m),
              Text(tr('{0} partenaire(s) arrêté(s) : gardés pour l\'historique.', [partners.length - active.length]), style: TypeScale.small),
            ],
          ],
        ),
      ],
    );
  }
}

/// Grille simple : n colonnes de même largeur.
class _Grid extends StatelessWidget {
  const _Grid({required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: i + columns < children.length ? Space.s : 0),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < columns; j++) ...[if (j > 0) const SizedBox(width: Space.s), Expanded(child: i + j < children.length ? children[i + j] : const SizedBox.shrink())],
              ],
            ),
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

/// Logo du partenaire, ou son initiale.
class _Logo extends StatelessWidget {
  const _Logo(this.p, {this.size = 44});

  final Json p;
  final double size;

  @override
  Widget build(BuildContext context) {
    final pal = Palette.current;
    final logo = p['logo'] as String?;
    if (logo != null && logo.startsWith('data:image')) {
      try {
        final bytes = base64Decode(logo.substring(logo.indexOf(',') + 1));
        return ClipRRect(
          borderRadius: BorderRadius.circular(Radii.field),
          child: Container(
            color: Colors.white,
            width: size,
            height: size,
            child: Image.memory(bytes, fit: BoxFit.contain),
          ),
        );
      } catch (_) {}
    }
    final name = (p['name'] as String?) ?? '?';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: pal.accentSoft, borderRadius: BorderRadius.circular(Radii.field)),
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: TypeScale.bricolage(size * .45).copyWith(color: pal.accentInk)),
    );
  }
}

class _PartnerCard extends StatelessWidget {
  const _PartnerCard(this.p, {required this.onTap});

  final Json p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pal = Palette.current;
    final month = p['month'] as Json;
    final active = p['active'] == true;
    final collect = p['toCollect'] as int? ?? 0;
    return Surface(
      onTap: onTap,
      child: Opacity(
        opacity: active ? 1 : .6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _Logo(p),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p['name'] as String, style: TypeScale.h3, maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(tr('Code {0}', [p['code']]), style: TypeScale.small),
                    ],
                  ),
                ),
                StatusPill(p['label'] as String, tone: PillTone.accent, icon: Symbols.sell_rounded),
              ],
            ),
            const SizedBox(height: Space.s),
            Text('${_scopeLabel(p)} · ${partnerConditions(p)}', style: TypeScale.small, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                if (!active) StatusPill(tr('Arrêté'), tone: PillTone.neutral, dense: true),
                StatusPill(p['payment'] == 'monthly' ? tr('Facturé au mois') : tr('Prix remisé'), tone: p['payment'] == 'monthly' ? PillTone.primary : PillTone.neutral, dense: true),
                if ((p['members'] as int? ?? 0) > 0) StatusPill(tr('{0} membres', [p['members']]), icon: Symbols.badge_rounded, dense: true),
                if (collect > 0) StatusPill(tr('À encaisser {0}', [dt(collect)]), tone: PillTone.warning, dense: true),
              ],
            ),
            const Spacer(),
            const SizedBox(height: Space.s),
            Divider(height: 1, color: pal.border),
            const SizedBox(height: Space.xs),
            Text(
              (month['uses'] as int) == 1
                  ? tr('Ce mois : 1 passage · remise {0}', [dt(month['discount'] as int)])
                  : tr('Ce mois : {0} passages · remise {1}', [month['uses'], dt(month['discount'] as int)]),
              style: TypeScale.small.copyWith(color: pal.ink),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Fiche en étapes

/// Création ou modification d'un partenaire, en 4 étapes : qui, la remise, quand, paiement et membres.
class PartnerEditor extends StatefulWidget {
  const PartnerEditor({super.key, required this.data, this.partner});

  /// Réponse de /api/partners : catégories et articles pour la portée de la remise.
  final Json data;
  final Json? partner;

  @override
  State<PartnerEditor> createState() => _PartnerEditorState();
}

class _PartnerEditorState extends State<PartnerEditor> {
  late final Json _p = {...?widget.partner};
  int _step = 0;
  bool _busy = false;

  late final _name = TextEditingController(text: _p['name'] as String? ?? '');
  late final _contact = TextEditingController(text: _p['contactName'] as String? ?? '');
  late final _phone = TextEditingController(text: _p['phone'] as String? ?? '');
  late final _code = TextEditingController(text: _p['code'] as String? ?? '');
  late final _value = TextEditingController(text: _p['discountValue'] == null ? '' : (_p['discountType'] == 'fixed' ? dtInput(_p['discountValue'] as int) : '${_p['discountValue']}'));
  late final _cap = TextEditingController(text: _p['cap'] == null ? '' : dtInput(_p['cap'] as int));
  late final _perDay = TextEditingController(text: _p['usesPerDay'] == null ? '' : '${_p['usesPerDay']}');
  late final _members = TextEditingController();

  late String _type = _p['discountType'] as String? ?? 'percent';
  late String _scope = _p['scope'] as String? ?? 'all';
  late final Set<Object> _items = {...(_p['scopeItems'] as List? ?? const [])};
  late final Set<int> _days = {...(_p['days'] as List? ?? const []).cast<int>()};
  late String? _start = _p['startTime'] as String?;
  late String? _end = _p['endTime'] as String?;
  late String? _startsOn = _p['startsOn'] as String?;
  late String? _endsOn = _p['endsOn'] as String?;
  late String _payment = _p['payment'] as String? ?? 'discounted';
  late bool _membersOnly = _p['membersOnly'] == true;
  late String? _logo = _p['logo'] as String?;

  bool get _editing => widget.partner != null;

  @override
  void initState() {
    super.initState();
    // L'initiale du logo suit le nom tapé
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    for (final c in [_name, _contact, _phone, _code, _value, _cap, _perDay, _members]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _problem(int step) {
    if (step == 0 && _name.text.trim().isEmpty) return tr('Donnez le nom du partenaire.');
    if (step == 1) {
      final v = _type == 'percent' ? int.tryParse(_value.text.trim()) : parseDt(_value.text);
      if (v == null || v <= 0 || (_type == 'percent' && v > 100)) return _type == 'percent' ? tr('Pourcentage de remise : de 1 à 100.') : tr('Indiquez le montant de la remise.');
      if (_scope != 'all' && _items.isEmpty) return tr('Choisissez au moins une catégorie ou un article.');
    }
    if (step == 2 && ((_start == null) != (_end == null))) return tr('Horaires : indiquez le début et la fin, ou aucun des deux.');
    return null;
  }

  Map<String, Object?> _body() => {
    'name': _name.text.trim(),
    'contactName': _contact.text.trim(),
    'phone': _phone.text.trim(),
    if (_code.text.trim().isNotEmpty || _editing) 'code': _code.text.trim(),
    'logo': _logo ?? '',
    'discountType': _type,
    'discountValue': _type == 'percent' ? int.tryParse(_value.text.trim()) : parseDt(_value.text),
    'scope': _scope,
    'scopeItems': _scope == 'all' ? <Object>[] : _items.toList(),
    'days': (_days.toList()..sort()),
    'startTime': _start ?? '',
    'endTime': _end ?? '',
    'cap': _cap.text.trim().isEmpty ? null : parseDt(_cap.text),
    'usesPerDay': int.tryParse(_perDay.text.trim()),
    'startsOn': _startsOn,
    'endsOn': _endsOn,
    'payment': _payment,
    'membersOnly': _membersOnly,
  };

  Future<void> _save() async {
    for (var s = 0; s < 3; s++) {
      final problem = _problem(s);
      if (problem != null) {
        setState(() => _step = s);
        showError(context, ApiException(0, [problem]));
        return;
      }
    }
    final api = SessionScope.api(context);
    setState(() => _busy = true);
    try {
      final saved = (_editing ? await api.put('/api/partners/${_p['id']}', _body()) : await api.post('/api/partners', _body())) as Json;
      if (_members.text.trim().isNotEmpty) {
        await api.post('/api/partners/${saved['id']}/members', {'text': _members.text});
      }
      if (!mounted) return;
      showDone(context, _editing ? tr('Partenaire enregistré.') : tr('{0} ajouté : code {1}.', [saved['name'], saved['code']]));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickLogo() async {
    final file = (await FilePicker.pickFiles(type: FileType.image)).firstOrNull;
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.length > 250 * 1024) {
      if (mounted) showError(context, ApiException(0, [tr('Logo trop lourd : 250 Ko au plus.')]));
      return;
    }
    final ext = file.name.split('.').last.toLowerCase();
    final mime = ext == 'jpg' || ext == 'jpeg' ? 'jpeg' : (ext == 'webp' ? 'webp' : 'png');
    setState(() => _logo = 'data:image/$mime;base64,${base64Encode(bytes)}');
  }

  Future<void> _time(bool start) async {
    final current = (start ? _start : _end) ?? (start ? '08:00' : '18:00');
    final parts = current.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
    );
    if (picked == null) return;
    final v = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    setState(() => start ? _start = v : _end = v);
  }

  Future<void> _date(bool start) async {
    final now = DateTime.now();
    final current = start ? _startsOn : _endsOn;
    final picked = await showDatePicker(context: context, initialDate: current == null ? now : DateTime.parse(current), firstDate: DateTime(now.year - 1), lastDate: DateTime(now.year + 3));
    if (picked != null) setState(() => start ? _startsOn = isoDate(picked) : _endsOn = isoDate(picked));
  }

  @override
  Widget build(BuildContext context) {
    final categories = (widget.data['categories'] as List? ?? const []).cast<String>();
    final articles = (widget.data['articles'] as List? ?? const []).cast<Json>();
    final names = _dayNames();
    Widget field(TextEditingController c, String label, {String? hint, String? helper, TextInputType? keyboard, List<TextInputFormatter>? formatters, int? maxLength, int maxLines = 1}) => Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: TextField(
        controller: c,
        keyboardType: keyboard,
        inputFormatters: formatters,
        maxLength: maxLength,
        maxLines: maxLines,
        decoration: InputDecoration(labelText: label, hintText: hint, helperText: helper, helperMaxLines: 3),
      ),
    );

    final steps = <Step>[
      Step(
        title: Text(tr('Le partenaire')),
        subtitle: Text(tr('Nom, contact, logo')),
        isActive: _step >= 0,
        state: _step > 0 ? StepState.complete : StepState.indexed,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            field(_name, tr('Nom du partenaire'), hint: tr('Orange Tunisie, Club de tennis, École Pasteur…'), maxLength: 80),
            field(_contact, tr('Personne à contacter (facultatif)'), maxLength: 80),
            field(_phone, tr('Téléphone (facultatif)'), keyboard: TextInputType.phone, maxLength: 30),
            field(
              _code,
              tr('Code du partenaire'),
              hint: 'ORANGE20',
              helper: tr('Le client le donne au comptoir ou sur la carte en ligne. Vide : un code est créé à partir du nom.'),
              formatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9-]')), _Upper()],
              maxLength: 20,
            ),
            Row(
              children: [
                _Logo({'name': _name.text, 'logo': _logo}),
                const SizedBox(width: Space.s),
                OutlinedButton.icon(onPressed: _pickLogo, icon: const Icon(Symbols.image_rounded), label: Text(_logo == null ? tr('Ajouter le logo') : tr('Changer le logo'))),
                if (_logo != null) IconButton(tooltip: tr('Retirer le logo'), onPressed: () => setState(() => _logo = null), icon: const Icon(Symbols.close_rounded)),
              ],
            ),
          ],
        ),
      ),
      Step(
        title: Text(tr('La remise')),
        subtitle: Text(tr('Pourcentage ou montant, sur quoi')),
        isActive: _step >= 1,
        state: _step > 1 ? StepState.complete : StepState.indexed,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'percent', label: Text(tr('En %')), icon: const Icon(Symbols.percent_rounded)),
                ButtonSegment(value: 'fixed', label: Text(tr('Montant fixe')), icon: const Icon(Symbols.payments_rounded)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() {
                _type = s.first;
                _value.clear();
              }),
            ),
            const SizedBox(height: Space.s),
            field(
              _value,
              _type == 'percent' ? tr('Remise en %') : tr('Remise en DT par passage'),
              hint: _type == 'percent' ? '20' : '2,000',
              keyboard: const TextInputType.numberWithOptions(decimal: true),
            ),
            Text(tr('La remise s\'applique'), style: TypeScale.label),
            const SizedBox(height: Space.xs),
            Wrap(
              spacing: Space.xs,
              children: [
                for (final (key, label) in [('all', tr('Sur toute la carte')), ('categories', tr('Sur des catégories')), ('articles', tr('Sur des articles'))])
                  ChoiceChip(
                    label: Text(label),
                    selected: _scope == key,
                    onSelected: (_) => setState(() {
                      _scope = key;
                      _items.clear();
                    }),
                  ),
              ],
            ),
            if (_scope == 'categories') ...[
              const SizedBox(height: Space.s),
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [for (final c in categories) FilterChip(label: Text(trServer(c)), selected: _items.contains(c), onSelected: (v) => setState(() => v ? _items.add(c) : _items.remove(c)))],
              ),
            ],
            if (_scope == 'articles') ...[
              const SizedBox(height: Space.s),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final a in articles)
                      CheckboxListTile(
                        dense: true,
                        value: _items.contains(a['id']),
                        title: Text(a['name'] as String),
                        subtitle: Text('${a['category'] == null ? '' : '${trServer(a['category'] as String)} · '}${dt(a['price'] as int)}'),
                        onChanged: (v) => setState(() => v == true ? _items.add(a['id'] as int) : _items.remove(a['id'])),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      Step(
        title: Text(tr('Quand')),
        subtitle: Text(tr('Jours, heures, plafond, dates')),
        isActive: _step >= 2,
        state: _step > 2 ? StepState.complete : StepState.indexed,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Jours (aucun choisi : tous les jours)'), style: TypeScale.label),
            const SizedBox(height: Space.xs),
            Wrap(
              spacing: Space.xxs,
              runSpacing: Space.xxs,
              children: [for (var d = 1; d <= 7; d++) FilterChip(label: Text(names[d - 1]), selected: _days.contains(d), onSelected: (v) => setState(() => v ? _days.add(d) : _days.remove(d)))],
            ),
            const SizedBox(height: Space.s),
            Text(tr('Heures (facultatif)'), style: TypeScale.label),
            Wrap(
              spacing: Space.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(onPressed: () => _time(true), child: Text(_start ?? tr('Début'))),
                const Text('→'),
                OutlinedButton(onPressed: () => _time(false), child: Text(_end ?? tr('Fin'))),
                if (_start != null || _end != null) TextButton(onPressed: () => setState(() => (_start = null, _end = null)), child: Text(tr('Toute la journée'))),
              ],
            ),
            const SizedBox(height: Space.s),
            field(_cap, tr('Plafond de remise par passage, en DT (facultatif)'), hint: '5,000', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            field(_perDay, tr('Passages par jour et par personne (facultatif)'), hint: '1', keyboard: TextInputType.number, formatters: [FilteringTextInputFormatter.digitsOnly]),
            Text(tr('Dates de la convention (facultatif)'), style: TypeScale.label),
            Wrap(
              spacing: Space.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(onPressed: () => _date(true), icon: const Icon(Symbols.event_rounded), label: Text(_startsOn == null ? tr('Dès maintenant') : date(_startsOn))),
                const Text('→'),
                OutlinedButton.icon(onPressed: () => _date(false), icon: const Icon(Symbols.event_rounded), label: Text(_endsOn == null ? tr('Sans fin') : date(_endsOn))),
                if (_startsOn != null || _endsOn != null) TextButton(onPressed: () => setState(() => (_startsOn = null, _endsOn = null)), child: Text(tr('Effacer'))),
              ],
            ),
          ],
        ),
      ),
      Step(
        title: Text(tr('Paiement et membres')),
        subtitle: Text(tr('Qui paie, qui a droit')),
        isActive: _step >= 3,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RadioGroup<String>(
              groupValue: _payment,
              onChanged: (v) => setState(() => _payment = v ?? _payment),
              child: Column(
                children: [
                  RadioListTile(value: 'discounted', title: Text(tr('Le client paie le prix remisé')), subtitle: Text(tr('Par défaut : la remise est faite tout de suite.'))),
                  RadioListTile(
                    value: 'monthly',
                    title: Text(tr('Facturé au partenaire chaque mois')),
                    subtitle: Text(tr('Le client ne paie rien ; vous envoyez le relevé du mois au partenaire. Le montant apparaît dans « À encaisser ».')),
                  ),
                ],
              ),
            ),
            SwitchListTile(
              value: _membersOnly,
              onChanged: (v) => setState(() => _membersOnly = v),
              title: Text(tr('Réservé aux membres')),
              subtitle: Text(tr('Le code seul ne suffit pas : carte membre ou téléphone d\'un membre de la liste.')),
            ),
            field(
              _members,
              _editing ? tr('Ajouter des membres (facultatif)') : tr('Membres (facultatif)'),
              hint: tr('Sami Ben Ali ; 98 123 456\nLeila Trabelsi ; 22 333 444'),
              helper: tr('Une personne par ligne : nom ; téléphone. Copiez-collez depuis Excel. Chaque membre reçoit une carte QR à imprimer.'),
              maxLines: 5,
            ),
          ],
        ),
      ),
    ];

    final last = _step == steps.length - 1;
    return Scaffold(
      appBar: HeroBar(title: Text(_editing ? tr('Modifier {0}', [_p['name']]) : tr('Nouveau partenaire'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Stepper(
            currentStep: _step,
            onStepTapped: (s) => setState(() => _step = s),
            onStepContinue: () {
              final problem = _problem(_step);
              if (problem != null) {
                showError(context, ApiException(0, [problem]));
                return;
              }
              last ? _save() : setState(() => _step++);
            },
            onStepCancel: _step == 0 ? null : () => setState(() => _step--),
            controlsBuilder: (context, d) => Padding(
              padding: const EdgeInsets.only(top: Space.s),
              child: Wrap(
                spacing: Space.xs,
                children: [
                  FilledButton(onPressed: _busy ? null : d.onStepContinue, child: Text(last ? tr('Enregistrer') : tr('Continuer'))),
                  if (d.onStepCancel != null) TextButton(onPressed: d.onStepCancel, child: Text(tr('Retour'))),
                  if (_editing && !last) TextButton(onPressed: _busy ? null : _save, child: Text(tr('Enregistrer maintenant'))),
                ],
              ),
            ),
            steps: steps,
          ),
        ),
      ),
    );
  }
}

class _Upper extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) => newValue.copyWith(text: newValue.text.toUpperCase());
}

// ---------------------------------------------------------------------------
// Fiche d'un partenaire : rapport du mois et membres

class PartnerScreen extends StatefulWidget {
  const PartnerScreen({super.key, required this.partner, required this.data, this.tab = 0});

  final Json partner;
  final Json data;

  /// 0 = rapport du mois, 1 = membres.
  final int tab;

  @override
  State<PartnerScreen> createState() => _PartnerScreenState();
}

class _PartnerScreenState extends State<PartnerScreen> {
  late Json _partner = widget.partner;
  late int _tab = widget.tab;
  String _month = isoDate(DateTime.now()).substring(0, 7);
  int _generation = 0;

  int get _id => _partner['id'] as int;

  Future<void> _edit() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PartnerEditor(data: widget.data, partner: _partner),
      ),
    );
    if (changed == true && mounted) {
      final fresh = await SessionScope.api(context).get('/api/partners/$_id') as Json;
      setState(() => (_partner = {..._partner, ...fresh}, _generation++));
    }
  }

  Future<void> _toggle() async {
    final api = SessionScope.api(context);
    final active = _partner['active'] == true;
    try {
      final fresh = await api.put('/api/partners/$_id', {'active': !active}) as Json;
      if (!mounted) return;
      setState(() => _partner = {..._partner, ...fresh});
      showDone(context, active ? tr('Partenaire arrêté : la remise ne s\'applique plus.') : tr('Partenaire réactivé.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr('Supprimer {0} ?', [_partner['name']])),
        content: Text(tr('S\'il a déjà des passages, il est seulement arrêté : l\'historique et les rapports restent.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Supprimer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final api = SessionScope.api(context);
    try {
      final r = await api.delete('/api/partners/$_id') as Json;
      if (!mounted) return;
      showDone(context, r['deleted'] == true ? tr('Partenaire supprimé.') : tr('Partenaire arrêté (il a des passages).'));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final p = _partner;
    return Scaffold(
      appBar: HeroBar(
        title: Text(p['name'] as String),
        actions: [
          IconButton(tooltip: tr('Modifier'), onPressed: _edit, icon: const Icon(Symbols.edit_rounded)),
          MoreMenu(
            items: [
              MoreItem(p['active'] == true ? Symbols.pause_circle_rounded : Symbols.play_circle_rounded, p['active'] == true ? tr('Arrêter la remise') : tr('Réactiver'), _toggle),
              MoreItem(Symbols.delete_rounded, tr('Supprimer'), _delete),
            ],
          ),
        ],
      ),
      body: PageBody(
        children: [
          Row(
            children: [
              _Logo(p, size: 56),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: Space.xs,
                      runSpacing: Space.xxs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(p['name'] as String, style: TypeScale.h2),
                        StatusPill(p['label'] as String, tone: PillTone.accent, icon: Symbols.sell_rounded),
                        if (p['active'] != true) StatusPill(tr('Arrêté'), dense: true),
                      ],
                    ),
                    Text('${tr('Code {0}', [p['code']])} · ${_scopeLabel(p)} · ${partnerConditions(p)}', style: TypeScale.small),
                    if (p['contactName'] != null || p['phone'] != null) Text([p['contactName'], p['phone']].whereType<String>().join(' · '), style: TypeScale.small),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.m),
          Wrap(
            spacing: Space.xs,
            children: [
              FilterPill(label: tr('Rapport du mois'), icon: Symbols.summarize_rounded, selected: _tab == 0, onTap: () => setState(() => _tab = 0)),
              FilterPill(label: tr('Membres et cartes'), icon: Symbols.badge_rounded, selected: _tab == 1, onTap: () => setState(() => _tab = 1)),
            ],
          ),
          const SizedBox(height: Space.m),
          if (_tab == 0)
            Loader<Json>(
              key: ValueKey('report-$_month-$_generation'),
              load: () async => await api.get('/api/partners/$_id/report', {'month': _month}) as Json,
              builder: (context, r, reload) => _Report(partner: p, report: r, month: _month, onMonth: (m) => setState(() => _month = m), reload: reload),
            )
          else
            _Members(partnerId: _id, partner: p),
        ],
      ),
    );
  }
}

class _Report extends StatelessWidget {
  const _Report({required this.partner, required this.report, required this.month, required this.onMonth, required this.reload});

  final Json partner;
  final Json report;
  final String month;
  final ValueChanged<String> onMonth;
  final Future<void> Function() reload;

  Future<void> _statement(BuildContext context) async {
    final api = SessionScope.api(context);
    try {
      final bytes = await api.bytes('/api/partners/${partner['id']}/report', {'month': month, 'format': 'html'});
      if (context.mounted) await _saveFile(context, bytes, 'releve-${partner['code']}-$month.html', 'text/html', tr('Relevé {0}', [partner['name']]));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _excel(BuildContext context) async {
    XCell head(String s) => XCell.text(s, bold: true);
    final rows = (report['rows'] as List).cast<Json>();
    final sheet = XSheet(tr('Passages'), widths: [12, 22, 40, 14, 14, 14])
      ..add([
        head('${partner['name']} – ${tr('Relevé de {0}', [monthLabel(month)])}'),
      ])
      ..add([XCell.text(report['sentence'] as String)])
      ..blank()
      ..add([head(tr('Date')), head(tr('Membre')), head(tr('Articles')), head(tr('Prix normal (DT)')), head(tr('Remise (DT)')), head(tr('Payé (DT)'))]);
    for (final u in rows) {
      sheet.add([
        XCell.text(date(u['date'] as String)),
        XCell.text(u['member'] as String? ?? '—'),
        XCell.text((u['lines'] as List).cast<Json>().map((l) => '${l['quantity']} × ${l['label']}').join(', ')),
        XCell.money(u['normal'] as int),
        XCell.money(u['discount'] as int),
        XCell.money(u['paid'] as int),
      ]);
    }
    sheet.add([head(tr('Total')), null, null, XCell.money(report['normal'] as int, bold: true), XCell.money(report['discount'] as int, bold: true), XCell.money(report['paid'] as int, bold: true)]);
    final articles = XSheet(tr('Articles'), widths: [28, 10, 16, 14])..add([head(tr('Article')), head(tr('Quantité')), head(tr('Ventes (DT)')), head(tr('Remise (DT)'))]);
    for (final a in (report['articles'] as List).cast<Json>()) {
      articles.add([XCell.text(a['label'] as String), XCell.number(a['quantity'] as num), XCell.money(a['amount'] as int), XCell.money(a['discount'] as int)]);
    }
    await _saveFile(
      context,
      buildXlsx([sheet, articles]),
      'partenaire-${partner['code']}-$month.xlsx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      tr('Relevé {0}', [partner['name']]),
    );
  }

  Future<void> _settle(BuildContext context) async {
    final api = SessionScope.api(context);
    try {
      final r = await api.post('/api/partners/${partner['id']}/settle', {'month': month}) as Json;
      if (!context.mounted) return;
      showDone(context, tr('{0} encaissé ({1} passages) : ajouté en banque.', [dt(r['amount'] as int), r['settled']]));
      await reload();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = Palette.current;
    final rows = (report['rows'] as List).cast<Json>();
    final articles = (report['articles'] as List).cast<Json>();
    final monthly = partner['payment'] == 'monthly';
    final toCollect = report['toCollect'] as int? ?? 0;
    final current = isoDate(DateTime.now()).substring(0, 7);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(tooltip: tr('Mois précédent'), onPressed: () => onMonth(shiftMonth(month, -1)), icon: const Icon(Symbols.chevron_left_rounded)),
            Text(monthLabel(month), style: TypeScale.h3),
            IconButton(tooltip: tr('Mois suivant'), onPressed: month == current ? null : () => onMonth(shiftMonth(month, 1)), icon: const Icon(Symbols.chevron_right_rounded)),
            const Spacer(),
            Wrap(
              spacing: Space.xs,
              children: [
                OutlinedButton.icon(onPressed: () => _statement(context), icon: const Icon(Symbols.picture_as_pdf_rounded), label: Text(tr('Relevé PDF'))),
                OutlinedButton.icon(onPressed: rows.isEmpty ? null : () => _excel(context), icon: const Icon(Symbols.table_view_rounded), label: Text(tr('Excel'))),
              ],
            ),
          ],
        ),
        const SizedBox(height: Space.s),
        KpiStrip(
          items: [
            Kpi(label: tr('Passages'), value: '${report['uses']}', note: tr('{0} personnes', [report['people']]), icon: Symbols.group_rounded),
            Kpi(label: tr('Ventes au prix normal'), money: report['normal'] as int, icon: Symbols.point_of_sale_rounded),
            Kpi(label: tr('Remises'), money: report['discount'] as int, icon: Symbols.sell_rounded, tone: PillTone.accent),
            if (monthly)
              Kpi(label: tr('À facturer'), money: report['toBill'] as int, icon: Symbols.request_quote_rounded, tone: PillTone.warning)
            else
              Kpi(label: tr('Ticket moyen'), money: report['average'] as int, icon: Symbols.receipt_rounded),
          ],
        ),
        const SizedBox(height: Space.m),
        InfoHint(report['sentence'] as String, icon: Symbols.lightbulb_rounded, title: tr('En résumé')),
        if (monthly && toCollect > 0) ...[
          const SizedBox(height: Space.m),
          Surface(
            color: pal.warningSoft,
            child: Row(
              children: [
                Icon(Symbols.request_quote_rounded, color: pal.warningInk),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Text(tr('{0} à encaisser auprès de {1}.', [dt(toCollect), partner['name']]), style: TypeScale.body.copyWith(color: pal.warningInk)),
                ),
                FilledButton(onPressed: () => _settle(context), child: Text(tr('Marquer encaissé'))),
              ],
            ),
          ),
        ],
        const SizedBox(height: Space.m),
        TwoPane(
          main: [
            Text(tr('Passages'), style: TypeScale.h3),
            const SizedBox(height: Space.xs),
            if (rows.isEmpty)
              EmptyState(compact: true, title: tr('Aucun passage ce mois-ci'), message: tr('Les remises appliquées au comptoir ou sur la carte en ligne s\'affichent ici.'))
            else
              Surface(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final u in rows.reversed)
                      ListTile(
                        dense: true,
                        leading: Icon(u['source'] == 'menu' ? Symbols.qr_code_2_rounded : Symbols.storefront_rounded, color: pal.inkSecondary),
                        title: Text('${date(u['date'] as String)} · ${u['member'] ?? tr('Client')}'),
                        subtitle: Text((u['lines'] as List).cast<Json>().map((l) => '${l['quantity']} × ${l['label']}').join(', '), maxLines: 2, overflow: TextOverflow.ellipsis),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(dt(u['paid'] as int), style: TypeScale.number),
                            Text('−${dt(u['discount'] as int)}', style: TypeScale.small.copyWith(color: pal.accentInk)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
          side: [
            SideCard(
              title: tr('Articles les plus pris'),
              icon: Symbols.local_cafe_rounded,
              children: [
                if (articles.isEmpty) Text(tr('Rien ce mois-ci.'), style: TypeScale.small),
                for (final a in articles.take(6))
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.xxs),
                    child: Row(
                      children: [
                        Expanded(child: Text('${a['quantity']} × ${a['label']}', style: TypeScale.body)),
                        Text('−${dt(a['discount'] as int)}', style: TypeScale.small),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _Members extends StatefulWidget {
  const _Members({required this.partnerId, required this.partner});

  final int partnerId;
  final Json partner;

  @override
  State<_Members> createState() => _MembersState();
}

class _MembersState extends State<_Members> {
  int _generation = 0;

  Future<void> _add() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr('Ajouter des membres')),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: c,
            autofocus: true,
            maxLines: 8,
            decoration: InputDecoration(
              hintText: tr('Sami Ben Ali ; 98 123 456\nLeila Trabelsi ; 22 333 444'),
              helperText: tr('Une personne par ligne : nom ; téléphone. Copiez-collez depuis Excel.'),
              helperMaxLines: 2,
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: Text(tr('Ajouter'))),
        ],
      ),
    );
    c.dispose();
    if (text == null || text.trim().isEmpty || !mounted) return;
    await _send(text);
  }

  Future<void> _import() async {
    final file = (await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['csv', 'txt'])).firstOrNull;
    if (file == null) return;
    final bytes = await file.readAsBytes();
    await _send(utf8.decode(bytes, allowMalformed: true));
  }

  Future<void> _send(String text) async {
    final api = SessionScope.api(context);
    try {
      final r = await api.post('/api/partners/${widget.partnerId}/members', {'text': text}) as Json;
      if (!mounted) return;
      showDone(context, r['skipped'] == 0 ? tr('{0} membres ajoutés.', [r['added']]) : tr('{0} membres ajoutés, {1} lignes ignorées (déjà là ou téléphone faux).', [r['added'], r['skipped']]));
      setState(() => _generation++);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _cards() async {
    final api = SessionScope.api(context);
    try {
      final bytes = await api.bytes('/api/partners/${widget.partnerId}/cards');
      if (mounted) await _saveFile(context, bytes, 'cartes-${widget.partner['code']}.html', 'text/html', tr('Cartes membres {0}', [widget.partner['name']]));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _remove(Json m) async {
    final api = SessionScope.api(context);
    try {
      await api.delete('/api/partners/${widget.partnerId}/members/${m['id']}');
      if (mounted) setState(() => _generation++);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final pal = Palette.current;
    return Loader<List<dynamic>>(
      key: ValueKey('members-$_generation'),
      load: () async => await api.get('/api/partners/${widget.partnerId}/members') as List<dynamic>,
      builder: (context, list, _) {
        final members = list.cast<Json>();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                FilledButton.icon(onPressed: _add, icon: const Icon(Symbols.person_add_rounded), label: Text(tr('Ajouter'))),
                OutlinedButton.icon(onPressed: _import, icon: const Icon(Symbols.upload_file_rounded), label: Text(tr('Importer un fichier CSV'))),
                OutlinedButton.icon(onPressed: members.isEmpty ? null : _cards, icon: const Icon(Symbols.qr_code_2_rounded), label: Text(tr('Imprimer les cartes QR'))),
              ],
            ),
            const SizedBox(height: Space.s),
            InfoHint(
              widget.partner['membersOnly'] == true
                  ? tr('Réservé aux membres : au comptoir, scannez ou tapez le code de la carte, ou le téléphone du membre.')
                  : tr('Le code {0} suffit ; la carte ou le téléphone permet en plus de savoir qui est venu.', [widget.partner['code']]),
            ),
            const SizedBox(height: Space.s),
            if (members.isEmpty)
              EmptyState(compact: true, title: tr('Aucun membre'), message: tr('Ajoutez ou importez la liste du partenaire (nom ; téléphone).'))
            else
              Surface(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final m in members)
                      ListTile(
                        dense: true,
                        leading: Icon(Symbols.badge_rounded, color: pal.inkSecondary),
                        title: Text(m['name'] as String),
                        subtitle: Text(
                          [
                            tr('Carte {0}', [m['cardCode']]),
                            if (m['phone'] != null) '+${m['phone']}',
                          ].join(' · '),
                        ),
                        trailing: IconButton(tooltip: tr('Retirer'), icon: const Icon(Symbols.person_remove_rounded), onPressed: () => _remove(m)),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// « Vente partenaire » (Compter les ventes)

/// Feuille « Vente partenaire » : reconnaître le client (carte, code, téléphone), choisir les articles,
/// voir la remise vérifiée et l'enregistrer sur la caisse du service. Renvoie les articles vendus.
Future<Map<int, int>?> showPartnerSale(BuildContext context, {required List<Json> articles, required String register}) => showModalBottomSheet<Map<int, int>>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _PartnerSale(articles: articles, register: register),
);

class _PartnerSale extends StatefulWidget {
  const _PartnerSale({required this.articles, required this.register});

  final List<Json> articles;
  final String register;

  @override
  State<_PartnerSale> createState() => _PartnerSaleState();
}

class _PartnerSaleState extends State<_PartnerSale> {
  final _code = TextEditingController();
  final _search = TextEditingController();
  final Map<int, int> _qty = {};
  Json? _check;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _search.dispose();
    super.dispose();
  }

  List<Map<String, int>> get _lines => [
    for (final e in _qty.entries)
      if (e.value > 0) {'articleId': e.key, 'quantity': e.value},
  ];

  Future<void> _lookup() async {
    if (_code.text.trim().isEmpty) return;
    final api = SessionScope.api(context);
    setState(() => _busy = true);
    try {
      final r = await api.post('/api/partners/lookup', {'code': _code.text.trim(), 'lines': _lines}) as Json;
      if (mounted) setState(() => _check = r);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    final api = SessionScope.api(context);
    setState(() => _busy = true);
    try {
      final r = await api.post('/api/partners/apply', {'code': _code.text.trim(), 'lines': _lines, 'register': widget.register}) as Json;
      if (!mounted) return;
      showDone(
        context,
        r['payment'] == 'monthly'
            ? tr('{0} : {1} facturés au partenaire. Articles ajoutés au comptage.', [r['partner'], dt(r['paid'] as int)])
            : tr('{0} : remise {1}, le client paie {2}. Articles ajoutés au comptage.', [r['partner'], dt(r['discount'] as int), dt(r['paid'] as int)]),
      );
      Navigator.pop(context, Map<int, int>.from(_qty)..removeWhere((_, v) => v <= 0));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _step(int id, int delta) {
    setState(() {
      _qty[id] = ((_qty[id] ?? 0) + delta).clamp(0, 99);
      _check = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = Palette.current;
    final q = _search.text.trim().toLowerCase();
    final shown = widget.articles.where((a) => (a['salePrice'] as int? ?? 0) > 0 && (q.isEmpty || (a['name'] as String).toLowerCase().contains(q))).toList();
    final normal = _qty.entries.fold<int>(0, (s, e) => s + e.value * ((widget.articles.firstWhere((a) => a['id'] == e.key)['salePrice'] as int?) ?? 0));
    final ok = _check?['ok'] == true;
    final errors = (_check?['errors'] as List? ?? const []).cast<String>();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .88),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Vente partenaire · {0}', [widget.register]), style: TypeScale.h2),
                const SizedBox(height: Space.xs),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _code,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _lookup(),
                        onChanged: (_) => setState(() => _check = null),
                        decoration: InputDecoration(
                          labelText: tr('Carte membre, code ou téléphone'),
                          hintText: 'ORANGE20',
                          helperText: tr('Une douchette lit le QR de la carte directement dans ce champ.'),
                          prefixIcon: const Icon(Symbols.qr_code_scanner_rounded),
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.xs),
                    OutlinedButton(onPressed: _busy ? null : _lookup, child: Text(tr('Vérifier'))),
                  ],
                ),
                if (_check != null) ...[
                  const SizedBox(height: Space.s),
                  Surface(
                    color: ok ? pal.successSoft : pal.dangerSoft,
                    padding: const EdgeInsets.all(Space.s),
                    child: Text(
                      ok
                          ? [
                              '✓ ${_check!['partner']} (${_check!['label']})${_check!['member'] == null ? '' : ' · ${_check!['member']}'}',
                              if (_lines.isNotEmpty) tr('Remise {0} : le client paie {1} au lieu de {2}.', [dt(_check!['discount'] as int), dt(_check!['paid'] as int), dt(_check!['normal'] as int)]),
                              if (_check!['payment'] == 'monthly') tr('Facturé au partenaire en fin de mois : le client ne paie rien.'),
                            ].join('\n')
                          : [if (_check!['partner'] != null) '${_check!['partner']} :', ...errors].join(' '),
                      style: TypeScale.body.copyWith(color: ok ? pal.successInk : pal.dangerInk),
                    ),
                  ),
                ],
                const SizedBox(height: Space.s),
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Symbols.search_rounded), hintText: tr('Chercher un article')),
                ),
                const SizedBox(height: Space.xs),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final a in shown)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(a['name'] as String),
                          subtitle: Text(dt(a['salePrice'] as int)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(onPressed: (_qty[a['id']] ?? 0) == 0 ? null : () => _step(a['id'] as int, -1), icon: const Icon(Symbols.remove_rounded)),
                              SizedBox(
                                width: 28,
                                child: Text('${_qty[a['id']] ?? 0}', textAlign: TextAlign.center, style: TypeScale.number),
                              ),
                              IconButton(onPressed: () => _step(a['id'] as int, 1), icon: const Icon(Symbols.add_rounded)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s),
                Row(
                  children: [
                    Expanded(child: Text(tr('Prix normal : {0}', [dt(normal)]), style: TypeScale.h3)),
                    FilledButton.icon(
                      onPressed: _busy || _lines.isEmpty || _code.text.trim().isEmpty ? null : (ok ? _apply : _lookup),
                      icon: Icon(ok ? Symbols.check_rounded : Symbols.verified_rounded),
                      label: Text(ok ? tr('Appliquer la remise') : tr('Vérifier la remise')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
