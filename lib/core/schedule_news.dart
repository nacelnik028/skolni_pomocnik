/// Co se v rozvrhu změnilo od minule – podklad pro upozornění.
/// Čistá logika bez sítě a pluginů.
library;

import 'actual_timetable.dart';
import 'prague_time.dart';
import 'schedule.dart';
import 'subjects.dart';

/// Jedna odchylka od stálého rozvrhu v konkrétní den.
class DayFact {
  final String key; // stálý klíč, podle kterého se pozná novinka
  final String text;
  final DateTime until; // potom už nemá smysl upozorňovat
  const DayFact(this.key, this.text, this.until);
}

class DayNews {
  final DateTime date;
  final List<String> lines;
  const DayNews(this.date, this.lines);
}

/// Den (ISO) → klíče odchylek, které už uživatel zná.
typedef ScheduleSnapshot = Map<String, Set<String>>;

/// Odchylky dne; nejdřív to nejdůležitější (volno, začátek, konec).
List<DayFact> dayFacts(
    Schedule base, ActualTimetable actual, SubjectDictionary dict, DateTime date) {
  final day = actual.dayOf(date);
  if (day == null || !day.isReliable) return const [];
  String name(String code) => dict.byCode(code)?.display ?? code;
  String why(String s) => s.isEmpty ? '' : ' – $s';

  final planned = base.slotsOn(date);
  final changes = diffTimetable(base, actual, date).where((c) => c.date == date).toList();
  for (final c in changes) {
    if (c.kind == ChangeKind.cancelled) continue;
    final until = planned.isEmpty ? addDays(date, 1) : planned.last.end;
    return [
      DayFact('off', '${c.kind == ChangeKind.dayOff ? 'Volno' : 'Bez výuky'}${why(c.note)}', until),
    ];
  }
  final lessons = [...day.lessons]..sort((a, b) => a.start.compareTo(b.start));
  if (planned.isEmpty || lessons.isEmpty) return const [];

  final out = <DayFact>[];
  DateTime later(DateTime a, DateTime b) => a.isAfter(b) ? a : b;
  final s0 = planned.first.start, s1 = lessons.first.start;
  if (s0 != s1) {
    out.add(DayFact('start|${hhmm(s1)}',
        'Začínáš ${s1.isAfter(s0) ? 'až' : 'už'} v ${hhmm(s1)} místo v ${hhmm(s0)}', later(s0, s1)));
  }
  DateTime last(Iterable<DateTime> ends) => ends.reduce(later);
  final e0 = last(planned.map((s) => s.end)), e1 = last(lessons.map((l) => l.end));
  if (e0 != e1) {
    out.add(DayFact('end|${hhmm(e1)}',
        'Končíš ${e1.isAfter(e0) ? 'až' : 'už'} v ${hhmm(e1)} místo v ${hhmm(e0)}', later(e0, e1)));
  }
  final changed = lessons.where((l) => l.change.isNotEmpty).toList();
  final rest = <(DateTime, DayFact)>[
    for (final c in changes)
      // Suplovanou hodinu popíše řádek změny níž.
      if (!changed.any((l) => l.overlaps(c.start!, c.end!)))
        (
          c.start!,
          DayFact('zr|${c.code}|${hhmm(c.start!)}',
              '${hhmm(c.start!)} ${name(c.code!)} odpadá${why(c.note)}', c.end!)
        ),
    for (final l in changed)
      (
        l.start,
        DayFact('zm|${l.code}|${hhmm(l.start)}|${l.changeNote}',
            '${hhmm(l.start)} ${name(l.code)}${why(l.changeNote.isEmpty ? 'změna' : l.changeNote)}',
            l.end)
      ),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [...out, for (final (_, f) in rest) f];
}

/// Porovná rozvrh s tím, co už uživatel ví. [previous] = null (první spuštění)
/// → nic se nehlásí, jen se zapamatuje stav.
(List<DayNews>, ScheduleSnapshot) compareSchedule({
  required Schedule base,
  required ActualTimetable actual,
  required SubjectDictionary dict,
  required ScheduleSnapshot? previous,
  required DateTime now,
}) {
  base = base.base;
  final today = dateOnly(now);
  final next = <String, Set<String>>{
    // Dny, které Bakaláři tentokrát nevrátili, zůstanou, jak byly.
    for (final e in (previous ?? const <String, Set<String>>{}).entries)
      if (e.key.compareTo(isoDate(today)) >= 0) e.key: e.value,
  };
  final news = <DayNews>[];
  final dates = actual.days.keys.where((d) => !d.isBefore(today)).toList()..sort();
  for (final date in dates) {
    final day = actual.days[date]!;
    if (!day.isReliable) continue;
    final facts = dayFacts(base, actual, dict, date);
    final keys = {for (final f in facts) f.key};
    next[isoDate(date)] = keys;
    if (previous == null) continue;
    final old = previous[isoDate(date)] ?? const <String>{};
    final lines = [
      for (final f in facts)
        if (!old.contains(f.key) && f.until.isAfter(now)) f.text,
      ..._restored(old.difference(keys), keys, base.slotsOn(date), day, dict, now),
    ];
    if (lines.isNotEmpty) news.add(DayNews(date, lines));
  }
  return (news, next);
}

/// Změny, které už neplatí. Hlásí se jen to, co rozvrh výslovně potvrzuje.
List<String> _restored(Set<String> gone, Set<String> keys, List<LessonSlot> planned,
    ActualDay day, SubjectDictionary dict, DateTime now) {
  if (day.lessons.isEmpty || planned.isEmpty) return const [];
  if (gone.contains('off')) return ['Nakonec se učí'];
  bool has(Set<String> s, String prefix) => s.any((k) => k.startsWith(prefix));
  final out = <String>[];
  final start = planned.first.start;
  if (has(gone, 'start|') && !has(keys, 'start|') && start.isAfter(now)) {
    out.add('Začínáš normálně v ${hhmm(start)}');
  }
  final end = planned.map((s) => s.end).reduce((a, b) => a.isAfter(b) ? a : b);
  if (has(gone, 'end|') && !has(keys, 'end|') && end.isAfter(now)) {
    out.add('Končíš normálně v ${hhmm(end)}');
  }
  for (final k in gone.where((k) => k.startsWith('zr|'))) {
    final p = k.split('|');
    final l = day.lessons
        .where((l) => l.code == p[1] && hhmm(l.start) == p[2] && l.change.isEmpty)
        .firstOrNull;
    if (l != null && l.end.isAfter(now)) {
      out.add('${p[2]} ${dict.byCode(p[1])?.display ?? p[1]} nakonec je');
    }
  }
  return out;
}

/// Text upozornění: jeden den podrobně, víc dní jedním souhrnem.
(String, String)? scheduleNotice(List<DayNews> news, DateTime now) {
  if (news.isEmpty) return null;
  String label(DateTime d) => switch (d.difference(dateOnly(now)).inDays) {
        0 => 'Dnes',
        1 => 'Zítra',
        _ => formatDateCz(d),
      };
  String lower(String s) => s[0].toLowerCase() + s.substring(1);
  if (news.length == 1) {
    final n = news.single;
    return (
      '${label(n.date)}: ${lower(n.lines.first)}',
      n.lines.length > 1 ? n.lines.skip(1).join('\n') : 'Změna rozvrhu ${formatDateCz(n.date)}',
    );
  }
  return (
    'Změny rozvrhu: ${news.length} ${news.length < 5 ? 'dny' : 'dní'}',
    news.map((n) => '${label(n.date)}: ${n.lines.map(lower).join(', ')}').join('\n'),
  );
}
