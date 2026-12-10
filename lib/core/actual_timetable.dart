/// Skutečný rozvrh se změnami (z Bakalářů) – čistá logika, bez sítě.
///
/// Z jednotlivých 45min hodin se udělají souvislé hodiny předmětů (dvouhodinovka = jedna
/// položka, jako v `rozvrh.json`) a zjistí se, co oproti stálému rozvrhu
/// odpadlo nebo kdy se neučí.
library;

import 'dart:convert';

import 'prague_time.dart';
import 'schedule.dart';
import 'subjects.dart';
import 'text_utils.dart';

/// Druh dne z Bakalářů (`DayType`).
enum ActualDayType { workDay, holiday, celebration, directorDay, weekend, undefined }

ActualDayType _dayType(String? s) => switch (s) {
      'WorkDay' => ActualDayType.workDay,
      'Holiday' => ActualDayType.holiday,
      'Celebration' => ActualDayType.celebration,
      'DirectorDay' => ActualDayType.directorDay,
      'Weekend' => ActualDayType.weekend,
      _ => ActualDayType.undefined,
    };

String _dayTypeJson(ActualDayType t) => switch (t) {
      ActualDayType.workDay => 'WorkDay',
      ActualDayType.holiday => 'Holiday',
      ActualDayType.celebration => 'Celebration',
      ActualDayType.directorDay => 'DirectorDay',
      ActualDayType.weekend => 'Weekend',
      ActualDayType.undefined => 'Undefined',
    };

/// Jedna skutečná (probíhající) hodina předmětu.
class ActualLesson {
  final String code; // kód předmětu v aplikaci, nebo zkratka z Bakalářů
  final bool mapped; // kód se podařilo spárovat se slovníkem předmětů
  final DateTime start; // nástěnný čas
  final DateTime end;
  final String room;
  final String teacher;
  final String change; // '' / Added / Substitution / RoomChanged …
  final String changeNote;

  const ActualLesson({
    required this.code,
    required this.mapped,
    required this.start,
    required this.end,
    this.room = '',
    this.teacher = '',
    this.change = '',
    this.changeNote = '',
  });

  bool overlaps(DateTime s, DateTime e) => start.isBefore(e) && s.isBefore(end);

  Map<String, dynamic> toJson() => {
        'code': code,
        'mapped': mapped,
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
        'room': room,
        'teacher': teacher,
        'change': change,
        'note': changeNote,
      };

  factory ActualLesson.fromJson(Map<String, dynamic> j) => ActualLesson(
        code: j['code'] as String,
        mapped: j['mapped'] as bool? ?? true,
        start: DateTime.parse(j['start'] as String),
        end: DateTime.parse(j['end'] as String),
        room: j['room'] as String? ?? '',
        teacher: j['teacher'] as String? ?? '',
        change: j['change'] as String? ?? '',
        changeNote: j['note'] as String? ?? '',
      );
}

/// Popis zrušené hodiny z Bakalářů (atom bez předmětu, `Removed`/`Canceled`).
class ActualRemoval {
  final DateTime start;
  final DateTime end;
  final String changeType;
  final String description;
  const ActualRemoval(this.start, this.end, this.changeType, this.description);

  Map<String, dynamic> toJson() => {
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
        'type': changeType,
        'desc': description,
      };

  factory ActualRemoval.fromJson(Map<String, dynamic> j) => ActualRemoval(
        DateTime.parse(j['start'] as String),
        DateTime.parse(j['end'] as String),
        j['type'] as String? ?? '',
        j['desc'] as String? ?? '',
      );
}

class ActualDay {
  final DateTime date; // nástěnný čas 00:00
  final ActualDayType type;
  final String description;
  final List<ActualLesson> lessons;
  final List<ActualRemoval> removals;

  const ActualDay({
    required this.date,
    required this.type,
    this.description = '',
    this.lessons = const [],
    this.removals = const [],
  });

  /// Den bez školy podle Bakalářů (prázdniny, svátek, ředitelské volno).
  bool get isDayOff =>
      type == ActualDayType.holiday ||
      type == ActualDayType.celebration ||
      type == ActualDayType.directorDay;

  /// Spolehlivý den, podle kterého se dá rozhodovat.
  bool get isReliable =>
      type != ActualDayType.undefined && type != ActualDayType.weekend;

