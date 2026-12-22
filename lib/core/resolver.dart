/// Deterministický převod `kdy` + rozvrh + prázdniny → přesné datum a čas.
///
/// Model nikdy nepočítá datum, dělá to tento modul.
library;

import 'models.dart';
import 'prague_time.dart';
import 'schedule.dart';

/// Jedna možnost termínu (vybraná nebo nabízená).
class TimeChoice {
  final DateTime date; // datum (nástěnný čas, 00:00)
  final DateTime? start; // null = celodenní
  final DateTime? end;
  final LessonSlot? slot;
  final String? note; // např. „hodina před“, „hodina po“

  const TimeChoice._(this.date, this.start, this.end, this.slot, this.note);

  factory TimeChoice.allDay(DateTime date, {String? note}) =>
      TimeChoice._(dateOnly(date), null, null, null, note);

  factory TimeChoice.lesson(LessonSlot s, {String? note}) =>
      TimeChoice._(s.date, s.start, s.end, s, note);

  factory TimeChoice.timed(DateTime start, DateTime end, {String? note}) =>
      TimeChoice._(dateOnly(start), start, end, null, note);

  bool get allDay => start == null;

  String get label {
    final d = formatDateCz(date);
    final t = allDay ? 'celý den' : '${hhmm(start!)}–${hhmm(end!)}';
    return '$d · $t';
  }

  @override
  bool operator ==(Object other) =>
      other is TimeChoice &&
      other.date == date &&
      other.start == start &&
      other.end == end;
  @override
  int get hashCode => Object.hash(date, start, end);
  @override
  String toString() => note == null ? label : '$label ($note)';
}

enum ResolveStatus {
  /// Termín je jasný.
  ok,

  /// Termín je vybraný, ale v náhledu je potřeba upozornění.
  warning,

  /// Termín nelze určit bez uživatele – vybrat z [Resolution.alternatives].
  needsInput,
}

class Resolution {
  final ResolveStatus status;
  final TimeChoice? choice;
  final List<TimeChoice> alternatives;
  final List<String> warnings;

  /// Chybí předmět (a bez něj nelze určit hodinu) – zeptat se.
  final bool needsSubject;

  /// Předmět, se kterým se počítalo (může ho doplnit resolver podle učitele).
  /// U volby z [alternatives] se předmět bere ze slotu.
  final String? subject;

  /// Učitel zmíněný ve větě (rozpoznaný v seznamu učitelů).
  final Teacher? teacher;

  const Resolution({
    required this.status,
    this.choice,
    this.alternatives = const [],
    this.warnings = const [],
    this.needsSubject = false,
    this.subject,
    this.teacher,
  });

  Resolution copyWith({
    ResolveStatus? status,
    String? subject,
    Teacher? teacher,
    List<String>? warnings,
  }) =>
      Resolution(
        status: status ?? this.status,
        choice: choice,
        alternatives: alternatives,
        warnings: warnings ?? this.warnings,
        needsSubject: needsSubject,
        subject: subject ?? this.subject,
        teacher: teacher ?? this.teacher,
      );

  @override
  String toString() =>
      'Resolution($status, $subject, $choice, alt=$alternatives, warn=$warnings, needsSubject=$needsSubject)';
}

class Resolver {
  final Schedule schedule;
  const Resolver(this.schedule);

  static const _dayKnownKinds = {
    WhenKind.relativniDen,
    WhenKind.denVTydnu,
    WhenKind.datum,
    WhenKind.zaDny,
  };

