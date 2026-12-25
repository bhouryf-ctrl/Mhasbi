import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/download.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import 'planning_screen.dart' show hours;
import '../core/models.dart';
import '../core/session.dart';
import '../ui/push_card.dart';
import '../ui/widgets.dart';

/// Libellé, ton et icône d'un type de demande.
({String label, IconData icon}) staffKind(String? kind) => switch (kind) {
  'leave' => (label: tr('Congé'), icon: Symbols.beach_access_rounded),
  'unpaid' => (label: tr('Congé sans solde'), icon: Symbols.event_busy_rounded),
  'sick' => (label: tr('Arrêt maladie'), icon: Symbols.medical_services_rounded),
  'advance' => (label: tr('Avance sur salaire'), icon: Symbols.payments_rounded),
  _ => (label: tr('Document'), icon: Symbols.description_rounded),
};

Tone staffTone(String? status) => switch (status) {
  'approved' => Tone.ok,
  'refused' => Tone.danger,
  'pending' => Tone.warn,
  _ => Tone.info,
};

String _period(Json r) {
  if (r['kind'] == 'advance' && r['amount'] != null) return r['paid'] == true ? tr('{0} · versée', [dt(r['amount'] as int)]) : dt(r['amount'] as int);
  final start = r['startDate'] as String?;
  final end = r['endDate'] as String?;
  if (start == null) return '';
  final days = r['days'] as int?;
  final span = start == end ? date(start) : tr('du {0} au {1}', [date(start), date(end)]);
  return days == null ? span : '$span · ${tr('{0} j', [days])}';
}

/// Demandes de l'équipe : les serveurs et le gérant envoient leurs congés, arrêts maladie et documents ;
/// seul le propriétaire les valide, et il peut revenir en arrière.
class StaffRequestsScreen extends StatefulWidget {
  const StaffRequestsScreen({super.key});

  @override
  State<StaffRequestsScreen> createState() => _StaffRequestsScreenState();
}

class _StaffRequestsScreenState extends State<StaffRequestsScreen> {
  var _loader = GlobalKey<LoaderState<Json>>();

  void _reload() => setState(() => _loader = GlobalKey());

