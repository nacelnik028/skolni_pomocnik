/// Záložní parser na pravidlech (regex + slovník), když model selže.
library;

import 'models.dart';
import 'schedule.dart';
import 'subjects.dart';
import 'text_utils.dart';
import 'titles.dart';

class FallbackParser {
  final SubjectDictionary dict;
  final List<Teacher> teachers;
  FallbackParser(this.dict, {this.teachers = const []});

  Teacher? _teacherIn(String seg) {
    final words = tokenize(normalize(seg)).map((t) => t.text).toList();
    for (final t in teachers) {
      if (words.any(t.matchesWord)) return t;
    }
    return null;
  }

  static String _holidayKind(String w) {
    if (w.startsWith('vanoc') || w.startsWith('novem') || w.startsWith('novy')) {
      return 'vanocni';
    }
    if (w.startsWith('jarn')) return 'jarni';
    if (w.startsWith('pololet')) return 'pololetni';
    if (w.startsWith('velikonoc')) return 'velikonocni';
    if (w.startsWith('podzim')) return 'podzimni';
    if (w.startsWith('letn') || w.startsWith('hlavn')) return 'letni';
    return 'nejblizsi';
  }

  static const _holidayWord =
      r'(vanoc\w*|novem\s+roce|novym\s+rokem|novy\s+rok|jarn\w*|pololet\w*|velikonoc\w*|podzimn\w*|letn\w*|hlavn\w*|prazdnin\w*)';

  static const _numbers = {
    'jeden': 1, 'jednu': 1, 'jedna': 1, 'jedno': 1,
    'dva': 2, 'dve': 2, 'tri': 3, 'ctyri': 4, 'pet': 5, 'sest': 6,
    'sedm': 7, 'osm': 8, 'devet': 9, 'deset': 10, 'jedenact': 11,
    'dvanact': 12, 'trinact': 13, 'ctrnact': 14, 'patnact': 15,
    'dvacet': 20, 'tricet': 30,
  };

  static const _months = {
    'ledna': 1, 'unora': 2, 'brezna': 3, 'dubna': 4, 'kvetna': 5,
    'cervence': 7, 'cervna': 6, 'srpna': 8, 'zari': 9, 'rijna': 10,
    'listopadu': 11, 'prosince': 12,
  };

  /// Kořeny dnů v týdnu (bez „čtvrtletka“).
  static const _weekdayRe =
      r'(pondel|uter|stred|ctvrt(?!let)|pat(?:ek|ku|kem)\b|sobot|nedel)';

  static int _weekdayOf(String stem) {
    if (stem.startsWith('pondel')) return 1;
    if (stem.startsWith('uter')) return 2;
    if (stem.startsWith('stred')) return 3;
    if (stem.startsWith('ctvrt')) return 4;
    if (stem.startsWith('pat')) return 5;
    if (stem.startsWith('sobot')) return 6;
    return 7;
  }

  static const _num = r'(\d{1,3}|jeden|jednu|jedna|jedno|dva|dve|tri|ctyri|pet|sest|sedm|osm|devet|deset|jedenact|dvanact|trinact|ctrnact|patnact|dvacet|tricet)';

  int? _toInt(String? s) =>
      s == null ? null : int.tryParse(s) ?? _numbers[s];

  /// Rozebere větu na jednu nebo víc položek.
  List<ParsedItem> parse(String input) =>
      parseDetailed(input).map((r) => r.item).toList();

  /// Jako [parse], navíc u každé položky řekne, jestli typ určilo klíčové
  /// slovo (jinak je typ jen výchozí odhad).
  List<RuleItem> parseDetailed(String input) {
    final multi = parseMultiSubject(input);
    if (multi != null) return multi;
    final out = <RuleItem>[];
    for (final seg in _split(input)) {
      final it = _parseSegment(seg);
      // Segment bez předmětu i bez času je spíš pokračování předchozího.
      if (out.isNotEmpty &&
          it.subject == null &&
          it.when.kind == WhenKind.neurceno) {
        continue;
      }
      out.add(RuleItem(it, typeFromKeyword: typeKeyword(normalize(seg)) != null));
    }
    if (out.isEmpty) {
      out.add(RuleItem(_parseSegment(input),
          typeFromKeyword: typeKeyword(normalize(input)) != null));
    }
    return out;
  }