  Resolution resolve(ParsedItem item, DateTime now) {
    var code = item.subject?.toUpperCase();
    final teacher = schedule.teacherByName(item.teacher);
    final teacherWarnings = <String>[];

    if (code != null && teacher != null && !teacher.teaches(code)) {
      teacherWarnings.add('${teacher.name} neučí $code '
          '(učí ${teacher.subjects.join(', ')}).');
    }
    if (code == null && teacher != null) {
      final taught =
          teacher.subjects.where(schedule.hasSubject).toList(growable: false);
      if (taught.length == 1) {
        code = taught.first; // „u Havelky“ → MAT
      } else if (taught.length > 1) {
        return _finish(_resolveByTeacher(teacher, taught, item.when, now),
                item.when, null, now)
            .copyWith(teacher: teacher);
      }
    }

    if (code != null && !schedule.hasSubject(code)) {
      // Předmět, který v rozvrhu není: termín spočítáme jako bez předmětu,
      // ale musíme se zeptat.
      final r = _resolveWithoutSubject(item.when, now);
      return _finish(
        Resolution(
          status: ResolveStatus.needsInput,
          choice: r.choice,
          alternatives: r.alternatives,
          warnings: ['Předmět $code není v rozvrhu.', ...r.warnings],
          needsSubject: true,
          teacher: teacher,
        ),
        item.when,
        code,
        now,
      );
    }
    final r = code == null
        ? _resolveWithoutSubject(item.when, now)
        : _resolveWithSubject(code, item.when, now);
    final needsSubject =
        code == null && (item.unclear.contains('predmet') || r.needsSubject);
    var status = needsSubject && r.status == ResolveStatus.ok
        ? ResolveStatus.needsInput
        : r.status;
    if (teacherWarnings.isNotEmpty && status == ResolveStatus.ok) {
      status = ResolveStatus.warning;
    }
    return _finish(
      Resolution(
        status: status,
        choice: r.choice,
        alternatives: r.alternatives,
        warnings: [...teacherWarnings, ...r.warnings],
        needsSubject: needsSubject,
        subject: code,
        teacher: teacher,
      ),
      item.when,
      code,
      now,
    );
  }

  /// Předmět neznámý, učitel učí víc předmětů (Čamek, Roller, Hruška).
  Resolution _resolveByTeacher(
      Teacher teacher, List<String> codes, WhenSpec w, DateTime now) {
    final results = {
      for (final c in codes) c: _resolveWithSubject(c, w, now),
    };
    final surname = teacher.surname;
    if (_dayKnownKinds.contains(w.kind)) {
      final ok = results.entries
          .where((e) => e.value.status == ResolveStatus.ok)
          .toList();
      if (ok.length == 1) {
        return Resolution(
          status: ResolveStatus.ok,
          choice: ok.first.value.choice,
          alternatives: ok.first.value.alternatives,
          subject: ok.first.key,
        );
      }
      if (ok.length > 1) {
        return Resolution(
          status: ResolveStatus.needsInput,
          alternatives: {
            for (final e in ok) ...[
              if (e.value.choice != null) e.value.choice!,
              ...e.value.alternatives,
            ],
          }.toList()
            ..sort(_byTime),
          warnings: ['$surname ten den učí víc předmětů – vyber hodinu.'],
        );
      }
      // Ten den neučí → jeho nejbližší hodiny kolem toho dne.
      final day = _resolveWithoutSubject(w, now).choice?.date ?? dateOnly(now);
      final alts = <TimeChoice>{};
      for (final c in codes) {
        final prev = schedule.previousSlot(c, day);
        if (prev != null && prev.start.isAfter(now)) {
          alts.add(TimeChoice.lesson(prev, note: 'hodina před'));
        }
        final next = schedule.futureSlots(c, addDays(day, 1)).firstOrNull;
        if (next != null) alts.add(TimeChoice.lesson(next, note: 'hodina po'));
      }
      return Resolution(
        status: ResolveStatus.needsInput,
        alternatives: (alts.toList()..sort(_byTime))
          ..add(TimeChoice.allDay(day, note: 'celodenní položka')),
        warnings: ['$surname ${formatDateCz(day)} neučí – vyber hodinu.'],
      );
    }
    // Den není znám → nabídni volbu mezi předměty učitele.
    final alts = <TimeChoice>{
      for (final r in results.values)
        if (r.choice != null) r.choice! else ...r.alternatives.take(1),
    }.toList()
      ..sort(_byTime);
    return Resolution(
      status: ResolveStatus.needsInput,
      alternatives: alts,
      warnings: ['$surname učí ${codes.join(', ')} – vyber předmět.'],
    );
  }