  Future<void> _new(Json data) async {
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NewRequest(api: SessionScope.api(context), canChooseEmployee: SessionScope.of(context).me?.canManage ?? false, balance: data['balance'] as Json?),
    );
    if (sent == true) _reload();
  }

  Future<void> _open(Json r) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RequestDetail(request: r, api: SessionScope.api(context)),
    );
    if (changed == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final manages = me?.canManage ?? false;
    final owner = me?.isOwner ?? false;
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: HeroBar(title: Text(owner ? tr('Demandes à valider') : (manages ? tr('Demandes de l\'équipe') : tr('Mes demandes')))),
      body: Loader<Json>(
        key: _loader,
        load: () async => await api.get('/api/staff-requests') as Json,
        builder: (context, data, _) {
          final all = (data['requests'] as List).cast<Json>();
          // Parcours guidé : le gérant donne son avis, puis le propriétaire décide
          final toDecide = all.where((r) => r['nextStep'] == true).toList();
          final waitingReview = all.where((r) => r['canDecide'] == true && r['awaitsReview'] == true).toList();
          final mine = all.where((r) => r['mine'] == true).toList();
          final waitingOwner = all.where((r) => r['mine'] != true && r['status'] == 'pending' && r['nextStep'] != true).toList();
          // Le propriétaire et le gérant voient ce qui compte : les demandes en attente et celles déjà validées
          final validated = all.where((r) => r['status'] == 'approved' && (owner || r['mine'] != true)).toList();
          final balance = data['balance'] as Json?;
          return ScreenList(
            children: [
              Text(
                owner
                    ? tr(
                        'Les serveurs et le gérant envoient leurs demandes. Le gérant donne d\'abord son avis sur celles des employés, puis vous seul les acceptez ou les refusez. Vous pouvez revenir en arrière à tout moment. Les journées acceptées passent dans le bulletin de paie.',
                      )
                    : manages
                    ? tr(
                        'Donnez votre avis sur les demandes des employés : elles partent ensuite au propriétaire, qui décide. Vous pouvez aussi envoyer vos demandes ou saisir celle d\'un employé (arrêt reçu sur papier).',
                      )
                    : tr('Envoyez une demande de congé, votre arrêt maladie (photo ou PDF) ou un document. Le propriétaire vous répond.'),
                style: TypeScale.small,
              ),
              const SizedBox(height: Space.s),
              PushCard(forEmployee: !manages),
              if (balance != null) ...[
                Row(
                  children: [
                    Expanded(
                      child: StatCard(label: tr('Congés restants'), value: tr('{0} j', [balance['remaining']])),
                    ),
                    const SizedBox(width: Space.s),
                    Expanded(
                      child: StatCard(label: tr('Acquis · pris'), value: '${balance['acquired']} · ${balance['taken']}'),
                    ),
                  ],
                ),
                const SizedBox(height: Space.s),
              ],
              if (data['canRequest'] != false) ActionButton(label: tr('Nouvelle demande'), icon: Symbols.add_rounded, onPressed: () => _new(data)),
              if (manages) ...[
                _Steps(owner: owner),
                SectionTitle(owner ? tr('À décider ({0})', [toDecide.length]) : tr('À donner mon avis ({0})', [toDecide.length])),
                RowsCard(empty: owner ? tr('Aucune demande à décider.') : tr('Aucune demande n\'attend votre avis.'), children: [for (final r in toDecide) _row(r, showPerson: true)]),
                if (owner && waitingReview.isNotEmpty) ...[
                  SectionTitle(tr('En attente de l\'avis du gérant ({0})', [waitingReview.length])),
                  RowsCard(children: [for (final r in waitingReview) _row(r, showPerson: true)]),
                ],
                if (!owner && waitingOwner.isNotEmpty) ...[
                  SectionTitle(tr('En attente du propriétaire ({0})', [waitingOwner.length])),
                  RowsCard(children: [for (final r in waitingOwner) _row(r, showPerson: true)]),
                ],
                if (!owner && mine.isNotEmpty) ...[
                  SectionTitle(tr('Mes demandes')),
                  RowsCard(children: [for (final r in mine) _row(r)]),
                ],
                SectionTitle(tr('Validées ({0})', [validated.length])),
                RowsCard(empty: tr('Aucune demande validée pour l\'instant.'), children: [for (final r in validated) _row(r, showPerson: true)]),
              ] else ...[
                SectionTitle(tr('Mes demandes')),
                RowsCard(empty: tr('Aucune demande pour l\'instant.'), children: [for (final r in mine) _row(r)]),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _row(Json r, {bool showPerson = false}) {
    final kind = staffKind(r['kind'] as String?);
    final period = _period(r);
    final sub = [
      if (period.isNotEmpty) period,
      if ((r['files'] as int? ?? 0) > 0) tr('{0} pièce(s) jointe(s)', [r['files']]),
      if (r['status'] == 'pending' && r['reviewLabel'] != null) trServer(r['reviewLabel'] as String?),
      if (r['status'] == 'pending' && r['awaitsReview'] == true) tr('avis du gérant attendu'),
    ].join(' · ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(kind.icon, color: AppColors.navy),
      title: Text(showPerson ? '${r['person']} · ${kind.label}' : kind.label, style: TypeScale.plex(15, weight: FontWeight.w600)),
      subtitle: sub.isEmpty ? null : Text(sub, style: TypeScale.small),
      trailing: Badge2(trServer(r['statusLabel'] as String?), tone: staffTone(r['status'] as String?)),
      onTap: () => _open(r),
    );
  }
}

/// Formulaire d'une nouvelle demande, en trois questions : quoi, quand, avec quel papier.
/// Le gérant peut aussi la saisir pour un employé ; elle part toujours au propriétaire.
class _NewRequest extends StatefulWidget {
  const _NewRequest({required this.api, required this.canChooseEmployee, this.balance});

  final Api api;
  final bool canChooseEmployee;
  final Json? balance;

  @override
  State<_NewRequest> createState() => _NewRequestState();
}

class _NewRequestState extends State<_NewRequest> {
  String? _kind;
  late String _start = isoDate(DateTime.now());
  late String _end = _start;
  final _note = TextEditingController();
  final _files = <UploadPage>[];
  int? _employeeId;
  List<Json>? _employees;

  static const _kinds = ['leave', 'sick', 'unpaid', 'advance', 'document'];
  final _amount = TextEditingController();

  static String _hint(String kind) => switch (kind) {
    'leave' => tr('Jours payés, pris sur vos congés'),
    'sick' => tr('Avec le certificat médical'),
    'unpaid' => tr('Jours non payés'),
    'advance' => tr('Une partie du salaire du mois, versée avant la paie'),
    _ => tr('Envoyer un papier au patron'),
  };

  @override
  void initState() {
    super.initState();
    if (widget.canChooseEmployee) {
      widget.api.get('/api/employees').then((e) {
        if (mounted) setState(() => _employees = (e as List).cast<Json>().where((x) => x['active'] == true).toList());
      }).ignore();
    }
  }

  @override
  void dispose() {
    _note.dispose();
    _amount.dispose();
    super.dispose();
  }

  double? get _advance {
    final v = double.tryParse(_amount.text.trim().replaceAll(',', '.'));
    return v == null || v <= 0 ? null : v;
  }

  static const _accepted = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'pdf': 'application/pdf'};

  Future<void> _photo(ImageSource source) async {
    try {
      final f = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 2400);
      if (f == null) return;
      final name = f.name.toLowerCase();
      final type = f.mimeType ?? _accepted[name.split('.').last] ?? 'image/jpeg';
      final bytes = await f.readAsBytes();
      setState(() => _files.add(UploadPage(f.name, bytes, type)));
    } catch (_) {
      if (mounted) showError(context, ApiException(0, [tr('Impossible d\'ouvrir l\'appareil photo. Vérifiez l\'autorisation dans les réglages du téléphone.')]));
    }
  }

  Future<void> _pickFile() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _accepted.keys.toList());
    for (final f in files) {
      final type = _accepted[f.name.split('.').last.toLowerCase()];
      if (type == null) continue;
      final Uint8List bytes = await f.readAsBytes();
      setState(() => _files.add(UploadPage(f.name, bytes, type)));
    }
  }

  DateTime get _today => DateUtils.dateOnly(DateTime.now());

  void _oneDay(DateTime d) => setState(() => _start = _end = isoDate(d));

  Future<void> _pickRange() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: _today.subtract(const Duration(days: 60)),
      lastDate: _today.add(const Duration(days: 365)),
      initialDateRange: DateTimeRange(start: parseDate(_start)!, end: parseDate(_end)!),
      helpText: tr('Premier et dernier jour'),
      saveText: tr('Valider'),
    );
    if (range == null) return;
    setState(() {
      _start = isoDate(range.start);
      _end = isoDate(range.end);
    });
  }

  int get _days => parseDate(_end)!.difference(parseDate(_start)!).inDays + 1;

  String get _when => _start == _end ? date(_start, long: true, weekday: true) : tr('du {0} au {1}', [date(_start, weekday: true), date(_end, weekday: true)]);

  /// Ce qui manque encore pour envoyer (null : tout est prêt).
  String? get _missing {
    if (_kind == null) return tr('Choisissez le type de demande.');
    if (_kind == 'document' && _files.isEmpty) return tr('Ajoutez la photo ou le PDF du document.');
    if (_kind == 'advance' && _advance == null) return tr('Indiquez le montant de l\'avance.');
    return null;
  }

  Future<void> _send() async {
    final kind = _kind!;
    final fields = <String, String>{
      'kind': kind,
      if (kind != 'document' && kind != 'advance') 'startDate': _start,
      if (kind != 'document' && kind != 'advance') 'endDate': _end,
      if (kind == 'advance') 'amount': '$_advance',
      if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
      if (_employeeId != null) 'employeeId': '$_employeeId',
    };
    if (_files.isEmpty) {
      await widget.api.post('/api/staff-requests', fields);
    } else {
      await widget.api.upload('/api/staff-requests', _files, fields);
    }
    if (!mounted) return;
    showDone(context, tr('Demande envoyée au propriétaire. Vous serez prévenu de sa réponse.'));
    Navigator.pop(context, true);
  }

  Widget _step(int n, String title) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Row(
      children: [
        CircleAvatar(
          radius: 12,
          backgroundColor: AppColors.navy,
          child: Text(
            '$n',
            style: TypeScale.plex(12, weight: FontWeight.w700).copyWith(color: AppColors.onNavy),
          ),
        ),
        const SizedBox(width: 8),
        Text(title, style: TypeScale.plex(15, weight: FontWeight.w600)),
      ],
    ),
  );

  Widget _kindTile(String k) {
    final info = staffKind(k);
    final selected = _kind == k;
    return InkWell(
      borderRadius: BorderRadius.circular(Radii.card),
      onTap: () => setState(() => _kind = k),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? AppColors.accentSoft : AppColors.card,
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: selected ? AppColors.navy : AppColors.line, width: selected ? 2 : 1),
        ),
        child: Row(
          children: [
            Icon(info.icon, color: AppColors.navy, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(info.label, style: TypeScale.plex(14, weight: FontWeight.w600)),
                  Text(_hint(k), style: TypeScale.small, maxLines: 2, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            if (selected) Icon(Symbols.check_circle_rounded, color: AppColors.navy, size: 20),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    final days = kind != null && kind != 'document' && kind != 'advance';
    final today = isoDate(_today);
    final tomorrow = isoDate(_today.add(const Duration(days: 1)));
    final balance = _employeeId == null ? widget.balance : null;
    final remaining = balance?['remaining'] as int?;
    final missing = _missing;
    var n = 1;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Nouvelle demande'), style: AppText.h2),
            Text(tr('Elle part au propriétaire, qui l\'accepte ou la refuse.'), style: TypeScale.small),

            if (widget.canChooseEmployee && _employees != null && _employees!.isNotEmpty) ...[
              _step(n++, tr('Pour qui ?')),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(label: Text(tr('Pour moi')), selected: _employeeId == null, onSelected: (_) => setState(() => _employeeId = null)),
                  for (final e in _employees!) ChoiceChip(label: Text(e['name'] as String), selected: _employeeId == e['id'], onSelected: (_) => setState(() => _employeeId = e['id'] as int)),
                ],
              ),
            ],

            _step(n++, tr('Que demandez-vous ?')),
            LayoutBuilder(
              builder: (context, c) {
                final two = c.maxWidth >= 420;
                final w = two ? (c.maxWidth - 8) / 2 : c.maxWidth;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final k in _kinds) SizedBox(width: w, child: _kindTile(k))],
                );
              },
            ),

            if (days) ...[
              _step(n++, tr('Quels jours ?')),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(label: Text(tr('Aujourd\'hui')), selected: _start == today && _end == today, onSelected: (_) => _oneDay(_today)),
                  ChoiceChip(label: Text(tr('Demain')), selected: _start == tomorrow && _end == tomorrow, onSelected: (_) => _oneDay(_today.add(const Duration(days: 1)))),
                  ActionChip(avatar: const Icon(Symbols.date_range_rounded, size: 18), label: Text(tr('Choisir les dates')), onPressed: _pickRange),
                ],
              ),
              const SizedBox(height: 8),
              Surface(
                onTap: _pickRange,
                child: Row(
                  children: [
                    Icon(Symbols.event_rounded, color: AppColors.navy),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_when, style: TypeScale.plex(15, weight: FontWeight.w600)),
                          Text(_days == 1 ? tr('1 jour') : tr('{0} jours', [_days]), style: TypeScale.small),
                        ],
                      ),
                    ),
                    Text(
                      tr('Changer'),
                      style: TypeScale.plex(13, weight: FontWeight.w600).copyWith(color: AppColors.accent),
                    ),
                  ],
                ),
              ),
              if (kind == 'leave' && remaining != null) ...[
                const SizedBox(height: 8),
                Notice(
                  remaining >= _days ? tr('Il vous reste {0} jour(s) de congé cette année.', [remaining]) : tr('Attention : il ne vous reste que {0} jour(s) de congé cette année.', [remaining]),
                  tone: remaining >= _days ? Tone.info : Tone.warn,
                  icon: Symbols.beach_access_rounded,
                ),
              ],
            ],

            if (kind == 'advance') ...[
              _step(n++, tr('Combien ?')),
              TextField(
                controller: _amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: tr('Montant de l\'avance'), suffixText: 'DT'),
              ),
              const SizedBox(height: 8),
              Notice(tr('L\'avance est retirée de votre salaire de ce mois. Elle ne peut pas dépasser ce qui reste à vous payer.'), tone: Tone.info, icon: Symbols.info_rounded),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 500,
                minLines: 1,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: tr('Un mot pour le patron (facultatif)')),
              ),
            ],

            if (kind != null && kind != 'advance') ...[
              _step(n++, kind == 'document' ? tr('Le document') : (kind == 'sick' ? tr('Le certificat médical') : tr('Un papier à joindre ? (facultatif)'))),
              if (kind == 'sick') ...[
                Notice(tr('Prenez en photo le certificat. Les jours d\'arrêt ne sont pas payés par le café : la CNSS peut verser des indemnités.'), tone: Tone.info, icon: Symbols.info_rounded),
                const SizedBox(height: 8),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(onPressed: () => _photo(ImageSource.camera), icon: const Icon(Symbols.photo_camera_rounded), label: Text(tr('Photo'))),
                  OutlinedButton.icon(onPressed: () => _photo(ImageSource.gallery), icon: const Icon(Symbols.image_rounded), label: Text(tr('Galerie'))),
                  OutlinedButton.icon(onPressed: _pickFile, icon: const Icon(Symbols.attach_file_rounded), label: Text(tr('Fichier (PDF)'))),
                ],
              ),
              for (final (i, f) in _files.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(f.mimeType == 'application/pdf' ? Symbols.picture_as_pdf_rounded : Symbols.image_rounded),
                  title: Text(f.name, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(tooltip: tr('Retirer'), icon: const Icon(Symbols.close_rounded), onPressed: () => setState(() => _files.removeAt(i))),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 500,
                minLines: 1,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: tr('Un mot pour le patron (facultatif)')),
              ),
            ],

            const SizedBox(height: 8),
            if (missing != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(missing, style: TypeScale.small, textAlign: TextAlign.center),
              ),
            ActionButton(
              label: kind == null
                  ? tr('Envoyer la demande')
                  : (days
                        ? tr('Envoyer : {0} · {1}', [
                            staffKind(kind).label,
                            _days == 1 ? tr('1 jour') : tr('{0} jours', [_days]),
                          ])
                        : (kind == 'advance' ? tr('Demander {0}', [_advance == null ? tr('l\'avance') : '${_advance!.toStringAsFixed(3)} DT']) : tr('Envoyer le document'))),
              icon: Symbols.send_rounded,
              onPressed: missing == null ? _send : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// Détail d'une demande : pièces jointes, réponse du responsable, annulation.
class _RequestDetail extends StatefulWidget {
  const _RequestDetail({required this.request, required this.api});

  final Json request;
  final Api api;

  @override
  State<_RequestDetail> createState() => _RequestDetailState();
}

class _RequestDetailState extends State<_RequestDetail> {
  late Json _r = widget.request;
  final _answer = TextEditingController();
  final _images = <int, Uint8List>{};

  @override
  void initState() {
    super.initState();
    _loadImages();
  }

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  Future<void> _loadImages() async {
    final types = (_r['fileTypes'] as List? ?? const []).cast<String>();
    for (final (i, t) in types.indexed) {
      if (t == 'pdf') continue;
      try {
        final bytes = await widget.api.bytes('/api/staff-requests/${_r['id']}/files/${i + 1}');
        if (mounted) setState(() => _images[i] = bytes);
      } catch (_) {}
    }
  }

  Future<void> _pdf(int n) async {
    final bytes = await widget.api.bytes('/api/staff-requests/${_r['id']}/files/$n');
    final name = 'demande-${_r['id']}-$n.pdf';
    if (downloadFile(bytes, name, 'application/pdf')) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/pdf', name: name)],
        fileNameOverrides: [name],
      ),
    );
  }

  Future<void> _review(String opinion) async {
    final r = await widget.api.put('/api/staff-requests/${_r['id']}/review', {'opinion': opinion, 'note': _answer.text.trim()}) as Json;
    if (!mounted) return;
    showDone(context, tr('Avis envoyé au propriétaire.'));
    setState(() => _r = r);
    Navigator.pop(context, true);
  }

  String _method = 'cash';

  Future<void> _decide(String status) async {
    final r = await widget.api.put('/api/staff-requests/${_r['id']}/decision', {'status': status, 'answer': _answer.text.trim(), if (_r['kind'] == 'advance') 'paymentMethod': _method}) as Json;
    if (!mounted) return;
    showDone(context, status == 'approved' ? tr('Demande acceptée.') : tr('Demande refusée.'));
    setState(() => _r = r);
    Navigator.pop(context, true);
  }

  Future<void> _reopen() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Revenir en arrière ?')),
        content: Text(tr('Votre réponse est retirée : la demande attend de nouveau et sort du bulletin de paie tant que vous n\'avez pas répondu. La personne est prévenue.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Remettre en attente'))),
        ],
      ),
    );
    if (go != true) return;
    final r = await widget.api.put('/api/staff-requests/${_r['id']}/reopen', const {}) as Json;
    if (!mounted) return;
    showDone(context, tr('La demande attend de nouveau votre réponse.'));
    setState(() => _r = r);
  }

  Future<void> _cancel() async {
    await widget.api.delete('/api/staff-requests/${_r['id']}');
    if (!mounted) return;
    showDone(context, tr('Demande annulée.'));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final kind = staffKind(_r['kind'] as String?);
    final balance = _r['balance'] as Json?;
    final types = (_r['fileTypes'] as List? ?? const []).cast<String>();
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(kind.icon, color: AppColors.navy),
                const SizedBox(width: 8),
                Expanded(child: Text('${_r['person']} · ${kind.label}', style: AppText.h2)),
                Badge2(trServer(_r['statusLabel'] as String?), tone: staffTone(_r['status'] as String?)),
              ],
            ),
            const SizedBox(height: 8),
            if (_r['shortfallMessage'] != null) ...[Notice(trServer(_r['shortfallMessage'] as String?), tone: Tone.warn, icon: Symbols.warning_rounded), const SizedBox(height: 8)],
            RowsCard(
              children: [
                if (_r['startDate'] != null) InfoRow(label: tr('Période'), value: _period(_r)),
                if (_r['kind'] == 'advance' && _r['amount'] != null)
                  InfoRow(label: tr('Montant demandé'), value: dt(_r['amount'] as int), sub: _r['paid'] == true ? tr('Versée : retirée du salaire de ce mois') : null),
                InfoRow(label: tr('Envoyée le'), value: date((_r['createdAt'] as String).substring(0, 10)), sub: _r['author'] == _r['person'] ? null : tr('par {0}', [_r['author'] ?? '—'])),
                if (_r['note'] != null) InfoRow(label: tr('Message'), sub: _r['note'] as String),
                if (_r['reviewedBy'] != null) InfoRow(label: tr('Avis de {0}', [_r['reviewedBy']]), sub: _r['reviewNote'] as String?, value: trServer(_r['reviewLabel'] as String?)),
                if (_r['decidedBy'] != null) InfoRow(label: tr('Réponse de {0}', [_r['decidedBy']]), sub: _r['answer'] as String?, value: trServer(_r['statusLabel'] as String?)),
              ],
            ),
            if (balance != null) ...[
              const SizedBox(height: 8),
              Notice(
                tr('Congés {0} de {1} : {2} acquis, {3} pris, reste {4} jour(s).', [balance['year'], _r['person'], balance['acquired'], balance['taken'], balance['remaining']]),
                tone: (balance['remaining'] as int) < (_r['days'] as int? ?? 0) ? Tone.warn : Tone.info,
                icon: Symbols.beach_access_rounded,
              ),
            ],
            if (types.isNotEmpty) ...[
              SectionTitle(tr('Pièces jointes')),
              for (final (i, t) in types.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: t == 'pdf'
                      ? OutlinedButton.icon(onPressed: () => _pdf(i + 1), icon: const Icon(Symbols.picture_as_pdf_rounded), label: Text(tr('Ouvrir le PDF {0}', [i + 1])))
                      : _images[i] == null
                      ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()))
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(Radii.card),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 360),
                            child: Image.memory(_images[i]!, fit: BoxFit.contain),
                          ),
                        ),
                ),
            ],
            if (_r['canReview'] == true) ...[
              const SizedBox(height: 12),
              Notice(
                _r['review'] == null
                    ? tr('Étape 1 sur 2 : donnez votre avis. Le propriétaire prendra ensuite la décision finale.')
                    : tr('Vous avez déjà donné votre avis ; vous pouvez le changer tant que le propriétaire n\'a pas décidé.'),
                tone: Tone.info,
                icon: Symbols.how_to_reg_rounded,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _answer,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: tr('Commentaire pour le propriétaire (facultatif)')),
              ),
              Row(
                children: [
                  Expanded(
                    child: ActionButton(label: tr('Avis défavorable'), icon: Symbols.thumb_down_rounded, secondary: true, onPressed: () => _review('refused')),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ActionButton(label: tr('Avis favorable'), icon: Symbols.thumb_up_rounded, onPressed: () => _review('approved')),
                  ),
                ],
              ),
            ],
            if (_r['canDecide'] == true) ...[
              const SizedBox(height: 12),
              if (_r['awaitsReview'] == true) ...[
                Notice(tr('Le gérant n\'a pas encore donné son avis. Vous pouvez quand même décider tout de suite.'), tone: Tone.warn, icon: Symbols.hourglass_top_rounded),
                const SizedBox(height: 8),
              ],
              if (_r['kind'] == 'advance') ...[
                Notice(tr('En acceptant, l\'avance est notée comme versée et retirée du salaire du mois.'), tone: Tone.info, icon: Symbols.payments_rounded),
                const SizedBox(height: 8),
                Text(tr('Versée comment ?'), style: TypeScale.plex(14, weight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final (m, label) in [('cash', tr('Espèces')), ('transfer', tr('Virement')), ('cheque', tr('Chèque'))])
                      ChoiceChip(label: Text(label), selected: _method == m, onSelected: (_) => setState(() => _method = m)),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: _answer,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: tr('Réponse (facultatif)')),
              ),
              Row(
                children: [
                  Expanded(
                    child: ActionButton(label: tr('Refuser'), icon: Symbols.close_rounded, secondary: true, onPressed: () => _decide('refused')),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ActionButton(label: tr('Accepter'), icon: Symbols.check_rounded, onPressed: () => _decide('approved')),
                  ),
                ],
              ),
            ],
            if (_r['canReopen'] == true) ...[
              const SizedBox(height: 12),
              ActionButton(label: tr('Revenir en arrière'), secondary: true, icon: Symbols.undo_rounded, onPressed: _reopen),
              const SizedBox(height: 4),
              Text(tr('Remet la demande en attente pour changer votre réponse.'), style: TypeScale.small, textAlign: TextAlign.center),
            ],
            if (_r['canCancel'] == true) ...[const SizedBox(height: 12), ActionButton(label: tr('Annuler ma demande'), secondary: true, icon: Symbols.undo_rounded, onPressed: _cancel)],
          ],
        ),
      ),
    );
  }
}

