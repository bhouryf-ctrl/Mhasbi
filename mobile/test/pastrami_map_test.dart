import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// La carte de Pastrami (serveur) et l'application doivent parler des mêmes repères :
/// chaque élément qu'il peut montrer existe à l'écran, chaque écran qu'il peut ouvrir existe dans le menu.
void main() {
  final map = jsonDecode(File('../backend/config/pastrami/platform_map.json').readAsStringSync()) as Map<String, dynamic>;
  final code = [for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) f.readAsStringSync()].join('\n');

  test('chaque guide_id de la carte est posé dans l\'application', () {
    final ids = <String>{
      for (final s in (map['screens'] as List).cast<Map<String, dynamic>>())
        for (final a in (s['actions'] as List? ?? const []).cast<Map<String, dynamic>>()) a['guide_id'] as String,
      for (final t in (map['tours'] as List).cast<Map<String, dynamic>>())
        for (final st in (t['steps'] as List).cast<Map<String, dynamic>>())
          if (st['guide_id'] != null) st['guide_id'] as String,
    };
    final missing = [
      for (final id in ids)
        if (!RegExp("(GuideTarget\\(\\s*|guideId: |guide: )'${RegExp.escape(id)}'").hasMatch(code)) id,
    ];
    expect(missing, isEmpty);
  });

  test('chaque écran de la carte s\'ouvre depuis l\'application', () {
    final shell = File('lib/screens/home_shell.dart').readAsStringSync();
    final missing = [
      for (final s in (map['screens'] as List).cast<Map<String, dynamic>>())
        if (!shell.contains("'${s['id']}'")) s['id'],
    ];
    expect(missing, isEmpty);
  });
}