  static int _byTime(TimeChoice a, TimeChoice b) =>
      (a.start ?? a.date).compareTo(b.start ?? b.date);

  // ---------------------------------------------------------------------------
  // S předmětem
  // ---------------------------------------------------------------------------

  Resolution _resolveWithSubject(String code, WhenSpec w, DateTime now) {
    final today = dateOnly(now);
    switch (w.kind) {
      case WhenKind.dalsiHodina:
        return _nthLesson(code, now, 1);

      case WhenKind.zaHodin:
        return _nthLesson(code, now, (w.count ?? 1).clamp(1, 100));

      case WhenKind.relativniDen:
        final d = addDays(today, w.days ?? 0);
        return _onDay(code, d, now, preferNotStarted: (w.days ?? 0) == 0);

      case WhenKind.denVTydnu:
        final wd = w.weekday;
        if (wd == null) return _ask(code, now, 'Neznámý den v týdnu.');
        if ((w.weekOffset ?? 0) >= 1) {
          final d = addDays(mondayOf(now), 7 * (w.weekOffset!) + wd - 1);
          return _onDay(code, d, now);
        }
        for (var k = 0; k <= 7; k++) {
          final d = addDays(today, k);
          if (d.weekday != wd) continue;
          if (k == 0) {
            final notStarted = schedule
                .subjectSlotsOn(code, d)
                .where((s) => s.start.isAfter(now));
            if (notStarted.isEmpty) continue; // dnes už hodina začala
          }
          return _onDay(code, d, now, preferNotStarted: k == 0);
        }
        return _ask(code, now, 'Den se nepodařilo určit.');

      case WhenKind.zaDny:
        final d = addDays(today, w.count ?? 0);
        final slots = schedule.subjectSlotsOn(code, d);
        if (slots.isNotEmpty) {
          return _withSameDayAlternatives(slots, slots.first);
        }
        final next = schedule.futureSlots(code, addDays(d, 1)).firstOrNull;
        if (next == null) return _ask(code, now, 'Žádná další hodina $code.');
        return Resolution(
          status: ResolveStatus.warning,
          choice: TimeChoice.lesson(next),
          alternatives: [
            TimeChoice.lesson(next),
            TimeChoice.allDay(d, note: 'přesně za ${w.count} dní'),
          ],
          warnings: [
            '${formatDateCz(d)} ${_noLessonReason(code, d)}, '
                'vybrána nejbližší další hodina.'
          ],
        );

      case WhenKind.zaTydny:
        final n = w.count ?? 1;
        if (n <= 0) return _thisWeek(code, now);
        final weekStart = addDays(mondayOf(now), 7 * n);
        for (var i = 0; i < 7; i++) {
          final slots = schedule.subjectSlotsOn(code, addDays(weekStart, i));
          if (slots.isNotEmpty) {
            return _withSameDayAlternatives(slots, slots.first);
          }
        }
        final next =
            schedule.futureSlots(code, addDays(weekStart, 7)).firstOrNull;
        if (next == null) return _ask(code, now, 'Žádná další hodina $code.');
        return Resolution(
          status: ResolveStatus.warning,
          choice: TimeChoice.lesson(next),
          alternatives: [TimeChoice.lesson(next)],
          warnings: [
            'V týdnu od ${formatDateCz(weekStart)} hodina $code není'
                '${_holidayInWeek(weekStart)}, vybrána nejbližší další.'
          ],
        );

      case WhenKind.tentoTyden:
        return _thisWeek(code, now);

      case WhenKind.datum:
        final d = _resolveDate(w, today);
        if (d == null) {
          return _ask(code, now, 'Neplatné datum ${w.day}. ${w.month ?? ''}');
        }
        return _onDay(code, d, now, preferNotStarted: d == today);

      case WhenKind.poVolnu:
        final h = schedule.nextHoliday(w.holiday ?? 'nejblizsi', today);
        if (h == null) return _ask(code, now, 'Takové volno nenalezeno.');
        final n = (w.count ?? 1).clamp(1, 50);
        final after = h.to.add(const Duration(hours: 23, minutes: 59));
        final slots = schedule.futureSlots(code, after).take(n + 2).toList();
        if (slots.length < n) {
          return _ask(code, now, 'Hodina $code po volnu nenalezena.');
        }
        return Resolution(
          status: ResolveStatus.ok,
          choice: TimeChoice.lesson(slots[n - 1]),
          alternatives: slots.map(TimeChoice.lesson).toList(),
        );

      case WhenKind.predVolnem:
        final h = schedule.nextHoliday(w.holiday ?? 'nejblizsi', today,
            mustStartAfter: true);
        if (h == null) return _ask(code, now, 'Takové volno nenalezeno.');
        final last = schedule.previousSlot(code, h.from, limitDays: 200);
        if (last == null || !last.start.isAfter(now)) {
          return _ask(code, now, 'Před volnem (${h.name}) už hodina $code není.');
        }
        final before = schedule.previousSlot(code, last.start, limitDays: 30);
        return Resolution(
          status: ResolveStatus.ok,
          choice: TimeChoice.lesson(last),
          alternatives: [
            TimeChoice.lesson(last),
            if (before != null && before.start.isAfter(now))
              TimeChoice.lesson(before),
          ],
        );

      case WhenKind.neurceno:
        return _ask(code, now, 'Kdy? Vyber termín.');
    }
  }

