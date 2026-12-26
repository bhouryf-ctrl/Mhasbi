import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/ui/tokens.dart';

void main() {
  test('les textes suivent la largeur de l\'écran sans devenir illisibles', () {
    double at(double width, double size) => ScreenTextScaler.forWidth(width).scale(size);
    expect(at(390, 16), closeTo(14, 0.01));
    expect(at(390, 36), lessThan(25));
    expect(at(320, 16), lessThan(at(390, 16)));
    expect(at(1920, 16), 16);
    expect(at(320, 12), 12);
    expect(at(320, 11), 11);
  });

  test('le réglage de taille du téléphone reste respecté, avec une limite', () {
    final large = ScreenTextScaler.forWidth(390, system: const TextScaler.linear(1.2));
    final huge = ScreenTextScaler.forWidth(390, system: const TextScaler.linear(2));
    expect(large.scale(16), closeTo(14 * 1.2, 0.01));
    expect(huge.scale(16), closeTo(14 * 1.3, 0.01));
  });
}