  static final _quoteRe = RegExp('["„“”«»]([^"„“”«»]*)["„“”«»]');

  /// Zpráva o víc předmětech → jedna položka na předmět.
  ///
  /// „14.12. píšeme z kybezu, hardwaru a OS, z kybezu na "služby, oprávnění",
  /// z hardwaru z "wifi, monitory" a z OS na "UEFI"“ → KYB, HW, OSY, každý
  /// se svým tématem a společným datem.
  ///
  /// Věta se rozdělí na úseky podle čárek a „a“ (mimo uvozovky). Téma
  /// i termín předmětu se berou z úseků, kde je předmět sám; čeho tam není,
  /// to se vezme z celé věty. Null = věta zmiňuje nejvýš jeden předmět.
  List<RuleItem>? parseMultiSubject(String input) {
    // Text v uvozovkách je téma: předměty v něm nehledat, nedělit ho.
    var masked = input;
    for (final m in _quoteRe.allMatches(input)) {
      masked = masked.replaceRange(m.start + 1, m.end - 1,
          ' ' * (m.end - m.start - 2));
    }
    final maskedNorm = normalize(masked);

    final clauses = <(int, int)>[];
    var start = 0;
    for (final m in RegExp(r'\s*[,;]\s*|\s+a\s+').allMatches(maskedNorm)) {
      clauses.add((start, m.start));
      start = m.end;
    }
    clauses.add((start, input.length));

    final order = <String>[];
    final clauseCodes = <List<String>>[];
    final hitWords = <String, Set<String>>{}; // předmět → slova, kterými padl
    for (final (s, e) in clauses) {
      final part = masked.substring(s, e);
      final partNorm = maskedNorm.substring(s, e);
      final hits = dict.findAll(part);
      final codes = hits.map((h) => h.subject.code).toSet().toList();
      clauseCodes.add(codes);
      for (final h in hits) {
        hitWords.putIfAbsent(h.subject.code, () => {})
            .add(partNorm.substring(h.start, h.end));
      }
      for (final c in codes) {
        if (!order.contains(c)) order.add(c);
      }
    }
    if (order.length < 2) return null;

    // Překlep v už zmíněném předmětu („z kybezu …, z kdybezu píšeme na …“):
    // slovo za předložkou se porovná se slovy, kterými předměty padly.
    for (var i = 0; i < clauses.length; i++) {
      if (clauseCodes[i].isNotEmpty) continue;
      final m = RegExp(r'^\s*(?:z|ze|do|na|u)\s+([a-z]{4,})')
          .firstMatch(maskedNorm.substring(clauses[i].$1, clauses[i].$2));
      if (m == null) continue;
      final word = m[1]!;
      final close = [
        for (final e in hitWords.entries)
          if (e.value.any((w) => _typoClose(word, w))) e.key,
      ];
      if (close.length == 1) clauseCodes[i] = close;
    }

    // Úsek bez předmětu (např. druhé téma za čárkou) patří k předchozímu.
    final owner = List<String?>.filled(clauses.length, null);
    String? last;
    for (var i = 0; i < clauses.length; i++) {
      final codes = clauseCodes[i];
      if (codes.length == 1) {
        last = codes.first;
        owner[i] = last;
      } else if (codes.isEmpty) {
        owner[i] = last;
      } else {
        last = null;
      }
    }

    final globalWhen = _parseWhen(maskedNorm) ?? WhenSpec.unknown;
    final globalType = typeKeyword(maskedNorm);
    final out = <RuleItem>[];
    for (final code in order) {
      final own = [
        for (var i = 0; i < clauses.length; i++)
          if (owner[i] == code) clauses[i],
      ];
      final ownText = own.map((c) => input.substring(c.$1, c.$2)).join(', ');
      final ownNorm = own.map((c) => maskedNorm.substring(c.$1, c.$2)).join(', ');

      // Téma: uvozovky, které začínají v úsecích předmětu.
      final topics = <String>[
        for (final m in _quoteRe.allMatches(input))
          if (own.any((c) => m.start >= c.$1 && m.start < c.$2) &&
              m[1]!.trim().isNotEmpty)
            m[1]!.trim(),
      ];
      var description = topics.join(', ');
      if (description.isEmpty && own.isNotEmpty) {
        description = _parseDescription(
            ownText, normalize(ownText), dict.findAll(ownText));
        if (description.isEmpty) {
          final m = RegExp(
                  r'\b(?:test\w*|pisemk\w*|pise\w*|pisu|zkous\w*|ukol\w*|du)\s+(?:(?:na|z|ze|o)\s+)?(.+)$')
              .firstMatch(ownNorm);
          final rest = m?[1]?.trim();
          if (rest != null &&
              rest.isNotEmpty &&
              dict.findCodes(rest).isEmpty &&
              _parseWhen(rest) == null) {
            final from = ownNorm.length - rest.length;
            description = ownText.substring(from).trim();
          }
        }
      }

      final when = (own.isEmpty ? null : _parseWhen(ownNorm)) ?? globalWhen;
      final ownType = own.isEmpty ? null : typeKeyword(ownNorm);
      final teacher = own.isEmpty ? null : _teacherIn(ownText);
      final item = ParsedItem(
        subject: code,
        teacher: teacher?.surname,
        type: ownType ?? globalType ?? ItemType.ukol,
        title: '',
        description: description,
        when: when,
        unclear: [if (when.kind == WhenKind.neurceno) 'kdy'],
      );
      out.add(RuleItem(item.copyWith(title: buildTitle(item, dict)),
          typeFromKeyword: (ownType ?? globalType) != null));
    }
    return out;
  }

