import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skolni_planovac/app/settings.dart';
import 'package:skolni_planovac/app/update_check.dart';
import 'package:skolni_planovac/app/updater.dart';
import 'package:skolni_planovac/core/actual_timetable.dart';
import 'package:skolni_planovac/core/day_view.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/core/schedule.dart';
import 'package:skolni_planovac/core/schedule_news.dart';
import 'package:skolni_planovac/ui/day_hero.dart';

import 'helpers.dart';

void main() {
  final base = loadSchedule();
  final dict = loadDict();
  final day = wall(2026, 12, 16); // středa
  final now = wall(2026, 12, 15, 17);
  final slots = base.slotsOn(day);

  ActualLesson real(LessonSlot s, {String change = '', String note = ''}) => ActualLesson(
      code: s.subject,
      mapped: true,
      start: s.start,
      end: s.end,
      change: change,
      changeNote: note);
  ActualTimetable week(List<ActualLesson> lessons,
          {ActualDayType type = ActualDayType.workDay, String description = ''}) =>
      ActualTimetable([
        ActualDay(date: day, type: type, description: description, lessons: lessons),
        // Zbytek týdne beze změn – podle něj se pozná, které předměty jsou spárované.
        for (final d in [1, 2])
          ActualDay(date: addDays(day, d), type: ActualDayType.workDay, lessons: [
            for (final s in base.slotsOn(addDays(day, d))) real(s),
          ]),
      ]);
  final normal = week([for (final s in slots) real(s)]);
  final firstCancelled = week([for (final s in slots.skip(1)) real(s)]);

  (List<DayNews>, ScheduleSnapshot) compare(ActualTimetable a, ScheduleSnapshot? prev,
          {DateTime? at}) =>
      compareSchedule(base: base, actual: a, dict: dict, previous: prev, now: at ?? now);

  group('Změny rozvrhu', () {
    test('první spuštění nic nehlásí, jen si stav zapamatuje', () {
      final (news, snap) = compare(firstCancelled, null);
      expect(news, isEmpty);
      expect(snap[isoDate(day)], isNotEmpty);
    });

    test('odpadlá první hodina se ohlásí jednou, začátek je v nadpisu', () {
      final (_, before) = compare(normal, null);
      final (news, after) = compare(firstCancelled, before);
      final n = scheduleNotice(news, now)!;
      expect(n.$1, 'Zítra: začínáš až v ${hhmm(slots[1].start)} místo v ${hhmm(slots[0].start)}');
      expect(n.$2, contains('odpadá'));
      expect(compare(firstCancelled, after).$1, isEmpty);
    });

    test('když hodina nakonec je, přijde oprava', () {
      final (_, snap) = compare(firstCancelled, null);
      final (news, _) = compare(normal, snap);
      expect(news.single.lines.first, 'Začínáš normálně v ${hhmm(slots[0].start)}');
      expect(news.single.lines.last, endsWith('nakonec je'));
    });

    test('volno, suplování a už skončená hodina', () {
      final (_, before) = compare(normal, null);
      final off = compare(week([], type: ActualDayType.directorDay, description: 'Ředitelské volno'),
          before);
      expect(scheduleNotice(off.$1, now)!.$1, 'Zítra: volno – Ředitelské volno');

      final sub = week([
        real(slots.first, change: 'Substitution', note: 'supluje někdo jiný'),
        for (final s in slots.skip(1)) real(s),
      ]);
      expect(compare(sub, before).$1.single.lines.single, contains('supluje někdo jiný'));
      expect(compare(sub, before, at: slots.first.end).$1, isEmpty);
    });

    test('nespolehlivý nebo chybějící den nic nehlásí a stav nezahodí', () {
      final (_, snap) = compare(firstCancelled, null);
      final (news, next) = compare(ActualTimetable.empty, snap);
      expect(news, isEmpty);
      expect(next, snap);
      expect(compare(week([], type: ActualDayType.undefined), snap).$1, isEmpty);
    });

    test('víc dní je jedno souhrnné upozornění', () {
      final n = scheduleNotice([
        DayNews(day, ['Volno']),
        DayNews(addDays(day, 1), ['Končíš už v 11:30 místo v 14:00']),
      ], now)!;
      expect(n.$1, 'Změny rozvrhu: 2 dny');
      expect(n.$2.split('\n').first, 'Zítra: volno');
    });
  });

  group('Úvodní karta', () {
    final view = DayView(day, null,
        [for (final s in slots) DayLesson(code: s.subject, start: s.start, end: s.end)], const []);
    String name(String c) => c;

    test('zítra, před školou, v hodině a za víc dní', () {
      expect(describeDay(view, now, name).eyebrow, 'Zítra ve škole');
      final s = slots.first;
      final before = describeDay(view, s.start.subtract(const Duration(minutes: 90)), name);
      expect(before.detail, startsWith('za 1 h 30 min'));
      final during = describeDay(view, s.end.subtract(const Duration(minutes: 10)), name);
      expect((during.eyebrow, during.title, during.detail), ('Teď', s.subject, 'ještě 10 min'));
      expect(during.progress, inExclusiveRange(0.5, 1));
      expect(describeDay(view, addDays(day, -13), name).title, 'Středa 16. 12.');
    });
  });

  group('Nová verze', () {
    const repo = 'https://api.github.com/repos/nacelnik028/skolni_pomocnik/releases/assets';
    final bytes = utf8.encode('obsah balíčku');
    final digest = sha256.convert(bytes).toString();
    ReleaseAsset asset({String? sha, int? size}) =>
        ReleaseAsset('app.apk', '$repo/1', size ?? bytes.length, sha ?? digest);

    test('verze v aplikaci odpovídá pubspec.yaml', () {
      expect(File('pubspec.yaml').readAsStringSync(),
          contains(RegExp('^version: ${RegExp.escape(appVersion)}\\+', multiLine: true)));
    });

    test('porovnání verzí', () {
      expect(isNewer('v1.10.0', '1.9.9'), isTrue);
      expect(isNewer('1.2.0', '1.2.0'), isFalse);
      expect(isNewer('1.1.9', '1.2.0'), isFalse);
      expect(isNewer('nesmysl', '1.2.0'), isFalse);
    });

    test('vydání: jen soubory z tohoto repozitáře s otiskem', () async {
      Map<String, Object?> a(String name, {String? url, String? d}) =>
          {'name': name, 'url': url ?? '$repo/1', 'size': 5, 'digest': d ?? 'sha256:$digest'};
      final r = await fetchLatestRelease(
          httpClient: MockClient((q) async => http.Response(
              jsonEncode({
                'tag_name': 'v9.0.0',
                'html_url': 'https://zly.example/x',
                'assets': [
                  a('../x.apk'),
                  a('jiny.apk', url: 'https://zly.example/1'),
                  a('bez.apk', d: 'md5:1'),
                  a('dobry.apk'),
                  a('dobry-windows.zip'),
                ],
              }),
              200)));
      expect(r.url, releasesPage);
      expect(r.assets.map((x) => x.name), ['dobry.apk', 'dobry-windows.zip']);
      final back = AppRelease.tryParse(r.toJsonString())!;
      expect(back.apk!.sha256, digest);
      expect(back.windowsZip!.name, 'dobry-windows.zip');
    });

    test('kontrola nejvýš jednou za 12 hodin, 404 vysvětlí token', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final s = await AppSettings.load();
      var calls = 0;
      final c = MockClient((_) async {
        calls++;
        return http.Response('{}', 404);
      });
      await checkForUpdate(s, httpClient: c);
      await checkForUpdate(s, httpClient: c);
      expect(calls, 1);
      expect(s.updateError, contains('soukromý'));
      await checkForUpdate(s, force: true, httpClient: c);
      expect(calls, 2);
      expect(availableUpdate(s), isNull);
    });

    group('stažení', () {
      late Directory dir;
      setUp(() async => dir = await Directory.systemTemp.createTemp('planovac_test'));
      tearDown(() => dir.delete(recursive: true));

      MockClient server(String location, List<http.BaseRequest> seen) => MockClient((q) async {
            seen.add(q);
            return q.url.host == 'api.github.com'
                ? http.Response('', 302, headers: {'location': location})
                : http.Response.bytes(bytes, 200);
          });

      test('ověřený soubor, token nejde na úložiště', () async {
        final seen = <http.BaseRequest>[];
        final f = await downloadAsset(asset(), dir,
            token: 'tajne',
            httpClient: server('https://release-assets.githubusercontent.com/x', seen));
        expect(await f.readAsBytes(), bytes);
        expect(seen[0].headers['Authorization'], 'Bearer tajne');
        expect(seen[1].headers.containsKey('Authorization'), isFalse);
      });

      test('špatný otisk, větší soubor a cizí adresa se odmítnou', () async {
        const good = 'https://release-assets.githubusercontent.com/x';
        for (final (a, to) in [
          (asset(sha: '0' * 64), good),
          (asset(size: 3), good),
          (asset(), 'https://zly.example/x'),
          (asset(), 'http://release-assets.githubusercontent.com/x'),
        ]) {
          await expectLater(downloadAsset(a, dir, httpClient: server(to, [])),
              throwsA(isA<UpdateException>()));
          expect(dir.listSync(), isEmpty);
        }
      });
    });

    test('výměna souborů na Windows: nové zkopíruje, chyba vrátí původní', () async {
      final t = await Directory.systemTemp.createTemp('planovac_win');
      addTearDown(() async {
        // Spuštěný program může složku ještě chvíli držet.
        for (var i = 0;; i++) {
          try {
            await t.delete(recursive: true);
            return;
          } on FileSystemException {
            if (i == 20) rethrow;
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
        }
      });
      File f(String p) => File('${t.path}\\$p');
      Future<void> put(String p, String s) async =>
          (await f(p).create(recursive: true)).writeAsString(s);
      await put('a.ps1', windowsUpdateScript);
      await put('nova\\app.txt', 'nove');
      await put('nova\\data\\x.txt', 'nove');
      await put('cil\\app.txt', 'stare');
      await put('cil\\data\\x.txt', 'stare');
      Future<void> run(String backup) => Process.run('powershell.exe', [
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', f('a.ps1').path, //
            '-AppPid', '999999', '-Src', f('nova').path, '-Dst', f('cil').path,
            '-Exe', r'C:\Windows\System32\whoami.exe',
            '-Backup', f(backup).path, '-Log', f('log.txt').path,
          ]);

      final lock = await f('cil\\data\\x.txt').open(mode: FileMode.append);
      await lock.lock();
      await run('z1');
      await lock.close();
      expect(await f('log.txt').readAsString(), isNot(contains('ok')));
      expect(await f('cil\\app.txt').readAsString(), 'stare');

      await run('z2');
      expect(await f('log.txt').readAsString(), contains('ok'));
      expect(await f('cil\\app.txt').readAsString(), 'nove');
      expect(await f('cil\\data\\x.txt').readAsString(), 'nove');
    }, skip: !Platform.isWindows);
  });
}
