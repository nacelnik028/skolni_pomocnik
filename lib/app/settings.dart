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

  // --- Bakaláři (veřejný rozvrh, bez přihlášení) ---------------------------
  /// Adresa Bakalářů školy, např. https://bakalari.skola.cz/bakaweb.
  String? get bakalariUrl => prefs.getString('bakalari_url');
  set bakalariUrl(String? v) =>
      v == null ? prefs.remove('bakalari_url') : prefs.setString('bakalari_url', v);

  /// Třída tak, jak byla zadaná (např. „2.D“), a školní rok zadání (2026 = 2026/27).
  /// V dalších letech se ročník posune sám (3.D, 4.D …).
  String? get bakalariClassName => prefs.getString('bakalari_class_name');
  int get bakalariClassYear => prefs.getInt('bakalari_class_year') ?? 0;
  void setBakalariClass(String name, int schoolYear) {
    prefs.setString('bakalari_class_name', name);
    prefs.setInt('bakalari_class_year', schoolYear);
  }

  /// Poslední známé ID třídy v Bakalářích (dohledává se podle názvu).
  String? get bakalariClassId => prefs.getString('bakalari_class_id');
  set bakalariClassId(String? v) => v == null
      ? prefs.remove('bakalari_class_id')
      : prefs.setString('bakalari_class_id', v);

  /// Moje skupiny (např. „1“). Celotřídní hodiny platí vždy.
  List<String> get bakalariGroups => prefs.getStringList('bakalari_groups') ?? const [];
  set bakalariGroups(List<String> v) => prefs.setStringList('bakalari_groups', v);

  /// Skupiny nalezené ve stálém rozvrhu (pro výběr v nastavení).
  List<String> get bakalariKnownGroups =>
      prefs.getStringList('bakalari_known_groups') ?? const [];
  set bakalariKnownGroups(List<String> v) => prefs.setStringList('bakalari_known_groups', v);

  /// Stálý rozvrh z Bakalářů (JSON pole položek jako `hodiny` v rozvrh.json).
  String? get permanentLessonsJson => prefs.getString('permanent_lessons');
  set permanentLessonsJson(String? v) => v == null
      ? prefs.remove('permanent_lessons')
      : prefs.setString('permanent_lessons', v);

  /// Učitelé ze stálého rozvrhu (JSON pole jako `ucitele` v rozvrh.json).
  String? get permanentTeachersJson => prefs.getString('permanent_teachers');
  set permanentTeachersJson(String? v) => v == null
      ? prefs.remove('permanent_teachers')
      : prefs.setString('permanent_teachers', v);

  void clearBakalari() {
    for (final k in [
      'bakalari_url',
      'bakalari_class_name',
      'bakalari_class_year',
      'bakalari_class_id',
      'bakalari_groups',
      'bakalari_known_groups',
      'permanent_lessons',
      'permanent_teachers',
      'actual_timetable',
      'bakalari_status',
    ]) {
      prefs.remove(k);
    }
  }

  /// Přesouvat testy a zapisovat změny rozvrhu do Notionu.
  bool get bakalariAdjustNotion => prefs.getBool('bakalari_adjust_notion') ?? true;
  set bakalariAdjustNotion(bool v) => prefs.setBool('bakalari_adjust_notion', v);

  /// Poslední stažený skutečný rozvrh (JSON z `ActualTimetable`).
  String? get actualTimetableJson => prefs.getString('actual_timetable');
  set actualTimetableJson(String? v) => v == null
      ? prefs.remove('actual_timetable')
      : prefs.setString('actual_timetable', v);

  /// Výsledek poslední synchronizace s Bakaláři (text pro nastavení).
  String? get bakalariStatus => prefs.getString('bakalari_status');
  set bakalariStatus(String? v) =>
      v == null ? prefs.remove('bakalari_status') : prefs.setString('bakalari_status', v);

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
