/// Zkouška se skutečným modelem, jen na vyžádání:
///   PLANOVAC_MODEL=…/model.gguf flutter test test/model_predmet_test.dart
/// (planovac_llm.dll musí být ve složce z PATH).
@Timeout(Duration(minutes: 30))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/llm/llama_ffi.dart';
import 'package:skolni_planovac/llm/llm_worker.dart';
import 'package:skolni_planovac/llm/subject_prompt.dart';

import 'helpers.dart';
import 'rozpoznavani_vety.dart';

void main() {
  final model = Platform.environment['PLANOVAC_MODEL'];

  test('předmět podle významu', () {
    final dict = loadDict();
    final native = LlamaNative.open()..load(model!, nCtx: 4096, threads: 10);
    final sw = Stopwatch()..start();
    native.setPrefix(subjectPrefix(dict));
    final prvni = sw.elapsedMilliseconds;
    for (final (nazev, vety) in [
      ('ladicí', podleVyznamu),
      ('kontrolní', podleVyznamuKontrolni),
    ]) {
      final chyby = <String>[];
      sw.reset();
      for (final (text, exp) in vety) {
        final raw = native.generate(subjectPrompt(dict, text), subjectGrammar(dict), maxTokens: 8);
        final got = parseSubjectAnswer(raw, dict) ?? '-';
        if (got != exp) chyby.add('„$text“ → $got místo $exp');
      }
      // ignore: avoid_print
      print('${File(model).uri.pathSegments.last} $nazev: '
          '${vety.length - chyby.length}/${vety.length}, zadání $prvni ms, '
          'věta ${sw.elapsedMilliseconds ~/ vety.length} ms\n${chyby.join('\n')}');
    }
    native.unload();
  }, skip: model == null ? 'PLANOVAC_MODEL není nastavený' : false);

  test('začátek zadání se uloží a po novém startu se jen načte', () async {
    final dict = loadDict();
    final prefix = subjectPrefix(dict);
    final kv = File(LlmWorker.statePathFor(model!));
    if (kv.existsSync()) kv.deleteSync();
    final vety = [...podleVyznamuKontrolni.take(8), ...podleVyznamuKontrolni.reversed.take(4)];

    Future<(int, List<String>)> beh() async {
      final w = LlmWorker();
      await w.start(model);
      final sw = Stopwatch()..start();
      await w.prepare(prefix);
      final ms = sw.elapsedMilliseconds;
      final out = [
        for (final (text, _) in vety)
          await w.generate(subjectPrompt(dict, text), subjectGrammar(dict),
              prefix: prefix, maxTokens: 8),
      ];
      await w.stop();
      return (ms, out);
    }

    final (poprve, a) = await beh();
    expect(kv.existsSync(), isTrue);
    final (podruhe, b) = await beh();
    // ignore: avoid_print
    print('${File(model).uri.pathSegments.last}: poprvé $poprve ms, znovu $podruhe ms, '
        'stav ${kv.lengthSync() ~/ 1048576} MB, ${a.join(' ')}');
    expect(b, a);
    expect(podruhe, lessThan(poprve ~/ 4));
  }, skip: model == null ? 'PLANOVAC_MODEL není nastavený' : false);
}
