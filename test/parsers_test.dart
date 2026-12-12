import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/core/fallback_parser.dart';
import 'package:skolni_planovac/core/llm_output.dart';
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

  group('Parser výstupu modelu', () {
    test('příklad z promptu', () {
      const raw =
          '{"polozky":[{"predmet":"PSI","ucitel":null,"typ":"test","nazev":"Test z PSI – DHCP","popis":"DHCP","kdy":{"typ":"dalsi_hodina"},"nejasnosti":[]}]}';
      final items = parseLlmOutput(raw, dict);
      expect(items.single.subject, 'PSI');
      expect(items.single.when.kind, WhenKind.dalsiHodina);
      expect(items.single.title, 'Test z PSI – DHCP');
    });

    test('dvě položky + text okolo JSON', () {
      const raw = 'Výsledek: {"polozky":[{"predmet":"KYB","ucitel":null,"typ":"test","nazev":"Test z KYB","popis":"","kdy":{"typ":"den_v_tydnu","den":"pondeli","posun_tydnu":0},"nejasnosti":[]},{"predmet":"VWA","ucitel":null,"typ":"odevzdat","nazev":"Odevzdat projekt – VWA","popis":"projekt","kdy":{"typ":"den_v_tydnu","den":"streda","posun_tydnu":1},"nejasnosti":[]}]} hotovo';
      final items = parseLlmOutput(raw, dict);
      expect(items, hasLength(2));
      expect(items[1].when.weekOffset, 1);
      expect(items[1].type, ItemType.odevzdat);
    });

    test('datum s časem', () {
      const raw =
          '{"polozky":[{"predmet":"EKO","ucitel":null,"typ":"test","nazev":"Opravná písemka z EKO","popis":"","kdy":{"typ":"datum","den":5,"mesic":1,"rok":2027,"cas":"10:45"},"nejasnosti":[]}]}';
      final w = parseLlmOutput(raw, dict).single.when;
      expect((w.day, w.month, w.year, w.time), (5, 1, 2027, '10:45'));
    });

    test('po_volnu a učitel', () {
      const raw =
          '{"polozky":[{"predmet":null,"ucitel":"Roller","typ":"odevzdat","nazev":"Odevzdat protokol","popis":"protokol z labin","kdy":{"typ":"po_volnu","volno":"vanocni","pocet":2},"nejasnosti":["predmet"]}]}';
      final it = parseLlmOutput(raw, dict).single;
      expect(it.teacher, 'Roller');
      expect(it.when.kind, WhenKind.poVolnu);
      expect(it.when.holiday, 'vanocni');
      expect(it.when.count, 2);
      expect(it.unclear, contains('predmet'));
    });

    test('vymyšlený předmět → null + nejasnost', () {
      const raw =
          '{"polozky":[{"predmet":"DEJ","ucitel":null,"typ":"test","nazev":"Test","popis":"","kdy":{"typ":"dalsi_hodina"},"nejasnosti":[]}]}';
      final it = parseLlmOutput(raw, dict).single;
      expect(it.subject, isNull);
      expect(it.unclear, contains('predmet'));
    });

    test('chybějící název → doplní se podle typu', () {
      const raw =
          '{"polozky":[{"predmet":"ZDB","ucitel":null,"typ":"test","nazev":"","popis":"","kdy":{"typ":"za_tydny","pocet":1},"nejasnosti":[]}]}';
      expect(parseLlmOutput(raw, dict).single.title, 'Test ze ZDB');
    });

    test('nevalidní JSON → výjimka (pak záložní parser)', () {
      expect(() => parseLlmOutput('{"polozky":[{"predmet":', dict),
          throwsA(isA<LlmOutputException>()));
      expect(() => parseLlmOutput('nic', dict),
          throwsA(isA<LlmOutputException>()));
      expect(() => parseLlmOutput('{"polozky":[]}', dict),
          throwsA(isA<LlmOutputException>()));
    });

    test('kontrola předmětu po modelu', () {
      final nullSubj = item(null, const WhenSpec(WhenKind.dalsiHodina));
      expect(checkSubject(nullSubj, 'test z databazi', dict).suggestion, 'ZDB');
      final psi = item('PSI', const WhenSpec(WhenKind.dalsiHodina));
      expect(checkSubject(psi, 'test z DHCP', dict).uncertain, isFalse);
      expect(checkSubject(psi, 'test z dějepisu', dict).uncertain, isTrue);
    });
  });

  group('Srovnání výstupu modelu s větou', () {
    const kdy = WhenSpec(WhenKind.relativniDen, days: 1);
    ParsedItem fix(ParsedItem i, String text) =>
        reconcileModelItem(i, text, dict, schedule.teachers);

    test('Havelka učí jen MAT → špatné ČJL od modelu se opraví', () {
      final r = fix(
          item('CJL', kdy, teacher: 'Havelka')
              .copyWith(title: 'Písemka z CJL – derivace', description: 'derivace'),
          'u Havelky pisem pristi utery test z derivaci');
      expect(r.subject, 'MAT');
      expect(r.teacher, 'Havelka');
      expect(buildTitle(r, dict), 'Test z MAT – derivace');
    });

    test('předmět zmíněný ve větě má přednost', () {
      final r = fix(item('MAT', kdy), 'zítra test z PSI');
      expect(r.subject, 'PSI');
    });

    test('učitel, který ve větě není, se zahodí', () {
      final r = fix(item('PSI', kdy, teacher: 'Havelka'), 'zítra test z PSI');
      expect(r.teacher, isNull);
      expect(r.subject, 'PSI');
    });

    test('učitel ve větě se doplní, i když ho model vynechal', () {
      final r = fix(item(null, kdy), 'zítra píšu u Havelky');
      expect(r.teacher, 'Havelka');
      expect(r.subject, 'MAT');
    });

    test('učitel s více předměty: nepotvrzený předmět rozhodne rozvrh', () {
      final r = fix(item('MAT', kdy, teacher: 'Roller'), 'u Rollera test v pátek');
      expect(r.subject, isNull);
      expect(r.teacher, 'Roller');
    });

    test('potvrzený předmět zůstane', () {
      final r = fix(item('MAT', kdy).copyWith(title: 'Písemka z MAT'),
          'zítra test z matiky');
      expect(r.subject, 'MAT');
      expect(r.title, 'Písemka z MAT');
    });
  });

  group('Kontrola modelu pravidly', () {
    test('„zitra du“: pravidla opraví typ i termín, titulek se přestaví', () {
      const text = 'zitra du z anglictiny slovicka unit 5';
      final model = item('ANJ', const WhenSpec(WhenKind.relativniDen, days: 0),
              type: ItemType.test)
          .copyWith(title: 'Du z ANJ – slovíčka unit 5', description: 'slovíčka unit 5');
      final r = mergeWithRules([model], fb.parseDetailed(text)).single;
      expect(r.type, ItemType.ukol);
      expect(r.when.kind, WhenKind.relativniDen);
      expect(r.when.days, 1);
      expect(r.description, 'slovíčka unit 5');
      expect(buildTitle(r, dict), 'DÚ z ANJ – slovíčka unit 5');
    });

    test('bez časového údaje v pravidlech zůstane termín modelu', () {
      final model = item('PSI', const WhenSpec(WhenKind.dalsiHodina));
      final r = mergeWithRules([model], fb.parseDetailed('test z PSI')).single;
      expect(r.when.kind, WhenKind.dalsiHodina);
    });

    test('bez klíčového slova zůstane typ modelu', () {
      final model = item('PSI', const WhenSpec(WhenKind.relativniDen, days: 1),
          type: ItemType.test);
      final r = mergeWithRules([model], fb.parseDetailed('zítra z PSI')).single;
      expect(r.type, ItemType.test);
    });

    test('jiný počet položek → výstup modelu beze změny', () {
      final a = item('KYB', const WhenSpec(WhenKind.relativniDen, days: 3));
      final b = item('VWA', const WhenSpec(WhenKind.relativniDen, days: 4));
      final r = mergeWithRules([a, b], fb.parseDetailed('zítra test z KYB'));
      expect(r.map((e) => e.when.days), [3, 4]);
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

  group('Čas od modelu', () {
    ParsedItem timed(String t) => ParsedItem(
        subject: 'KYB',
        type: ItemType.test,
        title: '',
        description: '',
        when: WhenSpec(WhenKind.datum, day: 14, month: 12, time: t),
        unclear: const []);

    test('čas, který ve zprávě není, se zahodí', () {
      expect(dropUnmentionedTime(timed('18:04'), '14.12. test z kyberu').when.time, isNull);
    });

    test('napsaný čas zůstane', () {
      expect(dropUnmentionedTime(timed('10:45'), '14.12. v 10:45 test z kyberu').when.time, '10:45');
      expect(dropUnmentionedTime(timed('15:00'), 'zitra ve 3 test z kyberu').when.time, '15:00');
    });
  });
}
