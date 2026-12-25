import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Envoi de la confirmation au client : WhatsApp ou SMS avec le lien de son QR code d'arrivée.
Future<bool> sendReservationConfirmation(BuildContext context, Json r) => sendReservationMessage(
  context,
  r,
  r['message'] as String?,
  title: tr('Envoyer la confirmation à {0}', [r['name']]),
  hint: tr('Le message contient le lien de son QR code : il le montre à l\'accueil en arrivant.'),
);

/// Message au client (confirmation, rappel, refus) par WhatsApp ou SMS, depuis le téléphone.
/// Renvoie true si un envoi a été lancé (WhatsApp ou SMS ouvert).
Future<bool> sendReservationMessage(BuildContext context, Json r, String? message, {required String title, String? hint}) async {
  if (message == null) return false;
  final phone = r['whatsappPhone'] as String? ?? '';
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: AppText.h2),
            if (hint != null) ...[const SizedBox(height: 4), Text(hint, style: TypeScale.small)],
            const SizedBox(height: Space.s),
            Surface(child: Text(message, style: TypeScale.small)),
            const SizedBox(height: Space.m),
            FilledButton.icon(onPressed: () => Navigator.pop(ctx, 'whatsapp'), icon: const Icon(Symbols.chat_rounded), label: Text(tr('Envoyer par WhatsApp'))),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(onPressed: () => Navigator.pop(ctx, 'sms'), icon: const Icon(Symbols.sms_rounded), label: Text(tr('Envoyer par SMS'))),
            TextButton.icon(onPressed: () => Navigator.pop(ctx, 'copy'), icon: const Icon(Symbols.content_copy_rounded), label: Text(tr('Copier le message'))),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return false;
  switch (choice) {
    case 'whatsapp':
      await launchUrl(Uri.https('wa.me', '/$phone', {'text': message}), mode: LaunchMode.externalApplication);
    case 'sms':
      await launchUrl(Uri(scheme: 'sms', path: r['phone'] as String, queryParameters: {'body': message}));
    case 'copy':
      await Clipboard.setData(ClipboardData(text: message));
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Message copié.'))));
  }
  return true;
}

/// Ce que l'on sait du client (par son numéro) : habitué, ou client à risque (absences).
String? customerNote(Json r) {
  final c = r['customer'] as Json?;
  if (c == null) return null;
  final visits = c['visits'] as int? ?? 0;
  final noShows = c['noShows'] as int? ?? 0;
  return switch (c['tag']) {
    'risk' => tr('Client à risque : {0} fois pas venu, {1} venue(s)', [noShows, visits]),
    'regular' => tr('Habitué : {0} venues', [visits]),
    _ => null,
  };
}

