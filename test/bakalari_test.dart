import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skolni_planovac/app/data_loader.dart';
import 'package:skolni_planovac/app/settings.dart';
import 'package:skolni_planovac/bakalari/bakalari_client.dart';
import 'package:skolni_planovac/bakalari/public_timetable.dart';
import 'package:skolni_planovac/bakalari/schedule_sync.dart';
import 'package:skolni_planovac/core/actual_timetable.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/core/schedule.dart';
import 'package:skolni_planovac/notion/notion_client.dart';
import 'package:skolni_planovac/notion/notion_config.dart';

import 'helpers.dart';

// ---------------------------------------------------------------------------
// Ukázková data ve stejném tvaru jako veřejný rozvrh Bakalářů
// (vymyšlená, sestavená z assets/rozvrh.json = skupina 1).

const _hours = [
  ('08:00', '08:45'),
  ('08:50', '09:35'),
  ('09:45', '10:30'),
  ('10:45', '11:30'),
  ('11:35', '12:20'),
  ('12:25', '13:10'),
  ('13:15', '14:00'),
  ('14:05', '14:50'),
];

/// Předměty, které se dělí na skupiny 1/2 (ve skupině 2 je v té době „GEO“).
const _split = {'ANJ', 'KYB', 'OSY', 'VWA', 'PRG', 'TVZ', 'NEJ', 'PGR', 'ZDB'};

int _min(String s) => int.parse(s.substring(0, 2)) * 60 + int.parse(s.substring(3, 5));

Map<String, dynamic> _atom(String subject, String groups,
        {List<String> cycles = const [], String change = '', bool changed = false}) =>
    {
      'Type': 'atom',
      'SubjectAbbrev': subject,
      'SubjectText': subject,
      'GroupsNames': groups,
      'Room': 'U46',
      'Teacher': 'X',
      'TeacherFullname': 'Mgr. Jan Učitel',
      'CycleAbbreviations': cycles,
      'ChangeInfo': change,
      'HasChanged': changed,
    };

Map<String, dynamic> _removedAtom(String info) => {
      'Type': 'removed',
      'SubjectAbbrev': null,
      'GroupsNames': null,
      'ChangeInfo': info,
      'HasChanged': false,
    };

/// Atomy jedné hodiny ze stálého rozvrhu (skupina 1 + kulisy pro skupinu 2).
List<Map<String, dynamic>> _atomsFor(Schedule s, DateTime? day, int weekday, int hs, int he,
    {bool permanent = false}) {
  final out = <Map<String, dynamic>>[];
  for (final l in s.lessons.where((l) => l.weekday == weekday)) {
    if (!(hs < l.endMin && l.startMin < he)) continue;
    if (!permanent && day != null && !l.runsInWeek(isoWeekNumber(day))) continue;
    final cycles = !permanent
        ? <String>[]
        : switch (l.parity) {
            WeekParity.odd => ['L'],
            WeekParity.even => ['S'],
            WeekParity.any => <String>[],
          };
    if (l.subject == 'PRA') {
      for (final g in ['D1', 'D2', 'D3']) {
        out.add(_atom('PRA', g));
      }
    } else if (_split.contains(l.subject)) {
      out.add(_atom(l.subject, '1', cycles: cycles));
      out.add(_atom('GEO', '2', cycles: cycles));
    } else {
      out.add(_atom(l.subject, ''));
    }
  }
  return out;
}

/// Data `timetableData` pro stálý rozvrh nebo týden od [monday].
Map<String, dynamic> fakeData({
  DateTime? monday,
  Map<int, String> dayOff = const {},
  List<Map<String, dynamic>>? Function(DateTime day, int hour, List<Map<String, dynamic>> atoms)?
      edit,
}) {
  final s = loadSchedule();
  const abbrevs = ['po', 'út', 'st', 'čt', 'pá'];
  final days = <Map<String, dynamic>>[];
  for (var i = 0; i < 5; i++) {
    final day = monday == null ? null : addDays(monday, i);
    final hours = <Map<String, dynamic>>[];
    if (!dayOff.containsKey(i)) {
      for (var h = 0; h < _hours.length; h++) {
        var atoms = _atomsFor(s, day, i + 1, _min(_hours[h].$1), _min(_hours[h].$2),
            permanent: monday == null);
        if (day != null && edit != null) atoms = edit(day, h + 1, atoms) ?? atoms;
        if (atoms.isEmpty) continue;
        hours.add({
          'Type': 'atoms',
          'Begin': '${_hours[h].$1}:00',
          'End': '${_hours[h].$2}:00',
          'Atoms': atoms,
        });
      }
    }
    days.add({
      'DayAbbrev': abbrevs[i],
      'Date': day == null ? '' : '${day.day}.${day.month}.',
      'DayOff': dayOff.containsKey(i),
      'DayOffName': dayOff[i] ?? '',
      'Hours': hours..shuffle(), // Bakaláři hodiny neřadí
    });
  }
  return {'TimetableDataAvailable': false, 'Days': days};
}

