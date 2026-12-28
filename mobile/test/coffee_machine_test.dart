import 'package:flutter_test/flutter_test.dart';
import 'package:mhasbi/screens/coffee_machine.dart';

void main() {
  final setup = MachineSetup.fromJson({
    'express': 1,
    'articles': [
      {'id': 1, 'cups': 1},
      {'id': 2, 'cups': 1},
      {'id': 3, 'cups': 2},
    ],
    'readings': [
      {'closureId': 9, 'day': '2026-12-28', 'mode': 'total', 'end': 1300},
      {'closureId': 8, 'day': '2026-12-27', 'mode': 'day', 'end': 90},
      {'closureId': 7, 'day': '2026-12-27', 'mode': 'total', 'end': 1200},
    ],
  });

  test('express = sortis − non vendus − cappuccinos − doubles', () {
    const r = MachineReading(start: 1000, end: 1200, offered: 3, wasted: 1, staff: 4);
    // Le thé (5) ne sort pas de la machine
    expect(setup.left(r, {1: 145, 2: 40, 3: 6, 5: 30}), 200 - 8 - 40 - 12);
    expect(setup.left(r, {2: 250}), -58);
  });

  test('le départ reprend le dernier relevé du même type, sans celui qu\'on corrige', () {
    expect(setup.startOf(byDay: false, day: '2026-12-28'), 1300);
    expect(setup.startOf(byDay: false, day: '2026-12-28', except: 9), 1200);
    expect(setup.startOf(byDay: false, day: '2026-12-26'), isNull);
    // Un compteur du jour repart à zéro le lendemain
    expect(setup.startOf(byDay: true, day: '2026-12-27'), 90);
    expect(setup.startOf(byDay: true, day: '2026-12-28'), 0);
  });

  test('un relevé gardé sur le téléphone revient tel quel', () {
    const r = MachineReading(byDay: true, start: 5, end: 20, offered: 1, staff: 2, filled: true, ticked: 7);
    final back = MachineReading.fromJson(r.toJson());
    expect(back.toJson(), r.toJson());
    expect([back.made, back.given, back.byHand().filled], [15, 3, false]);
  });
}
