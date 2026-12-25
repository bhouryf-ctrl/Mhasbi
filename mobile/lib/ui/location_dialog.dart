import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import 'widgets.dart';

/// Demande la position de l'appareil pour enregistrer l'emplacement de l'établissement
/// (commande sur place, pointage). Renvoie { latitude, longitude }, false pour retirer
/// l'emplacement déjà enregistré ([saved]), ou null si rien ne change.
Future<Object?> askLocation(BuildContext context, {required String explain, required bool saved}) {
    var busy = false;
    String? problem;
  return showDialog<Object>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          icon: const Icon(Symbols.location_on_rounded, size: 36),
          title: Text(tr('Autoriser la localisation')),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  explain,
                  textAlign: TextAlign.center,
                ),
                if (problem != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    problem!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.danger),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            Row(
              children: [
                // Refuser : pas de vérification de position (un emplacement déjà enregistré est retiré)
                Expanded(
                  child: OutlinedButton(onPressed: busy ? null : () => Navigator.pop(context, saved ? false : null), child: Text(tr('Refuser'))),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Symbols.my_location_rounded),
                    label: Text(busy ? tr('Localisation…') : tr('Autoriser')),
                    onPressed: busy
                        ? null
                        : () async {
                            setDialog(() => (busy = true, problem = null));
                            try {
                              final p = await _position();
                              if (context.mounted) Navigator.pop(context, {'latitude': p.latitude, 'longitude': p.longitude});
                            } catch (e) {
                              if (context.mounted) {
                                setDialog(() => (busy = false, problem = e is String ? e : tr('Position introuvable : vérifiez que la localisation est activée, puis réessayez.')));
                              }
                            }
                          },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
}

  Future<Position> _position() async {
    if (!await Geolocator.isLocationServiceEnabled()) throw tr('La localisation est coupée sur cet appareil : activez-la, puis réessayez.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw tr('Localisation refusée : autorisez-la pour Mhasbi dans les réglages du téléphone ou du navigateur.');
    }
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
    );
  }
