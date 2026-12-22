/// Veřejný rozvrh třídy z Bakalářů (`/Timetable/Public/{Permanent|Actual|Next}/Class/{id}`).
///
/// Stránka je HTML, ale data jsou v ní jako JSON (`const timetableData = {...};`).
/// Žádné přihlášení ani tokeny – jen veřejně dostupné stránky školy.
/// Vše tady je čistá logika bez sítě (testuje se na ukázkových datech).
library;

import 'dart:convert';

import '../core/actual_timetable.dart';
import '../core/prague_time.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';

class PublicTimetableException implements Exception {
  final String message;
  PublicTimetableException(this.message);
  @override
  String toString() => message;
}

/// Odkaz na veřejný rozvrh třídy.
class PublicClassRef {
  final String baseUrl; // https://bakalari.skola.cz/bakaweb
  final String classId; // např. 39
  const PublicClassRef(this.baseUrl, this.classId);

  Uri page(String kind) =>
      Uri.parse('$baseUrl/Timetable/Public/$kind/Class/${Uri.encodeComponent(classId)}');
}

final _linkRe = RegExp(r'^(.*?)/Timetable/Public(?:/(?:Permanent|Actual|Next))?(?:/Class/([^/?#]+))?',
    caseSensitive: false);

/// Rozebere odkaz na veřejný rozvrh. Vždy HTTPS, bez jména/hesla, query a fragmentu.
PublicClassRef parsePublicLink(String input) {
  var s = input.trim();
  if (s.isEmpty) throw PublicTimetableException('Vlož odkaz na veřejný rozvrh třídy.');
  s = s.replaceFirst(RegExp(r'^http://', caseSensitive: false), 'https://');
  if (!s.toLowerCase().startsWith('https://')) s = 'https://$s';
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty || !u.host.contains('.')) {
    throw PublicTimetableException('Neplatný odkaz: $input');
  }
  final clean = Uri(scheme: 'https', host: u.host, port: u.hasPort ? u.port : null, path: u.path)
      .toString();
  final m = _linkRe.firstMatch(clean);
  if (m == null || m.group(2) == null || m.group(2)!.isEmpty) {
    throw PublicTimetableException(
        'Odkaz musí vést na rozvrh třídy, např. https://bakalari.skola.cz/bakaweb/Timetable/Public/Permanent/Class/39');
  }
  final id = Uri.decodeComponent(m.group(2)!);
  if (!RegExp(r'^[A-Za-z0-9]{1,8}$').hasMatch(id)) {
    throw PublicTimetableException('Neplatné ID třídy v odkazu: $id');
  }
  return PublicClassRef(m.group(1)!.replaceAll(RegExp(r'/+$'), ''), id);
}

// ---------------------------------------------------------------------------
// HTML → data

/// JSON `timetableData` vložený ve stránce.
Map<String, dynamic> extractTimetableData(String html) {
  const marker = 'const timetableData = ';
  final i = html.indexOf(marker);
  if (i < 0) {
    throw PublicTimetableException(
        'Stránka neobsahuje rozvrh (změnily se Bakaláři, nebo je odkaz špatně).');
  }
  // Konec objektu najdeme počítáním závorek (mimo řetězce).
  final start = i + marker.length;
  var depth = 0;
  var inStr = false;
  for (var k = start; k < html.length; k++) {
    final c = html.codeUnitAt(k);
    if (inStr) {
      if (c == 0x5C) {
        k++; // escape
      } else if (c == 0x22) {
        inStr = false;
      }
      continue;
    }
    if (c == 0x22) {
      inStr = true;
    } else if (c == 0x7B) {
      depth++;
    } else if (c == 0x7D) {
      depth--;
      if (depth == 0) {
        final obj = jsonDecode(html.substring(start, k + 1));
        if (obj is Map<String, dynamic>) return obj;
        break;
      }
    }
  }
  throw PublicTimetableException('Rozvrh ve stránce se nepodařilo přečíst.');
}

class ClassOption {
  final String id;
  final String name; // „2.D“
  final bool selected;
  const ClassOption(this.id, this.name, this.selected);
  @override
  String toString() => '$name ($id)';
}

String _decodeEntities(String s) => s
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');