  bool hasLessonOf(String code, DateTime s, DateTime e) =>
      lessons.any((l) => l.code == code && l.overlaps(s, e));

  /// Popis důvodu zrušení hodiny v daném čase (z Bakalářů), nebo ''.
  String removalNoteFor(DateTime s, DateTime e) {
    for (final r in removals) {
      if (r.start.isBefore(e) && s.isBefore(r.end) && r.description.isNotEmpty) {
        return r.description;
      }
    }
    for (final l in lessons) {
      if (l.overlaps(s, e) && l.changeNote.isNotEmpty) return l.changeNote;
    }
    return '';
  }

  Map<String, dynamic> toJson() => {
        'date': isoDate(date),
        'type': _dayTypeJson(type),
        'desc': description,
        'lessons': lessons.map((l) => l.toJson()).toList(),
        'removals': removals.map((r) => r.toJson()).toList(),
      };

  factory ActualDay.fromJson(Map<String, dynamic> j) {
    final d = DateTime.parse(j['date'] as String);
    return ActualDay(
      date: DateTime.utc(d.year, d.month, d.day),
      type: _dayType(j['type'] as String?),
      description: j['desc'] as String? ?? '',
      lessons: ((j['lessons'] as List?) ?? const [])
          .map((e) => ActualLesson.fromJson(e as Map<String, dynamic>))
          .toList(),
      removals: ((j['removals'] as List?) ?? const [])
          .map((e) => ActualRemoval.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

/// Skutečný rozvrh pro několik dní (typicky 3 týdny dopředu).
class ActualTimetable {
  final Map<DateTime, ActualDay> days;
  final DateTime? fetchedAt;

  ActualTimetable(Iterable<ActualDay> days, {this.fetchedAt})
      : days = {for (final d in days) d.date: d};

  static final empty = ActualTimetable(const []);

  bool get isEmpty => days.isEmpty;

  ActualDay? dayOf(DateTime d) => days[dateOnly(d)];

  /// Kódy předmětů, které se v Bakalářích povedlo spárovat – jen u nich se
  /// rozhoduje o odpadnutí (jinak by špatné spárování „zrušilo“ celý rozvrh).
  Set<String> get knownCodes => {
        for (final d in days.values)
          for (final l in d.lessons)
            if (l.mapped) l.code,
      };

  String toJsonString() => jsonEncode({
        'fetchedAt': fetchedAt?.toIso8601String(),
        'days': days.values.map((d) => d.toJson()).toList(),
      });

  factory ActualTimetable.fromJsonString(String src) {
    final j = jsonDecode(src) as Map<String, dynamic>;
    final f = j['fetchedAt'] as String?;
    return ActualTimetable(
      ((j['days'] as List?) ?? const [])
          .map((e) => ActualDay.fromJson(e as Map<String, dynamic>)),
      fetchedAt: f == null ? null : DateTime.parse(f),
    );
  }

  ActualTimetable merge(ActualTimetable other) => ActualTimetable(
        {...days, ...other.days}.values,
        fetchedAt: other.fetchedAt ?? fetchedAt,
      );
}

// ---------------------------------------------------------------------------
// Párování zkratek z Bakalářů na kódy aplikace

/// Najde kód předmětu podle zkratky / názvu z Bakalářů.
String? mapBakalariSubject(SubjectDictionary dict, String abbrev, String name) {
  final a = normalize(abbrev).replaceAll(RegExp(r'[^a-z0-9]'), '');
  final n = normalize(name).trim();
  if (a.isEmpty && n.isEmpty) return null;
  for (final s in dict.subjects) {
    final candidates = {
      s.code,
      s.display,
      s.notionName,
    }.map((x) => normalize(x).replaceAll(RegExp(r'[^a-z0-9]'), ''));
    if (a.isNotEmpty && candidates.contains(a)) return s.code;
  }
  for (final s in dict.subjects) {
    if (n.isNotEmpty && normalize(s.name).trim() == n) return s.code;
  }
  for (final s in dict.subjects) {
    final aliases = s.aliases.map((x) => normalize(x).replaceAll(' ', ''));
    if (a.isNotEmpty && aliases.contains(a)) return s.code;
  }
  return null;
}

// ---------------------------------------------------------------------------
/// Spojí po sobě jdoucí hodiny stejného předmětu (přestávka ≤ 15 min).
List<ActualLesson> mergeConsecutiveLessons(List<ActualLesson> atoms) {
  final sorted = [...atoms]..sort((a, b) => a.start.compareTo(b.start));
  final out = <ActualLesson>[];
  for (final a in sorted) {
    if (out.isNotEmpty) {
      final last = out.last;
      final gap = a.start.difference(last.end).inMinutes;
      if (last.code == a.code && gap >= 0 && gap <= 15) {
        out[out.length - 1] = ActualLesson(
          code: last.code,
          mapped: last.mapped,
          start: last.start,
          end: a.end,
          room: last.room,
          teacher: last.teacher,
          change: last.change.isNotEmpty ? last.change : a.change,
          changeNote: last.changeNote.isNotEmpty ? last.changeNote : a.changeNote,
        );
        continue;
      }
    }
    out.add(a);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Rozdíl oproti stálému rozvrhu

enum ChangeKind {
  /// Celý den bez školy (prázdniny, svátek, ředitelské volno).
  dayOff,

  /// Pracovní den, ale žádná výuka (výlet, absence třídy…).
  noLessons,

  /// Odpadla konkrétní hodina předmětu.
  cancelled,
}

class TimetableChange {
  final ChangeKind kind;
  final DateTime date;
  final String? code; // u cancelled
  final DateTime? start; // u cancelled
  final DateTime? end;
  final String note;

  const TimetableChange(this.kind, this.date,
      {this.code, this.start, this.end, this.note = ''});

  @override
  String toString() => '$kind ${isoDate(date)} ${code ?? ''} ${start ?? ''} $note';
}

/// Porovná stálý rozvrh se skutečným pro dny od [from] dál.
/// Dny, které už pokrývají prázdniny z `rozvrh.json`, se nehlásí znovu.
List<TimetableChange> diffTimetable(
    Schedule base, ActualTimetable actual, DateTime from) {
  final known = actual.knownCodes;
  final out = <TimetableChange>[];
  final dates = actual.days.keys.where((d) => !d.isBefore(dateOnly(from))).toList()
    ..sort();
  for (final date in dates) {
    final day = actual.days[date]!;
    if (!day.isReliable) continue;
    final planned = base.slotsOn(date); // prázdné o prázdninách z rozvrh.json
    if (day.isDayOff) {
      if (base.holidayOn(date) == null && date.weekday <= 5) {
        out.add(TimetableChange(ChangeKind.dayOff, date, note: day.description));
      }
      continue;
    }
    if (planned.isEmpty) continue;
    if (day.lessons.isEmpty) {
      final note = day.description.isNotEmpty
          ? day.description
          : day.removals
              .map((r) => r.description)
              .firstWhere((s) => s.isNotEmpty, orElse: () => '');
      out.add(TimetableChange(ChangeKind.noLessons, date, note: note));
      continue;
    }
    for (final slot in planned) {
      if (!known.contains(slot.subject)) continue;
      if (day.hasLessonOf(slot.subject, slot.start, slot.end)) continue;
      out.add(TimetableChange(ChangeKind.cancelled, date,
          code: slot.subject,
          start: slot.start,
          end: slot.end,
          note: day.removalNoteFor(slot.start, slot.end)));
    }
  }
  return out;
}

/// Stálý rozvrh, ve kterém dny známé z Bakalářů nahradí skutečné hodiny.
/// Používá ho resolver („další hodinu PSI“) i přesouvání v Notionu.
Schedule overlayActual(Schedule base, ActualTimetable actual) {
  if (actual.isEmpty) return base;
  final override = <DateTime, List<LessonSlot>>{};
  final extraHolidays = <Holiday>[];
  for (final day in actual.days.values) {
    if (!day.isReliable) continue;
    if (day.isDayOff) {
      override[day.date] = const [];
      if (base.holidayOn(day.date) == null) {
        extraHolidays.add(Holiday(day.date, day.date,
            day.description.isNotEmpty ? day.description : 'Volno', 'bakalari'));
      }
      continue;
    }
    override[day.date] = [
      for (final l in day.lessons)
        LessonSlot(
          Lesson(
            weekday: day.date.weekday,
            startMin: l.start.hour * 60 + l.start.minute,
            endMin: l.end.hour * 60 + l.end.minute,
            subject: l.code,
            room: l.room,
            teacher: l.teacher,
          ),
          l.start,
          l.end,
        ),
    ];
  }
  return base.withOverrides(override, extraHolidays);
}