String fakeHtml(Map<String, dynamic> data, {String selected = '39'}) => '''
<!DOCTYPE html><html><body>
<select id="selectedClass" class="custom-select" onchange="changeClass()">
  <option></option>
  <option value="36"> 2.A </option>
  <option value="39" ${selected == '39' ? 'selected="selected"' : ''}> 2.D </option>
  <option value="33" ${selected == '33' ? 'selected="selected"' : ''}> 3.D </option>
</select>
<script>
    var x = 1;
        const timetableData = ${jsonEncode(data)};
    var timetableContentModel = new TimetableContent();
</script></body></html>''';

/// Týden 14.–18. 12. 2026:
/// * st 16. 12. 2. hodina PSI zrušena (odpoledne PSI zůstává),
/// * út 15. 12. AJ (sk. 1) suplovaná ČJL,
/// * čt 17. 12. ředitelské volno.
Map<String, dynamic> testWeek() => fakeData(
      monday: wall(2026, 12, 14),
      dayOff: {3: 'Ředitelské volno'},
      edit: (day, hour, atoms) {
        if (day == wall(2026, 12, 16) && hour == 2) {
          return [_removedAtom('Zrušeno (PSI, Roller Vladimír)')];
        }
        if (day == wall(2026, 12, 15) && hour == 5) {
          return [
            _atom('CJL', '1', change: 'Suplování: CJL za ANJ', changed: true),
            _atom('OSY', '2'),
          ];
        }
        return null;
      },
    );

final _pages = Map.of(NotionIds.fallbackSubjectPages)
  ..['MAT'] = 'mat0000000000000000000000000000'
  ..['TVZ'] = 'tvz0000000000000000000000000000';

NotionItem notionItem(String id, String title, DateTime date,
        {DateTime? start, DateTime? end, String tag = 'Test', String? subject}) =>
    NotionItem(
      id: id,
      title: title,
      date: date,
      start: start,
      end: end,
      tags: [tag],
      done: false,
      url: '',
      subjectPageIds: [if (subject != null) _pages[subject]!],
    );