/// Seznam tříd z výběru `<select id="selectedClass">`.
List<ClassOption> extractClassOptions(String html) {
  final sel = RegExp(r'<select[^>]*id="selectedClass"[^>]*>(.*?)</select>', dotAll: true)
      .firstMatch(html);
  if (sel == null) return const [];
  final out = <ClassOption>[];
  for (final m in RegExp(r'<option\s+value="([^"]*)"([^>]*)>(.*?)</option>', dotAll: true)
      .allMatches(sel.group(1)!)) {
    final name = _decodeEntities(m.group(3)!.replaceAll(RegExp(r'<[^>]*>'), '')).trim();
    if (m.group(1)!.isEmpty || name.isEmpty) continue;
    out.add(ClassOption(m.group(1)!, name, m.group(2)!.contains('selected')));
  }
  return out;
}

// ---------------------------------------------------------------------------
// Ročníky a školní roky

/// Školní rok podle data (září–srpen): 10. 12. 2026 → 2026 (= 2026/2027).
int schoolYearOf(DateTime d) => d.month >= 9 ? d.year : d.year - 1;

/// „2.D“ + 1 → „3.D“. Vrací null, když název ročník neobsahuje.
String? bumpGrade(String className, int years) {
  final m = RegExp(r'^(\D*)(\d+)(.*)$').firstMatch(className.trim());
  if (m == null) return null;
  return '${m.group(1)}${int.parse(m.group(2)!) + years}${m.group(3)}';
}

/// Název třídy pro daný školní rok (třída zadaná v roce [setYear]).
String expectedClassName(String className, int setYear, DateTime now) {
  final diff = schoolYearOf(now) - setYear;
  if (diff <= 0) return className;
  return bumpGrade(className, diff) ?? className;
}

