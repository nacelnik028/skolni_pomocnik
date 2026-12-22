import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/prague_time.dart';
import '../core/subjects.dart';
import '../core/text_utils.dart';
import 'notion_config.dart';

class NotionException implements Exception {
  final String message;
  final int? statusCode;
  final String? code;
  NotionException(this.message, {this.statusCode, this.code});
  @override
  String toString() => message;
}

/// Bez internetu → položka půjde do offline fronty.
class NotionOfflineException implements Exception {
  final Object cause;
  NotionOfflineException(this.cause);
  @override
  String toString() => 'Bez připojení k internetu ($cause)';
}

/// Položka k zápisu do „Testy & úkoly“.
class NotionEntry {
  final String title;
  final DateTime date; // nástěnný čas (Praha), 00:00
  final DateTime? start; // null = celodenní
  final DateTime? end;
  final String tag; // Test / Úkol / Projekt
  final String? subjectCode;
  final String? subjectPageId;
  final String description;
  final String originalText;
  final String? teacherName;

  /// Vlastní text stránky místo „Téma / Učitel / Zadáno“ (změny rozvrhu).
  final List<String>? customBody;

  /// ID úkolu z rozvrhu Bakalářů (proti dvojímu zápisu).
  final String? bakalariId;

  const NotionEntry({
    required this.title,
    required this.date,
    this.start,
    this.end,
    required this.tag,
    this.subjectCode,
    this.subjectPageId,
    this.description = '',
    this.originalText = '',
    this.teacherName,
    this.customBody,
    this.bakalariId,
  });

  bool get allDay => start == null;

  Map<String, dynamic> toJson() => {
        'title': title,
        'date': isoDate(date),
        'start': start?.toIso8601String(),
        'end': end?.toIso8601String(),
        'tag': tag,
        'subjectCode': subjectCode,
        'subjectPageId': subjectPageId,
        'description': description,
        'originalText': originalText,
        'teacherName': teacherName,
        if (customBody != null) 'customBody': customBody,
        if (bakalariId != null) 'bakalariId': bakalariId,
      };

  factory NotionEntry.fromJson(Map<String, dynamic> j) {
    DateTime? p(String? s) => s == null ? null : DateTime.parse(s);
    final d = DateTime.parse(j['date'] as String);
    return NotionEntry(
      title: j['title'] as String,
      date: DateTime.utc(d.year, d.month, d.day),
      start: p(j['start'] as String?),
      end: p(j['end'] as String?),
      tag: j['tag'] as String,
      subjectCode: j['subjectCode'] as String?,
      subjectPageId: j['subjectPageId'] as String?,
      description: (j['description'] as String?) ?? '',
      originalText: (j['originalText'] as String?) ?? '',
      teacherName: j['teacherName'] as String?,
      customBody: (j['customBody'] as List?)?.cast<String>(),
      bakalariId: j['bakalariId'] as String?,
    );
  }
}

/// Položka načtená z Notionu (přehled „Nadcházející“, upozornění).
class NotionItem {
  final String id;
  final String title;
  final DateTime? date; // nástěnný čas, 00:00
  final DateTime? start; // nástěnný čas
  final DateTime? end;
  final List<String> tags;
  final bool done;
  final String url;
  final List<String> subjectPageIds;

  const NotionItem({
    required this.id,
    required this.title,
    required this.date,
    required this.start,
    required this.end,
    required this.tags,
    required this.done,
    required this.url,
    required this.subjectPageIds,
    this.bakalariId,
  });

  /// ID úkolu z Bakalářů, když položku zapsala aplikace odtud.
  final String? bakalariId;

