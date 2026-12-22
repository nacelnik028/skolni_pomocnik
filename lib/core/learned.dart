/// Slova, která se aplikace naučila: když u „test na sonety“ vybereš češtinu,
/// příště ji pozná sama.
library;

import 'subjects.dart';
import 'text_utils.dart';

const _maxLearned = 400;

/// Slova, která o předmětu nic neříkají.
const _generic = {
  'strana', 'strany', 'strane', 'stranu', 'lekce', 'lekci', 'kapitola',
  'kapitolu', 'kapitoly', 'otazky', 'otazka', 'otazku', 'priklad', 'priklady',
  'cviceni', 'cislo', 'unit', 'verze', 'opakovani', 'opakovaci', 'opravna',
  'opravny', 'opravne', 'shrnuti', 'uciva', 'ucivo', 'vsechno', 'cela',
  'cele', 'celou', 'knihu', 'kniha', 'sesit', 'sesitu', 'ucebnice',
  'ucebnici', 'papir', 'tabulka', 'tabulku', 'obrazek', 'poznamky', 'zapis',
  'zapisky', 'hlavne', 'taky', 'jeste', 'jejich', 'nebo', 'jako', 'podle',
  'mezi', 'druhou', 'prvni', 'druhy', 'treti', 'posledni', 'nova', 'nove',
  'novou', 'novy', 'dokoncit', 'udelat', 'projekt', 'prace', 'praci',
  'slovicka', 'text', 'texty', 'latka', 'tema', 'temata', 'kratky', 'velky',
  'psani', 'cteni', 'pripravit', 'prinest', 'znamku', 'znamky', 'zkouska',
};

/// Přidá k [known] slova z tématu [topic] jako patřící k předmětu [code].
/// Slovo, které slovník předmětů už zná, se neučí.
Map<String, String> learnTopics(
    Map<String, String> known, String topic, String code, SubjectDictionary dict) {
  final words = tokenize(normalize(topic))
      .map((t) => t.text)
      .where((w) =>
          w.length >= 4 &&
          !w.contains(RegExp('[0-9#]')) &&
          !_generic.contains(w) &&
          !dict.findAll(w, includeTopics: true).any((h) => h.subject.code == code))
      .take(4);
  final out = {...known};
  for (final w in words) {
    out.remove(w); // znovu na konec, ať se zapomínají nejstarší
    out[w] = code;
  }
  while (out.length > _maxLearned) {
    out.remove(out.keys.first);
  }
  return out;
}

/// Slovník předmětů doplněný o naučená slova (jako témata).
SubjectDictionary withLearned(SubjectDictionary dict, Map<String, String> learned) {
  if (learned.isEmpty) return dict;
  return SubjectDictionary([
    for (final s in dict.subjects)
      s.withTopics([
        for (final e in learned.entries)
          if (e.value == s.code) e.key,
      ]),
  ]);
}
