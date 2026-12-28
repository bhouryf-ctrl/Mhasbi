import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mhasbi/ui/heat_calendar.dart';

void main() {
  test('la couleur suit les ventes, de la plus faible à la plus forte journée', () {
    expect(HeatCalendar.step(100, 100, 600), 0);
    expect(HeatCalendar.step(350, 100, 600), 2);
    expect(HeatCalendar.step(600, 100, 600), 4);
    // Une seule journée, ou toutes égales : une teinte du milieu
    expect(HeatCalendar.step(300, 300, 300), 2);
  });

  testWidgets('on touche une journée vendue, pas une journée vide', (tester) async {
    final touched = <String>[];
    HeatDay day(int n, int value) => (key: '$n', label: '$n', value: value, amount: '$value F', spoken: 'jour $n');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HeatCalendar(days: [day(1, 100), day(2, 0), day(3, 400)], lead: 1, onTap: touched.add),
        ),
      ),
    );
    await tester.tap(find.text('1'));
    await tester.tap(find.text('2'), warnIfMissed: false);
    await tester.tap(find.text('400 F'));
    expect(touched, ['1', '3']);
    expect(find.text('0 F'), findsNothing);
  });
}