  bool get allDay => start == null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'date': date?.toIso8601String(),
        'start': start?.toIso8601String(),
        'end': end?.toIso8601String(),
        'tags': tags,
        'done': done,
        'url': url,
        'subjects': subjectPageIds,
        'bakalariId': bakalariId,
      };

  factory NotionItem.fromJson(Map<String, dynamic> j) {
    DateTime? p(String k) => j[k] == null ? null : DateTime.parse(j[k] as String);
    return NotionItem(
      id: j['id'] as String,
      title: j['title'] as String,
      date: p('date'),
      start: p('start'),
      end: p('end'),
      tags: (j['tags'] as List).cast<String>(),
      done: j['done'] as bool,
      url: j['url'] as String,
      subjectPageIds: (j['subjects'] as List).cast<String>(),
      bakalariId: j['bakalariId'] as String?,
    );
  }
}

class CreatedPage {
  final String id;
  final String url;
  const CreatedPage(this.id, this.url);
}

String _clip(String s, [int max = 1900]) =>
    s.length <= max ? s : '${s.substring(0, max)}…';

/// Tělo `POST /v1/pages` – čistá funkce, testuje se bez volání API.
Map<String, dynamic> buildCreatePageBody(
  NotionEntry e, {
  String version = NotionIds.defaultVersion,
  String dataSourceId = NotionIds.testsDataSourceId,
  String databaseId = NotionIds.testsDatabaseId,
}) {
  final date = e.allDay
      ? {'start': isoDate(e.date)}
      : {
          'start': toIsoWithPragueOffset(e.start!),
          if (e.end != null) 'end': toIsoWithPragueOffset(e.end!),
        };
  final lines = e.customBody ?? <String>[
    if (e.description.trim().isNotEmpty) 'Téma: ${e.description.trim()}',
  ];
  return {
    'parent': usesDataSource(version)
        ? {'type': 'data_source_id', 'data_source_id': dataSourceId}
        : {'type': 'database_id', 'database_id': databaseId},
    'properties': {
      NotionProps.name: {
        'title': [
          {
            'text': {'content': _clip(e.title, 200)}
          }
        ]
      },
      NotionProps.date: {'date': date},
      NotionProps.tags: {
        'multi_select': [
          {'name': e.tag}
        ]
      },
      if (e.subjectPageId != null)
        NotionProps.subject: {
          'relation': [
            {'id': e.subjectPageId}
          ]
        },
      NotionProps.done: {'checkbox': false},
      if (e.bakalariId != null)
        NotionProps.bakalariId: {
          'rich_text': [
            {
              'text': {'content': e.bakalariId}
            }
          ]
        },
    },
    if (lines.isNotEmpty)
      'children': [
        {
          'object': 'block',
          'type': 'paragraph',
          'paragraph': {
            'rich_text': [
              {
                'text': {'content': _clip(lines.join('\n'))}
              }
            ]
          }
        }
      ],
  };
}

/// Filtr pro kontrolu duplicit (stejný den + typ + předmět).
Map<String, dynamic> buildDuplicateFilter(
    DateTime date, String tag, String? subjectPageId) {
  return {
    'and': [
      {
        'property': NotionProps.date,
        'date': {'on_or_after': isoDate(date)}
      },
      {
        'property': NotionProps.date,
        'date': {'before': isoDate(addDays(date, 1))}
      },
      {
        'property': NotionProps.tags,
        'multi_select': {'contains': tag}
      },
      if (subjectPageId != null)
        {
          'property': NotionProps.subject,
          'relation': {'contains': subjectPageId}
        },
    ]
  };
}

/// Filtr nehotových položek na [days] dní dopředu.
Map<String, dynamic> buildUpcomingFilter(DateTime today, int days) => {
      'and': [
        {
          'property': NotionProps.done,
          'checkbox': {'equals': false}
        },
        {
          'property': NotionProps.date,
          'date': {'on_or_after': isoDate(today)}
        },
        {
          'property': NotionProps.date,
          'date': {'on_or_before': isoDate(addDays(today, days))}
        },
      ]
    };

/// Filtr záznamů se štítkem [tag] (i hotových) v rozsahu dní.
Map<String, dynamic> buildTagRangeFilter(String tag, DateTime from, DateTime to) => {
      'and': [
        {
          'property': NotionProps.tags,
          'multi_select': {'contains': tag}
        },
        {
          'property': NotionProps.date,
          'date': {'on_or_after': isoDate(from)}
        },
        {
          'property': NotionProps.date,
          'date': {'on_or_before': isoDate(to)}
        },
      ]
    };

