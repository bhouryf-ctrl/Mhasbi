import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'leak_screen.dart' show LockedPreview;

/// Ouvre le partage WhatsApp (wa.me) avec le texte du résumé.
Future<void> shareOnWhatsApp(BuildContext context, String link) async {
  final ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Impossible d\'ouvrir WhatsApp sur cet appareil.'))));
}

/// Une ligne du résumé, avec le point rouge des alertes.
class _SummaryLine extends StatelessWidget {
  const _SummaryLine(this.line);

  final Json line;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final alert = line['alert'] == true;
    return Padding(
      padding: const EdgeInsets.only(top: Space.xs),
      child: Text(
        line['text'] as String,
        style: TypeScale.body.copyWith(color: alert ? p.dangerInk : p.ink, fontWeight: alert ? FontWeight.w600 : null),
      ),
    );
  }
}

/// Exemple affiché flouté en formule Essentiel.
const _sampleLines = [
  {'text': '💰 Bi3a lyoum : 1 240,000 DT (+12 %)', 'alert': false},
  {'text': '💸 Flous kharjet : 310,500 DT', 'alert': false},
  {'text': '🏦 Solde mta3 lyoum : 929,500 DT', 'alert': false},
  {'text': '🧮 Caisse : Matin s7i7a · Soir écart −8,000 DT ⚠️', 'alert': true},
  {'text': '🛡️ Fuite estimée : 21,400 DT – akther produit : Café moulu', 'alert': true},
];

/// Carte « Résumé du soir » de Ma journée (propriétaire) : le résumé du jour tel qu'il part
/// sur WhatsApp, avec le bouton de partage. En Essentiel, aperçu flouté et formule qui l'ouvre.
class EveningSummaryCard extends StatelessWidget {
  const EveningSummaryCard({super.key, required this.day});

  final String day;

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    if (me == null || !me.isOwner) return const SizedBox.shrink();
    final api = SessionScope.api(context);
    return Loader<Json>(
      key: ValueKey('evening-$day'),
      load: () async => await api.get('/api/evening-summary', {'date': day}) as Json,
      builder: (context, data, reload) {
        final locked = data['locked'] == true;
        final summary = data['summary'] as Json?;
        final lines = locked ? _sampleLines.cast<Json>() : (summary!['lines'] as List).cast<Json>();
        final card = _card(context, data, summary, lines, locked);
        if (!locked) return card;
        return SizedBox(
          height: 340,
          child: LockedPreview(plan: 'Pro', feature: 'evening_summary', child: card),
        );
      },
    );
  }

  Widget _card(BuildContext context, Json data, Json? summary, List<Json> lines, bool locked) {
    final settings = data['settings'] as Json;
    final alert = summary?['alert'] == true;
    final enabled = settings['enabled'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: SideCard(
        title: tr('Résumé du soir'),
        icon: Symbols.nights_stay_rounded,
        tone: alert ? PillTone.danger : PillTone.primary,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StatusPill(
              enabled ? tr('Envoi à {0}', [settings['time']]) : tr('Envoi désactivé'),
              tone: enabled ? PillTone.success : PillTone.neutral,
              dense: true,
              icon: enabled ? Symbols.schedule_rounded : Symbols.notifications_off_rounded,
            ),
          ),
          const SizedBox(height: Space.xs),
          if (summary != null) Text(summary['title'] as String, style: TypeScale.plex(15, weight: FontWeight.w600)),
          for (final l in lines) _SummaryLine(l),
          const SizedBox(height: Space.s),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              FilledButton.icon(
                onPressed: locked ? null : () => shareOnWhatsApp(context, summary!['share'] as String),
                icon: const Icon(Symbols.send_rounded, size: 20),
                label: Text(tr('Partager sur WhatsApp')),
              ),
              OutlinedButton.icon(
                onPressed: locked ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EveningSummarySettingsScreen())),
                icon: const Icon(Symbols.tune_rounded, size: 20),
                label: Text(tr('Réglages du résumé')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Réglages du résumé du soir (propriétaire, formules Pro et Premium).
class EveningSummarySettingsScreen extends StatelessWidget {
  const EveningSummarySettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: Navigator.canPop(context) ? AppBar(toolbarHeight: 48) : null,
      body: Loader<Json>(
        load: () async => await api.get('/api/evening-summary') as Json,
        builder: (context, data, reload) => data['locked'] == true
            ? LockedPreview(
                plan: 'Pro',
                feature: 'evening_summary',
                child: _SettingsBody(data: data, onChanged: reload),
              )
            : _SettingsBody(data: data, onChanged: reload),
      ),
    );
  }
}

