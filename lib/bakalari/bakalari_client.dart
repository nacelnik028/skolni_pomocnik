/// Stahování veřejného rozvrhu třídy z Bakalářů.
///
/// Žádné přihlášení, hesla ani tokeny – jen veřejné stránky školy přes HTTPS.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'public_timetable.dart';

class BakalariOfflineException implements Exception {
  final Object cause;
  BakalariOfflineException(this.cause);
  @override
  String toString() => 'Bakaláři nejsou dostupní – zkus to později.';
}

/// Stažená stránka rozvrhu: data + seznam tříd.
class PublicPage {
  final Map<String, dynamic> data;
  final List<ClassOption> classes;
  const PublicPage(this.data, this.classes);

  ClassOption? get selectedClass => classes.where((c) => c.selected).firstOrNull;
}

class BakalariPublicClient {
  final http.Client _http;
  final Duration timeout;
  static const maxBytes = 4 * 1024 * 1024; // stránka má ~250 kB

  BakalariPublicClient({http.Client? httpClient, this.timeout = const Duration(seconds: 20)})
      : _http = httpClient ?? http.Client();

  /// [kind] = Permanent / Actual / Next.
  Future<PublicPage> fetch(PublicClassRef ref, String kind) async {
    final uri = ref.page(kind);
    if (uri.scheme != 'https') {
      throw PublicTimetableException('Rozvrh se stahuje jen přes HTTPS.');
    }
    final http.StreamedResponse res;
    try {
      // Bez automatického přesměrování (nesmí nás poslat na http ani jinam).
      final req = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Accept'] = 'text/html';
      res = await _http.send(req).timeout(timeout);
    } on SocketException catch (e) {
      throw BakalariOfflineException(e);
    } on TimeoutException catch (e) {
      throw BakalariOfflineException(e);
    } on http.ClientException catch (e) {
      throw BakalariOfflineException(e);
    }
    if (res.statusCode >= 300 && res.statusCode < 400) {
      throw PublicTimetableException(
          'Bakaláři přesměrovávají jinam – zkontroluj odkaz na veřejný rozvrh.');
    }
    if (res.statusCode == 404) {
      throw PublicTimetableException('Rozvrh třídy nenalezen (404). Zkontroluj odkaz.');
    }
    if (res.statusCode != 200) {
      throw PublicTimetableException('Bakaláři vrátili chybu ${res.statusCode}.');
    }
    final bytes = <int>[];
    try {
      await for (final chunk in res.stream.timeout(timeout)) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes) {
          throw PublicTimetableException('Odpověď Bakalářů je podezřele velká.');
        }
      }
    } on TimeoutException catch (e) {
      throw BakalariOfflineException(e);
    }
    final html = utf8.decode(bytes, allowMalformed: true);
    return PublicPage(extractTimetableData(html), extractClassOptions(html));
  }

  void close() => _http.close();
}
