import 'dart:convert';

import 'models.dart';
import 'prague_time.dart';
import 'text_utils.dart';

enum WeekParity { any, odd, even }

class Lesson {
  final int weekday; // 1 = pondělí
  final int startMin; // minuty od půlnoci
  final int endMin;
  final String subject;
  final String room;
  final String teacher;
  final WeekParity parity;

  const Lesson({
    required this.weekday,
    required this.startMin,
    required this.endMin,
    required this.subject,
    this.room = '',
    this.teacher = '',
    this.parity = WeekParity.any,
  });

  factory Lesson.fromJson(Map<String, dynamic> j) {
    int mins(String s) {
      final p = parseHhmm(s);
      if (p == null) throw FormatException('Neplatný čas hodiny: $s');
      return p.$1 * 60 + p.$2;
    }

    final wd = weekdayFromName(j['den'] as String?);
    if (wd == null) throw FormatException('Neplatný den: ${j['den']}');
    return Lesson(
      weekday: wd,
      startMin: mins(j['od'] as String),
      endMin: mins(j['do'] as String),
      subject: (j['predmet'] as String).toUpperCase(),
      room: (j['ucebna'] as String?) ?? '',
      teacher: (j['ucitel'] as String?) ?? '',
      parity: switch (j['tyden']) {
        'lichy' => WeekParity.odd,
        'sudy' => WeekParity.even,
        _ => WeekParity.any,
      },
    );
  }

  bool runsInWeek(int isoWeek) => switch (parity) {
        WeekParity.any => true,
        WeekParity.odd => isoWeek.isOdd,
        WeekParity.even => isoWeek.isEven,
      };
}

/// Konkrétní výskyt hodiny v kalendáři.
class LessonSlot {
  final Lesson lesson;
  final DateTime start; // nástěnný čas
  final DateTime end;
  const LessonSlot(this.lesson, this.start, this.end);

  DateTime get date => dateOnly(start);
  String get subject => lesson.subject;

  @override
  bool operator ==(Object other) =>
      other is LessonSlot && other.start == start && other.subject == subject;
  @override
  int get hashCode => Object.hash(start, subject);
  @override
  String toString() => '$subject ${formatDateCz(start)} ${hhmm(start)}–${hhmm(end)}';
}

class Teacher {
  final String abbr;
  final String name; // celé jméno bez titulů
  final List<String> subjects;
  final List<String> forms; // skloňované tvary příjmení

  const Teacher({
    required this.abbr,
    required this.name,
    required this.subjects,
    this.forms = const [],
  });

  factory Teacher.fromJson(Map<String, dynamic> j) => Teacher(
        abbr: (j['zkratka'] as String?) ?? '',
        name: j['jmeno'] as String,
        subjects: List<String>.from(j['predmety'] as List? ?? const [])
            .map((e) => e.toUpperCase())
            .toList(),
        forms: List<String>.from(j['tvary'] as List? ?? const []),
      );

  /// Příjmení v 1. pádě.
  String get surname => name.trim().split(RegExp(r'\s+')).last;

  bool teaches(String code) => subjects.contains(code.toUpperCase());

  /// Odpovídá slovo (libovolný tvar, bez diakritiky) tomuto učiteli?
  bool matchesWord(String word) {
    final w = normalize(word);
    final candidates = {surname, ...forms}.map(normalize);
    return candidates.any((c) => wordMatches(w, c));
  }
}

class Holiday {
  final DateTime from;
  final DateTime to;
  final String name;
  final String kind; // podzimni, vanocni, …, svatek, letni
  const Holiday(this.from, this.to, this.name, [this.kind = '']);

  bool contains(DateTime d) {
    final x = dateOnly(d);
    return !x.isBefore(from) && !x.isAfter(to);
  }
}

const _actualKind = 'bakalari';

class Schedule {
  final DateTime schoolYearEnd;
  final List<Lesson> lessons;
  final List<Holiday> holidays;
  final List<Teacher> teachers;

  /// Dny se skutečným rozvrhem (z Bakalářů) – přebíjí stálý rozvrh.
  final Map<DateTime, List<LessonSlot>> overrides;

  const Schedule({
    required this.schoolYearEnd,
    required this.lessons,
    required this.holidays,
    this.teachers = const [],
    this.overrides = const {},
  });

  /// Kopie se skutečnými hodinami pro vybrané dny a volnem navíc.
  Schedule withOverrides(
          Map<DateTime, List<LessonSlot>> days, List<Holiday> extraHolidays) =>
      Schedule(
        schoolYearEnd: schoolYearEnd,
        lessons: lessons,
        holidays: [...holidays, ...extraHolidays],
        teachers: teachers,
        overrides: {...overrides, ...days},
      );

