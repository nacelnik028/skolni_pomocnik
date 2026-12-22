/// Promítnutí změn rozvrhu z Bakalářů do Notionu („Testy & úkoly“).
///
/// * Test / úkol zapsaný na hodinu, která odpadla (nebo na den bez školy),
///   se přesune na nejbližší další skutečnou hodinu předmětu a do stránky se
///   připíše, odkud a proč.
/// * Volné dny a dny bez výuky se zapíšou jako záznamy se štítkem
///   „Změna rozvrhu“; když změna z Bakalářů zmizí, záznam jde do koše.
///   Jednotlivé zrušené / přesunuté hodiny upravuje přímo v kalendáři „Škola“
///   Apps Script (`apps_script/bakalari_kalendar`).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../app/data_loader.dart';
import '../app/settings.dart';
import '../core/actual_timetable.dart';
import '../core/prague_time.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';
import '../notion/notion_client.dart';
import 'bakalari_client.dart';
import 'public_timetable.dart';

const scheduleChangeTag = 'Změna rozvrhu';

class PlannedMove {
  final NotionItem item;
  final DateTime date;
  final DateTime? start;
  final DateTime? end;
  final String note;
  const PlannedMove(this.item, this.date, this.start, this.end, this.note);
  @override
  String toString() => '${item.title} → ${isoDate(date)} ${start == null ? '' : hhmm(start!)}';
}

class SchedulePlan {
  final List<PlannedMove> moves;
  final List<NotionEntry> create;
  final List<NotionItem> trash;
  const SchedulePlan(this.moves, this.create, this.trash);
  bool get isEmpty => moves.isEmpty && create.isEmpty && trash.isEmpty;
}

String _display(SubjectDictionary dict, String code) => dict.byCode(code)?.display ?? code;

/// Název záznamu změny v Notionu.
String changeTitle(TimetableChange c, SubjectDictionary dict) => switch (c.kind) {
      ChangeKind.dayOff => c.note.isEmpty ? 'Volno' : 'Volno – ${c.note}',
      ChangeKind.noLessons => c.note.isEmpty ? 'Bez výuky' : 'Bez výuky – ${c.note}',
      ChangeKind.cancelled => '${_display(dict, c.code!)} odpadá',
    };

String _key(String title, DateTime date, DateTime? start) =>
    '${title.trim()}|${isoDate(date)}|${start == null ? '' : hhmm(start)}';

NotionEntry changeEntry(
    TimetableChange c, SubjectDictionary dict, Map<String, String> subjectPages) {
  final title = changeTitle(c, dict);
  return NotionEntry(
    title: title,
    date: c.date,
    start: c.start,
    end: c.end,
    tag: scheduleChangeTag,
    subjectCode: c.code,
    subjectPageId: c.code == null ? null : subjectPages[c.code],
    customBody: [
      'Změna rozvrhu podle Bakalářů (zapsala aplikace Školní plánovač).',
      if (c.note.isNotEmpty) 'Důvod: ${c.note}',
    ],
  );
}

