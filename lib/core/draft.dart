/// Návrh položky v náhledu: výsledek parseru + resolveru + úpravy uživatele.
library;

import '../notion/notion_client.dart';
import 'models.dart';
import 'prague_time.dart';
import 'resolver.dart';
import 'schedule.dart';
import 'subjects.dart';
import 'titles.dart';

/// Jak jistý je předmět položky.
class SubjectCheck {
  /// Předmět jen odhadl model podle tématu, ve větě není.
  final bool guessed;

  /// Předmět vybral uživatel.
  final bool picked;
  const SubjectCheck({this.guessed = false, this.picked = false});
}

class Draft {
  final ParsedItem item;
  final Resolution resolution;
  final TimeChoice? selected;
  final String title;
  final bool titleEdited;
  final String originalText;
  final SubjectCheck check;

  /// Uživatel potvrdil „bez předmětu“.
  final bool noSubjectConfirmed;

  const Draft({
    required this.item,
    required this.resolution,
    required this.selected,
    required this.title,
    required this.originalText,
    this.titleEdited = false,
    this.check = const SubjectCheck(),
    this.noSubjectConfirmed = false,
  });

  /// Předmět: zadaný / doplněný resolverem (učitel) / ze zvolené hodiny.
  String? get subject =>
      item.subject ?? resolution.subject ?? selected?.slot?.subject;

  bool get needsSubject =>
      resolution.needsSubject && subject == null && !noSubjectConfirmed;

  bool get canSave => selected != null && !needsSubject && title.trim().isNotEmpty;

  /// Celé jméno učitele do Notionu a náhledu.
  String? get teacherName =>
      resolution.teacher?.name ?? selected?.slot?.lesson.teacher;

  List<String> get warnings => [
        ...resolution.warnings,
        if (check.guessed && item.subject != null)
          'Předmět ${item.subject} odhadl model podle tématu – zkontroluj ho.',
        if (item.unclear.contains('ucitel'))
          'Předmět a učitel se neshodují – zkontroluj.',
      ];

  /// Předmět potvrzený uživatelem, který z věty nebyl jasný – aplikace si
  /// podle něj zapamatuje téma. Null = není se co učit.
  String? get subjectToLearn =>
      check.guessed || check.picked ? item.subject : null;

  String get previewLine {
    final s = selected;
    return s == null ? title : '$title · ${s.label}';
  }

  Draft copyWith({
    TimeChoice? selected,
    bool clearSelected = false,
    String? title,
    bool? titleEdited,
    bool? noSubjectConfirmed,
  }) =>
      Draft(
        item: item,
        resolution: resolution,
        selected: clearSelected ? null : (selected ?? this.selected),
        title: title ?? this.title,
        titleEdited: titleEdited ?? this.titleEdited,
        originalText: originalText,
        check: check,
        noSubjectConfirmed: noSubjectConfirmed ?? this.noSubjectConfirmed,
      );
}

class DraftBuilder {
  final Schedule schedule;
  final SubjectDictionary dict;
  late final Resolver _resolver = Resolver(schedule);

  DraftBuilder(this.schedule, this.dict);

  Draft build(ParsedItem item, String originalText, DateTime now,
      {SubjectCheck? check, bool titleEdited = false, String? title}) {
    // Učitel zmíněný ve větě, ale model ho nevrátil.
    var it = item;
    if (it.teacher == null) {
      final ts = schedule.teachersIn(originalText);
      if (ts.length == 1) it = it.copyWith(teacher: ts.first.surname);
    }
    final res = _resolver.resolve(it, now);
    // Předmět doplněný resolverem (podle učitele) promítnout do názvu.
    var autoTitle = buildTitle(it, dict);
    if (it.subject == null && res.subject != null) {
      autoTitle = buildTitle(
          it.copyWith(subject: res.subject, title: ''), dict);
    }
    return Draft(
      item: it,
      resolution: res,
      selected: res.choice,
      title: titleEdited && title != null ? title : autoTitle,
      titleEdited: titleEdited,
      originalText: originalText,
      check: check ?? const SubjectCheck(),
    );
  }

  /// Uživatel zvolil / změnil předmět → přepočítat termín.
  Draft withSubject(Draft d, String? code, DateTime now) {
    final item = d.item.copyWith(
      subject: code,
      clearSubject: code == null,
      title: '',
      unclear: d.item.unclear.where((u) => u != 'predmet').toList(),
    );
    final nd = build(item, d.originalText, now,
        check: SubjectCheck(picked: code != null),
        titleEdited: d.titleEdited,
        title: d.title);
    return code == null ? nd.copyWith(noSubjectConfirmed: true) : nd;
  }

  /// Uživatel vybral termín z nabídky (může určit i předmět – učitel s víc předměty).
  Draft select(Draft d, TimeChoice choice) {
    var nd = d.copyWith(selected: choice);
    final slotSubject = choice.slot?.subject;
    if (!d.titleEdited && d.item.subject == null && slotSubject != null) {
      nd = nd.copyWith(
          title: buildTitle(
              d.item.copyWith(subject: slotSubject, title: ''), dict));
    }
    return nd;
  }

  /// Ručně zadané datum a čas (null čas = celý den).
  Draft withManualTime(Draft d, DateTime date, {(int, int)? start, (int, int)? end}) {
    final day = dateOnly(date);
    final TimeChoice c;
    if (start == null) {
      c = TimeChoice.allDay(day, note: 'ručně');
    } else {
      final s = day.add(Duration(hours: start.$1, minutes: start.$2));
      final e = end == null
          ? s.add(const Duration(minutes: 45))
          : day.add(Duration(hours: end.$1, minutes: end.$2));
      final slot = d.subject == null
          ? null
          : schedule
              .subjectSlotsOn(d.subject!, day)
              .where((x) => x.start == s)
              .firstOrNull;
      c = slot != null
          ? TimeChoice.lesson(slot)
          : TimeChoice.timed(s, e.isAfter(s) ? e : s.add(const Duration(minutes: 45)),
              note: 'ručně');
    }
    return d.copyWith(selected: c);
  }

  NotionEntry toEntry(Draft d, Map<String, String> subjectPages) {
    final s = d.selected!;
    final code = d.subject;
    return NotionEntry(
      title: d.title.trim(),
      date: s.date,
      start: s.start,
      end: s.end,
      tag: notionTagFor(d.item.type),
      subjectCode: code,
      subjectPageId: code == null ? null : subjectPages[code],
      description: d.item.description,
      originalText: d.originalText,
      teacherName: d.teacherName,
    );
  }
}
