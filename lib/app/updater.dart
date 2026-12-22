/// Stažení a instalace nové verze.
///
/// * Soubor se ověří podle velikosti a SHA-256 z GitHubu; bez otisku se
///   nestahuje. Android navíc přijme jen APK se stejným podpisem.
/// * Android: systémový PackageInstaller. Poprvé se systém zeptá, potom se
///   aplikace aktualizuje sama, když ji odložíš.
/// * Windows: ZIP se rozbalí stranou a po zavření aplikace ho přes stávající
///   složku zkopíruje krátký skript, který ji pak znovu spustí.
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'settings.dart';
import 'update_check.dart';

enum UpdatePhase { idle, downloading, ready, installing, failed }

class UpdateState {
  final UpdatePhase phase;
  final double progress; // 0–1 při stahování
  final String? error;
  const UpdateState(this.phase, {this.progress = 0, this.error});
}

/// Stáhne soubor vydání a ověří ho. Token jde jen na api.github.com, ne na
/// úložiště, kam GitHub přesměruje.
Future<File> downloadAsset(ReleaseAsset asset, Directory dir,
    {String? token, http.Client? httpClient, void Function(double)? onProgress}) async {
  final target = File('${dir.path}${Platform.pathSeparator}${asset.name}');
  if (await target.exists()) {
    if (await _matches(target, asset)) return target;
    await target.delete();
  }
  final client = httpClient ?? http.Client();
  final part = File('${target.path}.part');
  try {
    Future<http.StreamedResponse> get(Uri uri, {bool auth = false}) {
      final req = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Accept'] = 'application/octet-stream'
        ..headers['User-Agent'] = 'skolni-planovac';
      if (auth && token != null) req.headers['Authorization'] = 'Bearer $token';
      return client.send(req).timeout(const Duration(seconds: 30));
    }

    var res = await get(Uri.parse(asset.apiUrl), auth: true);
    if (res.statusCode == 302 || res.statusCode == 307) {
      final to = Uri.tryParse(res.headers['location'] ?? '');
      if (to == null || to.scheme != 'https' || !to.host.endsWith('.githubusercontent.com')) {
        throw const UpdateException('GitHub přesměroval stahování na neznámou adresu.');
      }
      res = await get(to);
    }
    if (res.statusCode != 200) {
      throw UpdateException('Aktualizaci se nepodařilo stáhnout (${res.statusCode}).');
    }
    final out = part.openWrite();
    var done = 0;
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        done += chunk.length;
        if (done > asset.size) throw const UpdateException('Stažený soubor je větší, než má být.');
        out.add(chunk);
        onProgress?.call(done / asset.size);
      }
    } finally {
      await out.close();
    }
    if (!await _matches(part, asset)) {
      throw const UpdateException('Stažený soubor nesedí s GitHubem, nic se neinstalovalo.');
    }
    return await part.rename(target.path);
  } on SocketException {
    throw const UpdateException('Stahování se přerušilo, zkusí se později.');
  } on TimeoutException {
    throw const UpdateException('Stahování se přerušilo, zkusí se později.');
  } on http.ClientException {
    throw const UpdateException('Stahování se přerušilo, zkusí se později.');
  } finally {
    if (await part.exists()) await part.delete();
    if (httpClient == null) client.close();
  }
}

Future<bool> _matches(File f, ReleaseAsset a) async =>
    await f.length() == a.size && (await sha256.bind(f.openRead()).first).toString() == a.sha256;

/// Skript, který po zavření aplikace vymění soubory. Při chybě vrátí původní.
const windowsUpdateScript = r"""
param([int]$AppPid, [string]$Src, [string]$Dst, [string]$Exe, [string]$Backup, [string]$Log)
$ErrorActionPreference = 'Stop'
try { Wait-Process -Id $AppPid -Timeout 60 -ErrorAction Stop } catch [Microsoft.PowerShell.Commands.ProcessCommandException] {} catch { exit 1 }
$files = @(Get-ChildItem -LiteralPath $Src -Recurse -File)
$done = @()
try {
  foreach ($f in $files) {
    $rel = $f.FullName.Substring($Src.Length).TrimStart('\')
    $to = Join-Path $Dst $rel
    if (Test-Path -LiteralPath $to) {
      $b = Join-Path $Backup $rel
      New-Item -ItemType Directory -Force -Path (Split-Path $b) | Out-Null
      Copy-Item -LiteralPath $to -Destination $b -Force
    }
    New-Item -ItemType Directory -Force -Path (Split-Path $to) | Out-Null
    $done += $rel
    Copy-Item -LiteralPath $f.FullName -Destination $to -Force
  }
  'ok' | Out-File -LiteralPath $Log -Encoding utf8
} catch {
  $_ | Out-File -LiteralPath $Log -Encoding utf8
  foreach ($rel in $done) {
    $b = Join-Path $Backup $rel
    if (Test-Path -LiteralPath $b) { Copy-Item -LiteralPath $b -Destination (Join-Path $Dst $rel) -Force -ErrorAction SilentlyContinue }
  }
}
Start-Process -FilePath $Exe -WorkingDirectory $Dst
""";

class Updater {
  final AppSettings settings;
  final state = ValueNotifier(const UpdateState(UpdatePhase.idle));
  static const _channel = MethodChannel('cz.vit.skolni_planovac/update');

  File? _file;
  String? _fileVersion;

