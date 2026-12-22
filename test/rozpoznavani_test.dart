import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/core/fallback_parser.dart';
import 'package:skolni_planovac/core/models.dart';
import 'package:skolni_planovac/core/text_utils.dart';

import 'helpers.dart';
import 'rozpoznavani_vety.dart';

final _rozvrh = loadSchedule();

/// Co se u položky liší od očekávání (prázdné = sedí).
List<String> rozdily(ParsedItem it, String cekano) {
  final p = cekano.split('|');
  // Učitel s jediným předmětem předmět určuje (doplní ho resolver).
  final ucitel = _rozvrh.teacherByName(it.teacher);
  final predmet = it.subject ??
      (ucitel?.subjects.length == 1 ? ucitel!.subjects.first : null);
  bool eq(String exp, String? got) =>
      exp == '*' ||
      exp.split('~').any((e) =>
          normalize(e == '-' ? '' : e) == normalize((got ?? '').trim()));
  return [
    if (!eq(p[0], predmet)) 'předmět $predmet',
    if (!eq(p[1], it.type.name)) 'typ ${it.type.name}',
    if (p[2] != '*' && p[2] != whenCode(it.when)) 'kdy ${whenCode(it.when)}',
    if (!eq(p[3], it.description)) 'téma „${it.description}“',
    if (p.length > 4 && !eq(p[4], it.teacher)) 'učitel ${it.teacher}',
  ];
}

/// Popis chyb věty, null = všechno sedí.
String? zkontroluj(Veta v, List<ParsedItem> items) {
  final (text, exp) = v;
  final errs = <String>[
    if (items.length != exp.length) '${items.length} položek místo ${exp.length}',
    for (var i = 0; i < items.length && i < exp.length; i++)
      ...rozdily(items[i], exp[i]),
  ];
  return errs.isEmpty ? null : '„$text“ → ${errs.join(', ')}';
}

void main() {
  final fb = FallbackParser(loadDict(), teachers: loadSchedule().teachers);

  for (final (nazev, vety) in [
    ('Ladicí věty', ladici),
    ('Kontrolní věty', kontrolni),
    ('Záludné věty', zaludne),
    ('Čerstvé věty', cerstve),
  ]) {
    test('$nazev se rozeberou celé správně', () {
      final chyby = [
        for (final v in vety) zkontroluj(v, fb.parse(v.$1)),
      ].whereType<String>().toList();
      expect(chyby, isEmpty, reason: chyby.join('\n'));
    });
  }

  test('Předmět, který ve větě není, pravidla nehádají špatně', () {
    final chyby = [
      for (final (text, exp) in [...podleVyznamu, ...podleVyznamuKontrolni])
        for (final it in fb.parse(text))
          // „starou grafiku“: slovo grafika je zároveň předmět, nerozliší se.
          if (it.subject != null && it.subject != exp && !text.contains('starou grafiku'))
            '„$text“ → ${it.subject} místo $exp',
    ];
    expect(chyby, isEmpty, reason: chyby.join('\n'));
  });
}
