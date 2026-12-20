/// Apparence de l'application : comme le téléphone (par défaut), claire ou sombre.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/tokens.dart';

class Appearance extends ChangeNotifier with WidgetsBindingObserver {
  Appearance._();

  static const _key = 'mhasbi_theme';

  /// « system », « light » ou « dark ».
  String mode = defaultMode;

  /// Réglage de départ. Le mode sombre ne s'ouvre aux utilisateurs qu'une fois tous les écrans passés en revue.
  static const defaultMode = 'light';

  /// La bascule Clair / Sombre est-elle proposée dans les Réglages ?
  static const offered = false;

  static const modes = ['system', 'light', 'dark'];

  bool _listening = false;

  Brightness get _platform => WidgetsBinding.instance.platformDispatcher.platformBrightness;

  bool get isDark => mode == 'dark' || (mode == 'system' && _platform == Brightness.dark);

  /// Met la palette en cours en accord avec l'apparence.
  void apply() => Palette.current = isDark ? Palette.dark : Palette.light;

  /// Reprend le choix fait sur cet appareil et suit le réglage du téléphone.
  Future<void> restore() async {
    if (!_listening) {
      WidgetsBinding.instance.addObserver(this);
      _listening = true;
    }
    apply();
    try {
      final saved = await const FlutterSecureStorage().read(key: _key);
      if (offered && saved != null && modes.contains(saved) && saved != mode) {
        mode = saved;
        apply();
        notifyListeners();
      }
    } catch (_) {
      // Stockage indisponible : on garde le réglage du téléphone
    }
  }

  Future<void> set(String value) async {
    if (!modes.contains(value) || value == mode) return;
    mode = value;
    apply();
    notifyListeners();
    try {
      await const FlutterSecureStorage().write(key: _key, value: value);
    } catch (_) {}
  }

  @override
  void didChangePlatformBrightness() {
    if (mode != 'system') return;
    apply();
    notifyListeners();
  }
}

final appearance = Appearance._();
