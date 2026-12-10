import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/draft.dart';
import '../core/prague_time.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';
import '../notion/notion_client.dart';
import '../notion/offline_queue.dart';
import '../notifications/notification_service.dart';
import '../notifications/sync_service.dart';
import 'parse_service.dart';
import 'settings.dart';

class AppState extends ChangeNotifier {
  final AppSettings settings;
  late Schedule schedule;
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

  AppState(this.settings);

  static Future<AppState> create() async {
    final s = AppState(await AppSettings.load());
    await s._init();
    return s;
  }

  Future<void> _init() async {
    defaultScheduleJson = await rootBundle.loadString('assets/rozvrh.json');
    defaultSubjectsJson = await rootBundle.loadString('assets/predmety.json');
    _loadData();
    parser = ParseService(dict, schedule);
    hasToken = await settings.readToken() != null;
    queued = await OfflineQueue().length;
  }

  void _loadData() {
    try {
      schedule = Schedule.fromJsonString(settings.scheduleJson ?? defaultScheduleJson);
    } catch (_) {
      schedule = Schedule.fromJsonString(defaultScheduleJson);
    }
    try {
      dict = SubjectDictionary.fromJsonString(settings.subjectsJson ?? defaultSubjectsJson);
    } catch (_) {
      dict = SubjectDictionary.fromJsonString(defaultSubjectsJson);
    }
    drafts = DraftBuilder(schedule, dict);
  }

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

  /// Po startu: model do paměti, předměty z Notionu, synchronizace.
  Future<void> startBackgroundWork() async {
    if (settings.useModel) {
      unawaited(parser.warmUp(settings.modelId).catchError((_) {}));
    }
    if (hasToken) {
      unawaited(refreshSubjectPages());
      unawaited(refreshUpcoming());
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
