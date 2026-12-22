/// Rozpoznávání podle pravidel: předmět, učitel, druh povinnosti, termín
/// a téma. Běží vždycky a hned; lokální model jen pomáhá tam, kde si
/// pravidla nejsou jistá.
///
/// Postup: opravit překlepy → najít ve větě kusy, kterým rozumíme (termín,
/// předmět, učitel, druh) → rozdělit větu na povinnosti → co zbyde, je téma.
library;

import 'models.dart';
import 'schedule.dart';
import 'subjects.dart';
import 'text_utils.dart';
import 'time_spans.dart';
import 'titles.dart';
import 'typos.dart';

/// Položka z pravidel + jak si jsou pravidla jistá.
class RuleItem {
  final ParsedItem item;

  /// Typ určilo klíčové slovo (jinak je to jen výchozí odhad).
  final bool typeFromKeyword;

  /// Předmět, termín i druh jsou ve větě napsané jednoznačně.
  final bool sure;
  const RuleItem(this.item, {required this.typeFromKeyword, this.sure = false});
}

typedef _Span = (int, int);

/// Slovo, které určuje druh povinnosti.
class _TypeHit {
  final int start;
  final int end;
  final ItemType type;

  /// Podstatné jméno („test“, „úkol“) – může začínat novou povinnost.
  final bool noun;

  /// Slovo je zároveň zadání („cvičení 5“), v tématu zůstane.
  final bool content;

  /// Jak povinnosti říkat v názvu („Písemka“), null = výchozí.
  final String? label;
  const _TypeHit(this.start, this.end, this.type,
      {this.noun = false, this.content = false, this.label});
}

class _SubjectAnchor {
  final Subject subject;
  final int start; // včetně předložky
  final int end;
  final bool strong; // „z matiky“, „do sítí“

  /// Slovo je zároveň obsah („SQL“, „Python“), ne název předmětu.
  final bool isTopic;
  const _SubjectAnchor(this.subject, this.start, this.end,
      {required this.strong, required this.isTopic});
}

/// Úsek věty s nejvýš jedním předmětem.
class _Unit {
  final int start;
  final int end;
  final _SubjectAnchor? anchor;
  final WhenSpec? when;
  final Teacher? teacher;
  final List<_TypeHit> types;
  const _Unit(this.start, this.end, this.anchor, this.when, this.teacher, this.types);
}

/// Rozdělaná povinnost.
class _Work {
  final List<_Span> ranges = [];
  final List<_Span> removed = [];
  final List<_TypeHit> types = [];
  Subject? subject;
  _SubjectAnchor? anchor;
  WhenSpec? when;
  Teacher? teacher;
}

/// Věta připravená k rozboru. [norm] je bez diakritiky a s opravenými
/// překlepy; [map] vede z pozic v něm do původního textu.
class _Text {
  final String input;
  final String norm;
  final List<int> map;
  const _Text(this.input, this.norm, this.map);

  String original(int start, int end) => input.substring(map[start], map[end]);
}

class FallbackParser {
  final SubjectDictionary dict;
  final List<Teacher> teachers;
  FallbackParser(this.dict, {this.teachers = const []});

  /// Rozebere větu na jednu nebo víc položek.
  List<ParsedItem> parse(String input) =>
      parseDetailed(input).map((r) => r.item).toList();

  /// Zpráva o víc předmětech → jedna položka na předmět, jinak null.
  List<RuleItem>? parseMultiSubject(String input) {
    final r = parseDetailed(input);
    final codes = r.map((e) => e.item.subject).whereType<String>().toSet();
    return codes.length < 2 ? null : r;
  }

  /// Jako [parse], navíc u každé položky řekne, jak jsou si pravidla jistá.
  List<RuleItem> parseDetailed(String input) {
    final t = _prepare(input);
    final works = _group(t, _units(t));
    _inherit(works);
    return [for (final w in works) _finish(t, w)];
  }

  // ---------------------------------------------------------------------------
  // Příprava textu
  // ---------------------------------------------------------------------------

  static final _quoteRe = RegExp('["„“”«»]([^"„“”«»]*)["„“”«»]');
  static const _masked = '\u0001'; // text v uvozovkách = téma, nerozebírat

