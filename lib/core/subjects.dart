import 'dart:convert';

import 'text_utils.dart';

class Subject {
  final String code;
  final String name;
  final String display;
  final String notionName;
  final List<String> aliases;
  final List<String> topics;

  /// Co se v předmětu probírá – nápověda pro lokální model.
  final String about;

  const Subject({
    required this.code,
    required this.name,
    required this.display,
    required this.notionName,
    required this.aliases,
    required this.topics,
    this.about = '',
  });

  factory Subject.fromJson(Map<String, dynamic> j) => Subject(
        code: j['kod'] as String,
        name: j['nazev'] as String,
        display: (j['zobrazeni'] as String?) ?? j['kod'] as String,
        notionName: (j['notion'] as String?) ?? j['kod'] as String,
        aliases: List<String>.from(j['aliasy'] as List? ?? const []),
        topics: List<String>.from(j['temata'] as List? ?? const []),
        about: (j['popis'] as String?) ?? '',
      );

  Subject withTopics(List<String> extra) => extra.isEmpty
      ? this
      : Subject(
          code: code,
          name: name,
          display: display,
          notionName: notionName,
          aliases: aliases,
          topics: [...topics, ...extra],
          about: about,
        );

  Map<String, dynamic> toJson() => {
        'kod': code,
        'nazev': name,
        'zobrazeni': display,
        'notion': notionName,
        if (about.isNotEmpty) 'popis': about,
        'aliasy': aliases,
        'temata': topics,
      };

  /// Je [word] (normalizované) i téma, ne jen název předmětu („SQL“, „Python“)?
  bool isTopicWord(String word) =>
      topics.any((t) => wordMatches(word, normalize(t)));

  /// Předložka „z“ / „ze“ podle výslovnosti zkratky.
  /// „ze“ před s, z, š, ž (ZDB = „zet-dé-bé“ → „ze ZDB“).
  String get fromPreposition {
    final first = normalize(display).isEmpty ? '' : normalize(display)[0];
    return const {'s', 'z'}.contains(first) ? 'ze' : 'z';
  }
}

/// Nalezený výskyt předmětu v textu.
class SubjectHit {
  final Subject subject;
  final int start;
  final int end;
  final bool byTopic;
  const SubjectHit(this.subject, this.start, this.end, {this.byTopic = false});
}

class SubjectDictionary {
  final List<Subject> subjects;
  late final Map<String, Subject> _byCode = {
    for (final s in subjects) s.code.toUpperCase(): s,
  };

  SubjectDictionary(this.subjects);

  factory SubjectDictionary.fromJsonString(String src) {
    final j = jsonDecode(src) as Map<String, dynamic>;
    return SubjectDictionary((j['predmety'] as List)
        .map((e) => Subject.fromJson(e as Map<String, dynamic>))
        .toList());
  }

  String toJsonString() => const JsonEncoder.withIndent('  ')
      .convert({'predmety': subjects.map((s) => s.toJson()).toList()});

  Subject? byCode(String? code) =>
      code == null ? null : _byCode[code.trim().toUpperCase()];

  Iterable<String> get codes => subjects.map((s) => s.code);

  /// Najde všechny výskyty předmětů (podle aliasů, příp. i témat).
  List<SubjectHit> findAll(String text, {bool includeTopics = false}) {
    final tokens = tokenize(normalize(text));
    final aliasHits = <SubjectHit>[];
    final topicHits = <SubjectHit>[];
    for (final s in subjects) {
      for (final alias in s.aliases) {
        aliasHits.addAll(_match(tokens, alias, s, false));
      }
      for (final t in s.topics) {
        topicHits.addAll(_match(tokens, t, s, true));
      }
    }
    // Víceslovné téma jiného předmětu přebije alias uvnitř něj
    // („grafické karty“ je HW, ne „grafika“ = PGR).
    bool insideOtherTopic(SubjectHit a) => topicHits.any((t) =>
        t.subject.code != a.subject.code &&
        t.end - t.start > a.end - a.start &&
        t.start <= a.start &&
        t.end >= a.end);
    final hits = [
      ...aliasHits.where((a) => !insideOtherTopic(a)),
      if (includeTopics) ...topicHits,
    ];
    hits.sort((a, b) => a.start.compareTo(b.start));
    return hits;
  }

  /// Množina kódů předmětů nalezených v textu podle aliasů.
  Set<String> findCodes(String text) =>
      findAll(text).map((h) => h.subject.code).toSet();

  /// Odpovídá předmět textu podle aliasů nebo témat?
  bool mentions(String text, String code) => findAll(text, includeTopics: true)
      .any((h) => h.subject.code == code.toUpperCase());

  List<SubjectHit> _match(
      List<Token> tokens, String phrase, Subject s, bool byTopic) {
    final words = tokenize(normalize(phrase)).map((t) => t.text).toList();
    if (words.isEmpty) return const [];
    final out = <SubjectHit>[];
    for (var i = 0; i + words.length <= tokens.length; i++) {
      var ok = true;
      for (var k = 0; k < words.length; k++) {
        if (!wordMatches(tokens[i + k].text, words[k],
            maxExtra: words[k].length <= 7 ? 2 : 4)) {
          ok = false;
          break;
        }
      }
      if (ok) {
        out.add(SubjectHit(s, tokens[i].start, tokens[i + words.length - 1].end,
            byTopic: byTopic));
      }
    }
    return out;
  }
}
