/// Jeden den pro obrazovku Rozvrh: hodiny, změny a co je na ně zapsané.
/// Čistá logika bez UI.
library;

import '../notion/notion_client.dart';
import 'actual_timetable.dart';
import 'prague_time.dart';
import 'schedule.dart';

enum LessonState { normal, changed, cancelled }

class DayLesson {
  final String code;
  final DateTime start;
  final DateTime end;
  final String room;
  final String teacher;
  final LessonState state;
  final String note;
  final List<NotionItem> items;
  const DayLesson({
    required this.code,
    required this.start,
    required this.end,
    this.room = '',
    this.teacher = '',
    this.state = LessonState.normal,
    this.note = '',
    this.items = const [],
  });
}

class DayView {
  final DateTime date;

  /// Název volna; null = učí se.
  final String? dayOff;
  final List<DayLesson> lessons;

  /// Položky, které nepatří k žádné hodině (celodenní, bez předmětu).
  final List<NotionItem> other;
  const DayView(this.date, this.dayOff, this.lessons, this.other);

  Iterable<DayLesson> get running => lessons.where((l) => l.state != LessonState.cancelled);
  bool get hasSchool => running.isNotEmpty;
  int get itemCount => other.length + lessons.fold(0, (n, l) => n + l.items.length);
}

/// [schedule] = rozvrh se skutečnými hodinami, [actual] = změny z Bakalářů.
DayView buildDayView({
  required DateTime day,
  required Schedule schedule,
  required ActualTimetable actual,
  required List<NotionItem> items,
  required Map<String, String> subjectPages,
}) {
  final date = dateOnly(day);
  final real = actual.dayOf(date);
  final slots = schedule.slotsOn(date);
  final cancelled = real == null
      ? const <TimetableChange>[]
      : diffTimetable(schedule.base, actual, date)
          .where((c) => c.kind == ChangeKind.cancelled && c.date == date)
          .toList();
  final noLessons = real == null
      ? null
      : diffTimetable(schedule.base, actual, date)
          .where((c) => c.kind == ChangeKind.noLessons && c.date == date)
          .firstOrNull;

  final codeByPage = {for (final e in subjectPages.entries) e.value: e.key};
  final left = items.where((i) => i.date != null && dateOnly(i.date!) == date).toList();

  List<NotionItem> take(String code, DateTime s, DateTime e) {
    final mine = left.where((i) {
      final codes = i.subjectPageIds.map((p) => codeByPage[p]);
      if (i.subjectPageIds.isNotEmpty && !codes.contains(code)) return false;
      if (i.start != null) return !i.start!.isBefore(s) && i.start!.isBefore(e);
      return i.subjectPageIds.isNotEmpty; // celodenní položka předmětu
    }).toList();
    left.removeWhere(mine.contains);
    return mine;
  }

  final lessons = <DayLesson>[];
  for (final s in slots) {
    final a = real?.lessons.where((l) => l.start == s.start && l.code == s.subject).firstOrNull;
    lessons.add(DayLesson(
      code: s.subject,
      start: s.start,
      end: s.end,
      // Praxe je jedna hodina, ať jsou dílny kolik chtějí.
      room: s.subject == 'PRA' ? '' : s.lesson.room,
      teacher: s.subject == 'PRA' ? '' : s.lesson.teacher,
      state: (a?.change ?? '').isEmpty ? LessonState.normal : LessonState.changed,
      note: a?.changeNote ?? '',
      items: take(s.subject, s.start, s.end),
    ));
  }
  for (final c in cancelled) {
    lessons.add(DayLesson(
      code: c.code!,
      start: c.start!,
      end: c.end!,
      state: LessonState.cancelled,
      note: c.note,
      items: take(c.code!, c.start!, c.end!),
    ));
  }
  lessons.sort((a, b) => a.start.compareTo(b.start));

  String? off;
  if (slots.isEmpty) {
    off = schedule.holidayOn(date)?.name ??
        (real?.isDayOff == true && real!.description.isNotEmpty ? real.description : null) ??
        (noLessons == null
            ? 'Volno'
            : noLessons.note.isEmpty
                ? 'Bez výuky'
                : 'Bez výuky – ${noLessons.note}');
  }
  return DayView(date, off, lessons, left);
}

/// Nejbližší den, kdy je ještě co čekat: dnešek, dokud neskončila poslední
/// hodina, jinak další den s výukou. Null, když se v [limitDays] neučí.
DateTime? nextSchoolDay(Schedule schedule, DateTime now, {int limitDays = 90}) {
  for (var i = 0; i <= limitDays; i++) {
    final d = addDays(dateOnly(now), i);
    final slots = schedule.slotsOn(d);
    if (slots.isNotEmpty && slots.last.end.isAfter(now)) return d;
  }
  return null;
}