  /// Překlep: slova se liší o pár vložených, chybějících nebo jiných hlásek
  /// (1 u krátkých slov, 2 od 7 znaků).
  static bool _typoClose(String a, String b) {
    if (a == b) return true;
    if (a.length < 4 || b.length < 4) return false;
    final limit = (a.length < b.length ? a.length : b.length) >= 7 ? 2 : 1;
    if ((a.length - b.length).abs() > limit) return false;
    var prev = List.generate(b.length + 1, (j) => j);
    for (var i = 1; i <= a.length; i++) {
      final cur = List.filled(b.length + 1, 0)..[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final c = a[i - 1] == b[j - 1] ? 0 : 1;
        final best = prev[j] + 1 < cur[j - 1] + 1 ? prev[j] + 1 : cur[j - 1] + 1;
        cur[j] = best < prev[j - 1] + c ? best : prev[j - 1] + c;
      }
      prev = cur;
    }
    return prev[b.length] <= limit;
  }

  /// Rozdělení „v pondělí test z KYB a ve středu odevzdat projekt do VWA“.
  List<String> _split(String input) {
    final norm = normalize(input);
    final cutRe = RegExp(
        r'\s*(?:;|,\s*a\s+|\s+a\s+(?=(?:taky\s+|take\s+|pak\s+)?(?:v|ve|na|do|od|zitra|pozitri|dnes|pristi|za|tento|tenhle|\d)))');
    final cuts = <int>[];
    final ends = <int>[];
    for (final m in cutRe.allMatches(norm)) {
      cuts.add(m.start);
      ends.add(m.end);
    }
    if (cuts.isEmpty) return [input];
    final parts = <String>[];
    var start = 0;
    for (var i = 0; i < cuts.length; i++) {
      parts.add(input.substring(start, cuts[i]));
      start = ends[i];
    }
    parts.add(input.substring(start));
    // Dělit má smysl jen tehdy, když každá část má vlastní předmět nebo čas.
    final meaningful = parts.where((p) =>
        dict.findCodes(p).isNotEmpty || _parseWhen(normalize(p)) != null);
    if (meaningful.length < 2) return [input];
    return parts.where((p) => p.trim().isNotEmpty).toList();
  }