/// Fiche du client : ses venues, ses absences et ses réservations dans l'établissement.
Future<void> showCustomerRecord(BuildContext context, String phone) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.7,
        child: Loader<Json>(
          load: () async => await SessionScope.api(ctx).get('/api/reservations/customer', {'phone': phone}) as Json,
          builder: (ctx, data, _) {
            final list = (data['reservations'] as List).cast<Json>();
            return ListView(
              padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
              children: [
                Text(tr('Fiche de {0}', [data['name'] ?? phone]), style: AppText.h2),
                Text(phone, style: TypeScale.small),
                const SizedBox(height: Space.m),
                KpiStrip(
                  items: [
                    Kpi(label: tr('Venues'), value: '${data['visits']}', icon: Symbols.how_to_reg_rounded),
                    Kpi(label: tr('Pas venu'), value: '${data['noShows']}', icon: Symbols.person_off_rounded),
                    Kpi(label: tr('Annulées'), value: '${data['cancelled']}', icon: Symbols.cancel_rounded),
                  ],
                ),
                if (data['tag'] == 'risk') ...[
                  const SizedBox(height: Space.s),
                  Notice(tr('Client à risque : il n\'est pas venu plusieurs fois. Appelez-le pour confirmer, ou gardez la table moins longtemps.'), tone: Tone.warn, icon: Symbols.warning_rounded),
                ],
                if (data['tag'] == 'regular') ...[const SizedBox(height: Space.s), Notice(tr('Habitué : un client fidèle de la maison.'), tone: Tone.ok, icon: Symbols.favorite_rounded)],
                const SizedBox(height: Space.m),
                SectionTitle(tr('Ses réservations')),
                RowsCard(
                  empty: tr('Aucune réservation.'),
                  children: [
                    for (final r in list)
                      InfoRow(
                        label: '${date((r['startsAt'] as String).substring(0, 10), weekday: true)} · ${(r['startsAt'] as String).substring(11, 16)}',
                        sub: [
                          tr('{0} pers.', [r['partySize']]),
                          r['table'] ?? tr('sans table'),
                        ].join(' · '),
                        value: trServer(r['statusLabel'] as String),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// Accueil du client : on scanne le QR code de sa réservation (ou on tape son code), on vérifie
/// que c'est la bonne personne, puis on l'installe à sa table.
class ReservationCheckInScreen extends StatefulWidget {
  const ReservationCheckInScreen({super.key});

  @override
  State<ReservationCheckInScreen> createState() => _ReservationCheckInScreenState();
}

class _ReservationCheckInScreenState extends State<ReservationCheckInScreen> {
  final _scanner = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  final _code = TextEditingController();
  Json? _found;
  bool _busy = false;
  String? _lastScan;
  int _count = 1;

  @override
  void dispose() {
    _scanner.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _lookup(String code) async {
    if (_busy || code.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final data = await SessionScope.api(context).get('/api/reservations/check-in', {'code': code.trim()}) as Json;
      await _scanner.stop();
      if (mounted) setState(() => _found = data);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onDetect(BarcodeCapture capture) {
    final raw = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
    if (raw == null || raw == _lastScan) return;
    _lastScan = raw;
    HapticFeedback.mediumImpact();
    _lookup(raw);
  }

  Future<void> _again() async {
    setState(() {
      _found = null;
      _lastScan = null;
      _count = 1;
      _code.clear();
    });
    await _scanner.start();
  }

  Future<void> _arrived() async {
    final r = _found!['reservation'] as Json;
    final api = SessionScope.api(context);
    var table = r['table'] as String?;
    try {
      setState(() => _busy = true);
      final tables = (_found!['tables'] as List).cast<Json>();
      if (r['tableId'] == null && r['status'] != 'arrived' && _found!['canManage'] == true && tables.isNotEmpty) {
        final picked = await showDialog<Json>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text(tr('Quelle table pour {0} ?', [r['name']])),
            children: [for (final t in tables) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, t), child: Text(t['name'] as String))],
          ),
        );
        if (picked == null) return;
        await api.post('/api/reservations/${r['id']}/table', {'tableId': picked['id']});
        table = picked['name'] as String;
      }
      final done = await api.post('/api/reservations/${r['id']}/admit', {'count': _count}) as Json;
      if (!mounted) return;
      final entered = tr('{0}/{1} entrée(s)', [done['arrivedGuests'], done['partySize']]);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(table == null ? tr('Groupe de {0} : {1}.', [r['name'], entered]) : tr('Groupe de {0} : {1}. Table : {2}.', [r['name'], entered, table]))));
      // Prêt pour la personne suivante (un scan par personne)
      await _again();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: Text(tr('Arrivée d\'un client'))),
    body: _found == null ? _scan() : _result(),
  );

  Widget _scan() => PageBody(
    children: [
      PageHeader(title: tr('Scanner la réservation'), subtitle: tr('Le client montre le QR code reçu par message. Visez-le avec la caméra.')),
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Radii.card),
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileScanner(
                    controller: _scanner,
                    onDetect: _onDetect,
                    errorBuilder: (context, error) => ColoredBox(
                      color: AppColors.card,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(Space.l),
                          child: Text(tr('Caméra indisponible : autorisez la caméra, ou tapez le code du client ci-dessous.'), textAlign: TextAlign.center),
                        ),
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: Center(
                      child: FractionallySizedBox(
                        widthFactor: 0.65,
                        heightFactor: 0.65,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white, width: 3),
                            borderRadius: BorderRadius.circular(Radii.card),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_busy)
                    const ColoredBox(
                      color: Color(0x66000000),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: Space.l),
      SectionTitle(tr('Ou tapez le code')),
      Surface(
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(labelText: tr('Code sous le QR code'), hintText: 'AB12 CD34'),
                onSubmitted: _lookup,
              ),
            ),
            const SizedBox(width: Space.s),
            FilledButton(onPressed: _busy ? null : () => _lookup(_code.text), child: Text(tr('Vérifier'))),
          ],
        ),
      ),
    ],
  );

  Widget _result() {
    final r = _found!['reservation'] as Json;
    final r0 = _found!['reservation'] as Json;
    final warnings = [...(_found!['warnings'] as List).cast<String>(), if ((r0['customer'] as Json?)?['tag'] == 'risk') ?customerNote(r0)];
    final starts = r['startsAt'] as String;
    final ok = _found!['canArrive'] == true;
    final party = r['partySize'] as int? ?? 0;
    final arrived = r['arrivedGuests'] as int? ?? 0;
    final remaining = r['remainingGuests'] as int? ?? party;
    return PageBody(
      children: [
        Notice(
          warnings.isEmpty ? tr('Réservation trouvée : vérifiez le nom avec le client.') : warnings.map(trServer).join('\n'),
          tone: warnings.isEmpty ? Tone.ok : Tone.warn,
          icon: warnings.isEmpty ? Symbols.verified_rounded : Symbols.warning_rounded,
        ),
        const SizedBox(height: Space.m),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(r['name'] as String, style: AppText.h1, textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text('${tr('{0} pers.', [r['partySize']])} · ${date(starts.substring(0, 10), weekday: true)} · ${starts.substring(11, 16)}', textAlign: TextAlign.center, style: TypeScale.small),
              const SizedBox(height: Space.l),
              Container(
                padding: const EdgeInsets.symmetric(vertical: Space.l),
                decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(Radii.card)),
                child: Column(
                  children: [
                    Icon(Symbols.table_restaurant_rounded, size: 36, color: AppColors.accent),
                    const SizedBox(height: 6),
                    Text(r['table'] as String? ?? tr('Pas encore de table'), style: AppText.h1.copyWith(color: AppColors.accent)),
                  ],
                ),
              ),
              if (r['note'] != null) ...[const SizedBox(height: Space.m), InfoRow(label: tr('Remarque du client'), sub: r['note'] as String, leading: const Icon(Symbols.sticky_note_2_rounded))],
              InfoRow(
                label: tr('Personnes entrées'),
                sub: remaining == 0 ? tr('Complet : personne d\'autre ne peut entrer avec ce QR code.') : tr('Il reste {0} place(s) sur ce QR code.', [remaining]),
                value: '$arrived / $party',
                leading: const Icon(Symbols.groups_rounded),
              ),
              InfoRow(label: tr('Téléphone'), value: r['phone'] as String, leading: const Icon(Symbols.call_rounded)),
              InfoRow(label: tr('Code de la réservation'), value: r['code'] as String, leading: const Icon(Symbols.qr_code_2_rounded)),
            ],
          ),
        ),
        const SizedBox(height: Space.l),
        if (ok) ...[
          if (remaining > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton.outlined(onPressed: _count > 1 ? () => setState(() => _count--) : null, icon: const Icon(Symbols.remove_rounded)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.l),
                  child: Text('$_count', style: AppText.h1),
                ),
                IconButton.outlined(onPressed: _count < remaining ? () => setState(() => _count++) : null, icon: const Icon(Symbols.add_rounded)),
              ],
            ),
          const SizedBox(height: Space.s),
          FilledButton.icon(
            onPressed: _busy ? null : _arrived,
            icon: const Icon(Symbols.how_to_reg_rounded),
            label: Text(_count == 1 ? tr('Faire entrer 1 personne') : tr('Faire entrer {0} personnes', [_count])),
          ),
        ],
        const SizedBox(height: Space.s),
        OutlinedButton.icon(onPressed: _busy ? null : _again, icon: const Icon(Symbols.qr_code_scanner_rounded), label: Text(tr('Scanner un autre client'))),
      ],
    );
  }
}