class _SettingsBody extends StatefulWidget {
  const _SettingsBody({required this.data, required this.onChanged});

  final Json data;
  final Future<void> Function() onChanged;

  @override
  State<_SettingsBody> createState() => _SettingsBodyState();
}

class _SettingsBodyState extends State<_SettingsBody> {
  late Json _s = Map.of(widget.data['settings'] as Json);
  late final List<TextEditingController> _phones = [for (var i = 0; i < 3; i++) TextEditingController(text: i < (_s['phones'] as List).length ? '+${(_s['phones'] as List)[i]}' : '')];
  bool _saving = false;
  bool _sending = false;
  List<Json>? _results;

  static const _items = [
    ('sales', 'Ventes du jour et comparaison'),
    ('outflows', 'Sorties d\'argent'),
    ('balance', 'Solde de la journée'),
    ('cash', 'Écart de caisse par service'),
    ('leak', 'Fuite estimée'),
    ('partners', 'Remises partenaires'),
    ('attention', 'Points d\'attention'),
  ];

  @override
  void dispose() {
    for (final c in _phones) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save(Json patch) async {
    setState(() {
      _s = {..._s, ...patch};
      _saving = true;
    });
    try {
      final saved = await SessionScope.api(context).put('/api/evening-summary/settings', patch) as Json;
      if (mounted) setState(() => _s = saved);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _savePhones() => _save({
    'phones': [
      for (final c in _phones)
        if (c.text.trim().isNotEmpty) c.text.trim(),
    ],
  });

  Future<void> _pickTime() async {
    final parts = (_s['time'] as String).split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
    );
    if (picked != null) await _save({'time': '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}'});
  }

  Future<void> _preview() async {
    setState(() => _sending = true);
    final api = SessionScope.api(context);
    try {
      await _savePhones();
      final r = await api.post('/api/evening-summary/preview') as Json;
      if (mounted) setState(() => _results = (r['results'] as List).cast<Json>());
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  static String _channel(String c) => switch (c) {
    'whatsapp' => 'WhatsApp',
    'email' => tr('E-mail'),
    'app' => tr('Dans l\'application'),
    _ => c,
  };

  static (String, PillTone) _status(String s) => switch (s) {
    'sent' => (tr('Envoyé'), PillTone.success),
    'failed' => (tr('Échec'), PillTone.danger),
    _ => (tr('Pas envoyé'), PillTone.warning),
  };

  Widget _resultRow(Json r) {
    final (label, tone) = _status(r['status'] as String);
    final detail = (r['detail'] as String?) ?? '';
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(switch (r['channel']) {
        'whatsapp' => Symbols.chat_rounded,
        'email' => Symbols.mail_rounded,
        _ => Symbols.smartphone_rounded,
      }),
      title: Text([_channel(r['channel'] as String), if ((r['recipient'] as String).isNotEmpty) r['recipient']].join(' · ')),
      subtitle: detail.isEmpty ? null : Text(trServer(detail), style: TypeScale.small),
      trailing: StatusPill(label, tone: tone, dense: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final enabled = _s['enabled'] == true;
    final items = (_s['items'] as Json);
    final history = (widget.data['history'] as List).cast<Json>();
    final configured = widget.data['whatsappConfigured'] == true;

    final main = <Widget>[
      Surface(
        padding: const EdgeInsets.symmetric(vertical: Space.xxs),
        child: Column(
          children: [
            SwitchListTile(
              value: enabled,
              onChanged: (v) => _save({'enabled': v}),
              secondary: const Icon(Symbols.nights_stay_rounded),
              title: Text(tr('Recevoir le résumé chaque soir'), style: TypeScale.plex(15, weight: FontWeight.w600)),
              subtitle: Text(tr('Ventes, sorties d\'argent, caisse et fuite, sur WhatsApp.'), style: TypeScale.small),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Symbols.schedule_rounded),
              title: Text(tr('Heure d\'envoi')),
              trailing: OutlinedButton(onPressed: _pickTime, child: Text(_s['time'] as String)),
            ),
            const Divider(height: 1),
            SwitchListTile(
              value: _s['onlyAlerts'] == true,
              onChanged: (v) => _save({'onlyAlerts': v}),
              secondary: const Icon(Symbols.notification_important_rounded),
              title: Text(tr('Seulement s\'il y a une alerte')),
              subtitle: Text(tr('Écart de caisse anormal, fuite, ventes en forte baisse ou caisse pas fermée.'), style: TypeScale.small),
            ),
            const Divider(height: 1),
            SwitchListTile(value: _s['email'] == true, onChanged: (v) => _save({'email': v}), secondary: const Icon(Symbols.mail_rounded), title: Text(tr('Aussi par e-mail'))),
          ],
        ),
      ),
      const SizedBox(height: Space.m),
      Text(tr('Numéros WhatsApp'), style: TypeScale.h3),
      const SizedBox(height: Space.xs),
      Surface(
        child: Column(
          children: [
            for (final (i, c) in _phones.indexed)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : Space.xs),
                child: TextField(
                  controller: c,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(labelText: i == 0 ? tr('Numéro principal') : tr('Autre numéro (facultatif)'), hintText: '+216 98 123 456', prefixIcon: const Icon(Symbols.call_rounded)),
                  onSubmitted: (_) => _savePhones(),
                ),
              ),
            const SizedBox(height: Space.s),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: OutlinedButton(onPressed: _saving ? null : _savePhones, child: Text(tr('Enregistrer les numéros'))),
            ),
          ],
        ),
      ),
      const SizedBox(height: Space.m),
      Text(tr('Langue du résumé'), style: TypeScale.h3),
      const SizedBox(height: Space.xs),
      Wrap(
        children: [
          for (final (code, label) in [('derja', 'Derja'), ('fr', 'Français'), ('ar', 'العربية')]) FilterPill(label: label, selected: _s['language'] == code, onTap: () => _save({'language': code})),
        ],
      ),
      const SizedBox(height: Space.m),
      Text(tr('Ce que contient le résumé'), style: TypeScale.h3),
      const SizedBox(height: Space.xs),
      Surface(
        padding: const EdgeInsets.symmetric(vertical: Space.xxs),
        child: Column(
          children: [
            for (final (key, label) in _items)
              CheckboxListTile(
                value: items[key] == true,
                onChanged: (v) => _save({
                  'items': {key: v == true},
                }),
                title: Text(tr(label)),
                dense: true,
              ),
          ],
        ),
      ),
    ];

    final side = <Widget>[
      SideCard(
        title: tr('Recevoir un aperçu maintenant'),
        icon: Symbols.send_rounded,
        tone: PillTone.accent,
        children: [
          Text(tr('Le résumé d\'aujourd\'hui, envoyé tout de suite sur les canaux réglés.'), style: TypeScale.small),
          const SizedBox(height: Space.s),
          FilledButton.icon(
            onPressed: _sending ? null : _preview,
            icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Symbols.send_rounded, size: 20),
            label: Text(tr('Recevoir un aperçu maintenant')),
          ),
          if (_results != null) ...[const SizedBox(height: Space.xs), for (final r in _results!) _resultRow(r)],
        ],
      ),
      if (!configured)
        Padding(
          padding: const EdgeInsets.only(top: Space.m),
          child: InfoHint(
            tr('L\'envoi WhatsApp n\'est pas encore branché sur le serveur. En attendant, le résumé est dans Ma journée (bouton « Partager sur WhatsApp ») et par e-mail.'),
            icon: Symbols.info_rounded,
          ),
        ),
      SideCard(
        title: tr('Journal des envois'),
        icon: Symbols.history_rounded,
        tone: PillTone.neutral,
        children: [
          if (history.isEmpty)
            Text(tr('Aucun envoi pour l\'instant.'), style: TypeScale.small.copyWith(color: p.inkMuted))
          else
            for (final h in history.take(12))
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _resultRow(h),
                  Text([date(h['date'] as String), h['kind'] == 'preview' ? tr('Aperçu') : tr('Envoi du soir')].join(' · '), style: TypeScale.small.copyWith(color: p.inkMuted)),
                ],
              ),
        ],
      ),
    ];

    return PageBody(
      children: [
        PageHeader(title: tr('Résumé du soir'), subtitle: tr('Chaque soir, la journée en quelques lignes sur votre WhatsApp')),
        TwoPane(main: main, side: side),
      ],
    );
  }
}