/// Co se má v Notionu změnit – čistá funkce, testuje se bez API.
///
/// [items] = nehotové položky (Testy & úkoly) od dneška,
/// [existingChanges] = záznamy „Změna rozvrhu“ v rozsahu skutečného rozvrhu.
SchedulePlan planScheduleSync({
  required List<NotionItem> items,
  required List<NotionItem> existingChanges,
  required Schedule base,
  required ActualTimetable timetable,
  required SubjectDictionary dict,
  required Map<String, String> subjectPages,
  required DateTime now,
}) {
  base = base.base; // stálý rozvrh bez dřívějších změn
  final today = dateOnly(now);
  final actual = overlayActual(base, timetable);
  final known = timetable.knownCodes;
  final codeByPage = {for (final e in subjectPages.entries) e.value: e.key};

  // --- Přesuny testů a úkolů ---------------------------------------------
  final moves = <PlannedMove>[];
  for (final it in items) {
    if (it.done || it.date == null || it.tags.contains(scheduleChangeTag)) continue;
    final date = dateOnly(it.date!);
    if (date.isBefore(today)) continue;
    final day = timetable.dayOf(date);
    if (day == null || !day.isReliable) continue;
    final code = it.subjectPageIds.map((p) => codeByPage[p]).whereType<String>().firstOrNull;
    if (code == null || !known.contains(code)) continue;
    final display = _display(dict, code);

    if (!it.allDay) {
      final s = it.start!;
      final e = it.end ?? s.add(const Duration(minutes: 1));
      final planned =
          base.subjectSlotsOn(code, date).where((x) => x.start.isBefore(e) && s.isBefore(x.end));
      if (planned.isEmpty) continue; // není navázané na hodinu z rozvrhu
      final stillOn = actual
          .subjectSlotsOn(code, date)
          .any((x) => x.start.isBefore(e) && s.isBefore(x.end));
      if (stillOn) continue;
      final next = actual.futureSlots(code, s, limitDays: 120).firstOrNull;
      if (next == null) continue;
      final why = day.isDayOff
          ? (day.description.isEmpty ? 'volno' : day.description)
          : day.removalNoteFor(planned.first.start, planned.first.end);
      moves.add(PlannedMove(
        it,
        next.date,
        next.start,
        next.end,
        'Přesunuto z ${formatDateCz(date)} ${hhmm(s)} – $display odpadá'
        '${why.isEmpty ? '' : ' ($why)'}. Nově ${formatDateCz(next.date)} '
        '${hhmm(next.start)}–${hhmm(next.end)}. [Bakaláři]',
      ));
    } else {
      final noSchool = day.isDayOff || (day.lessons.isEmpty && base.slotsOn(date).isNotEmpty);
      if (!noSchool || base.subjectSlotsOn(code, date).isEmpty) continue;
      final next = actual.futureSlots(code, addDays(date, 1), limitDays: 120).firstOrNull;
      if (next == null) continue;
      final why = day.description.isNotEmpty ? day.description : 'bez výuky';
      moves.add(PlannedMove(
        it,
        next.date,
        null,
        null,
        'Přesunuto z ${formatDateCz(date)} – ten den se neučí ($why). '
        'Nově ${formatDateCz(next.date)} (další hodina $display). [Bakaláři]',
      ));
    }
  }

  // --- Záznamy „Změna rozvrhu“ ---------------------------------------------
  // Jen volné dny / dny bez výuky. Zrušené hodiny mizí přímo z kalendáře „Škola“
  // (Apps Script apps_script/bakalari_kalendar), záznam „X odpadá“ by byl navíc –
  // dřívější takové záznamy se tu smažou jako „zmizelé“.
  final changes =
      diffTimetable(base, timetable, today).where((c) => c.kind != ChangeKind.cancelled);
  final desired = <String, NotionEntry>{};
  for (final c in changes) {
    final e = changeEntry(c, dict, subjectPages);
    desired[_key(e.title, e.date, e.start)] = e;
  }
  final existing = <String, NotionItem>{};
  final trash = <NotionItem>[];
  for (final it in existingChanges) {
    if (it.date == null) continue;
    final k = _key(it.title, dateOnly(it.date!), it.start);
    if (existing.containsKey(k)) {
      trash.add(it); // duplicita
      continue;
    }
    existing[k] = it;
  }
  final create = [
    for (final e in desired.entries)
      if (!existing.containsKey(e.key)) e.value,
  ];
  for (final e in existing.entries) {
    if (desired.containsKey(e.key)) continue;
    final d = dateOnly(e.value.date!);
    final day = timetable.dayOf(d);
    // Mazat jen budoucí záznamy ve dnech, které Bakaláři skutečně pokryli.
    if (d.isBefore(today) || day == null || !day.isReliable) continue;
    trash.add(e.value);
  }
  return SchedulePlan(moves, create, trash);
}

class BakalariSyncReport {
  final int moved;
  final int created;
  final int trashed;
  final ActualTimetable timetable;

  /// Úkoly a testy uvedené v rozvrhu.
  final List<TimetableTask> tasks;
  const BakalariSyncReport(this.moved, this.created, this.trashed, this.timetable,
      {this.tasks = const []});

  String get summary {
    final parts = [
      if (moved > 0) 'přesunuto $moved',
      if (created > 0) 'nové změny $created',
      if (trashed > 0) 'zrušené změny $trashed',
    ];
    return parts.isEmpty ? 'beze změn v Notionu' : parts.join(', ');
  }
}

/// Výsledek připojení k veřejnému rozvrhu.
class BakalariConnectInfo {
  final String className;
  final Set<String> groups;
  final List<String> allGroups;
  const BakalariConnectInfo(this.className, this.groups, this.allGroups);
}

/// Připojí veřejný rozvrh třídy z odkazu (bez přihlášení). Skupiny odhadne
/// podle dosavadního rozvrhu (`rozvrh.json`), dají se změnit v nastavení.
Future<BakalariConnectInfo> connectBakalari({
  required AppSettings settings,
  required String link,
  required Schedule currentSchedule,
  required SubjectDictionary dict,
  required DateTime now,
  http.Client? httpClient,
}) async {
  final ref = parsePublicLink(link);
  final client = BakalariPublicClient(httpClient: httpClient);
  try {
    final page = await client.fetch(ref, 'Permanent');
    final sel = page.selectedClass;
    if (sel == null) {
      throw PublicTimetableException('Na stránce není vybraná žádná třída.');
    }
    final all = groupNamesIn(page.data);
    final groups = guessGroups(page.data, currentSchedule, dict);
    settings.bakalariUrl = ref.baseUrl;
    settings.bakalariClassId = sel.id;
    settings.setBakalariClass(sel.name, schoolYearOf(now));
    settings.bakalariGroups = groups.toList()..sort();
    settings.bakalariKnownGroups = all;
    return BakalariConnectInfo(sel.name, groups, all);
  } finally {
    client.close();
  }
}