  ParsedItem _parseSegment(String seg) {
    final norm = normalize(seg);
    final hits = dict.findAll(seg);
    final codes = hits.map((h) => h.subject.code).toSet();
    String? subject;
    final unclear = <String>[];
    if (codes.length == 1) {
      subject = codes.first;
    } else if (codes.isEmpty) {
      final byTopic = dict
          .findAll(seg, includeTopics: true)
          .map((h) => h.subject.code)
          .toSet();
      if (byTopic.length == 1) {
        subject = byTopic.first;
      } else if (_looksLikeSchoolWork(norm)) {
        unclear.add('predmet');
      }
    } else {
      // Víc předmětů v jednom segmentu: vezmi ten za předložkou z/ze/do/na.
      final prep = RegExp(r'\b(z|ze|do|na|z te|ze te)\s+([a-z0-9#]+)');
      for (final m in prep.allMatches(norm)) {
        final c = dict.findCodes(m.group(2)!);
        if (c.length == 1) {
          subject = c.first;
          break;
        }
      }
      subject ??= hits.first.subject.code;
    }

    final teacher = _teacherIn(seg);
    if (subject == null && teacher != null) unclear.remove('predmet');
    final type = _parseType(norm);
    final when = _parseWhen(norm) ?? WhenSpec.unknown;
    if (when.kind == WhenKind.neurceno) unclear.add('kdy');
    final description = _parseDescription(seg, norm, hits);
    final item = ParsedItem(
      subject: subject,
      teacher: teacher?.surname,
      type: type,
      title: '',
      description: description,
      when: when,
      unclear: unclear,
    );
    return item.copyWith(title: buildTitle(item, dict));
  }

  bool _looksLikeSchoolWork(String norm) => RegExp(
          r'\b(test|pisemk|pisu|piseme|zkouseni|ustni|proverk|diktat|ctvrtletk|slovick|referat|du\b|ukol)')
      .hasMatch(norm);

  ItemType _parseType(String n) => typeKeyword(n) ?? ItemType.ukol;

  /// Typ podle klíčového slova v (normalizovaném) textu; null = žádné.
  ItemType? typeKeyword(String n) {
    if (RegExp(r'\b(odevzd\w*|deadline|termin odevzdani|poslat ucitel\w*)')
        .hasMatch(n)) {
      return ItemType.odevzdat;
    }
    if (RegExp(
            r'\b(test\w*|pisemk\w*|pisu|piseme|pisou|ctvrtletk\w*|ctvrtletni prace|zkouseni|zkouset|ustni|proverk\w*|diktat\w*|opakovani na znamku|opravn\w*)')
        .hasMatch(n)) {
      return ItemType.test;
    }
    if (RegExp(
            r'\b(projekt\w*|referat\w*|prezentac\w*|seminark\w*|rocnikov\w* prac\w*)')
        .hasMatch(n)) {
      return ItemType.projekt;
    }
    if (RegExp(
            r'\b(du|ukol\w*|domaci|cviceni|pracovni list|vypracovat|naucit|precist|prinest|vzit si|dodelat|udelat|napsat|nakreslit)\b')
        .hasMatch(n)) {
      return ItemType.ukol;
    }
    if (RegExp(r'\b(exkurz\w*|foceni|platb\w*|zaplatit)').hasMatch(n)) {
      return ItemType.jine;
    }
    return null;
  }