  Resolution _nthLesson(String code, DateTime now, int n) {
    final slots = schedule.futureSlots(code, now).take(n + 2).toList();
    if (slots.length < n) return _ask(code, now, 'Hodina $code nenalezena.');
    final chosen = slots[n - 1];
    final sameDay = schedule.subjectSlotsOn(code, chosen.date);
    return Resolution(
      status: ResolveStatus.ok,
      choice: TimeChoice.lesson(chosen),
      alternatives: {
        for (final s in sameDay) TimeChoice.lesson(s),
        for (final s in slots) TimeChoice.lesson(s),
      }.toList(),
    );
  }

  Resolution _thisWeek(String code, DateTime now) {
    final sunday = addDays(mondayOf(now), 6);
    final next = schedule.futureSlots(code, now, limitDays: 7).firstWhere(
        (s) => !s.date.isAfter(sunday),
        orElse: () => _sentinel);
    if (!identical(next, _sentinel)) {
      return _withSameDayAlternatives(
          schedule.subjectSlotsOn(code, next.date), next);
    }
    final alts = schedule.futureSlots(code, now).take(3).toList();
    return Resolution(
      status: ResolveStatus.needsInput,
      alternatives: alts.map(TimeChoice.lesson).toList(),
      warnings: ['Tento týden už hodina $code není.'],
    );
  }

  /// Hodina předmětu v konkrétní den, případně nabídka před/po/celý den.
  Resolution _onDay(String code, DateTime day, DateTime now,
      {bool preferNotStarted = false}) {
    final slots = schedule.subjectSlotsOn(code, day);
    if (slots.isNotEmpty) {
      var chosen = slots.first;
      if (preferNotStarted) {
        chosen = slots.firstWhere((s) => s.start.isAfter(now),
            orElse: () => slots.first);
      }
      return _withSameDayAlternatives(slots, chosen);
    }
    final prev = schedule.previousSlot(code, day);
    final next = schedule.futureSlots(code, addDays(day, 1)).firstOrNull;
    return Resolution(
      status: ResolveStatus.needsInput,
      alternatives: [
        if (prev != null && prev.start.isAfter(now))
          TimeChoice.lesson(prev, note: 'nejbližší hodina před'),
        if (next != null) TimeChoice.lesson(next, note: 'nejbližší hodina po'),
        TimeChoice.allDay(day, note: 'celodenní položka'),
      ],
      warnings: ['${formatDateCz(day)} ${_noLessonReason(code, day)}.'],
    );
  }

