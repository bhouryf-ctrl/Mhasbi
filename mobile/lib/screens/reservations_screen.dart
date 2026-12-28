import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/room_plan.dart';
import '../ui/widgets.dart';
import 'reservation_checkin.dart';

/// Réservations : carnet du jour, demandes de la carte en ligne à confirmer, saisie d'une réservation
/// reçue au téléphone, table attribuée (bloquée sur le créneau) et réglages de la réservation en ligne.
class ReservationsScreen extends StatefulWidget {
  const ReservationsScreen({super.key});

  @override
  State<ReservationsScreen> createState() => _ReservationsScreenState();
}

class _ReservationsScreenState extends State<ReservationsScreen> {
  DateTime _day = DateTime.now();
  var _loader = GlobalKey<LoaderState<Json>>();

  bool get _isToday => isoDate(_day) == isoDate(DateTime.now());

  void _shift(int days) => setState(() {
    _day = _day.add(Duration(days: days));
    _loader = GlobalKey();
  });

  Future<void> _reload() async => _loader.currentState?.reload();

  /// Avertissement sans blocage (capacité dépassée, jour normalement fermé)
  Future<void> _warn(String message) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: Icon(Symbols.warning_rounded, color: AppColors.warn),
      content: Text(trServer(message)),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Compris')))],
    ),
  );

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    try {
      await action();
      await _reload();
      if (mounted && done != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final day = isoDate(_day);
    final label = date(day, weekday: true);
    return Scaffold(
      body: Loader<Json>(
        key: _loader,
        load: () async => await api.get('/api/reservations', {'date': day}) as Json,
        builder: (context, data, reload) {
          final manage = data['canManage'] == true;
          final tables = (data['tables'] as List).cast<Json>();
          final list = (data['reservations'] as List).cast<Json>();
          final pending = (data['pending'] as List).cast<Json>();
          final reminders = ((data['reminders'] as List?) ?? const []).cast<Json>();
          final totals = data['totals'] as Json;
          return PageBody(
            children: [
              PageHeader(
                title: tr('Réservations'),
                subtitle: tr('Le carnet du jour, les demandes de la carte en ligne et les tables réservées'),
                actions: [
                  OutlinedButton.icon(onPressed: _scanArrival, icon: const Icon(Symbols.qr_code_scanner_rounded), label: Text(tr('Scanner une arrivée'))),
                  if (manage) FilledButton.icon(onPressed: () => _edit(data, null), icon: const Icon(Symbols.add_rounded), label: Text(tr('Nouvelle réservation'))),
                  if (manage) MoreMenu(items: [MoreItem(Symbols.tune_rounded, tr('Réglages des réservations'), () => _settings(data))]),
                ],
              ),
              PeriodSwitcher(
                label: label[0].toUpperCase() + label.substring(1),
                prevLabel: tr('Jour précédent'),
                nextLabel: tr('Jour suivant'),
                onPrev: () => _shift(-1),
                onNext: () => _shift(1),
                current: _isToday,
                currentLabel: tr('Aujourd\'hui'),
                backLabel: tr('Revenir à aujourd\'hui'),
                onCurrent: () => setState(() {
                  _day = DateTime.now();
                  _loader = GlobalKey();
                }),
                onTapLabel: () async {
                  final picked = await pickDate(context, day);
                  if (picked != null) {
                    setState(() {
                      _day = parseDate(picked)!;
                      _loader = GlobalKey();
                    });
                  }
                },
              ),
              const SizedBox(height: Space.s),
              TwoPane(
                main: [
                  Text(tr('Carnet du jour'), style: TypeScale.h2),
                  Text(tr('{0} réservation(s) · {1} personne(s)', ['${totals['count']}', '${totals['people']}']), style: TypeScale.body.copyWith(color: AppColors.muted)),
                  const SizedBox(height: Space.xs),
                  RowsCard(empty: tr('Aucune réservation ce jour-là.'), children: [for (final r in list) _row(r, tables, manage)]),
                  if (tables.any((t) => t['x'] != null)) ...[
                    const SizedBox(height: Space.xl),
                    _RoomTonight(key: ValueKey(day), day: day, today: _isToday, data: data, onOpen: (r) => _open(r, tables, manage), onChanged: _reload),
                  ] else if (_isToday && tables.isNotEmpty) ...[
                    const SizedBox(height: Space.xl),
                    _TablesNow(tables: tables, reservations: list),
                  ],
                ],
                side: [
                  if (reminders.isNotEmpty) ...[
                    SectionTitle(tr('Rappels à envoyer ({0})', [reminders.length])),
                    Text(tr('Clients attendus dans les 3 prochaines heures : un message leur demande de confirmer leur venue ou d\'annuler.'), style: TypeScale.small),
                    const SizedBox(height: Space.xs),
                    RowsCard(
                      children: [
                        for (final r in reminders)
                          InfoRow(
                            leading: const Icon(Symbols.notifications_active_rounded),
                            label: '${(r['startsAt'] as String).substring(11, 16)} · ${r['name']}',
                            sub: [
                              tr('{0} pers.', [r['partySize']]),
                              r['table'] ?? tr('sans table'),
                              ?customerNote(r),
                            ].join(' · '),
                            value: tr('Envoyer le rappel'),
                            valueColor: AppColors.accent,
                            onTap: () => _remind(r),
                          ),
                      ],
                    ),
                    const SizedBox(height: Space.l),
                  ],
                  if (pending.isNotEmpty) ...[
                    SectionTitle(tr('À confirmer ({0})', [pending.length])),
                    RowsCard(children: [for (final r in pending) _row(r, tables, manage, showDate: true)]),
                    const SizedBox(height: Space.l),
                  ],
                ],
              ),
              if (tables.isEmpty && manage) ...[
                const SizedBox(height: Space.m),
                Notice(tr('Aucune table enregistrée : les réservations se font sans table. Créez vos tables dans « Tables et QR codes ».'), tone: Tone.info),
              ],
              if (data['onlineUrl'] != null) ...[
                const SizedBox(height: Space.l),
                Notice(
                  tr('Réservation en ligne ouverte : le bouton « Réserver une table » est sur votre carte en ligne. Toucher pour copier le lien.'),
                  tone: Tone.ok,
                  icon: Symbols.link_rounded,
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: data['onlineUrl'] as String));
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Lien copié.'))));
                  },
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _row(Json r, List<Json> tables, bool manage, {bool showDate = false}) {
    final starts = r['startsAt'] as String;
    final time = starts.substring(11, 16);
    final tone = switch (r['status']) {
      'pending' => Tone.warn,
      'confirmed' => Tone.info,
      'arrived' || 'left' => Tone.ok,
      _ => Tone.danger,
    };
    final when = showDate ? '${date(starts.substring(0, 10), weekday: true)} · $time' : time;
    return InfoRow(
      leading: CircleAvatar(
        backgroundColor: AppColors.accentSoft,
        child: Text(
          '${r['partySize']}',
          style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600),
        ),
      ),
      label: '$when · ${r['name']}',
      sub: [
        tr('{0} pers.', [r['partySize']]),
        if (r['status'] == 'arrived' && (r['remainingGuests'] as int? ?? 0) > 0) tr('{0}/{1} entrées', [r['arrivedGuests'], r['partySize']]),
        r['tableChosen'] == true ? tr('{0}, choisie par le client', [r['table']]) : r['table'] ?? tr('sans table'),
        if (r['source'] == 'online') tr('en ligne'),
        if (r['customerConfirmed'] == true) tr('venue confirmée par le client'),
        ?customerNote(r),
        if (r['note'] != null) r['note'],
      ].join(' · '),
      value: trServer(r['statusLabel'] as String),
      valueColor: switch (tone) {
        Tone.warn => AppColors.warn,
        Tone.ok => AppColors.ok,
        Tone.danger => AppColors.danger,
        _ => AppColors.accent,
      },
      onTap: () => _open(r, tables, manage),
    );
  }

  /// Rappel avant l'heure : le client confirme sa venue ou annule depuis sa page
  Future<void> _remind(Json r) async {
    final sent = await sendReservationMessage(
      context,
      r,
      r['reminderMessage'] as String?,
      title: tr('Rappel à {0}', [r['name']]),
      hint: tr('Le client confirme sa venue ou annule en un appui, depuis le lien du message.'),
    );
    if (sent && mounted) await _run(() => SessionScope.api(context).post('/api/reservations/${r['id']}/reminded', {}), done: tr('Rappel noté comme envoyé.'));
  }

  /// Refus ou annulation : le client est prévenu, avec le motif
  Future<void> _tell(Json r) =>
      sendReservationMessage(context, r, r['refusalMessage'] as String?, title: tr('Prévenir {0}', [r['name']]), hint: tr('Le client reçoit le motif et peut vous rappeler.'));

  Future<void> _scanArrival() async {
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const ReservationCheckInScreen()));
    if (done == true) await _reload();
  }

  Future<void> _open(Json r, List<Json> tables, bool manage) async {
    final status = r['status'] as String;
    final open = status == 'pending' || status == 'confirmed';
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${r['name']} · ${tr('{0} pers.', [r['partySize']])}', style: AppText.h2),
              const SizedBox(height: 4),
              Text(
                '${date((r['startsAt'] as String).substring(0, 10), long: true, weekday: true)} · ${(r['startsAt'] as String).substring(11, 16)} – ${(r['endsAt'] as String).substring(11, 16)}',
                style: TypeScale.small,
              ),
              Text('${r['table'] ?? tr('Sans table')} · ${trServer(r['statusLabel'] as String)}', style: TypeScale.small),
              if (r['note'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(r['note'] as String)),
              if (customerNote(r) != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    customerNote(r)!,
                    style: TextStyle(color: (r['customer'] as Json)['tag'] == 'risk' ? AppColors.danger : AppColors.ok, fontWeight: FontWeight.w600),
                  ),
                ),
              if (r['customerConfirmed'] == true)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(tr('✔ Le client a confirmé sa venue.'), style: TextStyle(color: AppColors.ok)),
                ),
              if (r['reason'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(trServer(r['reason'] as String), style: TextStyle(color: AppColors.muted)),
                ),
              const SizedBox(height: Space.m),
              Wrap(
                spacing: Space.s,
                runSpacing: Space.s,
                children: [
                  OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'call'), icon: const Icon(Symbols.call_rounded), label: Text(ltr(r['phone'] as String))),
                  if (manage) OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'record'), icon: const Icon(Symbols.person_search_rounded), label: Text(tr('Fiche du client'))),
                  if (manage && status == 'confirmed' && r['reminderMessage'] != null)
                    OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'remind'), icon: const Icon(Symbols.notifications_active_rounded), label: Text(tr('Envoyer un rappel'))),
                  if (manage && (status == 'refused' || status == 'cancelled') && r['refusalMessage'] != null)
                    OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'tell'), icon: const Icon(Symbols.send_rounded), label: Text(tr('Prévenir le client'))),
                  if (manage && status == 'confirmed' && r['message'] != null)
                    FilledButton.icon(onPressed: () => Navigator.pop(ctx, 'send'), icon: const Icon(Symbols.send_rounded), label: Text(tr('Envoyer la confirmation'))),
                  if (manage && status == 'pending') FilledButton.icon(onPressed: () => Navigator.pop(ctx, 'confirm'), icon: const Icon(Symbols.check_rounded), label: Text(tr('Confirmer'))),
                  if (open) FilledButton.tonalIcon(onPressed: () => Navigator.pop(ctx, 'arrived'), icon: const Icon(Symbols.how_to_reg_rounded), label: Text(tr('Client arrivé'))),
                  if (status == 'arrived') FilledButton.tonalIcon(onPressed: () => Navigator.pop(ctx, 'left'), icon: const Icon(Symbols.logout_rounded), label: Text(tr('Libérer la table'))),
                  if (manage && open) OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'table'), icon: const Icon(Symbols.table_restaurant_rounded), label: Text(tr('Choisir la table'))),
                  if (manage && (open || status == 'arrived')) OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'edit'), icon: const Icon(Symbols.edit_rounded), label: Text(tr('Modifier'))),
                  if (manage && status == 'confirmed') OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'no-show'), icon: const Icon(Symbols.person_off_rounded), label: Text(tr('Absent'))),
                  if (manage && status == 'pending')
                    TextButton.icon(
                      onPressed: () => Navigator.pop(ctx, 'refuse'),
                      icon: const Icon(Symbols.block_rounded),
                      label: Text(tr('Refuser')),
                      style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                    ),
                  if (manage && open)
                    TextButton.icon(
                      onPressed: () => Navigator.pop(ctx, 'cancel'),
                      icon: const Icon(Symbols.cancel_rounded),
                      label: Text(tr('Annuler la réservation')),
                      style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    final api = SessionScope.api(context);
    final id = r['id'];
    switch (action) {
      case 'call':
        await launchUrl(Uri(scheme: 'tel', path: r['phone'] as String));
      case 'confirm':
        // Table choisie par le client : elle lui est déjà gardée, un appui suffit
        final table = r['tableChosen'] == true ? r['tableId'] as int? : await _pickTable(tables, r['tableId'] as int?, allowNone: true, party: r['partySize'] as int?);
        if (table == null) return;
        Json? confirmed;
        await _run(
          () async => confirmed = await api.post('/api/reservations/$id/confirm', r['tableChosen'] == true ? {} : {'tableId': table == 0 ? null : table}) as Json,
          done: tr('Réservation confirmée.'),
        );
        if (confirmed?['warning'] != null && mounted) await _warn(trServer(confirmed!['warning'] as String));
        if (confirmed != null && mounted) await sendReservationConfirmation(context, confirmed!);
      case 'send':
        await sendReservationConfirmation(context, r);
      case 'record':
        await showCustomerRecord(context, r['phone'] as String);
      case 'remind':
        await _remind(r);
      case 'tell':
        await _tell(r);
      case 'table':
        final table = await _pickTable(tables, r['tableId'] as int?, allowNone: true, party: r['partySize'] as int?, allowSeveral: true);
        if (table == null) return;
        if (table == -1) {
          final ids = await _pickTables(tables, ((r['tableIds'] as List?) ?? const []).cast<int>(), r['partySize'] as int? ?? 0);
          if (ids == null) return;
          await _run(() => api.post('/api/reservations/$id/table', {'tableIds': ids}), done: tr('Tables réunies enregistrées.'));
          return;
        }
        await _run(() => api.post('/api/reservations/$id/table', {'tableId': table == 0 ? null : table}), done: tr('Table enregistrée.'));
      case 'edit':
        final data = _loader.currentState?.data;
        if (data != null) await _edit(data, r);
      case 'arrived' || 'no-show':
        await _run(() => api.post('/api/reservations/$id/$action', {}));
      case 'left':
        await _run(() => api.post('/api/reservations/$id/left', {}), done: tr('Table libérée.'));
      case 'refuse' || 'cancel':
        final reason = await _askReason(action == 'refuse' ? tr('Refuser la demande') : tr('Annuler la réservation'), action == 'refuse' ? tr('Complet à cette heure-là') : '');
        if (reason == null) return;
        Json? closed;
        await _run(() async => closed = await api.post('/api/reservations/$id/$action', {'reason': reason}) as Json, done: action == 'refuse' ? tr('Demande refusée.') : tr('Réservation annulée.'));
        if (closed != null && mounted) await _tell(closed!);
    }
  }

  /// Table choisie : son id, 0 pour « sans table », null si abandon.
  /// Plusieurs tables réunies pour un grand groupe : la liste choisie, null si abandon.
  Future<List<int>?> _pickTables(List<Json> tables, List<int> current, int party) {
    final chosen = {...current};
    return showDialog<List<int>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) {
          final seats = tables.where((t) => chosen.contains(t['id'])).fold<int>(0, (s, t) => s + ((t['seats'] as int?) ?? 0));
          return AlertDialog(
            title: Text(tr('Réunir des tables')),
            content: SizedBox(
              width: 360,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final t in tables)
                    CheckboxListTile(
                      value: chosen.contains(t['id']),
                      title: Text(t['name'] as String),
                      subtitle: t['seats'] == null ? null : Text(tr('{0} places', [t['seats']])),
                      onChanged: (v) => setInner(() => v == true ? chosen.add(t['id'] as int) : chosen.remove(t['id'])),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(tr('{0} places pour {1} personnes', [seats, party]), style: TypeScale.small.copyWith(color: seats > 0 && seats < party ? AppColors.danger : null)),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Annuler'))),
              FilledButton(
                onPressed: chosen.length < 2
                    ? null
                    : () => Navigator.pop(ctx, [
                        for (final t in tables)
                          if (chosen.contains(t['id'])) t['id'] as int,
                      ]),
                child: Text(tr('Enregistrer')),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<int?> _pickTable(List<Json> tables, int? current, {bool allowNone = false, int? party, bool allowSeveral = false}) {
    if (tables.isEmpty) return Future.value(0);
    return showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tr('Choix de la table')),
        children: [
          if (allowNone) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 0), child: Text(tr('Sans table pour l\'instant'))),
          if (allowSeveral && tables.length > 1)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, -1),
              child: Row(children: [const Icon(Symbols.table_restaurant_rounded, size: 20), const SizedBox(width: 8), Text(tr('Réunir plusieurs tables…'))]),
            ),
          for (final t in tables)
            Builder(
              builder: (_) {
                final seats = t['seats'] as int?;
                final small = seats != null && party != null && party > seats;
                return SimpleDialogOption(
                  onPressed: small ? null : () => Navigator.pop(ctx, t['id'] as int),
                  child: Opacity(
                    opacity: small ? 0.45 : 1,
                    child: Row(
                      children: [
                        Icon(t['id'] == current ? Symbols.radio_button_checked_rounded : Symbols.radio_button_unchecked_rounded, size: 20),
                        const SizedBox(width: 8),
                        Expanded(child: Text(t['name'] as String)),
                        if (seats != null) Text(small ? tr('{0} places : trop petite', [seats]) : tr('{0} places', [seats]), style: TypeScale.small),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Future<String?> _askReason(String title, String initial) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(labelText: tr('Motif (montré au client)')),
          maxLength: 200,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Retour'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text(tr('Valider'))),
        ],
      ),
    );
  }

  Future<void> _edit(Json data, Json? r) async {
    final saved = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ReservationForm(reservation: r, tables: (data['tables'] as List).cast<Json>(), day: isoDate(_day), durationMinutes: (data['settings'] as Json)['durationMinutes'] as int),
    );
    if (saved == null) return;
    await _reload();
    // Réservation prise au téléphone : on propose d'envoyer tout de suite la confirmation et le QR code
    if (saved is Json && saved['warning'] != null && mounted) await _warn(trServer(saved['warning'] as String));
    if (saved is Json && mounted) await sendReservationConfirmation(context, saved);
  }

  Future<void> _settings(Json data) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SettingsForm(settings: data['settings'] as Json, seats: ((data['tables'] as List?) ?? const []).fold<int>(0, (sum, t) => sum + (((t as Json)['seats'] as int?) ?? 0))),
    );
    if (saved == true) await _reload();
  }
}

