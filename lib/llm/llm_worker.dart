/// Model běží v samostatném izolátu, aby nezasekl UI. Izolát drží model
/// v paměti, takže druhý a další dotaz je rychlý (KV cache systémového promptu).
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'llama_ffi.dart';

class _Request {
  final int id;
  final String prompt;
  final String grammar;
  final int maxTokens;
  final String? saveStateTo;
  const _Request(this.id, this.prompt, this.grammar, this.maxTokens,
      [this.saveStateTo]);
}

class _Response {
  final int id;
  final String? text;
  final String? error;
  const _Response(this.id, this.text, this.error);
}

class LlmWorker {
  Isolate? _isolate;
  SendPort? _send;
  ReceivePort? _receive;
  final _pending = <int, Completer<String>>{};
  var _nextId = 1;
  String? _loadedPath;

  bool get isLoaded => _send != null;
  String? get loadedPath => _loadedPath;

  static int defaultThreads() {
    final n = Platform.numberOfProcessors;
    if (Platform.isAndroid) return n >= 8 ? 4 : (n > 2 ? n - 1 : 1);
    return (n / 2).ceil().clamp(1, 8);
  }

  Future<void> start(String modelPath) async {
    if (_loadedPath == modelPath && isLoaded) return;
    await stop();
    final receive = ReceivePort();
    final ready = Completer<Object?>();
    receive.listen((msg) {
      if (msg is SendPort) {
        _send = msg;
      } else if (msg is String && msg == 'loaded') {
        ready.complete(null);
      } else if (msg is List && msg.first == 'load_error') {
        ready.complete(msg[1]);
      } else if (msg is _Response) {
        final c = _pending.remove(msg.id);
        if (c == null) return;
        if (msg.error != null) {
          c.completeError(StateError(msg.error!));
        } else {
          c.complete(msg.text);
        }
      }
    });
    _receive = receive;
    _isolate = await Isolate.spawn(
        _main, [receive.sendPort, modelPath, defaultThreads()]);
    final err = await ready.future;
    if (err != null) {
      await stop();
      throw StateError(err.toString());
    }
    _loadedPath = modelPath;
  }

  /// Soubor s uloženou KV cache vedle modelu.
  static String statePathFor(String modelPath) => '$modelPath.kv';

  /// [saveState]: po odpovědi uložit KV cache na disk (jen když se prompt
  /// opravdu přepočítával), aby příští start aplikace nemusel čekat.
  Future<String> generate(String prompt, String grammar,
      {int maxTokens = 512,
      Duration timeout = const Duration(seconds: 90),
      bool saveState = false}) {
    final send = _send;
    if (send == null) return Future.error(StateError('Model není načtený.'));
    final id = _nextId++;
    final c = Completer<String>();
    _pending[id] = c;
    final path = _loadedPath;
    send.send(_Request(id, prompt, grammar, maxTokens,
        saveState && path != null ? statePathFor(path) : null));
    return c.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      // Nativní volání nejde přerušit → izolát zahodíme, při dalším dotazu
      // se model načte znovu.
      stop();
      throw TimeoutException('Model neodpověděl včas.');
    });
  }

  Future<void> stop() async {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _send = null;
    _receive?.close();
    _receive = null;
    _loadedPath = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError('Model byl ukončen.'));
    }
    _pending.clear();
  }

  static void _main(List<Object> args) {
    final reply = args[0] as SendPort;
    final path = args[1] as String;
    final threads = args[2] as int;
    final port = ReceivePort();
    reply.send(port.sendPort);
    late final LlamaNative native;
    try {
      native = LlamaNative.open();
      native.load(path, threads: threads);
      final state = File(statePathFor(path));
      if (state.existsSync() && !native.loadState(state.path)) {
        try {
          state.deleteSync();
        } catch (_) {}
      }
      reply.send('loaded');
    } catch (e) {
      reply.send(['load_error', e.toString()]);
      port.close();
      return;
    }
    port.listen((msg) {
      if (msg is _Request) {
        try {
          final out =
              native.generate(msg.prompt, msg.grammar, maxTokens: msg.maxTokens);
          final save = msg.saveStateTo;
          if (save != null) {
            try {
              final tmp = '$save.tmp';
              if (native.saveState(tmp, minNew: 256)) {
                File(tmp).renameSync(save);
              }
            } catch (_) {
              // Uložení stavu je jen zrychlení – chyba nevadí.
            }
          }
          reply.send(_Response(msg.id, out, null));
        } catch (e) {
          reply.send(_Response(msg.id, null, e.toString()));
        }
      }
    });
  }
}