  Resolution _withSameDayAlternatives(
      List<LessonSlot> sameDay, LessonSlot chosen) {
    return Resolution(
      status: ResolveStatus.ok,
      choice: TimeChoice.lesson(chosen),
      alternatives: sameDay.map(TimeChoice.lesson).toList(),
    );
  }

  Resolution _ask(String code, DateTime now, String warning) {
    final alts = schedule.futureSlots(code, now).take(3).toList();
    return Resolution(
      status: ResolveStatus.needsInput,
      alternatives: alts.map(TimeChoice.lesson).toList(),
      warnings: [warning],
    );
  }

  String _noLessonReason(String code, DateTime d) {
    final h = schedule.holidayOn(d);
    if (h != null) return 'je volno (${h.name})';
    return 'není hodina $code';
  }

  String _holidayInWeek(DateTime weekStart) {
    for (var i = 0; i < 7; i++) {
      final h = schedule.holidayOn(addDays(weekStart, i));
      if (h != null) return ' (${h.name})';
    }
    return '';
  }

  // ---------------------------------------------------------------------------
  // Bez předmětu → celodenní položka
  // ---------------------------------------------------------------------------

  Resolution _resolveWithoutSubject(WhenSpec w, DateTime now) {
    final today = dateOnly(now);
    Resolution allDay(DateTime d) =>
        Resolution(status: ResolveStatus.ok, choice: TimeChoice.allDay(d));
    const needSubject = Resolution(
      status: ResolveStatus.needsInput,
      warnings: ['Bez předmětu nelze určit hodinu.'],
      needsSubject: true,
    );
    switch (w.kind) {
      case WhenKind.dalsiHodina:
      case WhenKind.zaHodin:
        return needSubject;
      case WhenKind.relativniDen:
        return allDay(addDays(today, w.days ?? 0));
      case WhenKind.denVTydnu:
        final wd = w.weekday ?? today.weekday;
        if ((w.weekOffset ?? 0) >= 1) {
          return allDay(addDays(mondayOf(now), 7 * w.weekOffset! + wd - 1));
        }
        for (var k = 1; k <= 7; k++) {
          final d = addDays(today, k);
          if (d.weekday == wd) return allDay(d);
        }
        return needSubject;
      case WhenKind.zaDny:
        return allDay(addDays(today, w.count ?? 0));
      case WhenKind.zaTydny:
        return allDay(addDays(today, 7 * (w.count ?? 1)));
      case WhenKind.tentoTyden:
        return const Resolution(
          status: ResolveStatus.needsInput,
          warnings: ['Který den tento týden?'],
        );
      case WhenKind.datum:
        final d = _resolveDate(w, today);
        if (d == null) {
          return Resolution(
            status: ResolveStatus.needsInput,
            warnings: ['Neplatné datum ${w.day}. ${w.month ?? ''}'],
          );
        }
        return allDay(d);
      case WhenKind.poVolnu:
        final h = schedule.nextHoliday(w.holiday ?? 'nejblizsi', today);
        if (h == null) {
          return const Resolution(
              status: ResolveStatus.needsInput,
              warnings: ['Takové volno nenalezeno.']);
        }
        var d = addDays(h.to, 1);
        for (var skipped = 1; skipped < (w.count ?? 1);) {
          if (_isSchoolDay(d)) skipped++;
          d = addDays(d, 1);
        }
        while (!_isSchoolDay(d)) {
          d = addDays(d, 1);
        }
        return allDay(d);
      case WhenKind.predVolnem:
        final h = schedule.nextHoliday(w.holiday ?? 'nejblizsi', today,
            mustStartAfter: true);
        if (h == null) {
          return const Resolution(
              status: ResolveStatus.needsInput,
              warnings: ['Takové volno nenalezeno.']);
        }
        var d = addDays(h.from, -1);
        while (!_isSchoolDay(d)) {
          d = addDays(d, -1);
        }
        return allDay(d);
      case WhenKind.neurceno:
        return const Resolution(
          status: ResolveStatus.needsInput,
          warnings: ['Kdy? Vyber datum.'],
        );
    }
  }

