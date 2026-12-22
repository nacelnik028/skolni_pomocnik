import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../llm/model_manager.dart';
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

  // --- Úkoly z veřejného rozvrhu -------------------------------------------
  /// Zapisovat úkoly a testy z rozvrhu do Notionu.
  bool get tasksToNotion => prefs.getBool('tasks_to_notion') ?? true;
  set tasksToNotion(bool v) => prefs.setBool('tasks_to_notion', v);

  String? get taskStatus => prefs.getString('tasks_status');
  set taskStatus(String? v) =>
      v == null ? prefs.remove('tasks_status') : prefs.setString('tasks_status', v);

  /// Už zpracované úkoly: ID → den (ISO).
  Map<String, String> get knownTasks {
    try {
      return Map<String, String>.from(jsonDecode(prefs.getString('tasks_known') ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  set knownTasks(Map<String, String> v) => prefs.setString('tasks_known', jsonEncode(v));

  // --- Upozornění na změnu rozvrhu -----------------------------------------
  bool get notifyScheduleChanges => prefs.getBool('notify_schedule') ?? true;
  set notifyScheduleChanges(bool v) => prefs.setBool('notify_schedule', v);

  /// Změny, o kterých uživatel už ví (den → klíče). Null = ještě nic uloženo.
  Map<String, Set<String>>? get knownScheduleFacts {
    final raw = prefs.getString('schedule_facts');
    if (raw == null) return null;
    try {
      return {
        for (final e in (jsonDecode(raw) as Map).entries)
          e.key as String: (e.value as List).cast<String>().toSet(),
      };
    } catch (_) {
      return null;
    }
  }

  set knownScheduleFacts(Map<String, Set<String>>? v) => v == null
      ? prefs.remove('schedule_facts')
      : prefs.setString(
          'schedule_facts', jsonEncode({for (final e in v.entries) e.key: e.value.toList()}));

  // --- Nová verze -----------------------------------------------------------
  static const _githubKey = 'github_token';

  /// Token jen pro čtení, potřeba jen u soukromého repozitáře.
  Future<String?> readGithubToken() async {
    try {
      final t = (await _secure.read(key: _githubKey))?.trim();
      return t == null || t.isEmpty ? null : t;
    } on PlatformException {
      return null;
    }
  }

  Future<void> writeGithubToken(String? t) => t == null || t.trim().isEmpty
      ? _secure.delete(key: _githubKey)
      : _secure.write(key: _githubKey, value: t.trim());

  void _setOrRemove(String key, String? v) =>
      v == null ? prefs.remove(key) : prefs.setString(key, v);

  /// Aktualizovat se samo (stáhnout a nainstalovat novou verzi).
  bool get autoUpdate => prefs.getBool('auto_update') ?? true;
  set autoUpdate(bool v) => prefs.setBool('auto_update', v);

  /// Poslední známé vydání (JSON z `AppRelease`).
  String? get latestReleaseJson => prefs.getString('update_release');
  set latestReleaseJson(String? v) => _setOrRemove('update_release', v);

  /// Verze, kterou se aplikace už sama zkusila nainstalovat (podruhé jen ručně).
  String? get updateAttempted => prefs.getString('update_attempted');
  Future<void> setUpdateAttempted(String v) => prefs.setString('update_attempted', v);
  String? get updateError => prefs.getString('update_error');
  set updateError(String? v) => _setOrRemove('update_error', v);

  /// Verze, na kterou už upozornění přišlo.
  String? get updateNotified => prefs.getString('update_notified');
  set updateNotified(String? v) => _setOrRemove('update_notified', v);

  DateTime? get updateCheckedAt => DateTime.tryParse(prefs.getString('update_checked') ?? '');
  set updateCheckedAt(DateTime? v) => _setOrRemove('update_checked', v?.toIso8601String());

  /// Naposledy načtené položky z Notionu (přehled funguje i bez internetu).
  String? get upcomingCacheJson => prefs.getString('upcoming_cache');
  set upcomingCacheJson(String? v) =>
      v == null ? prefs.remove('upcoming_cache') : prefs.setString('upcoming_cache', v);

  // --- Bakaláři (veřejný rozvrh, bez přihlášení) ---------------------------
  static const defaultBakalariUrl = 'https://bakalari.spssol.cz/bakaweb';

  /// Výchozí třída 2.D (2026/27), skupina 1 – dokud ji uživatel neodpojí.
  void applyDefaultClass() {
    if (bakalariUrl != null || (prefs.getBool('bakalari_disconnected') ?? false)) return;
    bakalariUrl = defaultBakalariUrl;
    setBakalariClass('2.D', 2026);
    bakalariClassId = '39';
    bakalariGroups = const ['1'];
  }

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
  set bakalariGroups(List<String> v) {
    prefs.setStringList('bakalari_groups', v);
    knownScheduleFacts = null; // jiná skupina = jiný rozvrh, ne „změna“
  }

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
    prefs.setBool('bakalari_disconnected', true);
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
      'schedule_facts',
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

  /// Vybraný model; volba z dřívější verze se převede na doporučený.
  String get modelId => modelById(prefs.getString('model_id')).id;
  set modelId(String v) => prefs.setString('model_id', v);

  /// Slova, která se aplikace naučila z oprav předmětu (slovo → kód).
  Map<String, String> get learnedTopics {
    try {
      return Map<String, String>.from(
          jsonDecode(prefs.getString('learned_topics') ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  set learnedTopics(Map<String, String> v) => v.isEmpty
      ? prefs.remove('learned_topics')
      : prefs.setString('learned_topics', jsonEncode(v));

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
