import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/fallback_parser.dart';
import '../core/models.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';
import '../core/titles.dart';
import '../llm/llm_worker.dart';
import '../llm/model_manager.dart';
import '../llm/subject_prompt.dart';

class ParseResult {
  final List<ParsedItem> items;

  /// Položky, kterým předmět podle významu doplnil model.
  final Set<int> guessed;

  /// Proč se modelu nešlo zeptat, i když by pomohl (null = nebyl potřeba,
  /// nebo odpověděl).
  final String? reason;

  /// Název modelu, který pomáhal.
  final String? modelLabel;
  final Duration elapsed;
  const ParseResult(this.items,
      {this.guessed = const {}, this.reason, this.modelLabel, required this.elapsed});

  bool get modelHelped => guessed.isNotEmpty;
}

/// Stav lokálního modelu, ukazuje se v aplikaci.
enum ModelPhase { off, missing, loading, ready, working, failed }

class ModelStatus {
  final ModelPhase phase;
  final String? modelLabel;
  final String? error;
  const ModelStatus(this.phase, {this.modelLabel, this.error});
}

/// Větu rozeberou pravidla (hned). Jen když z ní není jasný předmět, doplní
/// ho podle významu lokální model („test na sonety“ → čeština).
class ParseService {
  final LlmWorker worker = LlmWorker();
  final ModelManager models;
  final ValueNotifier<ModelStatus> status =
      ValueNotifier(const ModelStatus(ModelPhase.missing));
  SubjectDictionary dict;
  Schedule schedule;
  late FallbackParser _rules;
  Future<void>? _warming;

  /// Kdo odpovídá na otázku „který předmět?“ (v testech se nahrazuje).
  @visibleForTesting
  Future<String> Function(String prefix, String prompt, String grammar)? askOverride;

  ParseService(this.dict, this.schedule, {ModelManager? models})
      : models = models ?? ModelManager() {
    update(dict, schedule);
  }

  void update(SubjectDictionary d, Schedule s) {
    dict = d;
    schedule = s;
    _rules = FallbackParser(d, teachers: s.teachers);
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

  /// Má smysl ptát se modelu na předmět? Ne, když je ve větě napsaný, určuje
  /// ho učitel, nebo jde o věc mimo výuku (exkurze, platba).
  bool _needsSubject(ParsedItem it) {
    if (it.subject != null || it.type == ItemType.jine) return false;
    if (it.description.trim().isEmpty) return false;
    return schedule.teacherByName(it.teacher)?.subjects.length != 1;
  }

  Future<ParseResult> parse(String text,
      {required bool useModel, required String modelId}) async {
    final sw = Stopwatch()..start();
    final items = _rules.parse(text);
    final ask = [
      for (var i = 0; i < items.length; i++)
        if (_needsSubject(items[i])) i,
    ];
    if (ask.isEmpty) return ParseResult(items, elapsed: sw.elapsed);

    String? reason;
    final guessed = <int>{};
    final m = await effectiveModel(modelId);
    final label = shortLabel(m);
    if (!useModel) {
      reason = 'model je vypnutý v Nastavení';
    } else if (askOverride == null && !await models.isReady(m)) {
      reason = 'model $label není stažený (Nastavení → Lokální model)';
      status.value = ModelStatus(ModelPhase.missing, modelLabel: label);
    } else {
      try {
        // Po startu se model načítá: chvíli počkat, pak radši hned výsledek.
        final w = _warming;
        if (w != null) await w.timeout(const Duration(seconds: 40));
        status.value = ModelStatus(ModelPhase.working, modelLabel: label);
        for (final i in ask) {
          final code = await _askSubject(m, items, i, text);
          if (code == null) continue;
          final it = items[i].copyWith(
            subject: code,
            title: '',
            unclear: items[i].unclear.where((u) => u != 'predmet').toList(),
          );
          items[i] = it.copyWith(title: buildTitle(it, dict));
          guessed.add(i);
        }
        status.value = ModelStatus(ModelPhase.ready, modelLabel: label);
      } on TimeoutException {
        if (_warming != null) {
          reason = 'model $label se ještě načítá';
          status.value = ModelStatus(ModelPhase.loading, modelLabel: label);
        } else {
          reason = 'model $label neodpověděl včas';
          status.value =
              ModelStatus(ModelPhase.failed, modelLabel: label, error: 'neodpověděl včas');
        }
      } catch (e) {
        reason = 'model $label selhal: $e';
        status.value = ModelStatus(ModelPhase.failed, modelLabel: label, error: '$e');
      }
    }
    return ParseResult(items,
        guessed: guessed, reason: reason, modelLabel: label, elapsed: sw.elapsed);
  }

  Future<String?> _askSubject(
      ModelInfo m, List<ParsedItem> items, int i, String text) async {
    final it = items[i];
    // Jediná povinnost: celá věta, jinak jen její část.
    final question = items.length == 1 ? text : '${itemTypeLabel(it.type)}: ${it.description}';
    // Učitel s víc předměty: vybírá se jen z jeho.
    final allowed = schedule.teacherByName(it.teacher)?.subjects;
    final prefix = subjectPrefix(dict);
    final prompt = subjectPrompt(dict, question);
    final grammar = subjectGrammar(dict, only: allowed);
    final ask = askOverride;
    final String raw;
    if (ask != null) {
      raw = await ask(prefix, prompt, grammar);
    } else {
      await worker.start((await models.fileFor(m)).path);
      raw = await worker.generate(prompt, grammar,
          prefix: prefix, maxTokens: 8, timeout: const Duration(minutes: 2));
    }
    return parseSubjectAnswer(raw, dict);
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
    // Zpracuje začátek zadání (na telefonu desítky sekund) a uloží ho na
    // disk, takže příště se jen načte.
    await worker.prepare(subjectPrefix(dict), timeout: const Duration(minutes: 3));
  }
}