  WhenSpec? _parseWhen(String n) {
    final time = _parseTime(n);
    WhenSpec? w;

    // ISO datum 2026-12-18
    var m = RegExp(r'\b(\d{4})-(\d{1,2})-(\d{1,2})\b').firstMatch(n);
    if (m != null) {
      w = WhenSpec(WhenKind.datum,
          year: int.parse(m[1]!), month: int.parse(m[2]!), day: int.parse(m[3]!));
    }
    // 18. 12. / 18.12.2026 / 5.1.27
    if (w == null) {
      m = RegExp(r'\b(\d{1,2})\.\s?(\d{1,2})\.(?:\s?(\d{4}|\d{2})\b)?')
          .firstMatch(n);
      if (m != null) {
        w = WhenSpec(WhenKind.datum,
            day: int.parse(m[1]!),
            month: int.parse(m[2]!),
            year: m[3] == null ? null : int.parse(m[3]!));
      }
    }
    // 18/12 nebo 18/12/2026
    if (w == null) {
      m = RegExp(r'\b(\d{1,2})/(\d{1,2})(?:/(\d{4}|\d{2}))?\b').firstMatch(n);
      if (m != null) {
        w = WhenSpec(WhenKind.datum,
            day: int.parse(m[1]!),
            month: int.parse(m[2]!),
            year: m[3] == null ? null : int.parse(m[3]!));
      }
    }
    // 18. prosince (2026)
    if (w == null) {
      final monthAlt = _months.keys.join('|');
      m = RegExp('\\b(\\d{1,2})\\.?\\s*($monthAlt)\\b(?:\\s+(\\d{4}))?')
          .firstMatch(n);
      if (m != null) {
        w = WhenSpec(WhenKind.datum,
            day: int.parse(m[1]!),
            month: _months[m[2]!],
            year: m[3] == null ? null : int.parse(m[3]!));
      }
    }

    w ??= _parseRelative(n);
    if (w == null) return null;
    return time == null ? w : w.copyWith(time: time);
  }

  WhenSpec? _parseRelative(String n) {
    // před prázdninami / po prázdninách
    var h = RegExp('\\bpred\\s+$_holidayWord').firstMatch(n);
    if (h != null) {
      return WhenSpec(WhenKind.predVolnem, holiday: _holidayKind(h[1]!));
    }
    h = RegExp('\\b(?:(prvni|druhou|druhy|treti)\\s+hodin\\w*\\s+)?(?:hned\\s+)?po\\s+$_holidayWord')
        .firstMatch(n);
    if (h != null) {
      final count = switch (h[1]) { 'druhou' || 'druhy' => 2, 'treti' => 3, _ => 1 };
      return WhenSpec(WhenKind.poVolnu,
          holiday: _holidayKind(h[2]!), count: count);
    }
    if (RegExp(r'\bprespristi\s+hodin').hasMatch(n)) {
      return const WhenSpec(WhenKind.zaHodin, count: 2);
    }
    var m = RegExp('\\bza\\s+$_num\\s+hodin').firstMatch(n);
    if (m != null) {
      return WhenSpec(WhenKind.zaHodin, count: _toInt(m[1]) ?? 1);
    }
    if (RegExp(r'\b(dalsi|pristi)\s+hodin|\bna\s+hodinu\b|\bna\s+priste\b')
        .hasMatch(n)) {
      return const WhenSpec(WhenKind.dalsiHodina);
    }
    if (RegExp(r'\b(dnes|dneska|dnesni)\b').hasMatch(n)) {
      return const WhenSpec(WhenKind.relativniDen, days: 0);
    }
    if (RegExp(r'\bpozitri\b').hasMatch(n)) {
      return const WhenSpec(WhenKind.relativniDen, days: 2);
    }
    if (RegExp(r'\bzitr\w*\b').hasMatch(n)) {
      return const WhenSpec(WhenKind.relativniDen, days: 1);
    }
    // dny v týdnu
    m = RegExp('\\b(?:(pristi|v|ve|na|do|od)\\s+)?$_weekdayRe\\w*(\\s+za\\s+tyden)?')
        .firstMatch(n);
    if (m != null) {
      final wd = _weekdayOf(m[2]!);
      final next = m[1] == 'pristi' || m[3] != null;
      return WhenSpec(WhenKind.denVTydnu, weekday: wd, weekOffset: next ? 1 : 0);
    }
    m = RegExp('\\bza\\s+$_num\\s+(dni|dny|den|dnu)\\b').firstMatch(n);
    if (m != null) return WhenSpec(WhenKind.zaDny, count: _toInt(m[1]) ?? 1);
    m = RegExp('\\bza\\s+$_num\\s+tyd\\w*').firstMatch(n);
    if (m != null) return WhenSpec(WhenKind.zaTydny, count: _toInt(m[1]) ?? 1);
    if (RegExp(r'\b(za\s+tyden|pristi\s+tyden|pristim\s+tydnu)\b').hasMatch(n)) {
      return const WhenSpec(WhenKind.zaTydny, count: 1);
    }
    if (RegExp(r'\b(tento|tenhle|tenhleten|tomto|tomhle)\s+tyd\w*').hasMatch(n)) {
      return const WhenSpec(WhenKind.tentoTyden);
    }
    return null;
  }