  /// Stálý rozvrh bez změn z Bakalářů.
  Schedule get base => overrides.isEmpty
      ? this
      : Schedule(
          schoolYearEnd: schoolYearEnd,
          lessons: lessons,
          holidays: holidays.where((h) => h.kind != _actualKind).toList(),
          teachers: teachers,
        );

  static DateTime _parseDate(String s) {
    final d = DateTime.parse(s);
    return DateTime.utc(d.year, d.month, d.day);
  }

  factory Schedule.fromJsonString(String src) {
    final j = jsonDecode(src) as Map<String, dynamic>;
    return Schedule(
      schoolYearEnd: _parseDate(j['konec_skolniho_roku'] as String),
      lessons: (j['hodiny'] as List)
          .map((e) => Lesson.fromJson(e as Map<String, dynamic>))
          .toList(),
      holidays: (j['volno'] as List? ?? const [])
          .map((e) => Holiday(
              _parseDate(e['od'] as String),
              _parseDate(e['do'] as String),
              e['nazev'] as String? ?? 'Volno',
              e['druh'] as String? ?? ''))
          .toList(),
      teachers: (j['ucitele'] as List? ?? const [])
          .map((e) => Teacher.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  /// Učitel podle příjmení / tvaru (bez diakritiky, podle kořene).
  Teacher? teacherByName(String? name) {
    if (name == null || name.trim().isEmpty) return null;
    final words = tokenize(normalize(name)).map((t) => t.text).toList();
    for (final t in teachers) {
      if (words.any(t.matchesWord)) return t;
    }
    return null;
  }

  /// Učitelé zmínění v textu.
  List<Teacher> teachersIn(String text) {
    final words = tokenize(normalize(text)).map((t) => t.text).toList();
    return teachers.where((t) => words.any(t.matchesWord)).toList();
  }

  /// Nejbližší volno daného druhu, které ještě neskončilo
  /// (`nejblizsi` = jakékoli kromě jednotlivých svátků).
  Holiday? nextHoliday(String kind, DateTime today, {bool mustStartAfter = false}) {
    final sorted = [...holidays]..sort((a, b) => a.from.compareTo(b.from));
    for (final h in sorted) {
      final okKind = kind == 'nejblizsi'
          ? h.kind != 'svatek' && h.kind != _actualKind
          : h.kind == kind;
      if (!okKind) continue;
      if (mustStartAfter ? h.from.isAfter(today) : !h.to.isBefore(today)) {
        return h;
      }
    }
    return null;
  }

  Holiday? holidayOn(DateTime d) {
    for (final h in holidays) {
      if (h.contains(d)) return h;
    }
    return null;
  }

  bool hasSubject(String code) =>
      lessons.any((l) => l.subject == code.toUpperCase());

  /// Všechny hodiny v daný den (prázdniny a parita týdne zohledněny).
  List<LessonSlot> slotsOn(DateTime day) {
    final d = dateOnly(day);
    final o = overrides[d];
    if (o != null) {
      return [...o]..sort((a, b) => a.start.compareTo(b.start));
    }
    if (holidayOn(d) != null) return const [];
    final week = isoWeekNumber(d);
    final out = <LessonSlot>[];
    for (final l in lessons) {
      if (l.weekday != d.weekday || !l.runsInWeek(week)) continue;
      out.add(LessonSlot(
        l,
        d.add(Duration(minutes: l.startMin)),
        d.add(Duration(minutes: l.endMin)),
      ));
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// Hodiny předmětu v daný den.
  List<LessonSlot> subjectSlotsOn(String code, DateTime day) =>
      slotsOn(day).where((s) => s.subject == code.toUpperCase()).toList();

  /// Budoucí hodiny předmětu se začátkem > [after] (nejvýš [limitDays] dní).
  Iterable<LessonSlot> futureSlots(String code, DateTime after,
      {int limitDays = 400}) sync* {
    var day = dateOnly(after);
    for (var i = 0; i <= limitDays; i++) {
      for (final s in subjectSlotsOn(code, day)) {
        if (s.start.isAfter(after)) yield s;
      }
      day = addDays(day, 1);
    }
  }

  /// Poslední hodina předmětu se začátkem < [before] (nejvýš [limitDays] dní zpět).
  LessonSlot? previousSlot(String code, DateTime before, {int limitDays = 60}) {
    var day = dateOnly(before);
    for (var i = 0; i <= limitDays; i++) {
      final slots = subjectSlotsOn(code, day).reversed;
      for (final s in slots) {
        if (s.start.isBefore(before)) return s;
      }
      day = addDays(day, -1);
    }
    return null;
  }
}
