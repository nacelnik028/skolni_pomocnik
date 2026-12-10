import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'notion_client.dart';

/// Položky, které se nepodařilo odeslat (bez internetu), se odešlou později.
class OfflineQueue {
  static const _key = 'offline_queue_v1';

  Future<List<NotionEntry>> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => NotionEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<NotionEntry> items) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  Future<void> add(NotionEntry e) async => _save([...await load(), e]);

  Future<int> get length async => (await load()).length;

  /// Odešle čekající položky. Vrací počet odeslaných.
  Future<int> flush(NotionClient client) async {
    final items = await load();
    if (items.isEmpty) return 0;
    final remaining = <NotionEntry>[];
    var sent = 0;
    for (var i = 0; i < items.length; i++) {
      try {
        await client.createPage(items[i]);
        sent++;
      } on NotionOfflineException {
        remaining.addAll(items.sublist(i));
        break;
      } on NotionException {
        // Trvalá chyba (např. validace) – nechat ve frontě, ať se neztratí.
        remaining.add(items[i]);
      }
    }
    await _save(remaining);
    return sent;
  }
}
