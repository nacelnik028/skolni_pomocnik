/// Stažení modelu z Hugging Face při prvním spuštění (+ ověření SHA256).
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class ModelInfo {
  final String id;
  final String label;
  final String repo;
  final String file;
  final String sha256;
  final int sizeBytes;

  const ModelInfo({
    required this.id,
    required this.label,
    required this.repo,
    required this.file,
    required this.sha256,
    required this.sizeBytes,
  });

  Uri get url =>
      Uri.parse('https://huggingface.co/$repo/resolve/main/$file?download=true');

  String get sizeLabel => '${(sizeBytes / (1024 * 1024)).round()} MB';
}

/// Hashe jsou z LFS ukazatelů na Hugging Face (ověřeno 10. 12. 2026).
const availableModels = [
  ModelInfo(
    id: 'qwen2.5-1.5b',
    label: 'Qwen2.5-1.5B-Instruct Q4_K_M (doporučený)',
    repo: 'Qwen/Qwen2.5-1.5B-Instruct-GGUF',
    file: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    sha256: '6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e',
    sizeBytes: 1117320736,
  ),
  ModelInfo(
    id: 'qwen2.5-0.5b',
    label: 'Qwen2.5-0.5B-Instruct Q4_K_M (menší, rychlejší)',
    repo: 'Qwen/Qwen2.5-0.5B-Instruct-GGUF',
    file: 'qwen2.5-0.5b-instruct-q4_k_m.gguf',
    sha256: '74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db',
    sizeBytes: 491400032,
  ),
];

ModelInfo modelById(String? id) =>
    availableModels.firstWhere((m) => m.id == id, orElse: () => availableModels.first);

class DownloadProgress {
  final int received;
  final int total;
  final bool verifying;
  const DownloadProgress(this.received, this.total, {this.verifying = false});
  double get fraction => total <= 0 ? 0 : received / total;
}

class ModelManager {
  final http.Client _http;
  ModelManager({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  Directory? _cached;

  Future<Directory> _dir() async {
    final c = _cached;
    if (c != null) return c;
    final portable = await _portableDir();
    final d = portable ?? await _supportDir();
    if (portable != null) await _migrateFromSupport(portable);
    _cached = d;
    return d;
  }

  /// Starší verze ukládaly modely do AppData – přesunout k EXE
  /// (a duplikát smazat), ať na disku není model dvakrát.
  Future<void> _migrateFromSupport(Directory target) async {
    try {
      final base = await getApplicationSupportDirectory();
      final old = Directory('${base.path}${Platform.pathSeparator}models');
      if (!await old.exists() || old.absolute.path == target.absolute.path) return;
      await for (final e in old.list()) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.last;
        final dest = File('${target.path}${Platform.pathSeparator}$name');
        if (await dest.exists()) {
          await e.delete();
        } else {
          try {
            await e.rename(dest.path);
          } on FileSystemException {
            await e.copy(dest.path);
            await e.delete();
          }
        }
      }
    } catch (_) {
      // Přesun je jen úklid – když selže, nic se neděje.
    }
  }

  Future<Directory> _supportDir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}models');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Na Windows se modely drží ve složce `models` vedle EXE (přenosná
  /// instalace, nic velkého v AppData). Když tam zapisovat nejde
  /// (např. Program Files), použije se AppData.
  Future<Directory?> _portableDir() async {
    if (!Platform.isWindows) return null;
    try {
      final exeDir = File(Platform.resolvedExecutable).parent;
      final d = Directory('${exeDir.path}${Platform.pathSeparator}models');
      if (!await d.exists()) await d.create(recursive: true);
      final probe = File('${d.path}${Platform.pathSeparator}.write_test');
      await probe.writeAsString('ok');
      await probe.delete();
      return d;
    } catch (_) {
      return null;
    }
  }

  Future<File> fileFor(ModelInfo m) async =>
      File('${(await _dir()).path}${Platform.pathSeparator}${m.file}');

  /// Model je stažený a ověřený (ověření se pamatuje značkou `.ok`).
  Future<bool> isReady(ModelInfo m) async {
    final f = await fileFor(m);
    final ok = File('${f.path}.ok');
    return await f.exists() &&
        await ok.exists() &&
        (await ok.readAsString()).trim() == m.sha256 &&
        await f.length() == m.sizeBytes;
  }

  Future<void> delete(ModelInfo m) async {
    final f = await fileFor(m);
    for (final p in [
      f.path,
      '${f.path}.ok',
      '${f.path}.part',
      '${f.path}.kv',
      '${f.path}.kv.tmp',
    ]) {
      final x = File(p);
      if (await x.exists()) await x.delete();
    }
  }

  /// Stáhne model (umí navázat přerušené stahování) a ověří SHA256.
  Stream<DownloadProgress> download(ModelInfo m) async* {
    final target = await fileFor(m);
    final part = File('${target.path}.part');
    var have = await part.exists() ? await part.length() : 0;
    if (have > m.sizeBytes) {
      await part.delete();
      have = 0;
    }
    if (have < m.sizeBytes) {
      final req = http.Request('GET', m.url);
      req.headers['User-Agent'] = 'skolni-planovac';
      if (have > 0) req.headers['Range'] = 'bytes=$have-';
      final res = await _http.send(req);
      if (res.statusCode == 200 && have > 0) {
        have = 0; // server Range ignoroval → od začátku
      } else if (res.statusCode != 200 && res.statusCode != 206) {
        throw HttpException('Stažení modelu selhalo (HTTP ${res.statusCode}).');
      }
      final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
      var received = have;
      var lastEmit = DateTime.now();
      try {
        await for (final chunk in res.stream) {
          sink.add(chunk);
          received += chunk.length;
          final now = DateTime.now();
          if (now.difference(lastEmit).inMilliseconds > 200) {
            lastEmit = now;
            yield DownloadProgress(received, m.sizeBytes);
          }
        }
      } finally {
        await sink.close();
      }
    }
    yield DownloadProgress(m.sizeBytes, m.sizeBytes, verifying: true);
    final digest = await sha256.bind(part.openRead()).first;
    if (digest.toString() != m.sha256) {
      await part.delete();
      throw StateError('Kontrolní součet SHA256 nesouhlasí – soubor byl smazán, '
          'zkus stažení znovu.');
    }
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    await File('${target.path}.ok').writeAsString(m.sha256);
    yield DownloadProgress(m.sizeBytes, m.sizeBytes);
  }
}