/// Bulletin de paie du mois (règles tunisiennes) : détail, impression, et report du net dans la paie.
class PayslipScreen extends StatefulWidget {
  const PayslipScreen({super.key, required this.employeeId, required this.name, required this.month});

  final int employeeId;
  final String name;
  final String month;

  @override
  State<PayslipScreen> createState() => _PayslipScreenState();
}

class _PayslipScreenState extends State<PayslipScreen> {
  late String _month = widget.month;
  var _loader = GlobalKey<LoaderState<Json>>();
  bool _changed = false;

  void _shift(int delta) => setState(() {
    _month = shiftMonth(_month, delta);
    _loader = GlobalKey();
  });

  Future<void> _print() async {
    final api = SessionScope.api(context);
    final bytes = await api.bytes('/api/payroll/${widget.employeeId}/payslip', {'month': _month, 'format': 'html'});
    if (printHtml(bytes)) return;
    final name = 'bulletin-${widget.name.toLowerCase().replaceAll(' ', '-')}-$_month.html';
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
        fileNameOverrides: [name],
        subject: tr('Bulletin de paie {0}', [monthLabel(_month)]),
      ),
    );
  }

  Future<void> _editExtras(Json extra) async {
    final hoursCtl = TextEditingController(text: (extra['overtimeMinutes'] as int) == 0 ? '' : decimal((extra['overtimeMinutes'] as int) / 60));
    final bonusCtl = TextEditingController(text: (extra['bonus'] as int) == 0 ? '' : dtInput(extra['bonus'] as int));
    final labelCtl = TextEditingController(text: extra['bonusLabel'] as String? ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Éléments variables de {0}', [monthLabel(_month)])),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: hoursCtl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Heures supplémentaires (ex. 4,5)'), helperText: tr('Majorées de 75 % (régime 48 h) ou 25 % (40 h)')),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: bonusCtl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Prime exceptionnelle (DT brut)')),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: labelCtl,
              decoration: InputDecoration(labelText: tr('Nom de la prime'), hintText: tr('ex. Prime de l\'Aïd')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    double num(TextEditingController c) => double.tryParse(c.text.trim().replaceAll(',', '.').replaceAll(' ', '')) ?? 0;
    await SessionScope.api(context).put('/api/payroll/${widget.employeeId}/extras', {'month': _month, 'overtimeHours': num(hoursCtl), 'bonus': num(bonusCtl), 'bonusLabel': labelCtl.text.trim()});
    if (!mounted) return;
    _changed = true;
    showDone(context, tr('Bulletin recalculé.'));
    setState(() => _loader = GlobalKey());
  }

  /// Reprend les heures en plus du contrat vues au planning comme heures supplémentaires du mois.
  Future<void> _usePlanningOvertime(Json extra, int minutes) async {
    await SessionScope.api(context)
        .put('/api/payroll/${widget.employeeId}/extras', {'month': _month, 'overtimeHours': minutes / 60, 'bonus': (extra['bonus'] as int) / 1000, 'bonusLabel': extra['bonusLabel'] as String? ?? ''});
    if (!mounted) return;
    _changed = true;
    showDone(context, tr('Heures supplémentaires reprises du planning. Bulletin recalculé.'));
    setState(() => _loader = GlobalKey());
  }

  Future<void> _useNet(int net) async {
    await SessionScope.api(context).put('/api/payroll/${widget.employeeId}', {'month': _month, 'salary': net, 'note': tr('Net du bulletin de paie')});
    if (!mounted) return;
    _changed = true;
    showDone(context, tr('Salaire du mois enregistré.'));
    setState(() => _loader = GlobalKey());
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: HeroBar(title: Text(tr('Bulletin de paie'))),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
              child: PeriodSwitcher(
                label: '${widget.name} · ${monthLabel(_month)}',
                prevLabel: tr('Mois précédent'),
                nextLabel: tr('Mois suivant'),
                onPrev: () => _shift(-1),
                onNext: _month == currentMonth() ? null : () => _shift(1),
                current: _month == currentMonth(),
                currentLabel: tr('Mois en cours'),
                backLabel: tr('Revenir au mois en cours'),
                onCurrent: () => setState(() {
                  _month = currentMonth();
                  _loader = GlobalKey();
                }),
              ),
            ),
            Expanded(
              child: Loader<Json>(
                key: _loader,
                load: () async => await api.get('/api/payroll/${widget.employeeId}/payslip', {'month': _month}) as Json,
                builder: (context, p, _) {
                  final s = p['slip'] as Json;
                  final d = p['days'] as Json;
                  final e = p['employee'] as Json;
                  final lb = p['leaveBalance'] as Json;
                  final net = s['net'] as int;
                  final confirmed = p['confirmedSalary'] as int?;
                  final closed = p['closed'] as Json?;
                  return ScreenList(
                    children: [
                      if (closed != null) ...[
                        Notice(tr('Bulletin figé le {0} à la clôture du mois : il ne change plus.', [date((closed['at'] as String).substring(0, 10))]), tone: Tone.ok, icon: Symbols.lock_rounded),
                        const SizedBox(height: Space.s),
                      ],
                      Card(
                        color: AppColors.navy,
                        child: Padding(
                          padding: const EdgeInsets.all(Space.m),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(tr('Net à payer'), style: TypeScale.small.copyWith(color: AppColors.onNavy)),
                              Text(
                                dt(net),
                                style: TypeScale.number.copyWith(fontSize: 32, color: AppColors.onNavy, fontWeight: FontWeight.w800),
                              ),
                              Text(tr('Brut {0} · coût employeur {1}', [dt(s['gross'] as int), dt(s['employerCost'] as int)]), style: TypeScale.small.copyWith(color: AppColors.onNavy)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: Space.s),
                      Text(
                        e['salaryBasis'] == 'gross'
                            ? tr('Salaire convenu : {0} brut.', [dt(e['contractSalary'] as int)])
                            : tr('Salaire convenu : {0} net, soit {1} brut.', [dt(e['contractSalary'] as int), dt(s['baseGross'] as int)]),
                        style: TypeScale.small,
                      ),
                      SectionTitle(
                        tr('Primes et heures supplémentaires'),
                        trailing: closed != null
                            ? null
                            : TextButton.icon(onPressed: () => _editExtras(p['extra'] as Json), icon: const Icon(Symbols.edit_rounded, size: 18), label: Text(tr('Modifier'))),
                      ),
                      if (closed == null && (p['overtimeFromPlanning'] as int? ?? 0) != ((p['extra'] as Json)['overtimeMinutes'] as int) && (p['overtimeFromPlanning'] as int? ?? 0) > 0) ...[
                        Notice(
                          tr('Le planning et le pointage montrent {0} en plus de l\'horaire du contrat ce mois-ci (semaine par semaine). Bulletin actuel : {1}.', [
                            hours(p['overtimeFromPlanning'] as int),
                            hours((p['extra'] as Json)['overtimeMinutes'] as int),
                          ]),
                          tone: Tone.info,
                          icon: Symbols.more_time_rounded,
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            onPressed: () => _usePlanningOvertime(p['extra'] as Json, p['overtimeFromPlanning'] as int),
                            icon: const Icon(Symbols.done_rounded, size: 18),
                            label: Text(tr('Reprendre ces heures sur le bulletin')),
                          ),
                        ),
                      ],
                      RowsCard(
                        empty: tr('Aucune prime ni heure supplémentaire ce mois-ci.'),
                        children: [
                          for (final x in (s['extras'] as List? ?? const []).cast<Json>())
                            InfoRow(label: trServer(x['label'] as String?), value: dt(x['amount'] as int), sub: x['unit'] == 'minutes' ? hours(x['base'] as int) : null),
                        ],
                      ),
                      SectionTitle(tr('Jours du mois')),
                      RowsCard(
                        children: [
                          InfoRow(label: tr('Jours payés'), value: tr('{0} / {1}', [d['paid'], d['working']])),
                          if ((p['hours'] as int? ?? 0) > 0) InfoRow(label: tr('Heures au planning'), value: tr('{0} h', [p['hours']])),
                          if ((d['leave'] as int) > 0) InfoRow(label: tr('Congé payé'), value: tr('{0} j', [d['leave']])),
                          if ((d['sick'] as int) > 0) InfoRow(label: tr('Arrêt maladie (non payé)'), value: tr('{0} j', [d['sick']])),
                          if ((d['unpaid'] as int) > 0) InfoRow(label: tr('Congé sans solde'), value: tr('{0} j', [d['unpaid']])),
                          if ((d['absences'] as int) > 0) InfoRow(label: tr('Absences non justifiées'), value: tr('{0} j', [d['absences']])),
                          InfoRow(label: tr('Congés {0}', [lb['year']]), value: tr('reste {0} j', [lb['remaining']]), sub: tr('{0} acquis, {1} pris', [lb['acquired'], lb['taken']])),
                        ],
                      ),
                      if (p['reverse'] != null) ...[SectionTitle(tr('Paie à l\'envers (salaire négocié en net)')), _ReverseCard(r: p['reverse'] as Json, unpaidDays: s['unpaidDays'] as int)],
                      SectionTitle(tr('Détail du bulletin')),
                      _SlipTable(lines: (p['lines'] as List).cast<Json>()),
                      SectionTitle(tr('Calcul de l\'impôt (IRPP)')),
                      RowsCard(
                        children: [
                          InfoRow(label: tr('Salaire imposable annuel (× 12)'), value: dt(s['annualTaxable'] as int)),
                          InfoRow(label: tr('Frais professionnels (10 %, plafond 2 000 DT)'), value: '− ${dt(s['professionalExpenses'] as int)}'),
                          InfoRow(label: tr('Déductions pour charges de famille'), value: '− ${dt(s['familyDeductions'] as int)}'),
                          InfoRow(label: tr('Revenu net imposable annuel'), value: dt(s['annualBase'] as int), bold: true),
                          for (final br in (p['brackets'] as List).cast<Json>())
                            InfoRow(
                              label: br['to'] == null ? tr('Tranche au-delà de {0}', [dt(br['from'] as int)]) : tr('Tranche {0} – {1}', [dt(br['from'] as int), dt(br['to'] as int)]),
                              sub: '${br['rateLabel']} × ${dt(br['base'] as int)}',
                              value: dt(br['tax'] as int),
                            ),
                          InfoRow(label: tr('IRPP du mois (annuel ÷ 12)'), value: dt(s['irpp'] as int), bold: true),
                        ],
                      ),
                      const SizedBox(height: Space.s),
                      for (final n in (p['notes'] as List).cast<String>()) Notice(trServer(n), tone: Tone.info, icon: Symbols.info_rounded),
                      ActionButton(label: tr('Imprimer ou partager le bulletin'), icon: Symbols.print_rounded, onPressed: _print),
                      const SizedBox(height: 8),
                      if (confirmed != net)
                        ActionButton(
                          label: tr('Mettre {0} comme salaire du mois', [dt(net)]),
                          icon: Symbols.check_rounded,
                          secondary: true,
                          onPressed: (p['paid'] as int) > net ? null : () => _useNet(net),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paie à l'envers : du net négocié au brut reconstitué.
class _ReverseCard extends StatelessWidget {
  const _ReverseCard({required this.r, required this.unpaidDays});

  final Json r;
  final int unpaidDays;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    Widget step(String label, int value, {bool strong = false}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: TypeScale.label),
          const SizedBox(height: Space.xxs),
          Amount(value, size: strong ? 22 : 18),
        ],
      ),
    );
    return Surface(
      color: p.accentSoft,
      border: p.accent.withValues(alpha: 0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              step(tr('Net négocié'), r['contractNet'] as int),
              Icon(Directionality.of(context) == TextDirection.rtl ? Symbols.arrow_back_rounded : Symbols.arrow_forward_rounded, color: p.accentInk),
              const SizedBox(width: Space.s),
              step(tr('Brut reconstitué'), r['gross'] as int, strong: true),
            ],
          ),
          const SizedBox(height: Space.s),
          Text(
            tr('Brut {0} − CNSS {1} − IRPP {2} − CSS {3} = net {4}', [dt(r['gross'] as int), dt(r['cnss'] as int), dt(r['irpp'] as int), dt(r['css'] as int), dt(r['net'] as int)]),
            style: TypeScale.small,
          ),
          if (unpaidDays > 0) ...[
            const SizedBox(height: Space.xxs),
            Text(tr('Les {0} jour(s) non payé(s) sont retirés de ce brut, puis cotisations et impôt sont recalculés.', [unpaidDays]), style: TypeScale.small),
          ],
        ],
      ),
    );
  }
}

