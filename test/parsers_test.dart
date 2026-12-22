import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/core/fallback_parser.dart';
import 'package:skolni_planovac/core/models.dart';
import 'package:skolni_planovac/core/titles.dart';

import 'helpers.dart';

void main() {
  final dict = loadDict();
  final schedule = loadSchedule();
  final fb = FallbackParser(dict, teachers: schedule.teachers);

  group('Slovník předmětů', () {
    test('skloňování a bez diakritiky', () {
      expect(dict.findCodes('pristi tyden piseme z databazi'), {'ZDB'});
      expect(dict.findCodes('test z databází'), {'ZDB'});
      expect(dict.findCodes('za dva tydny test z matiky'), {'MAT'});
      expect(dict.findCodes('na matiku'), {'MAT'});
      expect(dict.findCodes('ve středu test ze sítí'), {'PSI'});
      expect(dict.findCodes('do grafiky'), {'PGR'});
      expect(dict.findCodes('test z kyberu'), {'KYB'});
      expect(dict.findCodes('z číslicovky písemka'), {'CIT'});
      expect(dict.findCodes('úkol z c#'), {'PRG'});
    });

    test('krátké zkratky jen jako celé slovo', () {
      expect(dict.findCodes('písemka z aj'), {'ANJ'});
      expect(dict.findCodes('tvaroh'), isEmpty); // „tv“ ne jako prefix
      expect(dict.findCodes('dbát na úpravu'), isEmpty); // „db“
    });

    test('kořen: „programovat“ → PRG, „matematický“ → MAT, „mat“ jen celé', () {
      expect(dict.findCodes('naprogramovat hru'), isEmpty);
      expect(dict.findCodes('programovat hru'), {'PRG'});
      expect(dict.findCodes('matematiky'), {'MAT'});
      expect(dict.findCodes('matrace'), isEmpty);
    });

    test('předložka z / ze', () {
      expect(dict.byCode('ZDB')!.fromPreposition, 'ze');
      expect(dict.byCode('PSI')!.fromPreposition, 'z');
      expect(fixPrepositions('Test z ZDB', dict), 'Test ze ZDB');
    });
  });

  group('Záložní parser', () {
    ParsedItem one(String s) {
      final items = fb.parse(s);
      expect(items, hasLength(1), reason: items.toString());
      return items.single;
    }

    test('další hodinu PSI píšu test a je to z DHCP', () {
      final it = one('další hodinu PSI píšu test a je to z DHCP');
      expect(it.subject, 'PSI');
      expect(it.type, ItemType.test);
      expect(it.when.kind, WhenKind.dalsiHodina);
      expect(it.description, 'DHCP');
      expect(it.title, 'Test z PSI – DHCP');
    });

    test('za dva týdny test z matiky', () {
      final it = one('za dva týdny test z matiky');
      expect(it.subject, 'MAT');
      expect(it.when.kind, WhenKind.zaTydny);
      expect(it.when.count, 2);
      expect(it.title, 'Test z MAT');
    });

    test('18. 12. písemka z ANJ, slovíčka unit 5', () {
      final it = one('18. 12. písemka z ANJ, slovíčka unit 5');
      expect(it.subject, 'ANJ');
      expect(it.type, ItemType.test);
      expect(it.when.kind, WhenKind.datum);
      expect((it.when.day, it.when.month, it.when.year), (18, 12, null));
      expect(it.description, 'slovíčka unit 5');
    });

    test('formáty data', () {
      expect(one('test z mat 18.12.2026').when.year, 2026);
      expect(one('test z mat 2026-12-18').when.day, 18);
      expect(one('test z mat 18/12').when.month, 12);
      final p = one('test z mat 18. prosince');
      expect((p.when.day, p.when.month), (18, 12));
    });

    test('na čtvrtek DÚ z češtiny – rozbor básně', () {
      final it = one('na čtvrtek DÚ z češtiny – rozbor básně');
      expect(it.subject, 'CJL');
      expect(it.type, ItemType.ukol);
      expect(it.when.kind, WhenKind.denVTydnu);
      expect(it.when.weekday, 4);
      expect(it.when.weekOffset, 0);
      expect(it.title, 'DÚ z ČJL – rozbor básně');
    });

    test('zítra přinést do PRA pracovní oblečení', () {
      final it = one('zítra přinést do PRA pracovní oblečení');
      expect(it.subject, 'PRA');
      expect(it.type, ItemType.ukol);
      expect(it.when.kind, WhenKind.relativniDen);
      expect(it.when.days, 1);
      expect(it.description, 'pracovní oblečení');
    });

    test('dvě položky v jedné větě', () {
      final items =
          fb.parse('v pondělí test z KYB a ve středu odevzdat projekt do VWA');
      expect(items, hasLength(2));
      expect(items[0].subject, 'KYB');
      expect(items[0].type, ItemType.test);
      expect(items[0].when.weekday, 1);
      expect(items[1].subject, 'VWA');
      expect(items[1].type, ItemType.odevzdat);
      expect(items[1].when.weekday, 3);
      expect(items[1].description, 'projekt');
      expect(items[1].title, 'Odevzdat projekt – VWA');
    });

    test('příští středu → posun 1, přespříští hodinu, za 14 dní', () {
      expect(one('příští středu test z PSI').when.weekOffset, 1);
      expect(one('přespříští hodinu test z MAT').when.count, 2);
      final z = one('za 14 dní referát z OBN o volbách');
      expect(z.when.kind, WhenKind.zaDny);
      expect(z.when.count, 14);
      expect(z.type, ItemType.projekt);
    });

    test('čtvrtletka není čtvrtek', () {
      final it = one('za týden čtvrtletka z matiky');
      expect(it.when.kind, WhenKind.zaTydny);
      expect(it.type, ItemType.test);
    });

    test('explicitní čas', () {
      final it = one('5.1.2027 v 10:45 opravna pisemky z EKO');
      expect(it.when.time, '10:45');
      expect(it.when.year, 2027);
      expect(it.subject, 'EKO');
    });

    test('neurčitý čas → nejasnost kdy', () {
      final it = one('test z programovani nekdy v lednu');
      expect(it.subject, 'PRG');
      expect(it.when.kind, WhenKind.neurceno);
      expect(it.unclear, contains('kdy'));
    });

    test('předmět mimo seznam → nejasnost předmět', () {
      final it = one('přespříští hodinu zkoušení z dějáku');
      expect(it.subject, isNull);
      expect(it.unclear, contains('predmet'));
    });

    test('po / před prázdninami', () {
      final a = one('po vanocnich prazdninach piseme z ZDB z mySQL');
      expect(a.when.kind, WhenKind.poVolnu);
      expect(a.when.holiday, 'vanocni');
      expect(a.when.count, 1);
      expect(a.subject, 'ZDB');
      final b = one('pred jarnakama odevzdat projekt do weboveho vyvoje');
      expect(b.when.kind, WhenKind.predVolnem);
      expect(b.when.holiday, 'jarni');
      final c = one('druhou hodinu po prazdninach test z matiky');
      expect(c.when.kind, WhenKind.poVolnu);
      expect(c.when.holiday, 'nejblizsi');
      expect(c.when.count, 2);
    });

    test('učitelé', () {
      final a = one('u havelky pisemka ve ctvrtek');
      expect(a.teacher, 'Havelka');
      expect(a.subject, isNull);
      expect(a.unclear, isNot(contains('predmet')));
      final b = one('Rollerovi odevzdat protokol z labin do pátku');
      expect(b.teacher, 'Roller');
      expect(b.when.weekday, 5);
      expect(one('zitra zkouseni u burešový').teacher, 'Burešová');
    });
  });

  group('Víc předmětů v jedné zprávě', () {
    const text = '14.12. piseme z kybezu, hardwaru a operacnich systemu, '
        'z kdybezu piseme na "služby operačního systému Windows, oprávnění k souborům v Windows", '
        'z hardwaru piseme z "wifi, nfc, rfid, monitory, grafické karty" '
        'a z operacnich systemu piseme na "UEFI"';

    test('jedna položka na předmět, celé téma, společné datum', () {
      final r = fb.parse(text);
      expect(r.map((e) => e.subject), ['KYB', 'HW', 'OSY']);
      expect(r.map((e) => e.description), [
        'služby operačního systému Windows, oprávnění k souborům v Windows',
        'wifi, nfc, rfid, monitory, grafické karty',
        'UEFI',
      ]);
      for (final e in r) {
        expect(e.type, ItemType.test);
        expect(e.when.kind, WhenKind.datum);
        expect((e.when.day, e.when.month), (14, 12));
        expect(e.when.time, isNull);
      }
    });

    test('každý předmět se svým termínem a typem', () {
      final r = fb.parse('v pondělí test z kyberu a příští středu odevzdat projekt do VWA');
      expect(r.map((e) => e.subject), ['KYB', 'VWA']);
      expect(r[0].type, ItemType.test);
      expect(r[0].when.weekday, 1);
      expect(r[1].type, ItemType.odevzdat);
      expect((r[1].when.weekday, r[1].when.weekOffset), (3, 1));
    });

    test('výčet předmětů bez témat', () {
      final r = fb.parse('zitra test z matiky, cestiny a angliny');
      expect(r.map((e) => e.subject), ['MAT', 'CJL', 'ANJ']);
      expect(r.every((e) => e.when.days == 1 && e.type == ItemType.test), isTrue);
    });

    test('Windows v tématu není předmět OSY', () {
      expect(dict.findCodes('služby operačního systému Windows'), {'OSY'});
      expect(dict.findCodes('test z kybezu'), {'KYB'});
      expect(dict.findCodes('grafické karty'), isEmpty);
      expect(dict.mentions('grafické karty', 'HW'), isTrue);
    });
  });
}
