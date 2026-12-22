/// Úkoly a testy z veřejného rozvrhu Bakalářů → Notion „Testy & úkoly“
/// (a tím i Notion Calendar). Žádné přihlášení.
///
/// Každý zápis má v Notionu vlastnost „Bakaláři ID“, podle které ho poznají
/// všechna zařízení – zapíše se jen jednou, i když se přejmenuje nebo přesune.
library;

import '../app/settings.dart';
import '../core/models.dart';
import '../core/prague_time.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';
import '../core/titles.dart';
import '../notion/notion_client.dart';
import 'public_timetable.dart';

/// První řádek textu, zkrácený na název.
String taskSummary(String content, {int max = 60}) {
  final line = content
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');
  if (line.length <= max) return line;
  final cut = line.substring(0, max);
  final space = cut.lastIndexOf(' ');
  return '${(space > max ~/ 2 ? cut.substring(0, space) : cut).trimRight()}…';
}

/// Slovo na začátku, které už říká název („DÚ: str. 45“ → „str. 45“).
final _leadRe = RegExp(
    r'^(?:d\.?\s?ú\.?|domácí úkol|úkol|písemka|písemná práce|test)(?:\s*[:–-]\s*|\s+|$)',
    caseSensitive: false);

/// Úkol jako záznam v Notionu na hodině, u které v rozvrhu je.
NotionEntry taskEntry(TimetableTask t, Schedule schedule, SubjectDictionary dict,
    Map<String, String> subjectPages) {
  final type = t.isTest ? ItemType.test : ItemType.ukol;
  final summary = taskSummary(t.text.trim().replaceFirst(_leadRe, ''));
  final known = dict.byCode(t.code) != null;
  // Dvouhodinovka je v rozvrhu jeden blok – vzít celý.
  final slot = schedule
      .subjectSlotsOn(t.code, t.date)
      .where((s) => s.start.isBefore(t.end) && t.start.isBefore(s.end))
      .firstOrNull;
  return NotionEntry(
    title: known
        ? buildTitle(
            ParsedItem(
              subject: t.code,
              type: type,
              title: '',
              description: summary,
              when: WhenSpec.unknown,
            ),
            dict)
        : [t.isTest ? 'Test' : 'DÚ', t.code, if (summary.isNotEmpty) summary].join(' – '),
    date: t.date,
    start: slot?.start ?? t.start,
    end: slot?.end ?? t.end,
    tag: notionTagFor(type),
    subjectCode: t.code,
    subjectPageId: subjectPages[t.code],
    bakalariId: t.id,
    customBody: [t.text],
  );
}

/// Co ještě v Notionu není – čistá funkce, testuje se bez API.
///
/// [inNotion] = „Bakaláři ID“, která v Notionu jsou, [known] = ID, která toto
/// zařízení už zpracovalo. Známý úkol, který v Notionu není, uživatel smazal –
/// znovu se nezapíše.
List<TimetableTask> tasksToCreate(
        List<TimetableTask> tasks, Set<String> inNotion, Set<String> known) =>
    [
      for (final t in tasks)
        if (!inNotion.contains(t.id) && !known.contains(t.id)) t,
    ];

class TaskReport {
  final int found;
  final int created;

  /// Úkoly, o kterých toto zařízení ještě nevědělo (pro upozornění).
  final List<TimetableTask> fresh;
  const TaskReport(this.found, this.created, this.fresh);

  String get summary => found == 0
      ? 'v rozvrhu teď žádný úkol ani test není'
      : 'v rozvrhu je $found, ${created == 0 ? 'v Notionu beze změny' : 'nově zapsáno $created'}';
}

/// Zapíše úkoly z rozvrhu do Notionu.
Future<TaskReport> syncTasks({
  required AppSettings settings,
  required NotionClient notion,
  required List<TimetableTask> tasks,
  required Schedule schedule,
  required SubjectDictionary dict,
  required DateTime now,
}) async {
  final current = tasks.where((t) => t.end.isAfter(now)).toList();
  final known = settings.knownTasks;
  final seenBefore = known.keys.toSet();
  var created = 0;
  if (current.isNotEmpty) {
    await notion.ensureBakalariIdProperty();
    final existing = await notion.itemsByBakalariId([for (final t in current) t.id]);
    for (final t in tasksToCreate(current, existing.keys.toSet(), seenBefore)) {
      await notion.createPage(taskEntry(t, schedule, dict, settings.subjectPages));
      // Hned uložit, aby výpadek uprostřed nic nezdvojil.
      known[t.id] = isoDate(t.date);
      settings.knownTasks = known;
      created++;
    }
    for (final t in current) {
      known[t.id] = isoDate(t.date);
    }
  }
  // Dávno prošlé už není potřeba si pamatovat.
  final limit = isoDate(addDays(now, -90));
  known.removeWhere((_, date) => date.compareTo(limit) < 0);
  settings.knownTasks = known;
  final report = TaskReport(current.length, created,
      [for (final t in current) if (!seenBefore.contains(t.id)) t]);
  settings.taskStatus = 'Úkoly ${formatDateCz(now)} ${hhmm(now)}: ${report.summary}.';
  return report;
}