void main() {
  final dict = loadDict();
  final base = loadSchedule();
  final now = wall(2026, 12, 14, 7, 0);
  final g1 = {'1'};
  ActualTimetable week() => ActualTimetable(parsePublicWeek(testWeek(), g1, dict, now));

  group('Odkaz na veřejný rozvrh', () {
    test('rozebere adresu i ID třídy', () {
      final r = parsePublicLink(
          'https://bakalari.skola.cz/bakaweb/Timetable/Public/Permanent/Class/39');
      expect(r.baseUrl, 'https://bakalari.skola.cz/bakaweb');
      expect(r.classId, '39');
      expect(r.page('Actual').toString(),
          'https://bakalari.skola.cz/bakaweb/Timetable/Public/Actual/Class/39');
    });

    test('vždy https, bez jména/hesla, query a fragmentu', () {
      final r = parsePublicLink(
          'http://jan:tajne@bakalari.skola.cz/bakaweb/Timetable/Public/Actual/Class/3A?x=1#y');
      expect(r.baseUrl, 'https://bakalari.skola.cz/bakaweb');
      expect(r.classId, '3A');
    });

    test('odkaz bez třídy nebo nesmysl → chyba', () {
      expect(() => parsePublicLink(''), throwsA(isA<PublicTimetableException>()));
      expect(() => parsePublicLink('https://bakalari.skola.cz/bakaweb/Timetable/Public'),
          throwsA(isA<PublicTimetableException>()));
      expect(() => parsePublicLink('nesmysl'), throwsA(isA<PublicTimetableException>()));
    });
  });

  group('Čtení stránky', () {
    test('najde JSON s rozvrhem i seznam tříd', () {
      final html = fakeHtml(fakeData());
      expect((extractTimetableData(html)['Days'] as List).length, 5);
      final classes = extractClassOptions(html);
      expect(classes.map((c) => c.name), ['2.A', '2.D', '3.D']);
      expect(classes.singleWhere((c) => c.selected).id, '39');
    });

    test('stránka bez rozvrhu → srozumitelná chyba', () {
      expect(() => extractTimetableData('<html>nic</html>'),
          throwsA(isA<PublicTimetableException>()));
    });

    test('řetězec se složenou závorkou JSON nerozbije', () {
      final data = fakeData();
      ((data['Days'] as List).first as Map)['DayOffName'] = 'a } b { "c"';
      expect(extractTimetableData(fakeHtml(data))['Days'], isA<List>());
    });
  });

  group('Ročníky', () {
    test('2.D zadaná ve 2026/27 je od září 2027 3.D, pak 4.D', () {
      expect(schoolYearOf(wall(2027, 8, 31)), 2026);
      expect(expectedClassName('2.D', 2026, wall(2027, 8, 31)), '2.D');
      expect(expectedClassName('2.D', 2026, wall(2027, 9, 1)), '3.D');
      expect(expectedClassName('2.D', 2026, wall(2028, 10, 1)), '4.D');
      expect(findClass(extractClassOptions(fakeHtml(fakeData())), '3.D')?.id, '33');
    });

    test('nový školní rok: konec roku a státní svátky se dopočítají', () {
      final s = rollSchoolYear(base, wall(2027, 9, 10));
      expect(s.schoolYearEnd, wall(2028, 6, 30));
      expect(s.holidayOn(wall(2027, 9, 28))?.name, 'Den české státnosti');
      expect(s.holidayOn(wall(2028, 4, 14))?.name, 'Velký pátek'); // Velikonoce 16. 4. 2028
      expect(s.holidayOn(wall(2028, 4, 17))?.name, 'Velikonoční pondělí');
      // Letos se nic nemění.
      expect(identical(rollSchoolYear(base, wall(2026, 12, 10)), base), isTrue);
    });
  });

  group('Stálý rozvrh a skupiny', () {
    final perm = fakeData();

    test('odhadne skupinu 1 podle rozvrh.json', () {
      expect(guessGroups(perm, base, dict), {'1'});
      expect(groupNamesIn(perm), ['1', '2', 'D1', 'D2', 'D3']);
    });

    test('pro skupinu 1 dá přesně hodiny z rozvrh.json (vč. lichý/sudý a dílen)', () {
      String k(Map l) => '${l['den']} ${l['od']}-${l['do']} ${l['predmet']} ${l['tyden'] ?? ''}';
      final got = parsePermanentLessons(perm, g1, dict).map(k).toSet();
      final raw = jsonDecode(File('assets/rozvrh.json').readAsStringSync()) as Map;
      final want = (raw['hodiny'] as List).cast<Map>().map(k).toSet();
      expect(got, want);
    });

    test('nahrazení hodin převezme tvary jmen učitelů', () {
      final lessons = jsonEncode(parsePermanentLessons(perm, g1, dict));
      final teachers = jsonEncode([
        {'zkratka': 'Hk', 'jmeno': 'Tomáš Havelka', 'predmety': ['MAT', 'FYZ']}
      ]);
      final s = withBakalariPermanent(base, lessons, teachers);
      expect(s.lessons.length, base.lessons.length);
      expect(s.teacherByName('havelkovi')?.subjects, ['MAT', 'FYZ']);
    });

    test('neznámý předmět nového ročníku se doplní do slovníku', () {
      final d = withMissingSubjects(dict,
          jsonEncode([{'den': 'pondeli', 'od': '08:00', 'do': '08:45', 'predmet': 'FYZ', 'nazev': 'Fyzika'}]));
      expect(d.byCode('FYZ')?.name, 'Fyzika');
      expect(d.findCodes('zítra test z fyzika'), contains('FYZ'));
    });
  });

  group('Skutečný týden', () {
    test('filtruje skupinu, spojí dvouhodinovky, dílny bere i bez výběru', () {
      final tt = week();
      final mon = tt.dayOf(wall(2026, 12, 14))!;
      expect(mon.lessons.map((l) => l.code), isNot(contains('GEO')));
      expect(mon.lessons.first.code, 'VWA');
      expect(hhmm(mon.lessons.first.end), '9:35');
      final fri = tt.dayOf(wall(2026, 12, 18))!;
      expect(fri.lessons.last.code, 'PRA');
      expect(hhmm(fri.lessons.last.start), '12:25');
      expect(hhmm(fri.lessons.last.end), '14:00');
    });

    test('hodina jen pro skupinu 2 se skupině 1 nepřidá (dílny ano)', () {
      final data = {
        'Days': [
          {
            'Date': '17.12.',
            'DayOff': false,
            'DayOffName': '',
            'Hours': [
              {'Begin': '11:35:00', 'End': '12:20:00', 'Atoms': [_atom('TVZ', '2')]},
              {
                'Begin': '12:25:00',
                'End': '13:10:00',
                'Atoms': [_atom('PRA', 'D1'), _atom('PRA', 'D2'), _atom('PRA', 'D3')]
              },
            ],
          }
        ]
      };
      final d = parsePublicWeek(data, g1, dict, now).single;
      expect(d.lessons.map((l) => l.code), ['PRA']);
    });

    test('praxe je jedna hodina: odpadá jen když nemá praxi žádná dílna', () {
      Map<String, dynamic> day(List<Map<String, dynamic>> atoms) => {
            'Days': [
              {
                'Date': '18.12.',
                'DayOff': false,
                'DayOffName': '',
                'Hours': [
                  {'Begin': '12:25:00', 'End': '13:10:00', 'Atoms': atoms},
                  {'Begin': '13:15:00', 'End': '14:00:00', 'Atoms': atoms},
                ],
              }
            ]
          };
      final removedD1 = _removedAtom('Zrušeno (PRA, Čulík Štěpán)');
      // vybraná skupina D1, D1 odpadá, D2 a D3 ne → praxe pořád je
      final d = parsePublicWeek(
              day([removedD1, _atom('PRA', 'D2'), _atom('PRA', 'D3')]), {'1', 'D1'}, dict, now)
          .single;
      expect(d.lessons.map((l) => l.code), ['PRA']);
      expect(hhmm(d.lessons.single.end), '14:00');
      // odpadají všechny tři → praxe není
      final none = parsePublicWeek(day([removedD1, removedD1, removedD1]), {'1', 'D1'}, dict, now);
      expect(none.single.lessons, isEmpty);
    });

    test('exkurze (Absences) je důvod dne bez výuky', () {
      final data = {
        'Days': [
          {
            'Date': '17.12.',
            'DayOff': false,
            'DayOffName': '',
            'Hours': [
              {'Begin': '08:00:00', 'End': '08:45:00', 'Atoms': <Map>[]},
            ],
            'Absences': [
              {
                'Caption': 'ex',
                'TooltipDetails':
                    '{"removedinfo":"exkurze","day":"17.12.2026 (čtvrtek)","time":"7:05 - 16:35","isSupervision":false}',
                'Begin': '07:05:00',
                'End': '16:35:00',
                'IsSupervision': false,
              }
            ],
          },
          {
            'Date': '18.12.',
            'DayOff': false,
            'DayOffName': '',
            'Hours': [
              {'Begin': '09:45:00', 'End': '10:30:00', 'Atoms': [_atom('MAT', '')]},
            ],
          },
        ]
      };
      final d = parsePublicWeek(data, g1, dict, now).first;
      expect(d.lessons, isEmpty);
      expect(d.removalNoteFor(wall(2026, 12, 17, 8, 0), wall(2026, 12, 17, 8, 45)), 'exkurze');
    });

    test('zrušená hodina a volný den', () {
      final tt = week();
      final wed = tt.dayOf(wall(2026, 12, 16))!;
      expect(wed.hasLessonOf('PSI', wall(2026, 12, 16, 8, 50), wall(2026, 12, 16, 9, 35)), isFalse);
      expect(wed.hasLessonOf('PSI', wall(2026, 12, 16, 11, 35), wall(2026, 12, 16, 12, 20)), isTrue);
      expect(wed.removalNoteFor(wall(2026, 12, 16, 8, 50), wall(2026, 12, 16, 9, 35)),
          contains('Zrušeno'));
      final thu = tt.dayOf(wall(2026, 12, 17))!;
      expect(thu.isDayOff, isTrue);
      expect(thu.description, 'Ředitelské volno');
    });

    test('datum bez roku přes Nový rok', () {
      final w = fakeData(monday: wall(2026, 12, 28));
      final days = parsePublicWeek(w, g1, dict, wall(2026, 12, 30));
      expect(days.map((d) => d.date), contains(wall(2027, 1, 1)));
    });

    test('pracovní týden úplně bez hodin se nebere vážně', () {
      final w = fakeData(monday: wall(2026, 12, 14), edit: (_, __, ___) => []);
      expect(parsePublicWeek(w, g1, dict, now), isEmpty);
    });
  });

  group('Změny oproti stálému rozvrhu', () {
    test('najde zrušenou PSI, suplovanou AJ a ředitelské volno', () {
      final changes = diffTimetable(base, week(), wall(2026, 12, 14));
      expect(
          changes.where((c) => c.kind == ChangeKind.cancelled).map((c) => '${c.code} ${hhmm(c.start!)}'),
          unorderedEquals(['PSI 8:50', 'ANJ 11:35']));
      final off = changes.singleWhere((c) => c.kind == ChangeKind.dayOff);
      expect(off.date, wall(2026, 12, 17));
      expect(off.note, 'Ředitelské volno');
    });

    test('resolver vidí skutečný rozvrh', () {
      final s = overlayActual(base, week());
      expect(s.futureSlots('PSI', wall(2026, 12, 16, 7, 0)).first.start, wall(2026, 12, 16, 11, 35));
      expect(s.slotsOn(wall(2026, 12, 17)), isEmpty);
      expect(s.holidayOn(wall(2026, 12, 17))?.name, 'Ředitelské volno');
      expect(s.nextHoliday('nejblizsi', wall(2026, 12, 14))?.kind, 'vanocni');
      expect(s.subjectSlotsOn('PSI', wall(2027, 1, 6)).length, 2);
    });
  });

  group('Plán úprav v Notionu', () {
    SchedulePlan plan(List<NotionItem> items,
            [List<NotionItem> existing = const [], ActualTimetable? tt]) =>
        planScheduleSync(
          items: items,
          existingChanges: existing,
          base: base,
          timetable: tt ?? week(),
          dict: dict,
          subjectPages: _pages,
          now: now,
        );

    test('přesune test ze zrušené hodiny a úkol z volného dne, ostatní nechá', () {
      final p = plan([
        notionItem('a', 'Test z PSI – DHCP', wall(2026, 12, 16),
            start: wall(2026, 12, 16, 8, 50), end: wall(2026, 12, 16, 9, 35), subject: 'PSI'),
        notionItem('b', 'DÚ z MAT', wall(2026, 12, 17), tag: 'Úkol', subject: 'MAT'),
        notionItem('c', 'Test z OSY', wall(2026, 12, 14),
            start: wall(2026, 12, 14, 13, 15), end: wall(2026, 12, 14, 14, 0), subject: 'OSY'),
        notionItem('d', 'Test z PSI', wall(2027, 1, 13),
            start: wall(2027, 1, 13, 8, 50), end: wall(2027, 1, 13, 9, 35), subject: 'PSI'),
      ]);
      expect(p.moves.length, 2);
      final psi = p.moves.singleWhere((m) => m.item.id == 'a');
      expect(psi.start, wall(2026, 12, 16, 11, 35));
      expect(psi.end, wall(2026, 12, 16, 12, 20));
      expect(psi.note, contains('PSI odpadá'));
      expect(psi.note, contains('Zrušeno'));
      final mat = p.moves.singleWhere((m) => m.item.id == 'b');
      expect(mat.date, wall(2026, 12, 18));
      expect(mat.start, isNull);
    });

    test('vytvoří záznamy změn, smaže zmizelé', () {
      final p = plan(const [], [
        notionItem('x', 'PSI odpadá', wall(2026, 12, 16),
            start: wall(2026, 12, 16, 8, 50), tag: scheduleChangeTag),
        notionItem('y', 'MAT odpadá', wall(2026, 12, 18),
            start: wall(2026, 12, 18, 9, 45), tag: scheduleChangeTag),
      ]);
      // Zrušené hodiny mizí přímo z kalendáře „Škola“ → v Notionu jen volné dny,
      // staré záznamy „X odpadá“ jdou do koše.
      expect(p.create.map((e) => e.title), ['Volno – Ředitelské volno']);
      expect(p.trash.map((t) => t.id), unorderedEquals(['x', 'y']));
      final volno = p.create.singleWhere((e) => e.title.startsWith('Volno'));
      expect(volno.allDay, isTrue);
      expect(jsonEncode(buildCreatePageBody(volno)), contains('Důvod: Ředitelské volno'));
    });

    test('opakovaná synchronizace po přesunu už nic nemění', () {
      final p = plan([
        notionItem('a', 'Test z PSI – DHCP', wall(2026, 12, 16),
            start: wall(2026, 12, 16, 11, 35), end: wall(2026, 12, 16, 12, 20), subject: 'PSI'),
      ], [
        notionItem('v', 'Volno – Ředitelské volno', wall(2026, 12, 17), tag: scheduleChangeTag),
      ]);
      expect(p.isEmpty, isTrue);
    });

    test('nespárovaný předmět se nikdy nepřesouvá', () {
      final w = testWeek();
      for (final d in w['Days'] as List) {
        for (final h in (d as Map)['Hours'] as List) {
          for (final a in (h as Map)['Atoms'] as List) {
            if ((a as Map)['SubjectAbbrev'] == 'PSI') a['SubjectAbbrev'] = 'XYZ';
          }
        }
      }
      final p = plan([
        notionItem('a', 'Test z PSI', wall(2026, 12, 16),
            start: wall(2026, 12, 16, 8, 50), end: wall(2026, 12, 16, 9, 35), subject: 'PSI'),
      ], const [], ActualTimetable(parsePublicWeek(w, g1, dict, now)));
      expect(p.moves, isEmpty);
      expect(p.create.where((e) => e.title.startsWith('PSI')), isEmpty);
    });
  });

  group('Stahování', () {
    test('přesměrování se nenásleduje (nesmí nás poslat na http ani jinam)', () async {
      final c = BakalariPublicClient(
          httpClient: MockClient((_) async =>
              http.Response('', 302, headers: {'location': 'http://jinam.cz/'})));
      await expectLater(c.fetch(parsePublicLink('bakalari.skola.cz/bakaweb/Timetable/Public/Actual/Class/39'), 'Actual'),
          throwsA(isA<PublicTimetableException>()));
    });

    test('nový školní rok: třída se dohledá podle názvu (2.D → 3.D)', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = AppSettings(await SharedPreferences.getInstance());
      settings.bakalariUrl = 'https://bakalari.skola.cz/bakaweb';
      settings.bakalariClassId = '39';
      settings.setBakalariClass('2.D', 2026);
      settings.bakalariGroups = ['1'];

      final requested = <String>[];
      final client = MockClient((req) async {
        requested.add(req.url.path);
        expect(req.url.scheme, 'https');
        final id = req.url.pathSegments.last;
        final kind = req.url.pathSegments[req.url.pathSegments.length - 3];
        final data = kind == 'Permanent'
            ? fakeData()
            : fakeData(monday: kind == 'Actual' ? wall(2027, 9, 6) : wall(2027, 9, 13));
        return http.Response.bytes(utf8.encode(fakeHtml(data, selected: id)), 200,
            headers: {'content-type': 'text/html; charset=utf-8'});
      });
      final ds = File('assets/rozvrh.json').readAsStringSync();
      final dd = File('assets/predmety.json').readAsStringSync();
      final r = await syncBakalari(
        settings: settings,
        notion: null,
        now: wall(2027, 9, 8, 7, 0),
        loadData: () async => LoadedData.fromStrings(settings, ds, dd, now: wall(2027, 9, 8)),
        httpClient: client,
      );
      expect(r, isNotNull);
      expect(settings.bakalariClassId, '33');
      expect(requested, contains('/bakaweb/Timetable/Public/Permanent/Class/33'));
      expect(requested.last, '/bakaweb/Timetable/Public/Next/Class/33');
      expect(settings.bakalariStatus, contains('přepnuto na třídu 3.D'));
      expect(settings.permanentLessonsJson, isNotNull);
      expect(r!.timetable.dayOf(wall(2027, 9, 8)), isNotNull);
      // Konec roku se posunul, takže resolver nový rok neodmítne.
      final data = LoadedData.fromStrings(settings, ds, dd, now: wall(2027, 9, 8));
      expect(data.baseSchedule.schoolYearEnd, wall(2028, 6, 30));
    });

    test('třída po maturitě v Bakalářích není → nic se nemění', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = AppSettings(await SharedPreferences.getInstance());
      settings.bakalariUrl = 'https://bakalari.skola.cz/bakaweb';
      settings.bakalariClassId = '39';
      settings.setBakalariClass('2.D', 2026);
      final client = MockClient((req) async =>
          http.Response.bytes(utf8.encode(fakeHtml(fakeData())), 200));
      await expectLater(
        syncBakalari(
          settings: settings,
          notion: null,
          now: wall(2029, 9, 8, 7, 0), // 5.D neexistuje
          loadData: () async => throw StateError('nemá se volat'),
          httpClient: client,
        ),
        throwsA(isA<PublicTimetableException>()),
      );
      expect(settings.actualTimetableJson, isNull);
    });
  });
}