/// Tableau du bulletin : rubrique, base, part salariale (taux, montant), part patronale (taux, montant).
class _SlipTable extends StatelessWidget {
  const _SlipTable({required this.lines});

  final List<Json> lines;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    String amount(int v) => dt(v).replaceAll(' $currency', '');
    String money(int? v) => v == null ? '' : (v < 0 ? '− ${amount(-v)}' : amount(v));
    String base(Json l) => l['base'] == null ? '' : (l['baseUnit'] == 'days' ? tr('{0} j', [l['base']]) : (l['baseUnit'] == 'minutes' ? hours(l['base'] as int) : amount(l['base'] as int)));
    final head = TypeScale.label;
    Widget cell(String text, {bool end = true, TextStyle? style, double w = 96}) => SizedBox(
      width: w,
      child: Text(
        text,
        textAlign: end ? TextAlign.end : TextAlign.start,
        style: style ?? TypeScale.number.copyWith(fontSize: 13, fontWeight: FontWeight.w500),
      ),
    );
    final rows = <Widget>[
      Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(
          children: [
            cell(tr('Rubrique').toUpperCase(), end: false, style: head, w: 250),
            cell(tr('Base').toUpperCase(), style: head, w: 100),
            cell(tr('Taux sal.').toUpperCase(), style: head, w: 80),
            cell(tr('Part salariale').toUpperCase(), style: head, w: 110),
            cell(tr('Taux pat.').toUpperCase(), style: head, w: 80),
            cell(tr('Part patronale').toUpperCase(), style: head, w: 110),
          ],
        ),
      ),
    ];
    for (final l in lines) {
      final kind = l['kind'] as String;
      final strong = kind == 'total' || kind == 'net' || kind == 'cost';
      final net = kind == 'net';
      final st = TypeScale.number.copyWith(fontSize: net ? 15 : 13, fontWeight: strong ? FontWeight.w700 : FontWeight.w500, color: net ? p.onPrimary : null);
      rows.add(
        Container(
          decoration: BoxDecoration(
            color: net ? p.hero : (strong ? p.surfaceAlt : null),
            borderRadius: net ? BorderRadius.circular(Radii.field) : null,
            border: strong || net ? null : Border(top: BorderSide(color: p.border)),
          ),
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Row(
            children: [
              cell(
                trServer(l['label'] as String),
                end: false,
                w: 250,
                style: TypeScale.plex(13, weight: strong ? FontWeight.w700 : FontWeight.w500).copyWith(color: net ? p.onPrimary : null),
              ),
              cell(base(l), w: 100, style: st),
              cell(l['employeeRateLabel'] as String? ?? '', w: 80, style: st),
              cell(money(l['employee'] as int?), w: 110, style: st.copyWith(color: net ? p.onPrimary : ((l['employee'] as int? ?? 0) < 0 ? p.dangerInk : null))),
              cell(l['employerRateLabel'] as String? ?? '', w: 80, style: st),
              cell(money(l['employer'] as int?), w: 110, style: st),
            ],
          ),
        ),
      );
    }
    return Surface(
      padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.xs),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: 730,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows),
        ),
      ),
    );
  }
}

/// Le parcours en deux étapes, rappelé en haut de la liste.
class _Steps extends StatelessWidget {
  const _Steps({required this.owner});
  final bool owner;

  @override
  Widget build(BuildContext context) {
    Widget step(String n, String title, String sub, bool active) => Expanded(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: active ? AppColors.navy : AppColors.accentSoft,
            child: Text(
              n,
              style: TypeScale.plex(13, weight: FontWeight.w700).copyWith(color: active ? AppColors.onNavy : AppColors.navy),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TypeScale.plex(14, weight: FontWeight.w600)),
                Text(sub, style: TypeScale.small),
              ],
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Surface(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [step('1', tr('Avis du gérant'), tr('Favorable ou défavorable'), !owner), const SizedBox(width: 12), step('2', tr('Décision du propriétaire'), tr('Acceptée ou refusée'), owner)],
        ),
      ),
    );
  }
}
