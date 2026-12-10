import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/notion/notion_client.dart';
import 'package:skolni_planovac/notion/notion_config.dart';

void main() {
  // Testovací hodnota, žádný skutečný token.
  const fakeToken = 'test-token-not-real';

  final psiEntry = NotionEntry(
    title: 'Test z PSI – DHCP',
    date: wall(2026, 12, 16),
    start: wall(2026, 12, 16, 8, 50),
    end: wall(2026, 12, 16, 9, 35),
    tag: 'Test',
    subjectCode: 'PSI',
    subjectPageId: NotionIds.fallbackSubjectPages['PSI'],
    description: 'DHCP',
    originalText: 'další hodinu PSI píšu test a je to z DHCP',
    teacherName: 'Vladimír Roller',
  );

  group('Tělo požadavku POST /v1/pages', () {
    test('odpovídá příkladu z části D (+ učitel)', () {
      final body = buildCreatePageBody(psiEntry);
      expect(body['parent'], {
        'type': 'data_source_id',
        'data_source_id': '27dbceb1-e413-8051-83ab-000bcbd409cc',
      });
      final props = body['properties'] as Map;
      expect(props['Name'], {
        'title': [
          {
            'text': {'content': 'Test z PSI – DHCP'}
          }
        ]
      });
      expect(props['Date'], {
        'date': {
          'start': '2026-12-16T08:50:00+01:00',
          'end': '2026-12-16T09:35:00+01:00',
        }
      });
      expect(props['Tags'], {
        'multi_select': [
          {'name': 'Test'}
        ]
      });
      expect(props['Předmět'], {
        'relation': [
          {'id': '3d6bceb1e41380c98e65f535e1b94f00'}
        ]
      });
      expect(props['Hotovo'], {'checkbox': false});
      final text = (((body['children'] as List).single as Map)['paragraph']
          as Map)['rich_text'][0]['text']['content'] as String;
      expect(
          text,
          'Téma: DHCP\nUčitel: Vladimír Roller\n'
          'Zadáno: „další hodinu PSI píšu test a je to z DHCP“');
      // Musí jít serializovat.
      expect(() => jsonEncode(body), returnsNormally);
    });

    test('celodenní položka bez předmětu → jen start, bez relace', () {
      final body = buildCreatePageBody(NotionEntry(
        title: 'Vrátit knihu do knihovny',
        date: wall(2026, 12, 11),
        tag: 'Úkol',
      ));
      final props = body['properties'] as Map;
      expect(props['Date'], {
        'date': {'start': '2026-12-11'}
      });
      expect(props.containsKey('Předmět'), isFalse);
      expect(body.containsKey('children'), isFalse);
    });

    test('letní čas → +02:00', () {
      final body = buildCreatePageBody(NotionEntry(
        title: 'Test z MAT',
        date: wall(2027, 4, 7),
        start: wall(2027, 4, 7, 8, 0),
        end: wall(2027, 4, 7, 8, 45),
        tag: 'Test',
      ));
      expect((body['properties'] as Map)['Date']['date']['start'],
          '2027-04-07T08:00:00+02:00');
    });

    test('starší verze API → database_id', () {
      final body = buildCreatePageBody(psiEntry, version: '2022-06-28');
      expect(body['parent'], {
        'type': 'database_id',
        'database_id': '27dbceb1-e413-80d1-8c5f-cf8421ee4997',
      });
    });

    test('filtr duplicit: den + typ + předmět', () {
      final f = buildDuplicateFilter(wall(2026, 12, 16), 'Test', 'abc');
      final and = f['and'] as List;
      expect(and[0]['date'], {'on_or_after': '2026-12-16'});
      expect(and[1]['date'], {'before': '2026-12-17'});
      expect(and[2]['multi_select'], {'contains': 'Test'});
      expect(and[3]['relation'], {'contains': 'abc'});
    });
  });

  group('HTTP chování (mock)', () {
    test('429 → opakování podle Retry-After, pak úspěch', () async {
      var calls = 0;
      final waits = <Duration>[];
      final mock = MockClient((req) async {
        calls++;
        expect(req.headers['Authorization'], 'Bearer $fakeToken');
        expect(req.headers['Notion-Version'], NotionIds.defaultVersion);
        if (calls == 1) {
          return http.Response('{"code":"rate_limited"}', 429,
              headers: {'retry-after': '2'});
        }
        return http.Response(
            jsonEncode({'id': 'page-1', 'url': 'https://www.notion.so/page-1'}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      });
      final c = NotionClient(
          token: fakeToken,
          httpClient: mock,
          sleep: (d) async => waits.add(d));
      final page = await c.createPage(psiEntry);
      expect(page.url, 'https://www.notion.so/page-1');
      expect(calls, 2);
      expect(waits, [const Duration(seconds: 2)]);
    });

    test('401 a 404 → srozumitelné hlášky', () async {
      Future<NotionException> fail(int code) async {
        final c = NotionClient(
            token: fakeToken,
            httpClient: MockClient((_) async =>
                http.Response('{"code":"x","message":"y"}', code)));
        try {
          await c.createPage(psiEntry);
        } on NotionException catch (e) {
          return e;
        }
        throw StateError('nevyhodilo');
      }

      expect((await fail(401)).message, contains('Neplatný Notion token'));
      expect((await fail(404)).message, contains('nemá přístup k databázi'));
    });

    test('výpadek sítě → NotionOfflineException', () async {
      final c = NotionClient(
          token: fakeToken,
          httpClient:
              MockClient((_) async => throw http.ClientException('offline')));
      expect(c.createPage(psiEntry), throwsA(isA<NotionOfflineException>()));
    });

    test('nadcházející: filter_properties + převod data na pražský čas',
        () async {
      final mock = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response(
              jsonEncode({
                'properties': {
                  'Name': {'id': 'title'},
                  'Date': {'id': 'd1'},
                  'Tags': {'id': 't1'},
                  'Předmět': {'id': 'p1'},
                  'Hotovo': {'id': 'h1'},
                }
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }
        expect(req.url.path, '/v1/data_sources/${NotionIds.testsDataSourceId}/query');
        expect(req.url.queryParametersAll['filter_properties'],
            ['title', 'd1', 't1', 'p1', 'h1']);
        return http.Response(
            jsonEncode({
              'results': [
                {
                  'id': 'abc',
                  'url': 'https://www.notion.so/abc',
                  'properties': {
                    'Name': {
                      'type': 'title',
                      'title': [
                        {'plain_text': 'Test z PSI'}
                      ]
                    },
                    'Date': {
                      'date': {
                        'start': '2026-12-16T08:50:00.000+01:00',
                        'end': '2026-12-16T09:35:00.000+01:00'
                      }
                    },
                    'Tags': {
                      'multi_select': [
                        {'name': 'Test'}
                      ]
                    },
                    'Předmět': {'relation': []},
                    'Hotovo': {'checkbox': false},
                  }
                }
              ],
              'has_more': false
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      });
      final c = NotionClient(token: fakeToken, httpClient: mock);
      final items = await c.upcoming(wall(2026, 12, 10));
      expect(items.single.title, 'Test z PSI');
      expect(items.single.start, wall(2026, 12, 16, 8, 50));
      expect(items.single.end, wall(2026, 12, 16, 9, 35));
      expect(items.single.tags, ['Test']);
    });
  });

  group('Štítek „Změna rozvrhu“', () {
    final existing = [
      {'id': 'a1', 'name': 'Úkol', 'color': 'blue'},
      {'id': 'b2', 'name': 'Projekt', 'color': 'green'},
      {'id': 'c3', 'name': 'Školni IT Support', 'color': 'gray'},
      {'id': 'd4', 'name': 'Test', 'color': 'red'},
    ];
    Map<String, dynamic> ds(List<Map> options) => {
          'properties': {
            'Tags': {
              'id': 't',
              'type': 'multi_select',
              'multi_select': {'options': options}
            }
          }
        };

    test('přidá možnost a všechny stávající pošle zpátky i s ID', () async {
      final sent = <http.Request>[];
      final c = NotionClient(
        token: fakeToken,
        httpClient: MockClient((req) async {
          sent.add(req);
          return http.Response.bytes(utf8.encode(jsonEncode(ds(existing))), 200);
        }),
      );
      await c.ensureTagOption('Změna rozvrhu');
      expect(sent.map((r) => r.method), ['GET', 'PATCH']);
      expect(sent.last.url.path, '/v1/data_sources/${NotionIds.testsDataSourceId}');
      final opts = ((jsonDecode(sent.last.body) as Map)['properties']['Tags']['multi_select']
          ['options'] as List);
      expect(opts.length, 5);
      expect(opts.sublist(0, 4), equals(existing));
      expect(opts.last['name'], 'Změna rozvrhu');
    });

    test('když už existuje, nic nemění', () async {
      final sent = <String>[];
      final c = NotionClient(
        token: fakeToken,
        httpClient: MockClient((req) async {
          sent.add(req.method);
          return http.Response.bytes(
              utf8.encode(jsonEncode(ds([...existing, {'id': 'e5', 'name': 'Změna rozvrhu'}]))), 200);
        }),
      );
      await c.ensureTagOption('Změna rozvrhu');
      expect(sent, ['GET']);
    });

    test('bez práv na úpravu databáze → rada přidat štítek ručně', () async {
      final c = NotionClient(
        token: fakeToken,
        sleep: (_) async {},
        httpClient: MockClient((req) async => req.method == 'GET'
            ? http.Response.bytes(utf8.encode(jsonEncode(ds(existing))), 200)
            : http.Response(jsonEncode({'code': 'restricted_resource', 'message': 'no'}), 403)),
      );
      await expectLater(
          c.ensureTagOption('Změna rozvrhu'),
          throwsA(isA<NotionException>()
              .having((e) => e.message, 'message', contains('ručně'))));
    });
  });
}
