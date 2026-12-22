import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/app/parse_service.dart';
import 'package:skolni_planovac/core/draft.dart';
import 'package:skolni_planovac/core/fallback_parser.dart';
import 'package:skolni_planovac/core/learned.dart';
import 'package:skolni_planovac/core/models.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/core/typos.dart';
import 'package:skolni_planovac/llm/model_manager.dart';
import 'package:skolni_planovac/llm/subject_prompt.dart';

import 'helpers.dart';

class _NoModels extends ModelManager {
  @override
  Future<bool> isReady(ModelInfo m) async => false;
}

void main() {
  final dict = loadDict();
  final schedule = loadSchedule();
  final now = wall(2026, 12, 14, 18);

  ParseService service() => ParseService(dict, schedule, models: _NoModels());
  Future<ParseResult> run(ParseService s, String text, {bool useModel = true}) =>
      s.parse(text, useModel: useModel, modelId: defaultModelId);

  group('Kdy se ptát modelu', () {
    test('jasná věta: model se vůbec neptá', () async {
      final s = service()..askOverride = (_, __, ___) async => fail('zbytečný dotaz');
      final r = await run(s, 'zítra test z matiky rovnice');
      expect(r.items.single.subject, 'MAT');
      expect(r.modelHelped, isFalse);
      expect(r.reason, isNull);
    });

    test('předmět chybí: doplní ho model a název se přestaví', () async {
      final s = service()..askOverride = (_, __, ___) async => 'CJL';
      final r = await run(s, 'v úterý písemka na sonety');
      expect(r.guessed, {0});
      final it = r.items.single;
      expect(it.subject, 'CJL');
      expect(it.title, 'Písemka z ČJL – sonety');
      expect(it.unclear, isEmpty);
      expect((it.when.kind, it.when.weekday), (WhenKind.denVTydnu, 2));
    });

    test('model neví: předmět zůstane na uživateli', () async {
      final s = service()..askOverride = (_, __, ___) async => 'NIC';
      final r = await run(s, 'zítra koupit mléko');
      expect(r.items.single.subject, isNull);
      expect(r.modelHelped, isFalse);
      expect(r.reason, isNull);
    });

    test('ptá se jen na nejasnou položku', () async {
      final prompts = <String>[];
      final s = service()
        ..askOverride = (_, p, ___) async {
          prompts.add(p);
          return 'CJL';
        };
      final r = await run(s, 'zítra test z matiky\nv pátek referát o Čapkovi');
      expect(prompts, hasLength(1));
      expect(prompts.single, contains('Projekt: Čapkovi'));
      expect(r.items.map((e) => e.subject), ['MAT', 'CJL']);
      expect(r.guessed, {1});
    });

    test('učitel s víc předměty: model vybírá jen z jeho', () async {
      String? grammar;
      final s = service()
        ..askOverride = (_, __, g) async {
          grammar = g;
          return 'OSY';
        };
      await run(s, 'Roller chce v pondělí test na práva souborů v systému');
      expect(grammar, 'root ::= "OSY" | "PSI" | "NIC"\n');
    });

    test('model není stažený nebo je vypnutý: výsledek je hned, s důvodem', () async {
      final a = await run(service(), 'zítra test na sonety');
      expect(a.items.single.description, 'sonety');
      expect(a.reason, contains('není stažený'));
      final b = await run(service(), 'zítra test na sonety', useModel: false);
      expect(b.reason, contains('vypnutý'));
    });

    test('model spadne: výsledek pravidel zůstane', () async {
      final s = service()..askOverride = (_, __, ___) async => throw StateError('pád');
      final r = await run(s, 'zítra test na sonety');
      expect(r.items.single.when.days, 1);
      expect(r.reason, contains('selhal'));
      expect(s.status.value.phase, ModelPhase.failed);
    });
  });

  group('Zadání pro model', () {
    test('celý prompt začíná neměnným začátkem', () {
      final p = subjectPrompt(dict, 'zítra  test\nna sonety');
      expect(p, startsWith(subjectPrefix(dict)));
      expect(p, contains('zítra test na sonety →<|im_end|>'));
      for (final s in dict.subjects) {
        expect(p, contains('${s.code} = ${s.name}: '));
      }
    });

    test('odpověď mimo seznam nic neznamená', () {
      expect(parseSubjectAnswer(' PSI ', dict), 'PSI');
      expect(parseSubjectAnswer('NIC', dict), isNull);
      expect(parseSubjectAnswer('DEJ', dict), isNull);
    });
  });

  group('Učení z oprav', () {
    test('vybraný předmět si příště pamatuje i ve skloňovaném tvaru', () {
      final learned = learnTopics({}, 'sonety a Petrarku', 'CJL', dict);
      expect(learned, {'sonety': 'CJL', 'petrarku': 'CJL'});
      final fb = FallbackParser(withLearned(dict, learned));
      expect(fb.parse('v pátek test na sonetech').single.subject, 'CJL');
      // Napsaný předmět má pořád přednost.
      expect(fb.parse('v pátek test z angličtiny sonety').single.subject, 'ANJ');
    });

    test('obecná slova, čísla a známá témata se neučí', () {
      expect(learnTopics({}, 'strana 45 cvičení 3, kapitola 2', 'MAT', dict), isEmpty);
      expect(learnTopics({}, 'rovnice', 'MAT', dict), isEmpty);
    });

    test('nová oprava přebije starou', () {
      final a = learnTopics({'grafy': 'PGR'}, 'grafy', 'EKO', dict);
      expect(a, {'grafy': 'EKO'});
    });

    test('učí se jen z vybraného nebo odhadnutého předmětu', () {
      final b = DraftBuilder(schedule, dict);
      final it = FallbackParser(dict).parse('zítra test na sonety').single;
      final d = b.build(it, 'zítra test na sonety', now);
      expect(d.subjectToLearn, isNull);
      expect(b.withSubject(d, 'CJL', now).subjectToLearn, 'CJL');
      expect(b.withSubject(d, null, now).subjectToLearn, isNull);
      final guess = b.build(it.copyWith(subject: 'CJL'), 'zítra test na sonety', now,
          check: const SubjectCheck(guessed: true));
      expect(guess.subjectToLearn, 'CJL');
      expect(guess.warnings.join(), contains('odhadl model'));
    });
  });

  group('Překlepy', () {
    test('klíčová slova', () {
      expect(fixKeyword('tset'), 'test');
      expect(fixKeyword('ptek'), 'patek');
      expect(fixKeyword('odezvdat'), 'odevzdat');
    });

    test('skutečná slova se neopravují', () {
      for (final w in ['text', 'cesta', 'stredni', 'matka', 'pisen', 'kolo', 'rodinu']) {
        expect(fixKeyword(w), isNull, reason: w);
      }
    });

    test('téma zůstane, jak ho člověk napsal', () {
      final it = FallbackParser(dict).parse('zirta tset z matyky na zlomkyy').single;
      expect((it.subject, it.type, it.when.days), ('MAT', ItemType.test, 1));
      expect(it.description, 'zlomkyy');
    });
  });

  test('jen den v měsíci: „na 20.“ = nejbližší dvacátého', () {
    final b = DraftBuilder(schedule, dict);
    DateTime? den(String text) =>
        b.build(FallbackParser(dict).parse(text).single, text, now).selected?.date;
    expect(den('20. zaplatit obědy'), DateTime.utc(2026, 12, 20));
    expect(den('do 5. zaplatit obědy'), DateTime.utc(2027, 1, 5));
    expect(den('31. zaplatit obědy'), DateTime.utc(2026, 12, 31));
  });
}
