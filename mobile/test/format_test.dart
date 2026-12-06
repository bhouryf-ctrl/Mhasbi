import 'package:flutter_test/flutter_test.dart';
import 'package:mhasbi/core/format.dart';
import 'package:mhasbi/core/i18n.dart';

void main() {
  test('montants en dinars, millimes à trois chiffres', () {
    expect(dt(1500), '1,500 DT');
    expect(dt(1234567), '1 234,567 DT');
    expect(dt(-1500), '−1,500 DT');
    expect(dt(250, sign: true), '+0,250 DT');
    expect(dt(null), '—');
  });

  test('saisie de montants tolérante', () {
    expect(parseDt('12,5'), 12500);
    expect(parseDt('12.500'), 12500);
    expect(parseDt('1 200'), 1200000);
    expect(parseDt('3,25 DT'), 3250);
    expect(parseDt(''), isNull);
    expect(parseDt('abc'), isNull);
    expect(dtInput(12500), '12,500');
    expect(parseDt(dtInput(98765)), 98765);
  });

  test('quantités en unité lisible', () {
    expect(quantity(2210, 'g'), '2,21 kg');
    expect(quantity(750, 'ml'), '750 ml');
    expect(quantity(1500, 'ml'), '1,5 l');
    expect(quantity(12, 'u'), '12 unités');
    expect(quantity(-300, 'g'), '−300 g');
  });

  test('dates et mois en français', () {
    expect(date('2026-12-05', long: true), '5 décembre 2026');
    expect(date('2026-12-05'), '5 déc.');
    expect(date('2026-07-14'), '14 juil.');
    expect(date('2026-05-01'), '1 mai');
    expect(date('2026-12-05', weekday: true, long: true), 'samedi 5 décembre 2026');
    expect(monthLabel('2026-02'), 'février 2026');
    expect(shiftMonth('2026-01', -1), '2025-12');
    expect(shiftMonth('2026-12', 1), '2027-01');
  });

  test('arabe : interface, montants et messages du serveur', () {
    lang.code = 'ar';
    addTearDown(() => lang.code = 'fr');
    expect(tr('Accès refusé.'), 'الدخول ممنوع.');
    expect(dt(1500), '\u200E1,500\u200E د.ت');
    expect(parseDt('3,25 د.ت'), 3250);
    expect(dt(-1500), '\u200E−1,500\u200E د.ت');
    expect(monthLabel('2026-02'), 'فيفري 2026');
    expect(trServer('Loyer'), 'الكراء');
    expect(trServer('Sami : travaille 2 fois un jour de repos souhaité.'), 'Sami: يخدم 2 مرّات في نهار راحة يحبّو.');
    expect(trServer('Texte inconnu'), 'Texte inconnu');
  });
}