class _ReservationForm extends StatefulWidget {
  const _ReservationForm({required this.reservation, required this.tables, required this.day, required this.durationMinutes});

  final Json? reservation;
  final List<Json> tables;
  final String day;
  final int durationMinutes;

  @override
  State<_ReservationForm> createState() => _ReservationFormState();
}

class _ReservationFormState extends State<_ReservationForm> {
  late final _name = TextEditingController(text: widget.reservation?['name'] as String? ?? '');
  late final _phone = TextEditingController(text: widget.reservation?['phone'] as String? ?? '');
  late final _note = TextEditingController(text: widget.reservation?['note'] as String? ?? '');
  late int _size = widget.reservation?['partySize'] as int? ?? 2;
  late String _date = (widget.reservation?['startsAt'] as String?)?.substring(0, 10) ?? widget.day;
  late TimeOfDay _time = _parseTime((widget.reservation?['startsAt'] as String?)?.substring(11, 16) ?? '20:00');
  late int _duration = widget.reservation?['durationMinutes'] as int? ?? widget.durationMinutes;
  late int? _table = widget.reservation?['tableId'] as int?;
  bool get _joined => ((widget.reservation?['tableIds'] as List?) ?? const []).length > 1;
  bool _busy = false;

  static TimeOfDay _parseTime(String hhmm) => TimeOfDay(hour: int.parse(hhmm.substring(0, 2)), minute: int.parse(hhmm.substring(3, 5)));
  String get _hhmm => '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final api = SessionScope.api(context);
    final body = {'name': _name.text, 'phone': _phone.text, 'partySize': _size, 'startsAt': '${_date}T$_hhmm', 'durationMinutes': _duration, 'note': _note.text, 'tableId': _table};
    try {
      if (widget.reservation == null) {
        final created = await api.post('/api/reservations', body) as Json;
        if (mounted) Navigator.pop(context, created);
      } else {
        final saved = await api.put('/api/reservations/${widget.reservation!['id']}', body) as Json?;
        if (saved?['warning'] != null && mounted) {
          await showDialog<void>(
            context: context,
            builder: (c) => AlertDialog(
              icon: Icon(Symbols.warning_rounded, color: AppColors.warn),
              content: Text(trServer(saved!['warning'] as String)),
              actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Compris')))],
            ),
          );
        }
        if (mounted) Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.reservation == null ? tr('Nouvelle réservation') : tr('Modifier la réservation'), style: AppText.h2),
            const SizedBox(height: Space.m),
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: tr('Nom du client')),
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: Space.s),
            TextField(
              controller: _phone,
              decoration: InputDecoration(labelText: tr('Téléphone')),
              keyboardType: TextInputType.phone,
            ),
            const SizedBox(height: Space.m),
            Row(
              children: [
                Expanded(child: Text(tr('Nombre de personnes'))),
                IconButton(onPressed: _size > 1 ? () => setState(() => _size--) : null, icon: const Icon(Symbols.remove_circle_rounded)),
                SizedBox(
                  width: 32,
                  child: Text('$_size', textAlign: TextAlign.center, style: AppText.h2),
                ),
                IconButton(onPressed: _size < 60 ? () => setState(() => _size++) : null, icon: const Icon(Symbols.add_circle_rounded)),
              ],
            ),
            const SizedBox(height: Space.s),
            Row(
              children: [
                Expanded(
                  child: DateField(label: tr('Date'), value: _date, onChanged: (v) => setState(() => _date = v ?? _date)),
                ),
                const SizedBox(width: Space.s),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: () async {
                      final t = await showTimePicker(context: context, initialTime: _time);
                      if (t != null) setState(() => _time = t);
                    },
                    icon: const Icon(Symbols.schedule_rounded),
                    label: Text(_hhmm),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.s),
            DropdownButtonFormField<int>(
              initialValue: _duration,
              decoration: InputDecoration(labelText: tr('Table gardée pendant')),
              items: [
                for (final m in {60, 90, 120, 150, 180, 240, _duration}.toList()..sort())
                  DropdownMenuItem(value: m, child: Text(m % 60 == 0 ? tr('{0} h', [m ~/ 60]) : tr('{0} h {1}', [m ~/ 60, (m % 60).toString().padLeft(2, '0')]))),
              ],
              onChanged: (v) => setState(() => _duration = v ?? _duration),
            ),
            if (widget.tables.isNotEmpty) ...[
              const SizedBox(height: Space.s),
              DropdownButtonFormField<int?>(
                initialValue: _table,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('Table')),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text(tr('Sans table pour l\'instant'))),
                  for (final t in widget.tables)
                    // Tables réunies : « Table 4 + Table 5 » tant qu'on garde la table principale
                    DropdownMenuItem<int?>(value: t['id'] as int, child: Text(_joined && t['id'] == widget.reservation!['tableId'] ? widget.reservation!['table'] as String : t['name'] as String)),
                ],
                onChanged: (v) => setState(() => _table = v),
              ),
            ],
            const SizedBox(height: Space.s),
            TextField(
              controller: _note,
              decoration: InputDecoration(labelText: tr('Remarque (facultatif)')),
              maxLength: 200,
            ),
            const SizedBox(height: Space.s),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _busy ? null : _save,
              icon: const Icon(Symbols.check_rounded),
              label: Text(tr('Enregistrer')),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsForm extends StatefulWidget {
  const _SettingsForm({required this.settings, this.seats = 0});

  final Json settings;

  /// Places de toutes les tables : valeur proposée pour la limite de couverts
  final int seats;

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  late bool _online = widget.settings['online'] as bool;
  late int _max = widget.settings['maxPartySize'] as int;
  late int _duration = widget.settings['durationMinutes'] as int;
  late int _days = widget.settings['daysAhead'] as int;
  late int _notice = widget.settings['noticeMinutes'] as int;
  late int _covers = widget.settings['maxCovers'] as int? ?? 0;
  late String _from = widget.settings['openFrom'] as String;
  late String _to = widget.settings['openTo'] as String;
  late final Set<int> _closedDays = {...((widget.settings['closedWeekdays'] as List?) ?? const []).cast<int>()};
  late final List<String> _closedDates = [...((widget.settings['closedDates'] as List?) ?? const []).cast<String>()];
  late String? _ramadanFrom = widget.settings['ramadanFrom'] as String?;
  late String? _ramadanTo = widget.settings['ramadanTo'] as String?;
  late bool _autoReminders = widget.settings['autoReminders'] as bool? ?? true;
  late bool _chooseTable = widget.settings['chooseTable'] == true;
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await SessionScope.api(context).put('/api/reservations/settings', {
        'online': _online,
        'maxPartySize': _max,
        'durationMinutes': _duration,
        'daysAhead': _days,
        'noticeMinutes': _notice,
        'maxCovers': _covers,
        'openFrom': _from,
        'openTo': _to,
        'closedWeekdays': _closedDays.toList()..sort(),
        'closedDates': _closedDates,
        'ramadanFrom': _ramadanFrom,
        'ramadanTo': _ramadanTo,
        'autoReminders': _autoReminders,
        'chooseTable': _chooseTable,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _time(String? current, String fallback) async {
    final c = current ?? fallback;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(c.substring(0, 2)), minute: int.parse(c.substring(3))),
    );
    return t == null ? null : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _addClosedDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 365)), initialDate: now);
    if (d == null) return;
    final v = isoDate(d);
    if (_closedDates.contains(v)) return;
    setState(
      () => _closedDates
        ..add(v)
        ..sort(),
    );
  }

  Future<void> _pick(bool from) async {
    final current = from ? _from : _to;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(current.substring(0, 2)), minute: int.parse(current.substring(3))),
    );
    if (t == null) return;
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => from ? _from = v : _to = v);
  }

  Widget _stepper(String label, int value, int min, int max, int step, ValueChanged<int> onChanged, String Function(int) text) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(onPressed: value - step >= min ? () => onChanged(value - step) : null, icon: const Icon(Symbols.remove_circle_rounded)),
      SizedBox(
        width: 84,
        child: Text(
          text(value),
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      IconButton(onPressed: value + step <= max ? () => onChanged(value + step) : null, icon: const Icon(Symbols.add_circle_rounded)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    String hours(int m) => m < 60 ? tr('{0} min', [m]) : (m % 60 == 0 ? tr('{0} h', [m ~/ 60]) : tr('{0} h {1}', [m ~/ 60, (m % 60).toString().padLeft(2, '0')]));
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Réglages des réservations'), style: AppText.h2),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _online,
            onChanged: (v) => setState(() => _online = v),
            title: Text(tr('Réservation en ligne')),
            subtitle: Text(tr('Le bouton « Réserver une table » apparaît sur la carte en ligne.')),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _chooseTable,
            onChanged: (v) => setState(() => _chooseTable = v),
            title: Text(tr('Le client choisit sa table en réservant')),
            subtitle: Text(tr('Il voit le plan, avec les tables libres à son heure. Vous confirmez toujours la demande.')),
          ),
          Row(
            children: [
              Expanded(child: Text(tr('Heures des réservations'))),
              TextButton(onPressed: () => _pick(true), child: Text(_from)),
              const Text('→'),
              TextButton(onPressed: () => _pick(false), child: Text(_to)),
            ],
          ),
          Text(tr('En ligne, dernière arrivée 30 minutes avant la fermeture. Si vous fermez après minuit, les heures de la nuit comptent pour la soirée choisie.'), style: TypeScale.small),
          const SizedBox(height: Space.m),
          Text(tr('Jours de fermeture'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (i, name) in [tr('Lun'), tr('Mar'), tr('Mer'), tr('Jeu'), tr('Ven'), tr('Sam'), tr('Dim')].indexed)
                FilterChip(
                  label: Text(name),
                  selected: _closedDays.contains(i + 1),
                  onSelected: (on) => setState(() {
                    if (on && _closedDays.length < 6) {
                      _closedDays.add(i + 1);
                    } else {
                      _closedDays.remove(i + 1);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: Space.s),
          Row(
            children: [
              Expanded(
                child: Text(tr('Dates fermées (Aïd, congés)'), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              TextButton.icon(onPressed: _addClosedDate, icon: const Icon(Symbols.add_rounded), label: Text(tr('Ajouter'))),
            ],
          ),
          if (_closedDates.isEmpty)
            Text(tr('Aucune'), style: TypeScale.small)
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final d in _closedDates) InputChip(label: Text(date(d)), onDeleted: () => setState(() => _closedDates.remove(d)))],
            ),
          const SizedBox(height: Space.s),
          Row(
            children: [
              Expanded(
                child: Text(tr('Heures pendant le Ramadan'), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              TextButton(
                onPressed: () async {
                  final v = await _time(_ramadanFrom, '20:00');
                  if (v != null) setState(() => _ramadanFrom = v);
                },
                child: Text(_ramadanFrom ?? tr('comme d\'habitude')),
              ),
              if (_ramadanFrom != null) ...[
                const Text('→'),
                TextButton(
                  onPressed: () async {
                    final v = await _time(_ramadanTo, '02:00');
                    if (v != null) setState(() => _ramadanTo = v);
                  },
                  child: Text(_ramadanTo ?? '--:--'),
                ),
                IconButton(onPressed: () => setState(() => _ramadanFrom = _ramadanTo = null), icon: const Icon(Symbols.close_rounded), tooltip: tr('Retirer')),
              ],
            ],
          ),
          Text(tr('Pendant le mois du Ramadan, ces heures remplacent les heures habituelles, sans rien changer à la main.'), style: TypeScale.small),
          const SizedBox(height: 8),
          _stepper(tr('Personnes au plus (en ligne)'), _max, 1, 60, 1, (v) => setState(() => _max = v), (v) => '$v'),
          _stepper(tr('Couverts au plus en même temps (en ligne)'), _covers, 0, 500, 5, (v) => setState(() => _covers = v), (v) => v == 0 ? tr('sans limite') : '$v'),
          Text(tr('Au-delà, l\'heure est affichée « complet » sur le formulaire en ligne. L\'équipe n\'est pas bloquée, mais elle est prévenue.'), style: TypeScale.small),
          if (_covers == 0 && widget.seats > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _covers = widget.seats),
                icon: const Icon(Symbols.auto_fix_high_rounded),
                label: Text(tr('Mettre {0} (les places de vos tables)', [widget.seats])),
              ),
            ),
          _stepper(tr('Table gardée pendant'), _duration, 15, 600, 15, (v) => setState(() => _duration = v), hours),
          _stepper(tr('Au moins … à l\'avance'), _notice, 0, 2880, 30, (v) => setState(() => _notice = v), hours),
          _stepper(tr('Jusqu\'à … jours à l\'avance'), _days, 1, 365, 1, (v) => setState(() => _days = v), (v) => tr('{0} j', [v])),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _autoReminders,
            onChanged: (v) => setState(() => _autoReminders = v),
            title: Text(tr('Rappel automatique au client')),
            subtitle: Text(tr('Environ 3 heures avant, le client reçoit un rappel pour confirmer ou annuler (notification sur son téléphone, et WhatsApp si c\'est réglé).')),
          ),
          const SizedBox(height: Space.m),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: _busy ? null : _save,
            icon: const Icon(Symbols.check_rounded),
            label: Text(tr('Enregistrer')),
          ),
        ],
      ),
    );
  }
}

