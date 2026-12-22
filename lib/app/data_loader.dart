import 'dart:convert';

import 'package:flutter/services.dart';

import '../bakalari/public_timetable.dart' show schoolYearOf;
import '../core/actual_timetable.dart';
import '../core/learned.dart';
import '../core/prague_time.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';
import 'settings.dart';

/// Rozvrh a slovník předmětů (uživatelské úpravy, jinak výchozí z assets),
/// doplněné o stálý rozvrh z Bakalářů. Používá se i v synchronizaci na
/// pozadí, kde `AppState` neexistuje.
class LoadedData {
  final Schedule baseSchedule; // stálý rozvrh (bez týdenních změn)
  final SubjectDictionary dict;
  final String defaultScheduleJson;
  final String defaultSubjectsJson;
  const LoadedData(
      this.baseSchedule, this.dict, this.defaultScheduleJson, this.defaultSubjectsJson);

  static Future<LoadedData> load(AppSettings settings) async {
    final ds = await rootBundle.loadString('assets/rozvrh.json');
    final dd = await rootBundle.loadString('assets/predmety.json');
    return fromStrings(settings, ds, dd);
  }

  static LoadedData fromStrings(AppSettings settings, String ds, String dd, {DateTime? now}) {
    Schedule schedule;
    SubjectDictionary dict;
    try {
      schedule = Schedule.fromJsonString(settings.scheduleJson ?? ds);
    } catch (_) {
      schedule = Schedule.fromJsonString(ds);
    }
    try {
      dict = SubjectDictionary.fromJsonString(settings.subjectsJson ?? dd);
    } catch (_) {
      dict = SubjectDictionary.fromJsonString(dd);
    }
    final today = dateOnly(now ?? nowPragueWall());
    schedule = withBakalariPermanent(
        schedule, settings.permanentLessonsJson, settings.permanentTeachersJson);
    dict = withMissingSubjects(dict, settings.permanentLessonsJson);
    dict = withLearned(dict, settings.learnedTopics);
    schedule = rollSchoolYear(schedule, today);
    return LoadedData(schedule, dict, ds, dd);
  }
}

/// Nahradí hodiny (a učitele) stálým rozvrhem z Bakalářů, když je k dispozici.
/// Skloňované tvary učitelů se převezmou z `rozvrh.json`.
Schedule withBakalariPermanent(Schedule s, String? lessonsJson, String? teachersJson) {
  if (lessonsJson == null) return s;
  List<Lesson> lessons;
  try {
    lessons = (jsonDecode(lessonsJson) as List)
        .map((e) => Lesson.fromJson(e as Map<String, dynamic>))
        .toList();
  } catch (_) {
    return s;
  }
  if (lessons.isEmpty) return s;
  var teachers = s.teachers;
  if (teachersJson != null) {
    try {
      final fresh = (jsonDecode(teachersJson) as List)
          .map((e) => Teacher.fromJson(e as Map<String, dynamic>))
          .toList();
      if (fresh.isNotEmpty) {
        teachers = [
          for (final t in fresh)
            () {
              final old = s.teachers
                  .where((o) => (o.abbr.isNotEmpty && o.abbr == t.abbr) || o.surname == t.surname)
                  .firstOrNull;
              return Teacher(
                  abbr: t.abbr,
                  name: t.name,
                  subjects: t.subjects,
                  forms: old?.forms ?? const []);
            }(),
        ];
      }
    } catch (_) {}
  }
  return Schedule(
    schoolYearEnd: s.schoolYearEnd,
    lessons: lessons,
    holidays: s.holidays,
    teachers: teachers,
  );
}

