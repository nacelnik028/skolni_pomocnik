import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/llm/grammar.dart';
import 'package:skolni_planovac/llm/prompt.dart';

import 'helpers.dart';

void main() {
  final dict = loadDict();
  final schedule = loadSchedule();

  test('systémový prompt obsahuje předměty, učitele a nové typy KDY', () {
    final p = buildSystemPrompt(dict, schedule);
    for (final code in dict.codes) {
      expect(p, contains('$code '));
    }
    expect(p, contains('Čamek: VWA, PRG, PGR'));
    expect(p, contains('Čulík, Holík, Solovský: PRA'));
    expect(p, contains('Hruška: HW, KYB'));
    expect(p, contains('"typ":"po_volnu"'));
    expect(p, contains('"typ":"pred_volnem"'));
    // Všechny příklady mají "ucitel" hned za "predmet".
    final examples = RegExp(r'\{"predmet":[^,]+,"(\w+)"').allMatches(p);
    expect(examples.length, greaterThanOrEqualTo(22));
    expect(examples.every((m) => m[1] == 'ucitel'), isTrue);
    // Datum v systémovém promptu není (kvůli KV cache).
    expect(p, isNot(contains('Dnes je')));
  });

  test('uživatelská zpráva a ChatML', () {
    final u = buildUserMessage('zítra test z mat', wall(2026, 12, 10, 14, 5));
    expect(u, 'Dnes je čtvrtek 10. 12. 2026, 14:05.\nVstup: zítra test z mat');
    final c = buildChatPrompt('S', u);
    expect(c, startsWith('<|im_start|>system\nS<|im_end|>\n<|im_start|>user\n'));
    expect(c, endsWith('<|im_start|>assistant\n'));
  });

  test('gramatika: všechna pravidla definovaná, kódy a učitelé', () {
    final g = buildGrammar(dict, schedule);
    final defined = RegExp(r'^([a-z]+) ::=', multiLine: true)
        .allMatches(g)
        .map((m) => m[1]!)
        .toSet();
    // Každý použitý neterminál musí být definovaný.
    final body = g.replaceAll(RegExp(r'"(?:[^"\\]|\\.)*"'), '')
        .replaceAll(RegExp(r'\[(?:[^\]\\]|\\.)*\]'), '');
    final used = RegExp(r'\b([a-z]+)\b').allMatches(body).map((m) => m[1]!)
        .where((w) => w != 'null')
        .toSet();
    expect(defined.containsAll(used), isTrue,
        reason: 'nedefinované: ${used.difference(defined)}');
    expect(g, contains(r'"\"ZDB\""'));
    expect(g, contains(r'"\"Roller\""'));
    expect(g, contains(r'"\"nejblizsi\""'));
    expect(g, contains(r'"\"po_volnu\""'));
  });
}