/// La salle à l'heure choisie, sur le plan : libre, à confirmer, réservée, client arrivé, bloquée.
class _RoomTonight extends StatefulWidget {
  const _RoomTonight({super.key, required this.day, required this.today, required this.data, required this.onOpen, required this.onChanged});

  final String day;
  final bool today;

  /// Carnet du jour : quand il change, la salle est relue
  final Json data;
  final ValueChanged<Json> onOpen;
  final Future<void> Function() onChanged;

  @override
  State<_RoomTonight> createState() => _RoomTonightState();
}

class _RoomTonightState extends State<_RoomTonight> {
  /// Heure montrée ; null : maintenant. Un autre jour : l'heure de la première réservation
  late String? _time = widget.today ? null : _firstTime;
  Json? _room;
  Object? _error;
  int _turn = 0;
  final _chosen = GlobalKey();

  @override
  void initState() {
    super.initState();
    // L'heure montrée est amenée au milieu de la rangée
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _chosen.currentContext?.findRenderObject();
      if (chip != null) Scrollable.maybeOf(_chosen.currentContext!)?.position.ensureVisible(chip, alignment: .5);
    });
    _load();
  }

  @override
  void didUpdateWidget(_RoomTonight old) {
    super.didUpdateWidget(old);
    if (!identical(old.data, widget.data)) _load();
  }

  String get _firstTime {
    final times = _times;
    final starts = [
      for (final r in (widget.data['reservations'] as List).cast<Json>())
        if (const ['pending', 'confirmed', 'arrived'].contains(r['status'])) (r['startsAt'] as String).substring(11, 16),
    ];
    final first = starts.firstOrNull;
    if (first == null) return times.first;
    final half = '${first.substring(0, 3)}${first.substring(3).compareTo('30') < 0 ? '00' : '30'}';
    return times.contains(half) ? half : times.first;
  }

  /// Toutes les demi-heures d'ouverture ; après minuit, les heures comptent pour la soirée
  List<String> get _times {
    final s = widget.data['settings'] as Json;
    int m(String v) => int.parse(v.substring(0, 2)) * 60 + int.parse(v.substring(3, 5));
    final from = m(s['openFrom'] as String);
    var to = m(s['openTo'] as String);
    if (to <= from) to += 24 * 60;
    return [for (var t = from; t < to; t += 30) '${(t ~/ 60 % 24).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}'];
  }

  Future<void> _load() async {
    final turn = ++_turn, t = _time;
    var day = widget.day;
    if (t != null && t.compareTo((widget.data['settings'] as Json)['openFrom'] as String) < 0) day = isoDate(parseDate(day)!.add(const Duration(days: 1)));
    try {
      final room = await SessionScope.api(context).get('/api/reservations/room', {if (t != null) 'at': '${day}T$t'}) as Json;
      if (mounted && turn == _turn) setState(() => (_room = room, _error = null));
    } catch (e) {
      if (mounted && turn == _turn) setState(() => _error = e);
    }
  }

  static RoomState _state(Json t) => switch (t['state']) {
    'pending' => RoomState.pending,
    'confirmed' => RoomState.booked,
    'arrived' => RoomState.seated,
    'blocked' => RoomState.blocked,
    _ => RoomState.free,
  };

  static String _label(RoomState s) => switch (s) {
    RoomState.free => tr('Libre'),
    RoomState.pending => tr('À confirmer'),
    RoomState.booked => tr('Réservée'),
    RoomState.seated => tr('Client arrivé'),
    RoomState.blocked => tr('Bloquée'),
  };

  Future<void> _tap(Json t) async {
    if (t['booking'] case final Json r) return widget.onOpen(r);
    final blocked = t['blocked'] == true;
    if (_room?['canManage'] != true) return;
    final yes = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${t['name']} · ${_label(_state(t))}', style: AppText.h2),
              Text(
                [
                  if (t['seats'] != null) tr('{0} places', [t['seats']]),
                  tr('Bloquée : personne ne peut la réserver.'),
                ].join(' · '),
                style: TypeScale.small,
              ),
              const SizedBox(height: Space.m),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(c, true),
                icon: Icon(blocked ? Symbols.lock_open_rounded : Symbols.block_rounded),
                label: Text(blocked ? tr('Débloquer la table') : tr('Bloquer la table')),
              ),
            ],
          ),
        ),
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await SessionScope.api(context).post('/api/tables/${t['id']}/block', {'blocked': !blocked});
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tables = ((_room?['tables'] as List?) ?? const []).cast<Json>();
    final counts = {for (final s in RoomState.values) s: tables.where((t) => _state(t) == s).length};
    final unplaced = [
      for (final t in tables)
        if (t['x'] == null && t['state'] != 'free') t,
    ];
    void show(String? t) {
      setState(() => _time = t);
      _load();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('La salle'), style: TypeScale.h2),
        const SizedBox(height: Space.xs),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              if (widget.today) FilterPill(label: tr('Maintenant'), selected: _time == null, onTap: () => show(null)),
              for (final t in _times) FilterPill(key: t == _time ? _chosen : null, label: t, selected: _time == t, onTap: () => show(t)),
            ],
          ),
        ),
        const SizedBox(height: Space.s),
        if (_room == null)
          SizedBox(
            height: 160,
            child: Center(
              child: _error == null ? const CircularProgressIndicator() : OutlinedButton(onPressed: _load, child: Text(tr('Réessayer'))),
            ),
          )
        else ...[
          RoomPlan(
            tables: tables,
            plans: plansIn(_room),
            landmarks: (_room!['landmarks'] as List).cast<Json>(),
            tint: (t) => roomTint(_state(t)),
            note: (t) => ((t['booking'] as Json?)?['startsAt'] as String?)?.substring(11, 16),
            guest: (t) => (name: (t['booking'] as Json?)?['name'] as String?, people: (t['booking'] as Json?)?['partySize'] as int?),
            describe: (t) => [_label(_state(t)), ?(t['booking'] as Json?)?['name']].join(', '),
            onTap: _tap,
          ),
          const SizedBox(height: Space.xs),
          RoomLegend([
            for (final s in RoomState.values)
              if (s == RoomState.free || counts[s]! > 0) (roomTint(s), '${_label(s)} (${counts[s]})'),
          ]),
          for (final t in unplaced)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Text('${t['name']} · ${_label(_state(t))}', style: TypeScale.small),
            ),
        ],
      ],
    );
  }
}