/// Tělo PATCH, které přidá možnost do Tags a všechny stávající zachová.
Map<String, dynamic> buildAddTagOptionBody(
        List<Map> existing, String option, String color) =>
    {
      'properties': {
        NotionProps.tags: {
          'multi_select': {
            'options': [
              for (final o in existing)
                {
                  if (o['id'] != null) 'id': o['id'],
                  'name': o['name'],
                  if (o['color'] != null) 'color': o['color'],
                },
              {'name': option, 'color': color},
            ]
          }
        }
      }
    };

/// Notion vlastnost Date pro celodenní / časovou položku.
Map<String, dynamic> notionDateValue(DateTime date, DateTime? start, DateTime? end) =>
    start == null
        ? {'start': isoDate(date)}
        : {
            'start': toIsoWithPragueOffset(start),
            if (end != null) 'end': toIsoWithPragueOffset(end),
          };

/// Notion datum (`2026-12-16` nebo `2026-12-16T08:50:00.000+01:00`)
/// → nástěnný pražský čas. Vrací (datum, začátek|null).
(DateTime, DateTime?) parseNotionDate(String s) {
  if (s.length <= 10) {
    final d = DateTime.parse(s);
    return (DateTime.utc(d.year, d.month, d.day), null);
  }
  final instant = DateTime.parse(s).toUtc();
  final local = toPragueWallFromInstant(instant);
  return (dateOnly(local), local);
}

class NotionClient {
  final http.Client _http;
  final String token;
  final String version;
  final Duration timeout;
  final Future<void> Function(Duration) _sleep;
  static const _base = 'https://api.notion.com/v1';

  final Map<String, Map<String, String>> _propIdCache = {};