/// Stáhne veřejný rozvrh třídy (stálý + tento a příští týden), uloží ho
/// a (pokud je zapnuto) upraví Notion. Vrací null, když Bakaláři nejsou
/// nastavení. Nový školní rok → třída se dohledá podle názvu (2.D → 3.D).
Future<BakalariSyncReport?> syncBakalari({
  required AppSettings settings,
  required NotionClient? notion,
  required DateTime now,
  required Future<LoadedData> Function() loadData,
  http.Client? httpClient,
}) async {
  final url = settings.bakalariUrl;
  final name = settings.bakalariClassName;
  if (url == null || name == null) return null;

  final expected = expectedClassName(name, settings.bakalariClassYear, now);
  final groups = settings.bakalariGroups.toSet();
  final client = BakalariPublicClient(httpClient: httpClient);
  final notes = <String>[];
  final ActualTimetable tt;
  try {
    var ref = PublicClassRef(url, settings.bakalariClassId ?? '0');
    var perm = await client.fetch(ref, 'Permanent');
    if (findClass([if (perm.selectedClass != null) perm.selectedClass!], expected) == null) {
      final found = findClass(perm.classes, expected);
      if (found == null) {
        throw PublicTimetableException(
            'Třída $expected v Bakalářích (zatím) není – rozvrh se nezměnil. '
            'Na začátku školního roku to může pár dní trvat.');
      }
      ref = PublicClassRef(url, found.id);
      perm = await client.fetch(ref, 'Permanent');
      settings.bakalariClassId = found.id;
      notes.add('přepnuto na třídu $expected');
    }

    final known = groupNamesIn(perm.data);
    settings.bakalariKnownGroups = known;
    if (groups.isNotEmpty && !groups.every(known.contains)) {
      notes.add('zkontroluj skupiny v nastavení (v rozvrhu jsou: ${known.join(', ')})');
    }

    // Stálý rozvrh z Bakalářů nahradí hodiny z rozvrh.json.
    var data = await loadData();
    final lessons = parsePermanentLessons(perm.data, groups, data.dict);
    if (lessons.isNotEmpty) {
      settings.permanentLessonsJson = jsonEncode(lessons);
      final teachers = teachersIn(perm.data, data.dict);
      settings.permanentTeachersJson = jsonEncode([
        for (final e in teachers.entries)
          {'zkratka': e.key, 'jmeno': e.value.name, 'predmety': e.value.subjects.toList()},
      ]);
      data = await loadData();
    }

    final days = <ActualDay>[];
    final tasks = <TimetableTask>[];
    for (final kind in const ['Actual', 'Next']) {
      final page = await client.fetch(ref, kind);
      days.addAll(parsePublicWeek(page.data, groups, data.dict, now));
      tasks.addAll(parsePublicTasks(page.data, groups, data.dict, now));
    }
    tt = ActualTimetable(days, fetchedAt: DateTime.now());
    if (!tt.isEmpty) settings.actualTimetableJson = tt.toJsonString();

    var moved = 0, created = 0, trashed = 0;
    if (notion != null && settings.bakalariAdjustNotion && !tt.isEmpty) {
      final today = dateOnly(now);
      final last = tt.days.keys.reduce((a, b) => a.isAfter(b) ? a : b);
      if (!last.isBefore(today)) {
        final items = await notion.upcoming(today, days: last.difference(today).inDays + 1);
        final existing = await notion.itemsWithTag(scheduleChangeTag, today, last);
        final plan = planScheduleSync(
          items: items,
          existingChanges: existing,
          base: data.baseSchedule,
          timetable: tt,
          dict: data.dict,
          subjectPages: settings.subjectPages,
          now: now,
        );
        for (final m in plan.moves) {
          await notion.setDate(m.item.id, m.date, m.start, m.end);
          await notion.appendParagraph(m.item.id, m.note);
          moved++;
        }
        if (plan.create.isNotEmpty) await notion.ensureTagOption(scheduleChangeTag);
        for (final e in plan.create) {
          await notion.createPage(e);
          created++;
        }
        for (final t in plan.trash) {
          await notion.trashPage(t.id);
          trashed++;
        }
      }
    }
    final report = BakalariSyncReport(moved, created, trashed, tt, tasks: tasks);
    settings.bakalariStatus = 'Rozvrh $expected načten ${formatDateCz(now)} ${hhmm(now)} – '
        '${report.summary}${notes.isEmpty ? '' : '; ${notes.join('; ')}'}.';
    return report;
  } finally {
    client.close();
  }
}