/// Plan de salle du moment : libre, réservée ou occupée (client arrivé ou commande en cours), dit en toutes lettres.
class _TablesNow extends StatelessWidget {
  const _TablesNow({required this.tables, required this.reservations});

  final List<Json> tables;
  final List<Json> reservations;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final seated = {
      for (final r in reservations)
        if (r['status'] == 'arrived') r['table'],
    };
    bool busy(Json t) => t['busy'] == true || seated.contains(t['name']);
    bool held(Json t) => !busy(t) && t['heldBy'] != null;
    final b = tables.where(busy).length;
    final h = tables.where(held).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Tables maintenant'), style: TypeScale.h2),
        Text(tr('{0} libre(s) · {1} réservée(s) · {2} occupée(s)', ['${tables.length - b - h}', '$h', '$b']), style: TypeScale.body.copyWith(color: p.inkSecondary)),
        const SizedBox(height: Space.s),
        ResponsiveGrid(
          phone: 2,
          tablet: 4,
          desktop: 5,
          gap: Space.xs,
          children: [
            for (final t in tables)
              Container(
                padding: const EdgeInsets.all(Space.s),
                decoration: BoxDecoration(
                  color: busy(t) ? p.primarySoft : (held(t) ? p.warningSoft : p.surface),
                  borderRadius: BorderRadius.circular(Radii.field),
                  border: Border.all(color: busy(t) ? p.primary : (held(t) ? p.warning : p.border)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t['name'] as String, style: TypeScale.table.copyWith(fontWeight: FontWeight.w600)),
                    Text(
                      busy(t) ? tr('occupée') : (held(t) ? tr('réservée {0}', [t['heldAt']]) : tr('libre')),
                      style: TypeScale.small.copyWith(color: held(t) ? p.warningInk : (busy(t) ? p.ink : p.inkSecondary)),
                    ),
                    if (t['heldBy'] != null) Text(t['heldBy'] as String, style: TypeScale.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
