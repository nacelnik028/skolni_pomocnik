import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../notion/notion_config.dart';

/// Nastavení aplikace. Notion token jde jen do zabezpečeného úložiště
/// (Android Keystore / Windows DPAPI) – nikdy do kódu, gitu ani SharedPreferences.
class AppSettings {
  static const _tokenKey = 'notion_token';
  static const _secure = FlutterSecureStorage();

  final SharedPreferences prefs;
  AppSettings(this.prefs);

  static Future<AppSettings> load() async =>
      AppSettings(await SharedPreferences.getInstance());

  // --- Token -----------------------------------------------------------------
  Future<String?> readToken() async {
    try {
      final t = await _secure.read(key: _tokenKey);
      return (t == null || t.trim().isEmpty) ? null : t.trim();
    } on PlatformException {
      return null;
    }
  }

  Future<void> writeToken(String? token) async {
    if (token == null || token.trim().isEmpty) {
      await _secure.delete(key: _tokenKey);
    } else {
      await _secure.write(key: _tokenKey, value: token.trim());
    }
  }

  // --- Ostatní ---------------------------------------------------------------
  String get notionVersion =>
      prefs.getString('notion_version') ?? NotionIds.defaultVersion;
  set notionVersion(String v) => prefs.setString('notion_version', v);

  String get modelId => prefs.getString('model_id') ?? 'qwen2.5-1.5b';
  set modelId(String v) => prefs.setString('model_id', v);

  bool get useModel => prefs.getBool('use_model') ?? true;
  set useModel(bool v) => prefs.setBool('use_model', v);

  /// Výchozí: upozornění jen na Androidu (aby nechodila dvakrát).
  bool get notificationsOnDevice =>
      prefs.getBool('notify_on_device') ?? Platform.isAndroid;
  set notificationsOnDevice(bool v) => prefs.setBool('notify_on_device', v);

  int get reminderHour => prefs.getInt('reminder_hour') ?? 18;
  int get reminderMinute => prefs.getInt('reminder_minute') ?? 0;
  void setReminderTime(int h, int m) {
    prefs.setInt('reminder_hour', h);
    prefs.setInt('reminder_minute', m);
  }

  bool get morningReminderForTests => prefs.getBool('morning_tests') ?? false;
  set morningReminderForTests(bool v) => prefs.setBool('morning_tests', v);

  int get morningHour => prefs.getInt('morning_hour') ?? 7;
  int get morningMinute => prefs.getInt('morning_minute') ?? 0;
  void setMorningTime(int h, int m) {
    prefs.setInt('morning_hour', h);
    prefs.setInt('morning_minute', m);
  }

  /// Uživatelské úpravy JSON (null = výchozí z assets).
  String? get scheduleJson => prefs.getString('schedule_json');
  set scheduleJson(String? v) =>
      v == null ? prefs.remove('schedule_json') : prefs.setString('schedule_json', v);

  String? get subjectsJson => prefs.getString('subjects_json');
  set subjectsJson(String? v) =>
      v == null ? prefs.remove('subjects_json') : prefs.setString('subjects_json', v);

  /// Mezipaměť kód předmětu → ID stránky ze „Zápisy 2.D“.
  Map<String, String> get subjectPages {
    final raw = prefs.getStringList('subject_pages') ?? const [];
    final m = <String, String>{};
    for (final e in raw) {
      final i = e.indexOf('=');
      if (i > 0) m[e.substring(0, i)] = e.substring(i + 1);
    }
    return m.isEmpty ? Map.of(NotionIds.fallbackSubjectPages) : m;
  }

  set subjectPages(Map<String, String> m) => prefs.setStringList(
      'subject_pages', m.entries.map((e) => '${e.key}=${e.value}').toList());

  bool get batteryAsked => prefs.getBool('battery_asked') ?? false;
  set batteryAsked(bool v) => prefs.setBool('battery_asked', v);
}