  NotionClient({
    required this.token,
    this.version = NotionIds.defaultVersion,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
    Future<void> Function(Duration)? sleep,
  })  : _http = httpClient ?? http.Client(),
        _sleep = sleep ?? Future.delayed;

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $token',
        'Notion-Version': version,
        'Content-Type': 'application/json',
      };

  Future<Map<String, dynamic>> _send(String method, String path,
      {Map<String, dynamic>? body, Map<String, List<String>>? query}) async {
    var uri = Uri.parse('$_base$path');
    if (query != null && query.isNotEmpty) {
      uri = uri.replace(queryParameters: query);
    }
    const maxAttempts = 5;
    for (var attempt = 1;; attempt++) {
      final http.Response res;
      try {
        final req = http.Request(method, uri)..headers.addAll(_headers);
        if (body != null) req.body = jsonEncode(body);
        res = await http.Response.fromStream(
            await _http.send(req).timeout(timeout));
      } on SocketException catch (e) {
        throw NotionOfflineException(e);
      } on TimeoutException catch (e) {
        throw NotionOfflineException(e);
      } on http.ClientException catch (e) {
        throw NotionOfflineException(e);
      }

      if (res.statusCode >= 200 && res.statusCode < 300) {
        return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      }
      final retryable = res.statusCode == 429 ||
          res.statusCode == 502 ||
          res.statusCode == 503 ||
          res.statusCode == 504 ||
          res.statusCode == 500;
      if (retryable && attempt < maxAttempts) {
        final ra = int.tryParse(res.headers['retry-after'] ?? '');
        final wait = ra != null
            ? Duration(seconds: ra)
            : Duration(milliseconds: 500 * (1 << (attempt - 1)));
        await _sleep(wait);
        continue;
      }
      throw _error(res);
    }
  }

  NotionException _error(http.Response res) {
    String? code;
    String? msg;
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      code = j['code'] as String?;
      msg = j['message'] as String?;
    } catch (_) {}
    final s = res.statusCode;
    final text = switch (s) {
      401 => 'Neplatný Notion token. Zkontroluj ho v nastavení.',
      403 || 404 =>
        'Integrace nemá přístup k databázi. V Notionu otevři databáze '
            '„Testy & úkoly“ a „Zápisy 2.D“ → ••• → Connections → přidej integraci.',
      429 => 'Notion je přetížený (příliš mnoho požadavků). Zkus to za chvíli.',
      400 => 'Notion odmítl požadavek: ${msg ?? code ?? 'chyba validace'}',
      _ => 'Chyba Notion API ($s): ${msg ?? code ?? ''}',
    };
    return NotionException(text, statusCode: s, code: code);
  }

  /// Název vlastnosti → ID (pro `filter_properties`, od verze 2026-12-01
  /// vrací query bez něj jen title).
  Future<Map<String, String>> propertyIds(String dataSourceId) async {
    final cached = _propIdCache[dataSourceId];
    if (cached != null) return cached;
    if (!usesDataSource(version)) return const {};
    final j = await _send('GET', '/data_sources/$dataSourceId');
    final props = (j['properties'] as Map?) ?? const {};
    final out = <String, String>{
      for (final e in props.entries)
        e.key as String: (e.value as Map)['id'] as String,
    };
    return _propIdCache[dataSourceId] = out;
  }

  Future<List<Map<String, dynamic>>> _query(
    String dataSourceId, {
    Map<String, dynamic>? filter,
    List<Map<String, dynamic>>? sorts,
    List<String> properties = const [],
    int maxPages = 5,
    String? legacyDatabaseId,
  }) async {
    final ds = usesDataSource(version);
    Map<String, List<String>>? query;
    if (ds && properties.isNotEmpty) {
      final ids = await propertyIds(dataSourceId);
      query = {
        'filter_properties': [
          for (final p in properties) ids[p] ?? p,
        ]
      };
    }
    final path = ds
        ? '/data_sources/$dataSourceId/query'
        : '/databases/${legacyDatabaseId ?? dataSourceId}/query';
    final results = <Map<String, dynamic>>[];
    String? cursor;
    for (var i = 0; i < maxPages; i++) {
      final j = await _send('POST', path,
          query: query,
          body: {
            if (filter != null) 'filter': filter,
            if (sorts != null) 'sorts': sorts,
            'page_size': 100,
            if (cursor != null) 'start_cursor': cursor,
          });
      results.addAll(
          ((j['results'] as List?) ?? const []).cast<Map<String, dynamic>>());
      if (j['has_more'] != true) break;
      cursor = j['next_cursor'] as String?;
      if (cursor == null) break;
    }
    return results;
  }

  /// Ověří token a přístup k oběma databázím.
  Future<void> checkAccess() async {
    await _query(NotionIds.testsDataSourceId,
        maxPages: 1, legacyDatabaseId: NotionIds.testsDatabaseId);
    if (usesDataSource(version)) {
      await _query(NotionIds.subjectsDataSourceId, maxPages: 1);
    }
  }

  /// Načte stránky předmětů ze „Zápisy 2.D“ → kód → page ID.
  Future<Map<String, String>> loadSubjectPages(SubjectDictionary dict) async {
    final pages = await _query(NotionIds.subjectsDataSourceId,
        properties: [NotionProps.name]);
    final out = <String, String>{};
    for (final p in pages) {
      final title = _title(p);
      final n = normalize(title).trim();
      for (final s in dict.subjects) {
        if (n == normalize(s.notionName) || n == normalize(s.code)) {
          out[s.code] = (p['id'] as String).replaceAll('-', '');
        }
      }
    }
    return out;
  }

  Future<CreatedPage> createPage(NotionEntry e) async {
    final j = await _send('POST', '/pages',
        body: buildCreatePageBody(e, version: version));
    return CreatedPage(j['id'] as String, (j['url'] as String?) ?? '');
  }

  Future<List<NotionItem>> findDuplicates(NotionEntry e) async {
    final res = await _query(
      NotionIds.testsDataSourceId,
      filter: buildDuplicateFilter(e.date, e.tag, e.subjectPageId),
      properties: _itemProps,
      maxPages: 1,
      legacyDatabaseId: NotionIds.testsDatabaseId,
    );
    return res.map(_toItem).toList();
  }

  Future<List<NotionItem>> upcoming(DateTime today, {int days = 14}) async {
    final res = await _query(
      NotionIds.testsDataSourceId,
      filter: buildUpcomingFilter(today, days),
      sorts: [
        {'property': NotionProps.date, 'direction': 'ascending'}
      ],
      properties: _itemProps,
      legacyDatabaseId: NotionIds.testsDatabaseId,
    );
    return res.map(_toItem).toList();
  }

  Future<void> setDone(String pageId, bool done) async {
    await _send('PATCH', '/pages/$pageId', body: {
      'properties': {
        NotionProps.done: {'checkbox': done}
      }
    });
  }

  /// Zajistí, že vlastnost Tags má možnost [option] (Notion ji při zápisu
  /// stránky sám nevytvoří). Existující možnosti se pošlou zpátky beze změny
  /// (s ID), jinak by je Notion smazal.
  Future<void> ensureTagOption(String option, {String color = 'red'}) async {
    final path = usesDataSource(version)
        ? '/data_sources/${NotionIds.testsDataSourceId}'
        : '/databases/${NotionIds.testsDatabaseId}';
    final j = await _send('GET', path);
    final prop = ((j['properties'] as Map?) ?? const {})[NotionProps.tags];
    if (prop is! Map || prop['multi_select'] is! Map) {
      throw NotionException('V databázi chybí vlastnost „${NotionProps.tags}“ (multi-select).');
    }
    final options = (((prop['multi_select'] as Map)['options'] as List?) ?? const []).cast<Map>();
    if (options.any((o) => o['name'] == option)) return;
    try {
      await _send('PATCH', path, body: buildAddTagOptionBody(options, option, color));
    } on NotionException catch (e) {
      throw NotionException(
          'Nepodařilo se přidat štítek „$option“ (${e.message}). '
          'Přidej ho v Notionu ručně do vlastnosti Tags.',
          statusCode: e.statusCode,
          code: e.code);
    }
  }

  /// Přidá do databáze textovou vlastnost „Bakaláři ID“, když tam není.
  /// Ostatní vlastnosti PATCH nemění.
  Future<void> ensureBakalariIdProperty() async {
    final path = usesDataSource(version)
        ? '/data_sources/${NotionIds.testsDataSourceId}'
        : '/databases/${NotionIds.testsDatabaseId}';
    final j = await _send('GET', path);
    final prop = ((j['properties'] as Map?) ?? const {})[NotionProps.bakalariId];
    if (prop is Map) {
      if (prop['type'] == 'rich_text') return;
      throw NotionException(
          'Vlastnost „${NotionProps.bakalariId}“ v Notionu musí být typu Text.');
    }
    try {
      await _send('PATCH', path, body: {
        'properties': {
          NotionProps.bakalariId: {'rich_text': <String, dynamic>{}}
        }
      });
    } on NotionException catch (e) {
      throw NotionException(
          'Nepodařilo se přidat vlastnost „${NotionProps.bakalariId}“ (${e.message}). '
          'Přidej ji v databázi „Testy & úkoly“ ručně jako Text.',
          statusCode: e.statusCode,
          code: e.code);
    }
    _propIdCache.remove(NotionIds.testsDataSourceId);
  }

  /// Stránky (i hotové) podle ID úkolu z Bakalářů.
  Future<Map<String, NotionItem>> itemsByBakalariId(List<String> ids) async {
    final out = <String, NotionItem>{};
    for (var i = 0; i < ids.length; i += 50) {
      final part = ids.sublist(i, i + 50 > ids.length ? ids.length : i + 50);
      final res = await _query(
        NotionIds.testsDataSourceId,
        filter: {
          'or': [
            for (final id in part)
              {
                'property': NotionProps.bakalariId,
                'rich_text': {'equals': id}
              },
          ]
        },
        properties: [..._itemProps, NotionProps.bakalariId],
        legacyDatabaseId: NotionIds.testsDatabaseId,
      );
      for (final it in res.map(_toItem)) {
        if (it.bakalariId != null) out.putIfAbsent(it.bakalariId!, () => it);
      }
    }
    return out;
  }

  /// Záznamy se štítkem [tag] v rozsahu dní (včetně hotových).
  Future<List<NotionItem>> itemsWithTag(String tag, DateTime from, DateTime to) async {
    final res = await _query(
      NotionIds.testsDataSourceId,
      filter: buildTagRangeFilter(tag, from, to),
      properties: _itemProps,
      legacyDatabaseId: NotionIds.testsDatabaseId,
    );
    return res.map(_toItem).toList();
  }

  /// Změní datum položky (přesun na jinou hodinu / den).
  Future<void> setDate(String pageId, DateTime date, DateTime? start, DateTime? end) async {
    await _send('PATCH', '/pages/$pageId', body: {
      'properties': {
        NotionProps.date: {'date': notionDateValue(date, start, end)}
      }
    });
  }

  /// Připíše na konec stránky odstavec textu.
  Future<void> appendParagraph(String pageId, String text) async {
    await _send('PATCH', '/blocks/$pageId/children', body: {
      'children': [
        {
          'object': 'block',
          'type': 'paragraph',
          'paragraph': {
            'rich_text': [
              {
                'text': {'content': _clip(text)}
              }
            ]
          }
        }
      ]
    });
  }

  /// Přesune stránku do koše (dá se v Notionu obnovit).
  Future<void> trashPage(String pageId) async {
    await _send('PATCH', '/pages/$pageId',
        body: usesDataSource(version) ? {'in_trash': true} : {'archived': true});
  }

  static const _itemProps = [
    NotionProps.name,
    NotionProps.date,
    NotionProps.tags,
    NotionProps.subject,
    NotionProps.done,
  ];

  static String _title(Map<String, dynamic> page) {
    final props = (page['properties'] as Map?) ?? const {};
    for (final v in props.values) {
      if (v is Map && v['type'] == 'title') {
        return ((v['title'] as List?) ?? const [])
            .map((t) => (t as Map)['plain_text'] ?? '')
            .join();
      }
    }
    return '';
  }

  static NotionItem _toItem(Map<String, dynamic> p) {
    final props = (p['properties'] as Map?) ?? const {};
    DateTime? date, start, end;
    final d = props[NotionProps.date];
    if (d is Map && d['date'] is Map) {
      final s = d['date']['start'] as String?;
      if (s != null) {
        final parsed = parseNotionDate(s);
        date = parsed.$1;
        start = parsed.$2;
      }
      final e = d['date']['end'] as String?;
      if (e != null && e.length > 10) end = parseNotionDate(e).$2;
    }
    final tags = <String>[];
    final t = props[NotionProps.tags];
    if (t is Map && t['multi_select'] is List) {
      for (final o in t['multi_select'] as List) {
        tags.add((o as Map)['name'] as String);
      }
    }
    final rel = <String>[];
    final r = props[NotionProps.subject];
    if (r is Map && r['relation'] is List) {
      for (final o in r['relation'] as List) {
        rel.add(((o as Map)['id'] as String).replaceAll('-', ''));
      }
    }
    final done = props[NotionProps.done];
    final bk = props[NotionProps.bakalariId];
    final bkId = bk is Map && bk['rich_text'] is List
        ? (bk['rich_text'] as List).map((t) => (t as Map)['plain_text'] ?? '').join().trim()
        : '';
    return NotionItem(
      id: p['id'] as String,
      title: _title(p),
      date: date,
      start: start,
      end: end,
      tags: tags,
      done: done is Map && done['checkbox'] == true,
      url: (p['url'] as String?) ?? '',
      subjectPageIds: rel,
      bakalariId: bkId.isEmpty ? null : bkId,
    );
  }

  void close() => _http.close();
}
