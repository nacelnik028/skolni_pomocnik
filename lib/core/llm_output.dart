/// Převod (gramatikou omezeného) výstupu modelu na [ParsedItem].
library;

import 'dart:convert';

import 'fallback_parser.dart';
import 'models.dart';
import 'schedule.dart';
import 'subjects.dart';
import 'text_utils.dart';
import 'titles.dart';

class LlmOutputException implements Exception {
  final String message;
  LlmOutputException(this.message);
  @override
  String toString() => 'LlmOutputException: $message';
}

/// Najde v textu první vyvážený JSON objekt (pro případ textu okolo).
String? extractJsonObject(String raw) {
  final start = raw.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var inString = false;
  var escape = false;
  for (var i = start; i < raw.length; i++) {
    final c = raw[i];
    if (inString) {
      if (escape) {
        escape = false;
      } else if (c == '\\') {
        escape = true;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (c == '"') inString = true;
    if (c == '{') depth++;
    if (c == '}') {
      depth--;
      if (depth == 0) return raw.substring(start, i + 1);
    }
  }
  return null;
}

int? _int(dynamic v) {
  if (v is int) return v;
  if (v is double) return v.round();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

WhenSpec parseWhen(dynamic j) {
  if (j is! Map) return WhenSpec.unknown;
  final kind = WhenKind.fromJson(j['typ'] as String?);
  final time = j['cas'] is String ? j['cas'] as String : null;
  switch (kind) {
    case null:
    case WhenKind.neurceno:
      return WhenSpec(WhenKind.neurceno, time: time);
    case WhenKind.dalsiHodina:
    case WhenKind.tentoTyden:
      return WhenSpec(kind, time: time);
    case WhenKind.zaHodin:
    case WhenKind.zaDny:
    case WhenKind.zaTydny:
      final n = _int(j['pocet']);
      if (n == null || n < 0 || n > 400) return WhenSpec.unknown;
      return WhenSpec(kind, count: n, time: time);
    case WhenKind.relativniDen:
      final n = _int(j['dny']);
      if (n == null || n < 0 || n > 400) return WhenSpec.unknown;
      return WhenSpec(kind, days: n, time: time);
    case WhenKind.denVTydnu:
      final wd = weekdayFromName(j['den'] as String?);
      if (wd == null) return WhenSpec.unknown;
      final off = (_int(j['posun_tydnu']) ?? 0).clamp(0, 4);
      return WhenSpec(kind, weekday: wd, weekOffset: off, time: time);
    case WhenKind.datum:
      final d = _int(j['den']), m = _int(j['mesic']);
      if (d == null || m == null || d < 1 || d > 31 || m < 1 || m > 12) {
        return WhenSpec.unknown;
      }
      return WhenSpec(kind, day: d, month: m, year: _int(j['rok']), time: time);
    case WhenKind.poVolnu:
    case WhenKind.predVolnem:
      var v = j['volno'] is String ? j['volno'] as String : 'nejblizsi';
      if (!holidayKinds.contains(v)) v = 'nejblizsi';
      final n = (_int(j['pocet']) ?? 1).clamp(1, 50);
      return WhenSpec(kind,
          holiday: v, count: kind == WhenKind.poVolnu ? n : null, time: time);
  }
}

/// Rozparsuje odpověď modelu. Při nevalidním JSON vyhodí [LlmOutputException].
List<ParsedItem> parseLlmOutput(String raw, SubjectDictionary dict) {
  final jsonStr = extractJsonObject(raw);
  if (jsonStr == null) throw LlmOutputException('Ve výstupu není JSON.');
  final dynamic decoded;
  try {
    decoded = jsonDecode(jsonStr);
  } on FormatException catch (e) {
    throw LlmOutputException('Nevalidní JSON: ${e.message}');
  }
  if (decoded is! Map || decoded['polozky'] is! List) {
    throw LlmOutputException('Chybí pole "polozky".');
  }
  final list = decoded['polozky'] as List;
  if (list.isEmpty) throw LlmOutputException('Prázdné "polozky".');
  final out = <ParsedItem>[];
  for (final e in list) {
    if (e is! Map) continue;
    final unclear = <String>{
      ...((e['nejasnosti'] as List?) ?? const []).whereType<String>(),
    };
    var subject = e['predmet'] is String ? e['predmet'] as String : null;
    if (subject != null) {
      final s = dict.byCode(subject);
      if (s == null) {
        subject = null;
        unclear.add('predmet');
      } else {
        subject = s.code;
      }
    }
    final when = parseWhen(e['kdy']);
    if (when.kind == WhenKind.neurceno) unclear.add('kdy');
    final teacher = e['ucitel'] is String && (e['ucitel'] as String).trim().isNotEmpty
        ? (e['ucitel'] as String).trim()
        : null;
    final item = ParsedItem(
      subject: subject,
      teacher: teacher,
      type: itemTypeFromString(e['typ'] as String?),
      title: (e['nazev'] as String?)?.trim() ?? '',
      description: (e['popis'] as String?)?.trim() ?? '',
      when: when,
      unclear: unclear.toList(),
    );
    out.add(item.copyWith(title: buildTitle(item, dict)));
  }
  if (out.isEmpty) throw LlmOutputException('Žádná platná položka.');
  return out;
}

/// Výsledek kontroly předmětu po modelu.
class SubjectCheck {
  /// Návrh předmětu, když model vrátil null a slovník našel právě jeden.
  final String? suggestion;

  /// Model vrátil předmět, který v textu nic nepodporuje.
  final bool uncertain;
  const SubjectCheck({this.suggestion, this.uncertain = false});
}

SubjectCheck checkSubject(ParsedItem item, String text, SubjectDictionary dict) {
  if (item.subject == null) {
    final codes = dict.findCodes(text);
    if (codes.length == 1) return SubjectCheck(suggestion: codes.first);
    final byTopic = dict
        .findAll(text, includeTopics: true)
        .map((h) => h.subject.code)
        .toSet();
    if (byTopic.length == 1) return SubjectCheck(suggestion: byTopic.first);
    return const SubjectCheck();
  }
  final supported = dict.mentions(text, item.subject!) ||
      dict.mentions(item.description, item.subject!);
  return SubjectCheck(uncertain: !supported);
}

/// Srovná předmět a učitele z modelu s původní větou (malý model se plete):
/// - učitel, který ve větě není, se zahodí; chybí-li, doplní se z věty,
/// - předmět, který věta nepotvrzuje, nahradí předmět zmíněný ve větě,
///   jinak předmět učitele (učí-li jediný); u učitele s více předměty
///   se nepotvrzený předmět zahodí a rozhodne resolver podle rozvrhu.
///
/// Když se předmět změní, titulek od modelu (např. „Písemka z CJL“) se zahodí
/// a sestaví se znovu z opraveného předmětu.
ParsedItem reconcileModelItem(ParsedItem item, String text,
    SubjectDictionary dict, List<Teacher> teachers) {
  final r = _reconcile(item, text, dict, teachers);
  return r.subject == item.subject ? r : r.copyWith(title: '');
}

ParsedItem _reconcile(ParsedItem item, String text, SubjectDictionary dict,
    List<Teacher> teachers) {
  final words = tokenize(normalize(text)).map((t) => t.text).toList();
  final inText = teachers.where((t) => words.any(t.matchesWord)).toList();
  Teacher? teacher;
  if (item.teacher != null) {
    final n = normalize(item.teacher!);
    teacher = teachers.where((t) => normalize(t.surname) == n).firstOrNull;
  }
  var out = item;
  if (teacher != null && !inText.contains(teacher)) {
    teacher = null;
    out = out.copyWith(clearTeacher: true);
  }
  if (teacher == null && inText.length == 1) {
    teacher = inText.first;
    out = out.copyWith(teacher: teacher.surname);
  }

  final subj = out.subject;
  if (subj != null && dict.mentions(text, subj)) return out;

  final codes = dict.findCodes(text);
  if (codes.length == 1) return out.copyWith(subject: codes.first);
  if (teacher != null) {
    if (teacher.subjects.length == 1) {
      return out.copyWith(subject: teacher.subjects.first);
    }
    if (subj != null && !teacher.teaches(subj)) {
      return out.copyWith(clearSubject: true);
    }
  }
  return out;
}

/// Čas od modelu, který ve zprávě není, se zahodí. Model jinak občas opíše
/// aktuální čas ze zadání („Dnes je …, 18:04“) jako čas písemky.
ParsedItem dropUnmentionedTime(ParsedItem item, String text) {
  final t = item.when.time;
  if (t == null) return item;
  final parts = t.split(':');
  final h = int.tryParse(parts[0]);
  final m = parts.length > 1 ? int.tryParse(parts[1]) : null;
  if (h == null || m == null) {
    return item.copyWith(when: item.when.copyWith(clearTime: true));
  }
  final n = normalize(text);
  final hours = {h, if (h > 12) h - 12};
  final mentioned = hours.any((x) {
    final full = RegExp('(^|[^0-9])0?$x[:.]${m.toString().padLeft(2, '0')}(?![0-9])');
    final whole = m == 0 &&
        RegExp('\\bv[e]?\\s+0?$x(\\s*(h|hod\\w*))?(?![0-9.:/])').hasMatch(n);
    return full.hasMatch(n) || whole;
  });
  return mentioned
      ? item
      : item.copyWith(when: item.when.copyWith(clearTime: true));
}

/// Kontrola modelu pravidly. Malý model se u jednoznačných slov občas splete
/// („zítra DÚ“ → test na dnešek), pravidla jsou na ně spolehlivá:
/// - jednoznačný časový údaj z pravidel přebije termín modelu,
/// - typ určený klíčovým slovem („test“, „DÚ“, „odevzdat“) přebije typ modelu,
/// - prázdný popis se doplní z pravidel.
/// Jen když model i pravidla našly stejný počet položek (jinak model).
List<ParsedItem> mergeWithRules(List<ParsedItem> model, List<RuleItem> rules) {
  if (model.length != rules.length) return model;
  return [
    for (var i = 0; i < model.length; i++) _mergeOne(model[i], rules[i]),
  ];
}

ParsedItem _mergeOne(ParsedItem m, RuleItem r) {
  var out = m;
  if (r.item.when.kind != WhenKind.neurceno) {
    out = out.copyWith(
        when: r.item.when,
        unclear: out.unclear.where((u) => u != 'kdy').toList());
  }
  var retitle = false;
  if (r.typeFromKeyword && r.item.type != m.type) {
    out = out.copyWith(type: r.item.type);
    retitle = true;
  }
  if (out.description.trim().isEmpty && r.item.description.trim().isNotEmpty) {
    out = out.copyWith(description: r.item.description);
  }
  return retitle ? out.copyWith(title: '') : out;
}