  /// „v 10:45“, „v 10.45“, „ve 3“ (odpoledne).
  String? _parseTime(String n) {
    var m = RegExp(r'\bv[e]?\s+(\d{1,2})[:.](\d{2})\b(?!\.)').firstMatch(n);
    if (m != null) {
      final h = int.parse(m[1]!), min = int.parse(m[2]!);
      if (h <= 23 && min <= 59) {
        return '${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}';
      }
    }
    m = RegExp(r'\bv[e]?\s+(\d{1,2})\s*(hod|h)?\b(?![.:/\d])').firstMatch(n);
    if (m != null) {
      var h = int.parse(m[1]!);
      if (h >= 1 && h <= 23) {
        if (h < 7) h += 12; // „ve 3“ = 15:00
        return '${h.toString().padLeft(2, '0')}:00';
      }
    }
    return null;
  }

  /// Téma: text za pomlčkou/dvojtečkou, „je to z …“, „na téma …“, „na …“.
  String _parseDescription(String seg, String norm, List<SubjectHit> hits) {
    String clean(String s) =>
        s.trim().replaceAll(RegExp(r'^[\s,–\-:]+|[\s,.!]+$'), '');

    final dash = RegExp(r'\s[–\-:]\s*(.+)$').firstMatch(seg);
    if (dash != null) return clean(dash[1]!);
    final patterns = [
      RegExp(r'\bje to z\s+(.+)$'),
      RegExp(r'\bna tema\s+(.+)$'),
      RegExp(r'\btema\s+(.+)$'),
      RegExp(r'\bz tematu\s+(.+)$'),
      RegExp(r'\bslovicka\s+(.+)$'),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(norm);
      if (m != null) {
        final start = p.pattern.contains('slovicka')
            ? m.start
            : m.end - m[1]!.length;
        return clean(seg.substring(start, m.end));
      }
    }
    // Předmět slovesa: „odevzdat projekt do VWA“ → „projekt“,
    // „přinést do PRA pracovní oblečení“ → „pracovní oblečení“.
    final verb = RegExp(
            r'\b(odevzdat|prinest|vzit si|dodelat|vypracovat|naucit se|precist|nakreslit|napsat|udelat)\s+(.+)$')
        .firstMatch(norm);
    if (verb != null) {
      final start = verb.end - verb[2]!.length;
      var rest = seg.substring(start);
      var restNorm = norm.substring(start);
      // Vyhodit zmínky předmětu/učitele i s předložkou a časové údaje.
      final cut = RegExp(
          r'(?:^|\s)(?:(?:do|z|ze|na|pro|u)\s+)?(?:\S+)(?=\s|$)');
      final keep = <String>[];
      for (final m in cut.allMatches(restNorm)) {
        final wordNorm = m[0]!.trim();
        final last = wordNorm.split(RegExp(r'\s+')).last;
        final isSubject = dict.findCodes(last).isNotEmpty ||
            teachers.any((t) => t.matchesWord(last));
        final isTime = _parseWhen(wordNorm) != null ||
            RegExp(r'^(zitra|dnes|pozitri|v|ve|na|do|a|pristi|hodinu)$').hasMatch(last);
        if (!isSubject && !isTime) {
          keep.add(rest.substring(m.start, m.end).trim());
        }
      }
      final d = clean(keep.join(' '));
      if (d.isNotEmpty) return d;
    }
    // Téma ze slovníku (např. DHCP, subnetting).
    final topic = dict
        .findAll(seg, includeTopics: true)
        .where((h) => h.byTopic)
        .firstOrNull;
    if (topic != null) return seg.substring(topic.start, topic.end);
    return '';
  }
}

/// Položka z pravidel + jestli typ určilo klíčové slovo.
class RuleItem {
  final ParsedItem item;
  final bool typeFromKeyword;
  const RuleItem(this.item, {required this.typeFromKeyword});
}