  Updater(this.settings) {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'installFailed') {
          state.value = UpdateState(UpdatePhase.failed, error: call.arguments as String?);
        }
      });
    }
  }

  static ReleaseAsset? assetFor(AppRelease r) => Platform.isAndroid
      ? r.apk
      : Platform.isWindows
          ? r.windowsZip
          : null;

  Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}aktualizace').create(recursive: true);
  }

  /// Stáhne novou verzi. Samo jen mimo mobilní data, ručně ([manual]) vždy.
  Future<void> prepare({bool manual = false}) async {
    final phase = state.value.phase;
    if (phase == UpdatePhase.downloading || phase == UpdatePhase.installing) return;
    final release = availableUpdate(settings);
    if (release == null) {
      await _cleanUp();
      return;
    }
    if (_file != null && _fileVersion == release.version) return;
    final asset = assetFor(release);
    if (asset == null) {
      if (manual) {
        state.value = const UpdateState(UpdatePhase.failed,
            error: 'Vydání nemá soubor pro toto zařízení, stáhni ho z GitHubu.');
      }
      return;
    }
    if (!manual) {
      if (!settings.autoUpdate) return;
      if (Platform.isAndroid && await _channel.invokeMethod<bool>('isMetered') != false) return;
    }
    state.value = const UpdateState(UpdatePhase.downloading);
    try {
      final dir = await _dir();
      // Staré stažené verze už nejsou potřeba.
      await for (final f in dir.list()) {
        if (f is File && !f.path.endsWith(asset.name)) await f.delete();
      }
      _file = await downloadAsset(asset, dir,
          token: await settings.readGithubToken(),
          onProgress: (p) => state.value = UpdateState(UpdatePhase.downloading, progress: p));
      _fileVersion = release.version;
      state.value = const UpdateState(UpdatePhase.ready);
    } on UpdateException catch (e) {
      state.value = UpdateState(UpdatePhase.failed, error: e.message);
    } catch (e) {
      debugPrint('Stažení aktualizace selhalo: $e');
      state.value =
          const UpdateState(UpdatePhase.failed, error: 'Aktualizaci se nepodařilo uložit.');
    }
  }

  bool get downloaded => _file != null;

  /// Po aktualizaci stažený soubor nezabírá místo.
  Future<void> _cleanUp() async {
    try {
      await for (final f in (await _dir()).list()) {
        if (f is File) await f.delete();
      }
    } catch (_) {
      // Uklidí se příště.
    }
  }

  /// Nainstaluje staženou verzi (Windows: aplikace se zavře a znovu otevře).
  Future<void> install() async {
    final file = _file, version = _fileVersion;
    if (file == null || version == null) return;
    state.value = const UpdateState(UpdatePhase.installing);
    try {
      await settings.setUpdateAttempted(version);
      if (Platform.isAndroid) {
        await _channel.invokeMethod<void>('install', file.path);
      } else {
        await _installWindows(file);
      }
    } on UpdateException catch (e) {
      state.value = UpdateState(UpdatePhase.failed, error: e.message);
    } catch (e) {
      debugPrint('Instalace aktualizace selhala: $e');
      state.value =
          const UpdateState(UpdatePhase.failed, error: 'Aktualizaci se nepodařilo nainstalovat.');
    }
  }

  bool get _mayInstallAlone =>
      settings.autoUpdate &&
      state.value.phase == UpdatePhase.ready &&
      _fileVersion != settings.updateAttempted;

  /// Android: aplikace je odložená – když to systém dovolí bez dotazu,
  /// nainstaluje se potichu.
  Future<void> installWhenPaused() async {
    if (!Platform.isAndroid || !_mayInstallAlone) return;
    if (await _channel.invokeMethod<bool>('canInstallSilently') == true) await install();
  }

  /// Windows: verze stažená minule se nainstaluje hned po spuštění.
  Future<void> installOnStart() async {
    if (!Platform.isWindows || !kReleaseMode || !settings.autoUpdate) return;
    final release = availableUpdate(settings);
    final asset = release == null ? null : assetFor(release);
    if (asset == null || release!.version == settings.updateAttempted) return;
    try {
      final f = File('${(await _dir()).path}${Platform.pathSeparator}${asset.name}');
      if (!await f.exists() || !await _matches(f, asset)) return;
      _file = f;
      _fileVersion = release.version;
      state.value = const UpdateState(UpdatePhase.ready);
    } catch (_) {
      return;
    }
    await install();
  }

  Future<void> _installWindows(File zip) async {
    final sep = Platform.pathSeparator;
    final exe = Platform.resolvedExecutable;
    final dst = File(exe).parent.path;
    final probe = File('$dst$sep.zapis-${DateTime.now().microsecondsSinceEpoch}');
    try {
      await probe.writeAsString('');
      await probe.delete();
    } on FileSystemException {
      throw const UpdateException(
          'Do složky s aplikací nejde zapisovat, stáhni novou verzi ručně z GitHubu.');
    }
    final work = await Directory('${(await _dir()).path}${sep}instalace').create();
    await work.delete(recursive: true); // zbytky po minulé aktualizaci
    final src = await Directory('${work.path}${sep}nova').create(recursive: true);
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final unpack =
        await Process.run('$root\\System32\\tar.exe', ['-xf', zip.path, '-C', src.path]);
    if (unpack.exitCode != 0 ||
        !await File('${src.path}$sep${exe.split(sep).last}').exists()) {
      throw const UpdateException('Stažený balíček se nepodařilo rozbalit.');
    }
    final script = File('${work.path}${sep}aktualizace.ps1');
    await script.writeAsString(windowsUpdateScript);
    await Process.start(
      '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      [
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', //
        '-File', script.path,
        '-AppPid', '$pid', '-Src', src.path, '-Dst', dst, '-Exe', exe,
        '-Backup', '${work.path}${sep}zaloha', '-Log', '${work.path}${sep}vysledek.txt',
      ],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}
