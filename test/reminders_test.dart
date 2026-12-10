import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/notifications/reminders.dart';
import 'package:skolni_planovac/notion/notion_client.dart';

NotionItem it(String id, DateTime date,
        {DateTime? start, bool done = false, List<String> tags = const ['Test']}) =>
    NotionItem(
        id: id,
        title: 'Test z PSI',
        date: date,
        start: start,
        end: null,
        tags: tags,
        done: done,
        url: '',
        subjectPageIds: const []);

void main() {
  final now = wall(2026, 12, 10, 12, 0);

  test('den předem v 18:00, hotové se přeskočí', () {
    final r = computeReminders([
      it('a', wall(2026, 12, 16), start: wall(2026, 12, 16, 8, 50)),
      it('b', wall(2026, 12, 17), done: true),
    ], now);
    expect(r, hasLength(1));
    expect(r.single.at, wall(2026, 12, 15, 18, 0));
    expect(r.single.title, 'Zítra: Test z PSI');
    expect(r.single.body, 'st 16. 12. 2026 v 8:50');
  });

  test('upozornění v minulosti se nenaplánuje', () {
    final r = computeReminders([it('a', wall(2026, 12, 10))], now);
    expect(r, isEmpty);
  });

  test('ranní upozornění jen u testů a jen před začátkem', () {
    final r = computeReminders([
      it('a', wall(2026, 12, 16), start: wall(2026, 12, 16, 8, 50)),
      it('b', wall(2026, 12, 16), tags: ['Úkol']),
    ], now, morningForTests: true);
    expect(r.where((x) => x.title.startsWith('Dnes')), hasLength(1));
    expect(r.firstWhere((x) => x.title.startsWith('Dnes')).at,
        wall(2026, 12, 16, 7, 0));
  });

  test('stabilní ID', () {
    expect(stableId('abc#vecer'), stableId('abc#vecer'));
    expect(stableId('abc#vecer'), isNot(stableId('abc#rano')));
    expect(stableId('x'), greaterThanOrEqualTo(0));
  });
}