  /// Jednoslovné aliasy předmětů (a příjmení) pro opravu překlepů.
  late final Map<String, String> _aliasTargets = {
    for (final s in dict.subjects)
      for (final a in s.aliases)
        if (normalize(a).length >= 5 && !normalize(a).contains(RegExp('[^a-z]')))
          normalize(a): s.code,
  };
  late final Map<String, String> _teacherTargets = {
    for (final t in teachers)
      for (final f in {t.surname, ...t.forms})
        if (normalize(f).length >= 6) normalize(f): t.name,
  };

  _Text _prepare(String input) {
    var norm = normalize(input);
    for (final m in _quoteRe.allMatches(norm)) {
      norm = norm.replaceRange(m.start, m.end, _masked * (m.end - m.start));
    }
    final tokens = tokenize(norm);
    final subjectKnown = dict.findCodes(norm).isNotEmpty;
    final known = {
      for (final h in dict.findAll(norm, includeTopics: true))
        for (final t in tokens)
          if (t.start >= h.start && t.end <= h.end) t.start,
    };

    final sb = StringBuffer();
    final map = <int>[];
    var pos = 0;
    void copy(int to) {
      for (; pos < to; pos++) {
        sb.write(norm[pos]);
        map.add(pos);
      }
    }

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      copy(tok.start);
      var fixed = tok.text;
      if (!known.contains(tok.start) &&
          !teachers.any((t) => t.matchesWord(tok.text)) &&
          !_isKeyword(tok.text)) {
        final before = i > 0 ? tokens[i - 1].text : '';
        final strong = _strongPreps.contains(before);
        final afterPrep = strong || _subjectPreps.contains(before);
        fixed = fixKeyword(tok.text) ??
            // Bez „z/ze/do“ může jít o téma („čistou mzdu“ ≠ Cisco), tak přísněji.
            (!subjectKnown || afterPrep
                ? fixName(tok.text, _aliasTargets, minLength: strong ? 5 : 6)
                : null) ??
            (i == 0 || _teacherPreps.contains(before)
                ? fixName(tok.text, _teacherTargets)
                : null) ??
            tok.text;
      }
      if (fixed == tok.text) {
        copy(tok.end);
      } else {
        for (var k = 0; k < fixed.length; k++) {
          sb.write(fixed[k]);
          map.add(tok.start + (k < tok.text.length ? k : tok.text.length - 1));
        }
        pos = tok.end;
      }
    }
    copy(norm.length);
    map.add(input.length);
    return _Text(input, sb.toString(), map);
  }

  static const _strongPreps = {'z', 'ze', 'do', 'pro'};
  static const _subjectPreps = {..._strongPreps, 'v', 've', 'na', 'u'};

  static const _teacherPreps = {'u', 'pro', 'od', 'k', 'ke', 's'};

  bool _isKeyword(String word) =>
      _typeHits(word).isNotEmpty || findTimes(word, stopWord: (_) => false).isNotEmpty;

  // ---------------------------------------------------------------------------
  // Druh povinnosti
  // ---------------------------------------------------------------------------

  static RegExp _w(String re) => RegExp('(?<![a-z0-9#])(?:$re)(?![a-z0-9#])');

  static final _typeRules = <(RegExp, ItemType, bool noun, bool content, String?)>[
    // Odevzdat
    (_w(r'(?:termin\s+)?odevzd\w*|deadline|poslat(?:\s+ucitel\w*)?|posilat|odeslat'),
        ItemType.odevzdat, false, false, null),
    // Test
    (_w(r'ctvrt+letk\w*|ctvrtletni(?:\s+(?:prac\w*|pisemk\w*))?|ctvrletk\w*'),
        ItemType.test, true, false, 'Čtvrtletka'),
    (_w(r'pololetk[auy]|pololetni\s+(?:prac\w*|pisemk\w*|test\w*)'),
        ItemType.test, true, false, 'Pololetní písemka'),
    (_w(r'slohovk\w*|slohov\w+\s+prac\w*'), ItemType.test, true, false, 'Slohovka'),
    (_w(r'(?:pisemn\w+\s+)?zkous(?:en|k)\w*|(?:ustni\s+)zkous(?:en|k)\w*|ustni'),
        ItemType.test, true, false, 'Zkoušení'),
    (_w(r'pisemk\w*|pisemn\w+\s+prac\w*|pisemne'), ItemType.test, true, false, 'Písemka'),
    (_w(r'proverk\w*'), ItemType.test, true, false, 'Prověrka'),
    (_w(r'diktat\w*'), ItemType.test, true, false, 'Diktát'),
    (_w(r'test(?:u|y|em|ik|iku|iky|ech|um)?|kviz\w*|opakovani\s+na\s+znamku'),
        ItemType.test, true, false, null),
    (_w(r'(?:bud\w+\s+)?(?:pis(?:u|em|eme|es|e|ou|ete)|(?:vy)?zkous(?:et|i|ej|eji|ime))'),
        ItemType.test, false, false, null),
    // Projekt
    (_w(r'referat\w*'), ItemType.projekt, true, false, 'Referát'),
    (_w(r'prezentac\w*|(?:od)?prezentovat'), ItemType.projekt, true, false, 'Prezentace'),
    (_w(r'seminark\w*|seminarn\w+\s+prac\w*|semestralk\w*'),
        ItemType.projekt, true, false, 'Seminárka'),
    (_w(r'rocnikov\w+\s+prac\w*'), ItemType.projekt, true, false, 'Ročníková práce'),
    (_w(r'projekt(?:u|y|em|ik|iku)?'), ItemType.projekt, true, false, null),
    // Úkol
    (_w(r'du|domac\w+\s+ukol\w*|ukol\w*|domaci'), ItemType.ukol, true, false, null),
    (_w(r'(?:na|do)?ucit(?:\s+se)?|nauc(?:te)?\s+se|(?:pre|do)cist|preci\w*|'
        r'prinest|prines(?:te)?|donest|dones(?:te)?|vzit(?:\s+(?:si|s\s+sebou))?|'
        r'(?:do|u|pre)delat|dokoncit|(?:do|u)delej(?:te)?|(?:na|do|o|vy|pre)psat|'
        r'(?:na|do)kreslit|vypracovat|vyplnit|pripravit(?:\s+(?:si|se))?|'
        r'(?:s|vy|do)pocitat|(?:z)?opakovat(?:\s+si)?|procvicit|prostudovat|'
        r'(?:na)?programovat|vytvorit|vytisknout|(?:s|do)tahnout'),
        ItemType.ukol, false, false, null),
    (_w(r'cviceni|cvic|cv|pracovni\s+list\w*|workbook|slovicka?'),
        ItemType.ukol, false, true, null),
    // Jiné
    (_w(r'exkurz\w*|foceni|platb\w*|zaplatit|vylet\w*|besed\w*|divadl\w*|'
        r'tridni\w*\s+schuzk\w*'),
        ItemType.jine, false, true, null),
  ];

  static final _bareWrite = _w(r'(?:bud\w+\s+)?psat');

  static List<_TypeHit> _typeHits(String n) {
    final out = <_TypeHit>[];
    for (final (re, type, noun, content, label) in _typeRules) {
      for (final m in re.allMatches(n)) {
        if (out.any((h) => m.start < h.end && m.end > h.start)) continue;
        out.add(_TypeHit(m.start, m.end, type,
            noun: noun, content: content, label: label));
      }
    }
    // „budem psát z hardwaru“ = test; „psát test“ určí už slovo test.
    for (final m in _bareWrite.allMatches(n)) {
      if (out.any((h) => m.start < h.end && m.end > h.start)) continue;
      out.add(_TypeHit(m.start, m.end, ItemType.test));
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// Rozhodující slovo: odevzdání, pak test, projekt, úkol, jiné. Stojí-li
  /// vedle sebe „úkol“ a „test“, platí to první („úkol: naučit se na test“).
  static _TypeHit? _mainType(List<_TypeHit> hits) {
    if (hits.isEmpty) return null;
    const order = [
      ItemType.odevzdat, ItemType.test, ItemType.projekt, ItemType.ukol, ItemType.jine,
    ];
    for (final type in order) {
      var of = hits.where((h) => h.type == type).toList();
      if (of.isEmpty) continue;
      final nouns = of.where((h) => h.noun).toList();
      if (nouns.isNotEmpty) of = nouns;
      if (type == ItemType.test) {
        final task = hits.where((h) => h.type == ItemType.ukol && h.noun).firstOrNull;
        if (task != null && task.start < of.first.start) return task;
      }
      return of.firstWhere((h) => h.label != null, orElse: () => of.first);
    }
    return null;
  }

  /// Typ podle klíčového slova v (normalizovaném) textu; null = žádné.
  ItemType? typeKeyword(String n) => _mainType(_typeHits(n))?.type;

  // ---------------------------------------------------------------------------
  // Úseky věty
  // ---------------------------------------------------------------------------

  static final _separator = RegExp(
      r'\s*[;\n\r]+\s*|\s*,(?!\d)\s*|(?<=[a-z]{4})[.!?]+\s+(?!\d)|\s+(?:a|i|plus|\+|&|potom|pak)\s+');

  Teacher? _teacherAt(Token t) =>
      teachers.where((x) => x.matchesWord(t.text)).firstOrNull;

  List<_Unit> _units(_Text t) {
    final n = t.norm;
    final tokens = tokenize(n);
    final types = _typeHits(n);
    final allHits = dict.findAll(n);
    bool stopWord(int pos) {
      final tok = tokens.where((x) => x.start == pos).firstOrNull;
      if (tok == null) return false;
      return _subjectPreps.contains(tok.text) ||
          const {'a', 'bude', 'je', 'mame', 'mam', 'k', 'od'}.contains(tok.text) ||
          types.any((h) =>
              h.start == pos && (!h.content || h.type != ItemType.ukol)) ||
          allHits.any((h) => h.start == pos) ||
          _teacherAt(tok) != null;
    }

    final times = findTimes(n, stopWord: stopWord).toList();
    // „na další matiku“, „příští matiku píšeme“ = další hodina předmětu.
    for (final h in allHits) {
      final m = RegExp(r'(?<![a-z0-9])(?:na\s+)?(?:dalsi|pristi|nejblizsi)\s+$')
          .firstMatch(n.substring(0, h.start));
      if (m != null && times.every((x) => x.end <= m.start || x.start >= m.end)) {
        times.add(TimeSpan(m.start, m.end, spec: const WhenSpec(WhenKind.dalsiHodina)));
      }
    }
    times.sort((a, b) => a.start.compareTo(b.start));
    _times = times;

    // Úseky podle čárek a spojek (mimo časové údaje).
    final clauses = <_Span>[];
    var start = 0;
    for (final m in _separator.allMatches(n)) {
      if (times.any((x) => m.start < x.end && m.end > x.start)) continue;
      if (types.any((x) => m.start < x.end && m.end > x.start)) continue;
      clauses.add((start, m.start));
      start = m.end;
    }
    clauses.add((start, n.length));

    final units = <_Unit>[];
    for (final (s, e) in clauses) {
      if (n.substring(s, e).trim().isEmpty) continue;
      final anchors = _anchors(n, tokens, allHits, times, types, s, e);
      final cuts = <int>[s];
      for (var i = 1; i < anchors.length; i++) {
        // Kde začíná další povinnost: „zítra test z MAT | v pátek úkol z ČJL“.
        final prev = anchors[i - 1];
        final cur = anchors[i];
        final between = times.where((x) => x.start >= prev.end && x.end <= cur.start);
        final timeFirst =
            times.any((x) => x.spec != null && x.start >= cuts.last && x.end <= prev.start);
        final typeBetween = types.where((x) =>
            x.noun && x.start >= prev.end && x.end <= cur.start).firstOrNull;
        final typeFirst = types.any((x) => x.start >= cuts.last && x.end <= prev.start);
        var cut = cur.start;
        if (typeBetween != null && typeFirst) cut = typeBetween.start;
        if (between.isNotEmpty && timeFirst && between.first.start < cut) {
          cut = between.first.start;
        }
        cuts.add(cut);
      }
      cuts.add(e);
      for (var i = 0; i + 1 < cuts.length; i++) {
        final (a, b) = (cuts[i], cuts[i + 1]);
        final inside = times.where((x) => x.start >= a && x.end <= b);
        final teacher = tokens
            .where((x) => x.start >= a && x.end <= b)
            .map(_teacherAt)
            .whereType<Teacher>()
            .firstOrNull;
        units.add(_Unit(
            a,
            b,
            i < anchors.length ? anchors[i] : null,
            combineTimes(inside).$1,
            teacher,
            types.where((x) => x.start >= a && x.end <= b).toList()));
      }
    }
    return units;
  }

  List<TimeSpan> _times = const [];

  /// Předměty zmíněné v úseku. „test z PRG na databáze“ → jen PRG: co stojí
  /// za předmětem bez předložky „z/do“, je téma.
  List<_SubjectAnchor> _anchors(String n, List<Token> tokens, List<SubjectHit> hits,
      List<TimeSpan> times, List<_TypeHit> types, int s, int e) {
    final all = <_SubjectAnchor>[];
    for (final h in hits) {
      if (h.start < s || h.end > e) continue;
      if (times.any((x) => h.start < x.end && h.end > x.start)) continue;
      // Slovo za číslem strany a „programovat“ apod. řeší druh povinnosti.
      if (types.any((x) => h.start < x.end && h.end > x.start)) continue;
      final prev = tokens.where((x) => x.end <= h.start && x.start >= s).lastOrNull;
      final gap = prev == null ? '' : n.substring(prev.end, h.start);
      final prep = prev != null && gap.trim().isEmpty && _subjectPreps.contains(prev.text);
      final word = n.substring(h.start, h.end);
      all.add(_SubjectAnchor(h.subject, prep ? prev.start : h.start, h.end,
          strong: prep && _strongPreps.contains(prev.text),
          isTopic: h.subject.isTopicWord(word)));
    }
    if (all.isEmpty) return all;
    // Stejné místo může sedět na víc aliasů – nechat nejdelší.
    all.sort((a, b) => a.start != b.start
        ? a.start.compareTo(b.start)
        : b.end.compareTo(a.end));
    final clean = <_SubjectAnchor>[];
    for (final a in all) {
      if (clean.isEmpty || a.start >= clean.last.end) clean.add(a);
    }

    final strong = clean.where((a) => a.strong).toList();
    final out = <_SubjectAnchor>[];
    void addNew(_SubjectAnchor a) {
      if (out.every((x) => x.subject.code != a.subject.code)) out.add(a);
    }

    if (strong.isNotEmpty) {
      addNew(strong.firstWhere((a) => !a.isTopic, orElse: () => strong.first));
      for (final a in strong) {
        if (a.start > out.first.start && !a.isTopic) addNew(a);
      }
    } else {
      final first = clean.firstWhere((a) => !a.isTopic, orElse: () => clean.first);
      out.add(first);
      var end = first.end;
      for (final a in clean) {
        if (a.start < end) continue;
        final gapText = n.substring(end, a.start);
        final gapType = types.any((x) => x.start >= end && x.end <= a.start);
        // „hw kyb“ vedle sebe, nebo „matika test čeština úkol“.
        if (!a.isTopic && (gapText.trim().isEmpty || gapType)) {
          addNew(a);
          end = a.end;
        }
      }
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Povinnosti
  // ---------------------------------------------------------------------------

  static bool _sameWhen(WhenSpec? a, WhenSpec? b) =>
      a == null || b == null || a.toString() == b.toString();

  List<_Work> _group(_Text t, List<_Unit> units) {
    final works = <_Work>[];
    _Work? cur;

    void add(_Work w, _Unit u) {
      w.ranges.add((u.start, u.end));
      w.types.addAll(u.types);
      w.when ??= u.when;
      w.teacher ??= u.teacher;
      if (u.anchor != null) {
        w.subject ??= u.anchor!.subject;
        w.anchor ??= u.anchor;
        w.removed.add((u.anchor!.start, u.anchor!.end));
      }
    }

    _Work open(_Unit u) {
      final w = _Work();
      works.add(w);
      add(w, u);
      return w;
    }

    for (final u in units) {
      final type = _mainType(u.types)?.type;
      final a = u.anchor;
      if (cur == null) {
        cur = open(u);
        continue;
      }
      final curType = _mainType(cur.types)?.type;
      final typeClash = type != null && curType != null && type != curType;
      if (a != null) {
        final c = cur;
        // Výčet v tématu: „test z PRG na pole, databáze a cykly“.
        if (c.subject != null &&
            c.subject!.code != a.subject.code &&
            !a.strong &&
            u.when == null &&
            type == null &&
            (a.isTopic || _topicAfterSubject(t, c).isNotEmpty)) {
          c.ranges.add((u.start, u.end));
          continue;
        }
        // Úvod bez předmětu („zítra, test z matiky“).
        if (c.subject == null &&
            (c.when == null || u.when == null) &&
            !typeClash &&
            (type == null || curType == null || _topic(t, c).isEmpty) &&
            (type == null || _topic(t, c).isEmpty)) {
          add(c, u);
          continue;
        }
        final same = works
            .where((w) =>
                w.subject?.code == a.subject.code && _sameWhen(w.when, u.when))
            .lastOrNull;
        final sameType = same == null ? null : _mainType(same.types)?.type;
        if (same != null && (type == null || sameType == null || type == sameType)) {
          add(same, u);
          cur = same;
          continue;
        }
        cur = open(u);
        continue;
      }

      // Úsek bez předmětu.
      final newDay = u.when != null && !_sameWhen(cur.when, u.when);
      final noun = u.types.any((h) => h.noun);
      final otherTeacher = u.teacher != null &&
          cur.teacher != null &&
          u.teacher!.name != cur.teacher!.name;
      final testVsTask = typeClash &&
          noun &&
          {type, curType}.containsAll(const {ItemType.test, ItemType.ukol});
      if (newDay || otherTeacher || testVsTask) {
        final probe = _Work();
        add(probe, u);
        final topic = _topic(t, probe);
        if (type != null || topic.isNotEmpty || otherTeacher) {
          final previous = cur.subject;
          cur = open(u);
          // „v pondělí test z matiky a ve středu zkoušení“ = pořád matika.
          if (!otherTeacher &&
              u.teacher == null &&
              noun &&
              (testVsTask || topic.isEmpty)) {
            cur.subject = previous;
          }
          continue;
        }
      }
      add(cur, u);
    }
    return works;
  }

  /// Co u povinnosti chybí, vezme se od předchozí, jinak od další:
  /// „test z matiky a z češtiny v pátek“, „v pondělí test z HW a KYB“.
  static void _inherit(List<_Work> works) {
    for (var i = 0; i < works.length; i++) {
      final w = works[i];
      if (w.when == null) {
        w.when = i > 0 ? works[i - 1].when : null;
        w.when ??= works.skip(i + 1).map((x) => x.when).whereType<WhenSpec>().firstOrNull;
      }
      if (_mainType(w.types) == null && w.subject != null) {
        final from = [
          if (i > 0) works[i - 1],
          ...works.skip(i + 1),
        ].map((x) => _mainType(x.types)).whereType<_TypeHit>().firstOrNull;
        if (from != null) {
          w.types.add(_TypeHit(-1, -1, from.type, noun: from.noun, label: from.label));
        }
      }
    }
  }

  RuleItem _finish(_Text t, _Work w) {
    final unclear = <String>[];
    final main = _mainType(w.types);
    final type = main?.type ?? ItemType.ukol;
    var subject = w.subject?.code;
    final teacher = w.teacher;
    if (subject == null && main != null && type != ItemType.jine) {
      // Předmět podle tématu („test na subnetting“), u učitele jen z jeho.
      final byTopic = {
        for (final (s, e) in w.ranges)
          for (final h in dict.findAll(t.norm.substring(s, e), includeTopics: true))
            if (h.byTopic &&
                (teacher == null || teacher.teaches(h.subject.code)) &&
                _free(w, s + h.start, s + h.end))
              h.subject.code,
      };
      if (byTopic.length == 1) {
        subject = byTopic.first;
      } else if (teacher == null && _isSchool(main)) {
        unclear.add('predmet');
      }
    }
    final when = w.when ?? WhenSpec.unknown;
    if (when.kind == WhenKind.neurceno) unclear.add('kdy');

    var topic = _topic(t, w, subject: subject);
    // „písemka ze SQL“: SQL je víc než jen název předmětu.
    final a = w.anchor;
    if (topic.isEmpty && a != null && a.isTopic) {
      topic = t.original(a.start, a.end).replaceFirst(
          RegExp(r'^(?:z|ze|do|na|v|ve|pro|u)\s+', caseSensitive: false), '');
    }
    final item = ParsedItem(
      subject: subject,
      teacher: teacher?.surname,
      type: type,
      title: '',
      noun: main?.label,
      description: topic,
      when: when,
      unclear: unclear,
    );
    final known = w.subject != null || (teacher != null && teacher.subjects.length == 1);
    return RuleItem(
      item.copyWith(title: buildTitle(item, dict)),
      typeFromKeyword: main != null,
      sure: known && main != null && when.kind != WhenKind.neurceno,
    );
  }

  static bool _isSchool(_TypeHit h) =>
      h.type != ItemType.jine && (h.type != ItemType.ukol || h.noun);

  bool _free(_Work w, int s, int e) =>
      _times.every((x) => e <= x.start || s >= x.end);

  // ---------------------------------------------------------------------------
  // Téma = co zbylo
  // ---------------------------------------------------------------------------

  /// Vycpávky, které na kraji zbytku nic neznamenají.
  static const _filler = {
    'a', 'i', 'ale', 'tak', 'takze', 'taky', 'take', 'pak', 'potom', 'jeste',
    'uz', 'hele', 'hej', 'ahoj', 'prej', 'pry', 'ze', 'prosim', 'mam', 'mame',
    'mas', 'musim', 'musime', 'mel', 'budu', 'budem', 'budeme', 'bude',
    'budou', 'bych', 'je', 'jsou', 'to', 'tam', 'tu', 'nas', 'nam', 'mi',
    'me', 'si', 'se', 'rikal', 'rikala', 'rekl', 'rekla', 'pripomen',
    'pripomenout', 'nezapomen', 'nezapomenout', 'nezapomenu', 'chce',
    'chteji', 'dostali', 'dostal', 'zadal', 'zadala', 'dal', 'dala', 'psat',
    'vecer', 'rano', 'odpoledne', 'dopoledne', 'nejpozdeji', 'asi', 'mozna',
    'snad', 'nejaky', 'nejaka', 'nejakou', 'nejake', 'velky', 'velka',
    'velkou', 'maly', 'mala', 'malou', 'pan', 'pani', 'ucitel', 'ucitelka',
    'predmet', 'predmetu', 'hodina', 'hodinu', 'hodine', 'dulezite', 'pozor',
    'na', 'z', 'o', 'u', 'k', 'ke', 'od', 'v', 've', 'do', 'za', 'pro', 's',
  };
  static const _leadFiller = {
    'tema', 'tematu', 'temata', 'latka', 'latku', 'ohledne',
  };

  static final _edge = RegExp(r'^[\s,.;:!?–\-+&]+|[\s,;:!?–\-+&]+$|(?<!\.)\.$');

  /// Téma napsané až za předmětem („test z PRG na pole, databáze“).
  String _topicAfterSubject(_Text t, _Work w) {
    final from = w.anchor?.end ?? 0;
    final rest = _Work()
      ..subject = w.subject
      ..teacher = w.teacher
      ..types.addAll(w.types)
      ..removed.addAll(w.removed);
    for (final (s, e) in w.ranges) {
      if (e > from) rest.ranges.add((s > from ? s : from, e));
    }
    return _topic(t, rest);
  }

  String _topic(_Text t, _Work w, {String? subject}) {
    final n = t.norm;
    final hasSchool = w.subject != null || w.teacher != null || subject != null;
    final main = _mainType(w.types);
    final removed = <_Span>[
      ...w.removed,
      for (final x in _times) (x.start, x.end),
      for (final h in w.types)
        if (h.start >= 0 &&
            !h.content &&
            (h.type == main?.type || h.type == ItemType.ukol || h.type == ItemType.test) &&
            (h.noun || hasSchool || h.type == ItemType.test))
          (h.start, h.end),
      if (w.teacher != null) ..._teacherSpans(n, w.teacher!),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

    // Sousední úseky spojit i s oddělovačem („malware, phishing a hesla“).
    final ranges = [...w.ranges]..sort((a, b) => a.$1.compareTo(b.$1));
    final joined = <_Span>[];
    for (final r in ranges) {
      if (joined.isNotEmpty &&
          !n.substring(joined.last.$2, r.$1).contains(RegExp(r'[\n\r]')) &&
          RegExp(r'^[^a-z0-9]*(?:\b(?:a|i|plus|potom|pak)\b)?[^a-z0-9]*$')
              .hasMatch(n.substring(joined.last.$2, r.$1))) {
        joined[joined.length - 1] = (joined.last.$1, r.$2);
      } else {
        joined.add(r);
      }
    }

    final quotes = <String>[];
    final pieces = <String>[];
    for (final (s, e) in joined) {
      for (final m in RegExp('$_masked+').allMatches(n.substring(s, e))) {
        final q = t.original(s + m.start, s + m.end);
        final inner = q.substring(1, q.length - 1).trim();
        if (inner.isNotEmpty) quotes.add(inner);
      }
      var from = s;
      void piece(int to) {
        if (to > from) {
          final p = _trimPiece(t, from, to, keepDo: !hasSchool);
          if (p.isNotEmpty) pieces.add(p);
        }
      }

      for (final (a, b) in removed) {
        if (b <= from || a >= e) continue;
        piece(a);
        from = b;
      }
      piece(e);
    }
    return (quotes.isNotEmpty ? quotes : pieces).join(', ');
  }

  List<_Span> _teacherSpans(String n, Teacher teacher) {
    final tokens = tokenize(n);
    final out = <_Span>[];
    for (var i = 0; i < tokens.length; i++) {
      if (!teacher.matchesWord(tokens[i].text)) continue;
      final prep = i > 0 && _teacherPreps.contains(tokens[i - 1].text);
      out.add((prep ? tokens[i - 1].start : tokens[i].start, tokens[i].end));
    }
    return out;
  }

  /// Ořízne z kusu věty okrajové vycpávky a vrátí ho tak, jak je napsaný.
  String _trimPiece(_Text t, int start, int end, {required bool keepDo}) {
    final n = t.norm;
    var s = start, e = end;
    while (s < e) {
      final part = n.substring(s, e);
      final edge = _edge.allMatches(part).toList();
      if (edge.isNotEmpty) {
        final m = edge.first;
        // Tečka u zkratky („s.“, „str.“) a výpustka patří k tématu.
        if (m.start == 0) {
          s += m.end;
        } else {
          e = s + m.start;
        }
        continue;
      }
      final tokens = tokenize(part);
      if (tokens.isEmpty) break;
      final first = tokens.first, last = tokens.last;
      final dotted = first.end < part.length && part[first.end] == '.';
      if (first.start == 0 &&
          !dotted &&
          (_filler.contains(first.text) || _leadFiller.contains(first.text)) &&
          !(keepDo && first.text == 'do')) {
        s += first.end;
        continue;
      }
      if (last.end == part.length && _filler.contains(last.text)) {
        e = s + last.start;
        continue;
      }
      break;
    }
    if (s >= e || !RegExp('[a-z0-9$_masked]').hasMatch(n.substring(s, e))) return '';
    var out = t.original(s, e).trim().replaceAll(RegExp(r'\s+'), ' ');
    if (out.startsWith('(') && out.indexOf(')') == out.length - 1) {
      out = out.substring(1, out.length - 1).trim();
    }
    // Osamocené číslo („2 testy“) nic neříká.
    return RegExp(r'^\d+$').hasMatch(out) ? '' : out;
  }
}