/// Předměty z Bakalářů, které slovník nezná (nový ročník), se doplní,
/// aby šly zadat aspoň zkratkou.
SubjectDictionary withMissingSubjects(SubjectDictionary dict, String? lessonsJson) {
  if (lessonsJson == null) return dict;
  try {
    final extra = <String, Subject>{};
    for (final e in jsonDecode(lessonsJson) as List) {
      final code = ((e as Map)['predmet'] as String).toUpperCase();
      if (dict.byCode(code) != null || extra.containsKey(code)) continue;
      final name = (e['nazev'] as String?)?.trim();
      extra[code] = Subject(
        code: code,
        name: (name == null || name.isEmpty) ? code : name,
        display: code,
        notionName: code,
        aliases: [code.toLowerCase(), if (name != null && name.isNotEmpty) name.toLowerCase()],
        topics: const [],
      );
    }
    if (extra.isEmpty) return dict;
    return SubjectDictionary([...dict.subjects, ...extra.values]);
  } catch (_) {
    return dict;
  }
}

/// Velikonoční neděle (anonymní gregoriánský algoritmus).
DateTime easterSunday(int y) {
  final a = y % 19, b = y ~/ 100, c = y % 100, d = b ~/ 4, e = b % 4;
  final f = (b + 8) ~/ 25, g = (b - f + 1) ~/ 3;
  final h = (19 * a + b - d - g + 15) % 30;
  final i = c ~/ 4, k = c % 4;
  final l = (32 + 2 * e + 2 * i - h - k) % 7;
  final m = (a + 11 * h + 22 * l) ~/ 451;
  final month = (h + l - 7 * m + 114) ~/ 31;
  final day = ((h + l - 7 * m + 114) % 31) + 1;
  return DateTime.utc(y, month, day);
}

/// Státní svátky ve školním roce [sy] (září sy – srpen sy+1) + letní prázdniny.
List<Holiday> statutoryHolidays(int sy) {
  final y2 = sy + 1;
  DateTime d(int y, int m, int day) => DateTime.utc(y, m, day);
  final easter = easterSunday(y2);
  final list = <(DateTime, String)>[
    (d(sy, 9, 28), 'Den české státnosti'),
    (d(sy, 10, 28), 'Den vzniku Československa'),
    (d(sy, 11, 17), 'Den boje za svobodu a demokracii'),
    (d(sy, 12, 24), 'Štědrý den'),
    (d(sy, 12, 25), '1. svátek vánoční'),
    (d(sy, 12, 26), '2. svátek vánoční'),
    (d(y2, 1, 1), 'Nový rok'),
    (easter.subtract(const Duration(days: 2)), 'Velký pátek'),
    (easter.add(const Duration(days: 1)), 'Velikonoční pondělí'),
    (d(y2, 5, 1), 'Svátek práce'),
    (d(y2, 5, 8), 'Den vítězství'),
  ];
  return [
    for (final (date, name) in list) Holiday(date, date, name, 'svatek'),
    Holiday(d(y2, 7, 1), d(y2, 8, 31), 'Hlavní prázdniny', 'letni'),
  ];
}

/// Když `rozvrh.json` patří k minulému školnímu roku, posune konec roku
/// a doplní státní svátky nového roku (prázdniny vyhlašuje MŠMT – ty
/// přijdou z Bakalářů jako volné dny, případně se doplní do rozvrh.json).
Schedule rollSchoolYear(Schedule s, DateTime today) {
  final sy = schoolYearOf(today);
  if (!s.schoolYearEnd.isBefore(DateTime.utc(sy, 9, 1))) return s;
  final add = statutoryHolidays(sy).where((h) => s.holidayOn(h.from) == null);
  return Schedule(
    schoolYearEnd: DateTime.utc(sy + 1, 6, 30),
    lessons: s.lessons,
    holidays: [...s.holidays, ...add],
    teachers: s.teachers,
  );
}

/// Uložený skutečný rozvrh z Bakalářů (nebo prázdný).
ActualTimetable cachedActualTimetable(AppSettings settings) {
  final raw = settings.actualTimetableJson;
  if (raw == null) return ActualTimetable.empty;
  try {
    return ActualTimetable.fromJsonString(raw);
  } catch (_) {
    return ActualTimetable.empty;
  }
}