/// Najde třídu podle názvu (bez mezer, bez ohledu na velikost písmen).
ClassOption? findClass(List<ClassOption> options, String name) {
  String n(String s) => s.replaceAll(RegExp(r'\s'), '').toUpperCase();
  for (final o in options) {
    if (n(o.name) == n(name)) return o;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Atomy a skupiny

String _s(Object? v) => v == null ? '' : v.toString().trim();

List<String> _groupsOf(Map atom) => _s(atom['GroupsNames'])
    .split(',')
    .map((g) => g.trim())
    .where((g) => g.isNotEmpty)
    .toList();

/// Všechny skupiny, které se v rozvrhu vyskytují (např. 1, 2, D1, D2, D3).
List<String> groupNamesIn(Map<String, dynamic> data) {
  final out = <String>{};
  for (final day in (data['Days'] as List?) ?? const []) {
    for (final h in ((day as Map)['Hours'] as List?) ?? const []) {
      for (final a in ((h as Map)['Atoms'] as List?) ?? const []) {
        out.addAll(_groupsOf(a as Map));
      }
    }
  }
  return out.toList()..sort();
}

/// Atomy jedné hodiny, které platí pro studenta ve skupinách [groups].
/// Celotřídní atom (bez skupiny) platí vždy. Když žádný nesedí, ale všechny
/// atomy jsou stejný předmět (dílny D1–D3 se střídají), vezme se ten předmět.
List<Map> _myAtoms(List atoms, Set<String> groups) {
  final all = atoms.cast<Map>().where((a) => _s(a['Type']) == 'atom' && _s(a['SubjectAbbrev']).isNotEmpty);
  // Praxe je jedna hodina bez ohledu na dílnu (D1–D3): odpadá, jen když nemá
  // praxi žádná dílna; učitel a místnost se nesledují.
  final praxe = all.where(_isPraxe).toList();
  final real = all.where((a) => !_isPraxe(a));
  final mine = real.where((a) {
    final g = _groupsOf(a);
    return g.isEmpty || g.any(groups.contains);
  }).toList();
  if (praxe.isNotEmpty) mine.add(_mergePraxe(praxe));
  if (mine.isNotEmpty) return mine;
  // Střídání (dílny D1–D3): jen když student nemá žádnou skupinu z té řady.
  // Hodina jen pro skupinu 2 se skupině 1 nepřidá.
  final myFamilies = groups.map(_family).toSet();
  final foreign = real.every((a) => _groupsOf(a).every((g) => !myFamilies.contains(_family(g))));
  final subjects = real.map((a) => _s(a['SubjectAbbrev'])).toSet();
  if (foreign && subjects.length == 1 && real.length > 1) return [real.first];
  return const [];
}

bool _isPraxe(Map a) =>
    _s(a['SubjectAbbrev']).toUpperCase() == 'PRA' || _s(a['SubjectText']).toLowerCase() == 'praxe';

/// Praxe všech dílen v jedné hodině → jeden atom (místnosti a učitelé spojené, beze změn).
Map _mergePraxe(List<Map> atoms) {
  List<String> uniq(Iterable<String> xs) => xs.where((x) => x.isNotEmpty).toSet().toList();
  return {
    ...atoms.first,
    'GroupsNames': '',
    'Room': uniq(atoms.map((a) => _s(a['Room']))).join(' / '),
    'TeacherFullname': uniq(atoms.map((a) => stripTitles(_s(a['TeacherFullname'])))).join(' / '),
    'HasChanged': false,
    'ChangeInfo': '',
    // Neví se, čí dílna to je – poznámky jednotlivých dílen se neberou.
    'Homeworks': null,
    'Notice': '',
    'Theme': '',
  };
}

/// Řada skupin: „D1“ → „D“, „1“ → „“.
String _family(String g) => g.replaceAll(RegExp(r'\d+$'), '').toUpperCase();

int? _minutes(Object? hhmmss) {
  final p = parseHhmm(_s(hhmmss).length >= 5 ? _s(hhmmss).substring(0, 5) : _s(hhmmss));
  return p == null ? null : p.$1 * 60 + p.$2;
}

/// Jméno bez titulů: „Bc. Vojtěch Častulík“ → „Vojtěch Častulík“.
String stripTitles(String name) => name
    .split(RegExp(r'\s+'))
    .where((w) => w.isNotEmpty && !w.endsWith('.') && !w.contains(','))
    .join(' ')
    .trim();

/// Kód předmětu v aplikaci (nebo zkratka z Bakalářů, když ho slovník nezná).
String _code(SubjectDictionary dict, Map a) {
  final abbrev = _s(a['SubjectAbbrev']);
  return mapBakalariSubject(dict, abbrev, _s(a['SubjectText'])) ?? abbrev.toUpperCase();
}

// ---------------------------------------------------------------------------
// Stálý rozvrh

/// Stálý rozvrh pro dané skupiny ve formátu položek `hodiny` z `rozvrh.json`
/// (po sobě jdoucí hodiny stejného předmětu spojené, cyklus L/S → lichy/sudy).
List<Map<String, dynamic>> parsePermanentLessons(
    Map<String, dynamic> data, Set<String> groups, SubjectDictionary dict) {
  const dayNames = ['pondeli', 'utery', 'streda', 'ctvrtek', 'patek', 'sobota', 'nedele'];
  final out = <Map<String, dynamic>>[];
  final names = <String, String>{}; // kód → celý název předmětu
  final days = (data['Days'] as List?) ?? const [];
  for (var di = 0; di < days.length && di < 7; di++) {
    final day = days[di] as Map;
    final items = <({int s, int e, String code, String room, String teacher, String cycle})>[];
    final hours = [...((day['Hours'] as List?) ?? const []).cast<Map>()]
      ..sort((a, b) => (_minutes(a['Begin']) ?? 0).compareTo(_minutes(b['Begin']) ?? 0));
    for (final h in hours) {
      final s = _minutes(h['Begin']), e = _minutes(h['End']);
      if (s == null || e == null) continue;
      // Cyklus (L/S) – zpracuje se každý zvlášť.
      final atoms = ((h['Atoms'] as List?) ?? const []).cast<Map>();
      final byCycle = <String, List<Map>>{};
      for (final a in atoms) {
        final c = ((a['CycleAbbreviations'] as List?) ?? const []).map(_s).join(',');
        byCycle.putIfAbsent(c, () => []).add(a);
      }
      // Atomy bez cyklu platí i pro L a S.
      final cycles = byCycle.keys.where((c) => c.isNotEmpty).toList();
      for (final c in cycles.isEmpty ? [''] : cycles) {
        final pool = [...?byCycle[''], if (c.isNotEmpty) ...byCycle[c]!];
        for (final a in _myAtoms(pool, groups)) {
          items.add((
            s: s,
            e: e,
            code: _code(dict, a),
            room: _s(a['Room']),
            teacher: stripTitles(_s(a['TeacherFullname'])),
            cycle: c,
          ));
          names[_code(dict, a)] = _s(a['SubjectText']);
        }
      }
    }
    // Spojit navazující hodiny (přestávka ≤ 15 min) se stejným předmětem a cyklem.
    items.sort((a, b) => a.cycle == b.cycle ? a.s.compareTo(b.s) : a.cycle.compareTo(b.cycle));
    final merged = <({int s, int e, String code, String room, String teacher, String cycle})>[];
    for (final it in items) {
      if (merged.isNotEmpty) {
        final l = merged.last;
        if (l.code == it.code && l.cycle == it.cycle && it.s >= l.e && it.s - l.e <= 15) {
          merged[merged.length - 1] =
              (s: l.s, e: it.e, code: l.code, room: l.room, teacher: l.teacher, cycle: l.cycle);
          continue;
        }
      }
      merged.add(it);
    }
    String t(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    for (final m in merged..sort((a, b) => a.s.compareTo(b.s))) {
      out.add({
        'den': dayNames[di],
        'od': t(m.s),
        'do': t(m.e),
        'predmet': m.code,
        if ((names[m.code] ?? '').isNotEmpty) 'nazev': names[m.code],
        'ucebna': m.room,
        'ucitel': m.teacher,
        if (m.cycle.toUpperCase().startsWith('L')) 'tyden': 'lichy',
        if (m.cycle.toUpperCase().startsWith('S')) 'tyden': 'sudy',
      });
    }
  }
  return out;
}

/// Učitelé ze stálého rozvrhu (zkratka, jméno bez titulů, předměty).
Map<String, ({String name, Set<String> subjects})> teachersIn(
    Map<String, dynamic> data, SubjectDictionary dict) {
  final out = <String, ({String name, Set<String> subjects})>{};
  for (final day in (data['Days'] as List?) ?? const []) {
    for (final h in ((day as Map)['Hours'] as List?) ?? const []) {
      for (final a in (((h as Map)['Atoms'] as List?) ?? const []).cast<Map>()) {
        final abbr = _s(a['Teacher']);
        final name = stripTitles(_s(a['TeacherFullname']));
        if (abbr.isEmpty || name.isEmpty || _s(a['SubjectAbbrev']).isEmpty) continue;
        out.putIfAbsent(abbr, () => (name: name, subjects: <String>{})).subjects.add(_code(dict, a));
      }
    }
  }
  return out;
}

/// Skupiny, se kterými stálý rozvrh z Bakalářů nejlépe odpovídá dosavadnímu rozvrhu.
Set<String> guessGroups(Map<String, dynamic> permanent, Schedule current, SubjectDictionary dict) {
  final all = groupNamesIn(permanent);
  // Kandidáti: jedna skupina z každé „rodiny“ (1/2, D1/D2/D3 …) – zkusíme
  // všechny jednotlivé skupiny i dvojice a vybereme nejlepší shodu.
  final candidates = <Set<String>>[
    {},
    for (final g in all) {g},
    for (var i = 0; i < all.length; i++)
      for (var j = i + 1; j < all.length; j++) {all[i], all[j]},
  ];
  String key(String den, String od, String code) => '$den|$od|$code';
  const names = ['pondeli', 'utery', 'streda', 'ctvrtek', 'patek'];
  final have = {
    for (final l in current.lessons)
      key(names[l.weekday - 1],
          '${(l.startMin ~/ 60).toString().padLeft(2, '0')}:${(l.startMin % 60).toString().padLeft(2, '0')}',
          l.subject),
  };
  var best = <String>{};
  var bestScore = -1 << 30;
  for (final c in candidates) {
    final lessons = parsePermanentLessons(permanent, c, dict);
    final got = {for (final l in lessons) key(l['den'] as String, l['od'] as String, l['predmet'] as String)};
    final score = got.intersection(have).length * 2 - got.difference(have).length - have.difference(got).length;
    if (score > bestScore) {
      bestScore = score;
      best = c;
    }
  }
  return best;
}

// ---------------------------------------------------------------------------
// Skutečný rozvrh (tento / příští týden)

/// Datum „7.12.“ (bez roku) → nejbližší takové datum k [today].
DateTime? _dateNear(String s, DateTime today) {
  final m = RegExp(r'(\d{1,2})\.\s*(\d{1,2})\.(?:\s*(\d{4}))?').firstMatch(s);
  if (m == null) return null;
  final d = int.parse(m.group(1)!), mo = int.parse(m.group(2)!);
  if (m.group(3) != null) return DateTime.utc(int.parse(m.group(3)!), mo, d);
  final cands = [today.year - 1, today.year, today.year + 1].map((y) => DateTime.utc(y, mo, d));
  return cands.reduce((a, b) =>
      a.difference(today).inDays.abs() <= b.difference(today).inDays.abs() ? a : b);
}

/// Jeden týden veřejného skutečného rozvrhu → dny se skutečnými hodinami.
/// Podezřelý týden (pracovní dny úplně bez hodin) → prázdný seznam.
List<ActualDay> parsePublicWeek(Map<String, dynamic> data, Set<String> groups,
    SubjectDictionary dict, DateTime today) {
  final out = <ActualDay>[];
  var workDays = 0, hoursSeen = 0;
  for (final raw in (data['Days'] as List?) ?? const []) {
    final day = raw as Map;
    final date = _dateNear(_s(day['Date']), dateOnly(today));
    if (date == null) continue;
    final off = day['DayOff'] == true;
    final lessons = <ActualLesson>[];
    final removals = <ActualRemoval>[];
    for (final h in ((day['Hours'] as List?) ?? const []).cast<Map>()) {
      final s = _minutes(h['Begin']), e = _minutes(h['End']);
      if (s == null || e == null) continue;
      final start = date.add(Duration(minutes: s));
      final end = date.add(Duration(minutes: e));
      final atoms = (h['Atoms'] as List?) ?? const [];
      if (atoms.isNotEmpty) hoursSeen++;
      for (final a in atoms.cast<Map>()) {
        if (_s(a['Type']) == 'removed' || _s(a['SubjectAbbrev']).isEmpty) {
          final info = _s(a['ChangeInfo']);
          removals.add(ActualRemoval(start, end, 'Removed', info));
        }
      }
      final info = _s(h['InfoRemoved']).isNotEmpty ? _s(h['InfoRemoved']) : _s(h['HourText']);
      if (info.isNotEmpty) removals.add(ActualRemoval(start, end, 'Removed', info));
      for (final a in _myAtoms(atoms, groups)) {
        final code = mapBakalariSubject(dict, _s(a['SubjectAbbrev']), _s(a['SubjectText']));
        lessons.add(ActualLesson(
          code: code ?? _s(a['SubjectAbbrev']).toUpperCase(),
          mapped: code != null,
          start: start,
          end: end,
          room: _s(a['Room']),
          teacher: stripTitles(_s(a['TeacherFullname'])),
          change: a['HasChanged'] == true ? 'Changed' : '',
          changeNote: _s(a['ChangeInfo']),
        ));
      }
    }
    // Akce (exkurze, výlet …): u dne v „Absences“, hodiny v tu dobu chybí.
    for (final ab in ((day['Absences'] as List?) ?? const []).whereType<Map>()) {
      if (ab['IsSupervision'] == true) continue;
      final s = _minutes(ab['Begin']), e = _minutes(ab['End']);
      if (s == null || e == null) continue;
      var name = _s(ab['Caption']);
      try {
        final t = jsonDecode(_s(ab['TooltipDetails']));
        if (t is Map && _s(t['removedinfo']).isNotEmpty) name = _s(t['removedinfo']);
      } catch (_) {}
      if (name.isEmpty) continue;
      removals.add(ActualRemoval(
          date.add(Duration(minutes: s)), date.add(Duration(minutes: e)), 'Removed', name));
    }
    if (!off) workDays++;
    out.add(ActualDay(
      date: date,
      type: off ? ActualDayType.holiday : ActualDayType.workDay,
      description: _s(day['DayOffName']),
      lessons: mergeConsecutiveLessons(lessons),
      removals: removals,
    ));
  }
  if (workDays > 0 && hoursSeen == 0) return const [];
  return out;
}

// ---------------------------------------------------------------------------
// Úkoly a testy uvedené v rozvrhu

/// Úkol nebo test, který učitel uvedl k hodině ve veřejném rozvrhu.
class TimetableTask {
  /// Stálé ID (den + předmět + druh, příp. ID úkolu z Bakalářů).
  final String id;
  final String code;
  final bool isTest;
  final DateTime start; // nástěnný čas
  final DateTime end;
  final String text;
  const TimetableTask({
    required this.id,
    required this.code,
    required this.isTest,
    required this.start,
    required this.end,
    required this.text,
  });

  DateTime get date => dateOnly(start);
  @override
  String toString() => '$id $text';
}

// `\b` v Dartu nezná diakritiku, proto vlastní hranice slova.
const _wb = r'(?<![\p{L}\p{N}])';
const _we = r'(?![\p{L}\p{N}])';

final _taskRe = RegExp(
    '$_wb(?:d\\.?\\s?ú\\.?|domácí(?:ho|m|mu)? úkol(?:u|y|em)?|úkol(?:u|y|em)?|odevzd(?:at|ání|ejte|áváme))$_we',
    caseSensitive: false,
    unicode: true);
final _testRe = RegExp(
    '$_wb(?:písemk[ayuo]u?|(?:písemná|kontrolní|čtvrtletní|pololetní|slohová) práce|prověrk[ayuo]u?|test(?:em)?|didaktický test)$_we',
    caseSensitive: false,
    unicode: true);

/// „Oprava písemky“, „příprava na test“, „kontrola DÚ“ – v té hodině se nic
/// nepíše ani neodevzdává.
final _aboutRe = RegExp(
    '$_wb(?:oprav[ay]|rozbor|(?:vy|z)?hodnocení|kontrola|příprava na|opakování (?:na|před)|po|před)'
    '\\s+(?:\\p{L}+\\s+)?\$',
    caseSensitive: false,
    unicode: true);

/// Druh podle textu poznámky / tématu: true = test, false = úkol, null = nic.
/// Přednost má slovo, které je v textu dřív („DÚ: příprava na test“ je úkol).
bool? taskKindOf(String text) {
  Match? first(RegExp re) =>
      re.allMatches(text).where((m) => !_aboutRe.hasMatch(text.substring(0, m.start))).firstOrNull;
  final task = first(_taskRe), test = first(_testRe);
  if (task == null && test == null) return null;
  if (task == null) return true;
  if (test == null) return false;
  return test.start < task.start;
}

/// Úkoly a testy z jednoho týdne veřejného rozvrhu.
///
/// Zdroje: seznam úkolů u hodiny (`Homeworks` – škola ho zatím veřejně
/// neplní), poznámka k hodině (`Notice`) a téma (`Theme`). Z poznámky a tématu
/// jen to, co výslovně mluví o úkolu nebo písemce.
List<TimetableTask> parsePublicTasks(Map<String, dynamic> data, Set<String> groups,
    SubjectDictionary dict, DateTime today) {
  final out = <String, TimetableTask>{};
  for (final day in ((data['Days'] as List?) ?? const []).cast<Map>()) {
    final date = _dateNear(_s(day['Date']), dateOnly(today));
    if (date == null || day['DayOff'] == true) continue;
    for (final h in ((day['Hours'] as List?) ?? const []).cast<Map>()) {
      final s = _minutes(h['Begin']), e = _minutes(h['End']);
      if (s == null || e == null) continue;
      for (final a in _myAtoms((h['Atoms'] as List?) ?? const [], groups)) {
        final code = _code(dict, a);
        // Dvouhodinovka má tentýž text u obou hodin → stejné ID, jeden zápis.
        void add(String id, bool isTest, String text) => out.putIfAbsent(
            id,
            () => TimetableTask(
                  id: id,
                  code: code,
                  isTest: isTest,
                  start: date.add(Duration(minutes: s)),
                  end: date.add(Duration(minutes: e)),
                  text: text,
                ));
        final prefix = '${isoDate(date)} $code';
        final homeworks = ((a['Homeworks'] as List?) ?? const []).whereType<Map>().toList();
        for (var i = 0; i < homeworks.length; i++) {
          final text = _s(homeworks[i]['Content']);
          if (text.isEmpty) continue;
          final id = _s(homeworks[i]['ID'] ?? homeworks[i]['Id']);
          add(id.isNotEmpty ? id : '$prefix úkol ${i + 1}', false, text);
        }
        for (final text in [_s(a['Notice']), _s(a['Theme'])]) {
          final isTest = taskKindOf(text);
          if (isTest == null || (!isTest && homeworks.isNotEmpty)) continue;
          add('$prefix ${isTest ? 'test' : 'úkol'}', isTest, text);
        }
      }
    }
  }
  return out.values.toList();
}
