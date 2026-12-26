import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/push.dart';
import '../core/session.dart';
import 'widgets.dart';

/// Activer les notifications push sur ce téléphone ou cet ordinateur (demandes de l'équipe reçues).
class PushCard extends StatefulWidget {
  const PushCard({super.key, this.forEmployee = false});

  /// Employé : prévenu de la réponse à ses demandes ; responsable : des demandes reçues.
  final bool forEmployee;

  @override
  State<PushCard> createState() => _PushCardState();
}

class _PushCardState extends State<PushCard> {
  PushState? _state;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    pushState().then((s) {
      if (mounted) setState(() => _state = s);
    });
  }

  Future<void> _toggle(bool on) async {
    final api = SessionScope.api(context);
    setState(() => _busy = true);
    try {
      if (on) {
        final ok = await enablePush(api);
        if (!mounted) return;
        showDone(context, ok ? tr('Notifications activées sur cet appareil.') : tr('Notifications non activées : le navigateur ne les a pas autorisées.'));
      } else {
        await disablePush(api);
      }
      final s = await pushState();
      if (mounted) setState(() => _state = s);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null || state == PushState.unsupported) return const SizedBox.shrink();
    if (state == PushState.denied) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Notice(
          tr(
            'Les notifications sont bloquées pour Mhasbi dans ce navigateur. Autorisez-les dans les réglages du site (le cadenas à côté de l\'adresse) pour être prévenu des demandes et des réponses.',
          ),
          tone: Tone.info,
          icon: Symbols.notifications_off_rounded,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Surface(
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: state == PushState.on,
          onChanged: _busy ? null : _toggle,
          secondary: const Icon(Symbols.notifications_active_rounded),
          title: Text(tr('Notifications sur cet appareil')),
          subtitle: Text(
            widget.forEmployee
                ? tr('Être prévenu dès que votre demande reçoit une réponse (acceptée ou refusée).')
                : tr('Être prévenu dès qu\'une demande de l\'équipe arrive (congé, arrêt maladie, document).'),
          ),
        ),
      ),
    );
  }
}
