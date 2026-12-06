import 'package:flutter_test/flutter_test.dart';
import 'package:mhasbi/core/format.dart';

void main() {
  test('quantités saisies en kg / l, envoyées en g / ml', () {
    expect(parseCount('1,5', 'g'), 1500);
    expect(parseCount('0.25', 'ml'), 250);
    expect(parseCount('6', 'u'), 6);
    expect(parseCount('abc', 'g'), isNull);
    expect(parseCount('-1', 'g'), isNull);
    expect(countText(2000, 'g'), '2');
    expect(countText(1500, 'g'), '1,5');
    expect(countText(125, 'ml'), '0,125');
    expect(countText(6, 'u'), '6');
  });
}
