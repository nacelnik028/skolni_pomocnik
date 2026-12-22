/// Hlášení nové verze podle posledního vydání na GitHubu.
///
/// Soukromý repozitář vydání bez tokenu neukáže – pak je potřeba v nastavení
/// vložit token jen pro čtení. Stažení a instalaci řeší `updater.dart`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'settings.dart';

/// Verze aplikace (test hlídá shodu s pubspec.yaml).
const appVersion = '1.2.0';

const _repo = 'nacelnik028/skolni_pomocnik';
const releasesPage = 'https://github.com/$_repo/releases/latest';

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);
  @override
  String toString() => message;
}

/// Soubor vydání (APK / ZIP pro Windows) s otiskem, který dopočítal GitHub.
class ReleaseAsset {
  final String name;
  final String apiUrl;
  final int size;
  final String sha256;
  const ReleaseAsset(this.name, this.apiUrl, this.size, this.sha256);
}

class AppRelease {
  final String version; // „1.3.0“
  final String url; // stránka vydání
  final List<ReleaseAsset> assets;
  const AppRelease(this.version, this.url, [this.assets = const []]);

  ReleaseAsset? get apk => assets.where((a) => a.name.endsWith('.apk')).firstOrNull;
  ReleaseAsset? get windowsZip =>
      assets.where((a) => a.name.endsWith('-windows.zip')).firstOrNull;

  String toJsonString() => jsonEncode({
        'version': version,
        'url': url,
        'assets': [
          for (final a in assets)
            {'name': a.name, 'url': a.apiUrl, 'size': a.size, 'digest': 'sha256:${a.sha256}'},
        ],
      });

  static AppRelease? tryParse(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return AppRelease(j['version'] as String, j['url'] as String, _assets(j['assets']));
    } catch (_) {
      return null;
    }
  }
}

/// Jen soubory z tohoto repozitáře, s bezpečným názvem a s otiskem SHA-256.
List<ReleaseAsset> _assets(Object? raw) => [
      for (final a in (raw as List?) ?? const [])
        if (a is Map &&
            a['name'] is String &&
            RegExp(r'^[\w.-]+$').hasMatch(a['name'] as String) &&
            a['url'] is String &&
            (a['url'] as String).startsWith('https://api.github.com/repos/$_repo/releases/assets/') &&
            a['size'] is int &&
            a['digest'] is String &&
            RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(a['digest'] as String))
          ReleaseAsset(a['name'] as String, a['url'] as String, a['size'] as int,
              (a['digest'] as String).substring(7)),
    ];

List<int>? _parts(String v) {
  final m = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)').firstMatch(v.trim());
  return m == null ? null : [for (var i = 1; i <= 3; i++) int.parse(m.group(i)!)];
}

/// Je [candidate] novější než [current]? Nečitelná verze → ne.
bool isNewer(String candidate, String current) {
  final a = _parts(candidate), b = _parts(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

Future<AppRelease> fetchLatestRelease({String? token, http.Client? httpClient}) async {
  final client = httpClient ?? http.Client();
  try {
    final req = http.Request('GET', Uri.https('api.github.com', '/repos/$_repo/releases/latest'))
      ..followRedirects = false // token nesmí odejít jinam
      ..headers['Accept'] = 'application/vnd.github+json'
      ..headers['User-Agent'] = 'skolni-planovac';
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    final http.Response res;
    try {
      res = await http.Response.fromStream(
          await client.send(req).timeout(const Duration(seconds: 15)));
    } on SocketException {
      throw const UpdateException('Bez připojení k internetu.');
    } on TimeoutException {
      throw const UpdateException('GitHub neodpovídá, zkus to později.');
    } on http.ClientException {
      throw const UpdateException('Bez připojení k internetu.');
    }
    switch (res.statusCode) {
      case 200:
        break;
      case 401:
        throw const UpdateException('GitHub token neplatí nebo vypršel.');
      case 404:
        throw UpdateException(token == null
            ? 'Repozitář na GitHubu je soukromý. Vlož token jen pro čtení.'
            : 'GitHub token nemá k repozitáři přístup.');
      default:
        throw UpdateException('GitHub vrátil chybu ${res.statusCode}, zkus to později.');
    }
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final parts = _parts(j['tag_name'] as String);
      if (parts == null) throw const FormatException();
      final url = j['html_url'];
      return AppRelease(
          parts.join('.'),
          url is String && url.startsWith('https://github.com/$_repo/releases/')
              ? url
              : releasesPage,
          _assets(j['assets']));
    } catch (_) {
      throw const UpdateException('Odpověď GitHubu se nepodařilo přečíst.');
    }
  } finally {
    if (httpClient == null) client.close();
  }
}

/// Známá novější verze než ta, která běží.
AppRelease? availableUpdate(AppSettings s) {
  final r = AppRelease.tryParse(s.latestReleaseJson);
  return r != null && isNewer(r.version, appVersion) ? r : null;
}

/// Zeptá se GitHubu nejvýš jednou za 12 hodin ([force] = hned) a výsledek uloží.
Future<void> checkForUpdate(AppSettings s, {bool force = false, http.Client? httpClient}) async {
  final now = DateTime.now();
  final last = s.updateCheckedAt;
  if (!force && last != null && now.difference(last).abs() < const Duration(hours: 12)) return;
  try {
    final r = await fetchLatestRelease(token: await s.readGithubToken(), httpClient: httpClient);
    s.latestReleaseJson = r.toJsonString();
    s.updateError = null;
  } on UpdateException catch (e) {
    s.updateError = e.message;
  }
  s.updateCheckedAt = now;
}
