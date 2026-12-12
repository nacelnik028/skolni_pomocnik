import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/fallback_parser.dart';
import '../core/llm_output.dart';
import '../core/models.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';
import '../llm/grammar.dart';
import '../llm/llm_worker.dart';
import '../llm/model_manager.dart';
import '../llm/prompt.dart';

/// Kdo větu rozebral.
enum ParseSource { model, rules }

class ParseResult {
  final List<ParsedItem> items;
  final ParseSource source;

  /// Proč se nepoužil model (null = použil se).
  final String? reason;

  /// Název modelu, který větu rozebral.
  final String? modelLabel;
  final Duration elapsed;
  const ParseResult(this.items,
      {required this.source,
      this.reason,
      this.modelLabel,
      required this.elapsed});

  bool get fromModel => source == ParseSource.model;
}

/// Stav lokálního modelu, ukazuje se v aplikaci.
enum ModelPhase { off, missing, loading, ready, working, failed }

class ModelStatus {
  final ModelPhase phase;
  final String? modelLabel;
  final String? error;
  const ModelStatus(this.phase, {this.modelLabel, this.error});
}

/// Model → když selže (chybí, timeout, nevalidní JSON) → záložní parser.
class ParseService {
  final LlmWorker worker = LlmWorker();
  final ModelManager models = ModelManager();
  final ValueNotifier<ModelStatus> status =
      ValueNotifier(const ModelStatus(ModelPhase.missing));
  SubjectDictionary dict;
  Schedule schedule;
  late String _system;
  late String _grammar;
  late FallbackParser _fallback;
  Future<void>? _warming;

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

  static String shortLabel(ModelInfo m) => m.label.split(' ').first;

  /// Vybraný model; není-li stažený, ale jiný ano, použije se ten stažený.
  Future<ModelInfo> effectiveModel(String modelId) async {
    final m = modelById(modelId);
    if (await models.isReady(m)) return m;
    for (final o in availableModels) {
      if (await models.isReady(o)) return o;
    }
    return m;
  }

  /// Zjistí stav modelu (po změně nastavení, stažení, smazání).
  Future<void> refreshStatus({required bool useModel, required String modelId}) async {
    final m = await effectiveModel(modelId);
    if (!useModel) {
      status.value = ModelStatus(ModelPhase.off, modelLabel: shortLabel(m));
    } else if (_warming != null) {
      status.value = ModelStatus(ModelPhase.loading, modelLabel: shortLabel(m));
    } else if (!await models.isReady(m)) {
      status.value = ModelStatus(ModelPhase.missing, modelLabel: shortLabel(m));
    } else if (status.value.phase != ModelPhase.failed) {
      status.value = ModelStatus(ModelPhase.ready, modelLabel: shortLabel(m));
    }
  }

  Future<ParseResult> parse(String text, DateTime nowWall,
      {required bool useModel, required String modelId}) async {
    final sw = Stopwatch()..start();
    final m = await effectiveModel(modelId);
    final label = shortLabel(m);
    // Víc předmětů najednou: malý model je mezi sebou plete a krájí témata,
    // pravidla je rozdělí spolehlivě (a hned).
    final multi = _fallback.parseMultiSubject(text);
    if (multi != null) {
      return ParseResult(multi.map((r) => r.item).toList(),
          source: ParseSource.rules,
          reason: 'víc předmětů v jedné zprávě dělí pravidla, '
              'model je mezi sebou plete',
          elapsed: sw.elapsed);
    }
    String reason;
    if (!useModel) {
      reason = 'lokální model je vypnutý v Nastavení';
    } else if (!await models.isReady(m)) {
      reason = 'model $label není stažený (Nastavení → Lokální model)';
      status.value = ModelStatus(ModelPhase.missing, modelLabel: label);
    } else {
      try {
        // Model se po startu načítá: počkat na něj, ne ho přeskočit.
        final w = _warming;
        if (w != null) await w.timeout(const Duration(minutes: 3));
        status.value = ModelStatus(ModelPhase.working, modelLabel: label);
        final path = (await models.fileFor(m)).path;
        await worker.start(path);
        final raw = await worker.generate(
            buildChatPrompt(_system, buildUserMessage(text, nowWall)), _grammar,
            timeout: const Duration(minutes: 3));
        final items = mergeWithRules(
                parseLlmOutput(raw, dict), _fallback.parseDetailed(text))
            .map((i) => reconcileModelItem(i, text, dict, schedule.teachers))
            .map((i) => dropUnmentionedTime(i, text))
            .toList();
        status.value = ModelStatus(ModelPhase.ready, modelLabel: label);
        return ParseResult(items,
            source: ParseSource.model, modelLabel: label, elapsed: sw.elapsed);
      } on TimeoutException {
        reason = 'model $label neodpověděl včas';
        status.value = ModelStatus(ModelPhase.failed,
            modelLabel: label, error: 'neodpověděl včas');
      } on LlmOutputException catch (e) {
        reason = 'model $label vrátil nepoužitelnou odpověď (${e.message})';
        status.value = ModelStatus(ModelPhase.ready, modelLabel: label);
      } catch (e) {
        reason = 'model $label selhal: $e';
        status.value =
            ModelStatus(ModelPhase.failed, modelLabel: label, error: '$e');
      }
    }
    return ParseResult(_fallback.parse(text),
        source: ParseSource.rules, reason: reason, elapsed: sw.elapsed);
  }

  /// Načte model předem (po startu aplikace), ať je první dotaz rychlý.
  Future<void> warmUp(String modelId) async {
    final m = await effectiveModel(modelId);
    final label = shortLabel(m);
    if (!await models.isReady(m)) {
      status.value = ModelStatus(ModelPhase.missing, modelLabel: label);
      return;
    }
    if (_warming != null) return _warming;
    status.value = ModelStatus(ModelPhase.loading, modelLabel: label);
    final f = _warmUp(m);
    _warming = f;
    try {
      await f;
      status.value = ModelStatus(ModelPhase.ready, modelLabel: label);
    } catch (e) {
      status.value =
          ModelStatus(ModelPhase.failed, modelLabel: label, error: '$e');
      rethrow;
    } finally {
      _warming = null;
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
