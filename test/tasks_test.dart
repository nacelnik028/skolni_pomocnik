import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skolni_planovac/app/settings.dart';
import 'package:skolni_planovac/bakalari/homework_sync.dart';
import 'package:skolni_planovac/bakalari/public_timetable.dart';
import 'package:skolni_planovac/core/actual_timetable.dart';
import 'package:skolni_planovac/core/day_view.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/notion/notion_client.dart';
import 'package:skolni_planovac/notion/notion_config.dart';

import 'helpers.dart';

Map<String, dynamic> _atom(String subject,
        {String groups = '', String notice = '', String theme = '', List? homeworks}) =>
    {
      'Type': 'atom',
      'SubjectAbbrev': subject,
      'SubjectText': subject,
      'GroupsNames': groups,
      'Room': 'U46',
      'TeacherFullname': 'Mgr. Jan Učitel',
      'HasChanged': false,
      'Notice': notice,
      'Theme': theme,
      'Homeworks': homeworks,
    };

Map<String, dynamic> _day(String date, Map<(String, String), List<Map>> hours) => {
      'Date': date,
      'DayOff': false,
      'Hours': [
        for (final e in hours.entries)
          {'Begin': '${e.key.$1}:00', 'End': '${e.key.$2}:00', 'Atoms': e.value},
      ],
    };

NotionItem _item(String id, String title, DateTime date,
        {DateTime? start, DateTime? end, String? page}) =>
    NotionItem(
      id: id,
      title: title,
      date: date,
      start: start,
      end: end,
      tags: const ['Úkol'],
      done: false,
      url: '',
      subjectPageIds: [if (page != null) page],
    );

