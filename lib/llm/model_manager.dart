/// Stažení modelu z Hugging Face při prvním spuštění (+ ověření SHA256).
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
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

/// Hashe jsou z LFS ukazatelů na Hugging Face (ověřeno 22. 12. 2026).
/// Výběr podle měření na větách z `test/rozpoznavani_vety.dart`: předmět podle
/// významu pozná 4B v 73 ze 74 vět, 2B v 62, dřívější Qwen2.5-1.5B asi ve třetině.
const availableModels = [
  ModelInfo(
    id: 'qwen3.5-4b',
    label: 'Qwen3.5-4B Q4_K_M (nejpřesnější, hlavně pro PC)',
    repo: 'unsloth/Qwen3.5-4B-GGUF',
    file: 'Qwen3.5-4B-Q4_K_M.gguf',
    sha256: '00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4',
    sizeBytes: 2740937888,
  ),
  ModelInfo(
    id: 'qwen3.5-2b',
    label: 'Qwen3.5-2B Q4_K_M (menší, pro mobil)',
    repo: 'unsloth/Qwen3.5-2B-GGUF',
    file: 'Qwen3.5-2B-Q4_K_M.gguf',
    sha256: 'aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223',
    sizeBytes: 1280835840,
  ),
];

/// Soubory modelů z dřívějších verzí, po stažení nového se uklidí.
const _retiredFiles = [
  'qwen2.5-1.5b-instruct-q4_k_m.gguf',
  'qwen2.5-0.5b-instruct-q4_k_m.gguf',
];

/// Doporučený model pro tohle zařízení.
String get defaultModelId => Platform.isAndroid ? 'qwen3.5-2b' : 'qwen3.5-4b';

/// Neznámé ID (model z dřívější verze) = doporučený.
ModelInfo modelById(String? id) => availableModels.firstWhere((m) => m.id == id,
    orElse: () => availableModels.firstWhere((m) => m.id == defaultModelId));

class DownloadProgress {
  final int received;
  final int total;
  final bool verifying;
  const DownloadProgress(this.received, this.total, {this.verifying = false});
  double get fraction => total <= 0 ? 0 : received / total;
}

class ModelManager {
  final http.Client _http;

  /// Složka programu (v testech se nahrazuje).
  final Directory? _programDir;
  ModelManager({http.Client? httpClient, @visibleForTesting Directory? programDir})
      : _http = httpClient ?? http.Client(),
        _programDir = programDir;

  Future<Directory>? _cached;

  /// Hledá se jen jednou, i když se ptá víc míst naráz (start a Nastavení).
  /// Dvě zkoušky zápisu zároveň by si mazaly soubor a jedna by spadla do AppData.
  Future<Directory> _dir() => _cached ??= _findDir().catchError((Object e) {
        _cached = null; // příště zkusit znovu
        throw e;
      });

  Future<Directory> _findDir() async {
    final portable = await _portableDir();
    if (portable == null) return _supportDir();
    await _migrateFromSupport(portable);
    return portable;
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
      final exeDir = _programDir ?? File(Platform.resolvedExecutable).parent;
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

  Future<void> delete(ModelInfo m) async => _deleteAll((await fileFor(m)).path);

  static Future<void> _deleteAll(String path) async {
    for (final suffix in ['', '.ok', '.part', '.kv', '.kv.tmp']) {
      final x = File('$path$suffix');
      if (await x.exists()) await x.delete();
    }
  }

  /// Smaže modely, které aplikace dřív stáhla a už je nepoužívá (1–2 GB).
  Future<void> deleteRetired() async {
    final dir = (await _dir()).path;
    for (final f in _retiredFiles) {
      try {
        await _deleteAll('$dir${Platform.pathSeparator}$f');
      } catch (_) {
        // Úklid – když soubor nejde smazat, nevadí.
      }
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
    await deleteRetired();
    yield DownloadProgress(m.sizeBytes, m.sizeBytes);
  }
}