  bool _isSchoolDay(DateTime d) =>
      d.weekday <= 5 && schedule.holidayOn(d) == null;

  // ---------------------------------------------------------------------------
  // Společné
  // ---------------------------------------------------------------------------

  /// Konkrétní datum; chybí-li rok, nejbližší budoucí výskyt (dnešek se počítá).
  static DateTime? _resolveDate(WhenSpec w, DateTime today) {
    final day = w.day, month = w.month;
    if (day == null) return null;
    if (month == null) {
      // „na 20.“ = nejbližší dvacátého.
      if (day < 1 || day > 31) return null;
      for (var k = 0; k < 12; k++) {
        final d = DateTime.utc(today.year, today.month + k, day);
        if (d.day == day && !d.isBefore(today)) return d;
      }
      return null;
    }
    DateTime? make(int y) {
      if (month < 1 || month > 12 || day < 1 || day > 31) return null;
      final d = DateTime.utc(y, month, day);
      return (d.month == month && d.day == day) ? d : null; // 31. 2. → null
    }

    if (w.year != null) {
      var y = w.year!;
      if (y < 100) y += 2000;
      return make(y);
    }
    final thisYear = make(today.year);
    if (thisYear != null && !thisYear.isBefore(today)) return thisYear;
    return make(today.year + 1);
  }

  /// Explicitní čas, kontrola školního roku a minulosti.
  Resolution _finish(Resolution r, WhenSpec w, String? code, DateTime now) {
    var choice = r.choice;
    var status = r.status;
    final warnings = [...r.warnings];
    var alternatives = r.alternatives;

    final t = parseHhmm(w.time);
    if (t != null) {
      // Explicitní čas má přednost před časem hodiny.
      final base = choice?.date ??
          (alternatives.isNotEmpty ? alternatives.last.date : null);
      if (base != null) {
        final start = base.add(Duration(hours: t.$1, minutes: t.$2));
        final match = code == null
            ? null
            : schedule
                .subjectSlotsOn(code, base)
                .where((s) => s.start == start)
                .firstOrNull;
        choice = match != null
            ? TimeChoice.lesson(match)
            : TimeChoice.timed(start, start.add(const Duration(minutes: 45)),
                note: 'zadaný čas');
        if (status == ResolveStatus.needsInput && !r.needsSubject) {
          status = warnings.isEmpty ? ResolveStatus.ok : ResolveStatus.warning;
        }
        alternatives = {choice, ...alternatives}.toList();
      }
    }

    final dates = [
      if (choice != null) choice.date,
      if (choice == null) ...alternatives.map((a) => a.date),
    ];
    if (dates.any((d) => d.isBefore(dateOnly(now)))) {
      warnings.add('Termín je v minulosti.');
      if (status == ResolveStatus.ok) status = ResolveStatus.warning;
    }
    if (dates.any((d) => d.isAfter(schedule.schoolYearEnd))) {
      warnings.add('Termín je mimo školní rok '
          '(končí ${formatDateCz(schedule.schoolYearEnd)}).');
      if (status == ResolveStatus.ok) status = ResolveStatus.warning;
    }
    return Resolution(
      status: status,
      choice: choice,
      alternatives: alternatives,
      warnings: warnings,
      needsSubject: r.needsSubject,
      subject: r.subject,
      teacher: r.teacher,
    );
  }
}

final _sentinel = LessonSlot(
  const Lesson(weekday: 1, startMin: 0, endMin: 0, subject: ''),
  DateTime.utc(1970),
  DateTime.utc(1970),
);