void main() {
  final dict = loadDict();
  final base = loadSchedule();
  final now = wall(2026, 12, 14, 7, 0);
  const pages = NotionIds.fallbackSubjectPages;

  group('Druh podle textu', () {
    for (final (text, kind) in <(String, bool?)>[
      ('DÚ: str. 45, cv. 3', false),
      ('d. ú. pracovní list', false),
      ('Domácí úkol – sloh', false),
      ('Odevzdat referát', false),
      ('Písemka z rovnic', true),
      ('Čtvrtletní práce', true),
      ('Test DHCP', true),
      ('DÚ: příprava na test', false),
      ('Oprava písemky', null),
      ('Rozbor čtvrtletní práce', null),
      ('Příprava na test', null),
      ('Kontrola DÚ', null),
      ('Testování sítě', null),
      ('Protesty a demokracie', null),
      ('Důchodové pojištění', null),
      ('Třídnická hodina', null),
      ('', null),
    ]) {
      test('„$text“ → $kind', () => expect(taskKindOf(text), kind));
    }
  });

  final data = {
    'Days': [
      _day('16.12.', {
        ('08:00', '08:45'): [_atom('MAT', notice: 'Písemka z rovnic')],
        ('08:50', '09:35'): [_atom('PSI', theme: 'Adresace IPv4')],
        // Dvouhodinovka se stejným tématem.
        ('09:45', '10:30'): [_atom('PRG', groups: '1', theme: 'DÚ: kalkulačka')],
        ('10:45', '11:30'): [_atom('PRG', groups: '1', theme: 'DÚ: kalkulačka')],
      }),
      _day('17.12.', {
        ('08:00', '08:45'): [
          _atom('CJL', homeworks: [
            {'ID': 'ABC[1', 'Content': 'Čtenářský deník'}
          ]),
        ],
        ('10:45', '11:30'): [
          _atom('NEJ', groups: '1'),
          _atom('ANJ', groups: '2', notice: 'DÚ: workbook'),
        ],
      }),
      _day('18.12.', {
        ('12:25', '13:10'): [
          for (final g in ['D1', 'D2', 'D3']) _atom('PRA', groups: g, notice: 'DÚ: protokol $g'),
        ],
      }),
    ]
  };

  group('Úkoly z veřejného rozvrhu', () {
    final tasks = parsePublicTasks(data, {'1'}, dict, now);

    test('poznámka, téma i seznam úkolů; cizí skupina a dílny praxe ne', () {
      expect(tasks.map((t) => t.id),
          ['2026-12-16 MAT test', '2026-12-16 PRG úkol', 'ABC[1']);
    });

    test('zápis: název, štítek, celá dvouhodinovka', () {
      final mat = taskEntry(tasks[0], base, dict, pages);
      expect(mat.title, 'Test z MAT – z rovnic');
      expect(mat.tag, 'Test');
      final prg = taskEntry(tasks[1], base, dict, pages);
      expect(prg.title, 'DÚ z PRG – kalkulačka');
      expect(prg.tag, 'Úkol');
      expect(prg.start, wall(2026, 12, 16, 9, 45));
      expect(prg.end, wall(2026, 12, 16, 11, 30));
      expect(prg.subjectPageId, pages['PRG']);
      expect(prg.customBody, ['DÚ: kalkulačka']);
      final props = buildCreatePageBody(prg)['properties'] as Map;
      expect(props['Bakaláři ID']['rich_text'][0]['text']['content'], '2026-12-16 PRG úkol');
    });

    test('do Notionu jen jednou; smazané se nevrací', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = AppSettings(await SharedPreferences.getInstance());
      final stored = <String>[];
      var hasProp = false;
      http.Response ok(Object j) => http.Response.bytes(utf8.encode(jsonEncode(j)), 200);
      final notion = NotionClient(
        token: 'test-token-not-real',
        httpClient: MockClient((req) async {
          final path = req.url.path;
          if (path == '/v1/pages') {
            final p = (jsonDecode(req.body) as Map)['properties'] as Map;
            stored.add(p['Bakaláři ID']['rich_text'][0]['text']['content'] as String);
            return ok({'id': 'p${stored.length}', 'url': ''});
          }
          if (path.endsWith('/query')) {
            return ok({
              'results': [
                for (final id in stored)
                  {
                    'id': 'x$id',
                    'properties': {
                      'Bakaláři ID': {
                        'type': 'rich_text',
                        'rich_text': [
                          {'plain_text': id}
                        ]
                      }
                    }
                  }
              ],
              'has_more': false
            });
          }
          if (req.method == 'PATCH') {
            expect((jsonDecode(req.body) as Map)['properties'].keys, ['Bakaláři ID']);
            hasProp = true;
          }
          return ok({
            'properties': {
              if (hasProp) 'Bakaláři ID': {'id': 'b', 'type': 'rich_text'}
            }
          });
        }),
      );
      Future<TaskReport> run(DateTime at) => syncTasks(
          settings: settings, notion: notion, tasks: tasks, schedule: base, dict: dict, now: at);

      final first = await run(now);
      expect(hasProp, isTrue);
      expect(first.created, 3);
      expect(first.fresh.length, 3);
      final second = await run(now);
      expect(second.created, 0);
      expect(second.fresh, isEmpty);
      stored.clear(); // uživatel je v Notionu smazal
      expect((await run(now)).created, 0);
      // Hodina, která už skončila, se nezapisuje.
      settings.knownTasks = {};
      expect((await run(wall(2026, 12, 16, 12, 0))).created, 1);
    });
  });

  test('výchozí třída 2.D, skupina 1 – po odpojení se nevrací', () async {
    SharedPreferences.setMockInitialValues({});
    final s = AppSettings(await SharedPreferences.getInstance())..applyDefaultClass();
    expect(s.bakalariClassName, '2.D');
    expect(s.bakalariGroups, ['1']);
    s.clearBakalari();
    s.applyDefaultClass();
    expect(s.bakalariUrl, isNull);
  });

  group('Den v rozvrhu', () {
    test('praxe je jedna hodina bez dílny a učitele', () {
      final v = buildDayView(
          day: wall(2026, 12, 18),
          schedule: base,
          actual: ActualTimetable.empty,
          items: const [],
          subjectPages: pages);
      final pra = v.lessons.where((l) => l.code == 'PRA').single;
      expect((pra.room, pra.teacher), ('', ''));
    });

    test('položky u své hodiny, zrušená hodina, zbytek zvlášť', () {
      final day = wall(2026, 12, 16);
      final actual = ActualTimetable([
        ActualDay(date: day, type: ActualDayType.workDay, lessons: [
          for (final s in base.slotsOn(day).where((s) => s.subject != 'MAT'))
            ActualLesson(code: s.subject, mapped: true, start: s.start, end: s.end),
        ]),
        ActualDay(date: wall(2026, 12, 18), type: ActualDayType.workDay, lessons: [
          for (final s in base.slotsOn(wall(2026, 12, 18)))
            ActualLesson(code: s.subject, mapped: true, start: s.start, end: s.end),
        ]),
      ]);
      final v = buildDayView(
        day: day,
        schedule: overlayActual(base, actual),
        actual: actual,
        subjectPages: pages,
        items: [
          _item('a', 'DÚ z PRG', day,
              start: wall(2026, 12, 16, 9, 45), end: wall(2026, 12, 16, 11, 30), page: pages['PRG']),
          _item('b', 'Knihovna', day),
          _item('c', 'Jiný den', wall(2026, 12, 17)),
        ],
      );
      expect(v.lessons.first.code, 'MAT');
      expect(v.lessons.first.state, LessonState.cancelled);
      expect(v.running.any((l) => l.code == 'MAT'), isFalse);
      expect(v.lessons.where((l) => l.items.isNotEmpty).map((l) => l.code), ['PRG']);
      expect(v.other.map((i) => i.id), ['b']);
    });

    test('volno má název, další školní den ho přeskočí', () {
      final v = buildDayView(
          day: wall(2026, 12, 23),
          schedule: base,
          actual: ActualTimetable.empty,
          items: const [],
          subjectPages: pages);
      expect(v.dayOff, 'Vánoční prázdniny');
      expect(nextSchoolDay(base, wall(2026, 12, 22, 20, 0)), wall(2027, 1, 4));
      expect(nextSchoolDay(base, wall(2026, 12, 16, 9, 0)), wall(2026, 12, 16));
    });
  });

  test('uložený přehled jde načíst zpátky', () {
    final it = _item('a', 'DÚ', wall(2026, 12, 16), start: wall(2026, 12, 16, 8), page: 'x');
    final back =
        NotionItem.fromJson(jsonDecode(jsonEncode(it.toJson())) as Map<String, dynamic>);
    expect((back.title, back.date, back.start), (it.title, it.date, it.start));
    expect(back.subjectPageIds, ['x']);
  });
}
