import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../bakalari/schedule_sync.dart' as connect;
import '../core/learned.dart';
import '../core/actual_timetable.dart';
import '../core/day_view.dart';
import '../core/draft.dart';
import '../core/prague_time.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';
import '../notion/notion_client.dart';
import '../notion/offline_queue.dart';
import '../notifications/notification_service.dart';
import '../notifications/sync_service.dart';
import 'data_loader.dart';
import 'parse_service.dart';
import 'settings.dart';
import 'update_check.dart';
import 'updater.dart';

class AppState extends ChangeNotifier {
  final AppSettings settings;
  /// Rozvrh se změnami z Bakalářů (pro resolver).
  late Schedule schedule;

  /// Stálý rozvrh z `rozvrh.json`.
  late Schedule baseSchedule;
  ActualTimetable actual = ActualTimetable.empty;
  bool syncingBakalari = false;
  late SubjectDictionary dict;
  late ParseService parser;
  late DraftBuilder drafts;
  late String defaultScheduleJson;
  late String defaultSubjectsJson;

  bool hasToken = false;
  List<NotionItem> upcoming = [];
  bool loadingUpcoming = false;
  String? upcomingError;
  int queued = 0;
  DateTime? lastSync;

  late final updater = Updater(settings);

  /// Rozepsaný text nebo neuložené návrhy – aplikace se teď nesmí sama restartovat.
  bool hasUnsavedInput = false;

  AppState(this.settings);

  static Future<AppState> create() async {
    final s = AppState(await AppSettings.load());
    await s._init();
    return s;
  }

  Future<void> _init() async {
    defaultScheduleJson = await rootBundle.loadString('assets/rozvrh.json');
    defaultSubjectsJson = await rootBundle.loadString('assets/predmety.json');
    settings.applyDefaultClass();
    _loadData();
    upcoming = cachedUpcoming(settings, now());
    parser = ParseService(dict, schedule);
    hasToken = await settings.readToken() != null;
    queued = await OfflineQueue().length;
  }

  void _loadData() {
    final data =
        LoadedData.fromStrings(settings, defaultScheduleJson, defaultSubjectsJson);
    baseSchedule = data.baseSchedule;
    dict = data.dict;
    actual = cachedActualTimetable(settings);
    schedule = overlayActual(baseSchedule, actual);
    drafts = DraftBuilder(schedule, dict);
  }

  /// Po stažení nového rozvrhu z Bakalářů.
  void _reloadActual() {
    _loadData(); // stálý rozvrh z Bakalářů se mohl změnit
    parser.update(dict, schedule);
  }

  DayView dayView(DateTime day) => buildDayView(
        day: day,
        schedule: schedule,
        actual: actual,
        items: upcoming,
        subjectPages: settings.subjectPages,
      );

  /// Novější verze na GitHubu (null = nic nového).
  AppRelease? get update => availableUpdate(settings);

  Future<void> checkUpdate({bool force = false}) async {
    await updateStep(settings, force: force);
    notifyListeners();
    await updater.prepare();
  }

  bool get busy => loadingUpcoming || syncingBakalari;

  /// Obnoví všechno, co jde (bez Notion tokenu aspoň rozvrh).
  Future<void> refreshAll() async {
    unawaited(checkUpdate());
    if (hasToken) {
      await refreshUpcoming();
    } else {
      await syncBakalariNow();
    }
  }

  bool get hasBakalari => settings.bakalariUrl != null;

  /// Připojí veřejný rozvrh třídy (odkaz z webu školy, bez hesla).
  Future<connect.BakalariConnectInfo> connectBakalari(String link) async {
    final info = await connect.connectBakalari(
      settings: settings,
      link: link,
      currentSchedule: baseSchedule,
      dict: dict,
      now: now(),
    );
    notifyListeners();
    await syncBakalariNow();
    return info;
  }

  /// Změna skupin – stálý rozvrh se stáhne znovu.
  Future<void> setBakalariGroups(Set<String> groups) async {
    settings.bakalariGroups = groups.toList()..sort();
    notifyListeners();
    await syncBakalariNow();
  }

  Future<void> disconnectBakalari() async {
    settings.clearBakalari();
    _loadData();
    parser.update(dict, schedule);
    notifyListeners();
  }

