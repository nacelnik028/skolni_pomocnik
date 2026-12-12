import '../core/fallback_parser.dart';
import '../core/llm_output.dart';
import '../core/models.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';
import '../llm/grammar.dart';
import '../llm/llm_worker.dart';
import '../llm/model_manager.dart';
import '../llm/prompt.dart';

class ParseResult {
  final List<ParsedItem> items;
  final bool fromModel;
  final String? modelError;
  final Duration elapsed;
  const ParseResult(this.items,
      {required this.fromModel, this.modelError, required this.elapsed});
}

/// Model → když selže (chybí, timeout, nevalidní JSON) → záložní parser.
class ParseService {
  final LlmWorker worker = LlmWorker();
  final ModelManager models = ModelManager();
  SubjectDictionary dict;
  Schedule schedule;
  late String _system;
  late String _grammar;
  late FallbackParser _fallback;
  bool _warming = false;

  ParseService(this.dict, this.schedule) {
    update(dict, schedule);
  }

  void update(SubjectDictionary d, Schedule s) {
    dict = d;
    schedule = s;
    _system = buildSystemPrompt(d, s);
    _grammar = buildGrammar(d, s);
    _fallback = FallbackParser(d, teachers: s.teachers);
  }

  Future<ParseResult> parse(String text, DateTime nowWall,
      {required bool useModel, required String modelId}) async {
    final sw = Stopwatch()..start();
    String? err;
    // Víc předmětů najednou: malý model je mezi sebou plete a krájí témata,
    // pravidla je rozdělí spolehlivě (a hned).
    final multi = _fallback.parseMultiSubject(text);
    if (multi != null) {
      return ParseResult(multi.map((r) => r.item).toList(),
          fromModel: false, elapsed: sw.elapsed);
    }
    if (useModel && _warming) {
      err = 'Model se ještě připravuje (jen po instalaci, asi 1,5 min).';
    } else if (useModel) {
      try {
        final m = modelById(modelId);
        if (!await models.isReady(m)) {
          err = 'Model není stažený.';
        } else {
          final path = (await models.fileFor(m)).path;
          await worker.start(path);
          final raw = await worker.generate(
              buildChatPrompt(_system, buildUserMessage(text, nowWall)),
              _grammar);
          final items = mergeWithRules(
                  parseLlmOutput(raw, dict), _fallback.parseDetailed(text))
              .map((i) => reconcileModelItem(i, text, dict, schedule.teachers))
              .map((i) => dropUnmentionedTime(i, text))
              .toList();
          return ParseResult(items, fromModel: true, elapsed: sw.elapsed);
        }
      } catch (e) {
        err = e.toString();
      }
    }
    return ParseResult(_fallback.parse(text),
        fromModel: false, modelError: err, elapsed: sw.elapsed);
  }

  /// Načte model předem (po startu aplikace), ať je první dotaz rychlý.
  Future<void> warmUp(String modelId) async {
    final m = modelById(modelId);
    if (await models.isReady(m)) {
      _warming = true;
      try {
        await _warmUp(m);
      } finally {
        _warming = false;
      }
    }
  }

  Future<void> _warmUp(ModelInfo m) async {
    await worker.start((await models.fileFor(m)).path);
    // Zpracuje systémový prompt do KV cache (prvních pár tisíc tokenů trvá
    // na CPU telefonu desítky sekund), další dotazy pak navážou.
    // Stav se uloží na disk, takže příště se jen načte (pár sekund).
    await worker.generate(buildChatPrompt(_system, ''), '',
        maxTokens: 1, timeout: const Duration(minutes: 3), saveState: true);
  }
}