  /// Stáhne rozvrh z Bakalářů, upraví Notion a obnoví přehled.
  Future<String?> syncBakalariNow() async {
    if (!hasBakalari) return null;
    syncingBakalari = true;
    notifyListeners();
    try {
      if (hasToken) {
        await refreshUpcoming();
        return lastBakalariError;
      }
      final (_, err) = await syncBakalariOnly(settings);
      _reloadActual();
      return err;
    } finally {
      syncingBakalari = false;
      notifyListeners();
    }
  }

  String? lastBakalariError;

  /// Uloží upravený rozvrh / slovník (po validaci).
  void updateData({String? scheduleJson, String? subjectsJson, bool reset = false}) {
    if (reset) {
      settings.scheduleJson = null;
      settings.subjectsJson = null;
    }
    if (scheduleJson != null) {
      Schedule.fromJsonString(scheduleJson); // vyhodí FormatException
      settings.scheduleJson = scheduleJson;
    }
    if (subjectsJson != null) {
      SubjectDictionary.fromJsonString(subjectsJson);
      settings.subjectsJson = subjectsJson;
    }
    _loadData();
    parser.update(dict, schedule);
    notifyListeners();
  }

  /// Uživatel potvrdil předmět, který věta neříkala: příště se pozná sám.
  void learnSubject(String topic, String code) {
    final next = learnTopics(settings.learnedTopics, topic, code, dict);
    if (mapEquals(next, settings.learnedTopics)) return;
    settings.learnedTopics = next;
    _loadData();
    parser.update(dict, schedule);
    notifyListeners();
  }

  void forgetLearned() {
    settings.learnedTopics = {};
    _loadData();
    parser.update(dict, schedule);
    notifyListeners();
  }

  /// Po startu: model do paměti, předměty z Notionu, synchronizace.
  Future<void> startBackgroundWork() async {
    unawaited(checkUpdate());
    if (settings.useModel) {
      unawaited(parser.warmUp(settings.modelId).catchError((_) {}));
    } else {
      unawaited(parser.refreshStatus(useModel: false, modelId: settings.modelId));
    }
    if (hasToken) {
      unawaited(refreshSubjectPages());
      unawaited(refreshUpcoming());
    } else if (hasBakalari) {
      unawaited(syncBakalariNow());
    }
  }

  Future<NotionClient?> client() async {
    final t = await settings.readToken();
    if (t == null) return null;
    return NotionClient(token: t, version: settings.notionVersion);
  }

  Future<void> setToken(String? token) async {
    await settings.writeToken(token);
    hasToken = token != null && token.trim().isNotEmpty;
    notifyListeners();
    if (hasToken) {
      unawaited(refreshSubjectPages());
      unawaited(refreshUpcoming());
    }
  }

  Future<void> refreshSubjectPages() async {
    final c = await client();
    if (c == null) return;
    try {
      final m = await c.loadSubjectPages(dict);
      if (m.isNotEmpty) settings.subjectPages = m;
    } catch (e) {
      debugPrint('Předměty z Notionu nenačteny, použije se záloha: $e');
    } finally {
      c.close();
    }
  }

  Future<void> refreshUpcoming() async {
    if (!hasToken) return;
    loadingUpcoming = true;
    upcomingError = null;
    notifyListeners();
    try {
      final r = await syncNow(settings);
      if (r != null) {
        upcoming = r.items;
        lastSync = DateTime.now();
        lastBakalariError = r.bakalariError;
        if (r.bakalari != null) _reloadActual();
      }
    } on NotionOfflineException {
      upcomingError = 'Bez připojení – zobrazuji poslední načtené položky.';
    } catch (e) {
      upcomingError = e.toString();
    } finally {
      queued = await OfflineQueue().length;
      loadingUpcoming = false;
      notifyListeners();
    }
  }

  Future<void> setDone(NotionItem item, bool done) async {
    final c = await client();
    if (c == null) return;
    try {
      await c.setDone(item.id, done);
      upcoming = upcoming.where((x) => x.id != item.id).toList();
      notifyListeners();
      unawaited(refreshUpcoming());
    } finally {
      c.close();
    }
  }

  Future<void> rescheduleNotifications() async {
    if (!settings.notificationsOnDevice) {
      await NotificationService.instance.cancelAll();
      return;
    }
    await refreshUpcoming();
  }

  DateTime now() => nowPragueWall();

  Future<void> updateQueueCount() async {
    queued = await OfflineQueue().length;
    notifyListeners();
  }
}
