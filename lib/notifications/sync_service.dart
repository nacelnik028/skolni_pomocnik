import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../app/data_loader.dart';
import '../app/settings.dart';
import '../app/update_check.dart';
import '../bakalari/bakalari_client.dart';
import '../bakalari/homework_sync.dart';
import '../bakalari/public_timetable.dart';
import '../bakalari/schedule_sync.dart';
import '../core/actual_timetable.dart';
import '../core/prague_time.dart';
import '../core/schedule_news.dart';
import '../notion/notion_client.dart';
import '../notion/offline_queue.dart';
import 'notification_service.dart';
import 'reminders.dart';

const syncTaskName = 'planovac-sync';

class SyncResult {
  final List<NotionItem> items;
  final int flushed;
  final BakalariSyncReport? bakalari;
  final String? bakalariError;
  const SyncResult(this.items, this.flushed, {this.bakalari, this.bakalariError});
}

/// Krok s Bakaláři – chyba nesmí shodit synchronizaci Notionu.
Future<(BakalariSyncReport?, String?)> _bakalariStep(
    AppSettings settings, NotionClient? client, DateTime now) async {
  if (settings.bakalariUrl == null) return (null, null);
  try {
    final r = await syncBakalari(
      settings: settings,
      notion: client,
      now: now,
      loadData: () => LoadedData.load(settings),
    );
    return (r, null);
  } on BakalariOfflineException catch (e) {
    return (null, e.toString());
  } on PublicTimetableException catch (e) {
    settings.bakalariStatus = e.message;
    return (null, e.message);
  } on FormatException {
    const msg = 'Rozvrh z Bakalářů se nepodařilo přečíst.';
    settings.bakalariStatus = msg;
    return (null, msg);
  } on NotionException catch (e) {
    final msg = 'Rozvrh načten, ale úprava Notionu selhala: ${e.message}';
    settings.bakalariStatus = msg;
    return (null, msg);
  } on NotionOfflineException catch (e) {
    return (null, e.toString());
  }
}

/// Jen Bakaláři (bez Notion tokenu jen stáhne a uloží rozvrh).
Future<(BakalariSyncReport?, String?)> syncBakalariOnly(AppSettings settings) async {
  final token = await settings.readToken();
  final client =
      token == null ? null : NotionClient(token: token, version: settings.notionVersion);
  final now = nowPragueWall();
  try {
    return await _bakalariStep(settings, client, now);
  } finally {
    client?.close();
    await _show(settings, [await _scheduleStep(settings, now)]);
  }
}

/// Porovná uložený rozvrh s tím, co uživatel už ví, a vrátí text upozornění.
/// Bere uložený rozvrh, takže funguje, i když selhal zápis do Notionu.
Future<(String, String)?> _scheduleStep(AppSettings settings, DateTime now) async {
  try {
    final actual = cachedActualTimetable(settings);
    if (settings.bakalariUrl == null || actual.isEmpty) return null;
    final data = await LoadedData.load(settings);
    final (news, next) = compareSchedule(
      base: data.baseSchedule,
      actual: actual,
      dict: data.dict,
      previous: settings.knownScheduleFacts,
      now: now,
    );
    settings.knownScheduleFacts = next;
    return settings.notifyScheduleChanges ? scheduleNotice(news, now) : null;
  } catch (e) {
    debugPrint('Změny rozvrhu se nepodařilo porovnat: $e');
    return null;
  }
}

Future<void> _show(AppSettings settings, List<(String, String)?> notices) async {
  if (!settings.notificationsOnDevice) return;
  for (final n in notices.whereType<(String, String)>()) {
    await NotificationService.instance.showNow(n.$1, n.$2);
  }
}

/// Zjistí novou verzi a jednou na ni upozorní.
Future<void> updateStep(AppSettings settings, {bool force = false}) async {
  await checkForUpdate(settings, force: force);
  final u = availableUpdate(settings);
  if (u == null || settings.updateNotified == u.version) return;
  settings.updateNotified = u.version;
  await _show(settings, [('Nová verze ${u.version}', 'Otevři aplikaci a nainstaluj ji.')]);
}

/// Krok s úkoly z rozvrhu – chyba nesmí shodit zbytek synchronizace.
Future<TaskReport?> _taskStep(AppSettings settings, NotionClient notion,
    List<TimetableTask> tasks, DateTime now) async {
  if (!settings.tasksToNotion) return null;
  try {
    final data = await LoadedData.load(settings);
    return await syncTasks(
      settings: settings,
      notion: notion,
      tasks: tasks,
      now: now,
      schedule: overlayActual(data.baseSchedule, cachedActualTimetable(settings)),
      dict: data.dict,
    );
  } on NotionException catch (e) {
    settings.taskStatus = 'Zápis úkolů do Notionu selhal: ${e.message}';
  } on NotionOfflineException {
    // Zkusí se při další synchronizaci.
  }
  return null;
}

/// Text upozornění na nové úkoly (víc najednou = jedno souhrnné).
(String, String)? taskNotice(List<TimetableTask> fresh) {
  if (fresh.isEmpty) return null;
  String line(TimetableTask t) =>
      '${t.code} ${formatDateCz(t.date)}: ${taskSummary(t.text, max: 80)}';
  if (fresh.length == 1) {
    return (fresh.first.isTest ? 'Nový test v rozvrhu' : 'Nový úkol v rozvrhu', line(fresh.first));
  }
  return ('Nové úkoly a testy v rozvrhu: ${fresh.length}', fresh.take(5).map(line).join('\n'));
}

Future<void> _tail = Future.value();
Future<SyncResult?>? _waiting;

/// Odešle offline frontu, promítne rozvrh a úkoly z Bakalářů, načte nehotové
/// položky na 14 dní a přeplánuje upozornění.
///
/// Běží vždy jen jedna synchronizace (dvě současně by zapsaly totéž dvakrát);
/// volání během běhu se spojí do jedné další.
Future<SyncResult?> syncNow(AppSettings settings) {
  if (_waiting != null) return _waiting!;
  final prev = _tail;
  final f = Future<SyncResult?>(() async {
    await prev;
    _waiting = null;
    return _sync(settings);
  });
  _waiting = f;
  _tail = f.then((_) {}, onError: (_) {});
  return f;
}

Future<SyncResult?> _sync(AppSettings settings) async {
  // Synchronizace na pozadí běží v jiném isolate a mohla nastavení změnit.
  await settings.prefs.reload();
  final token = await settings.readToken();
  if (token == null) {
    await syncBakalariOnly(settings);
    return null;
  }
  final client = NotionClient(token: token, version: settings.notionVersion);
  final notices = <(String, String)?>[];
  try {
    final flushed = await OfflineQueue().flush(client);
    final now = nowPragueWall();
    final (baka, bakaErr) = await _bakalariStep(settings, client, now);
    notices.add(await _scheduleStep(settings, now));
    final tasks = baka == null ? null : await _taskStep(settings, client, baka.tasks, now);
    notices.add(taskNotice(tasks?.fresh ?? const []));
    final items = await client.upcoming(dateOnly(now), days: 14);
    settings.upcomingCacheJson = jsonEncode([for (final i in items) i.toJson()]);
    if (settings.notificationsOnDevice) {
      await NotificationService.instance.reschedule(computeReminders(
        items,
        now,
        eveningHour: settings.reminderHour,
        eveningMinute: settings.reminderMinute,
        morningForTests: settings.morningReminderForTests,
        morningHour: settings.morningHour,
        morningMinute: settings.morningMinute,
      ));
    } else {
      await NotificationService.instance.cancelAll();
    }
    return SyncResult(items, flushed, bakalari: baka, bakalariError: bakaErr);
  } finally {
    client.close();
    // Až po přeplánování (na Windows ruší i zobrazená) a i při výpadku Notionu.
    await _show(settings, notices);
  }
}

/// Položky z poslední synchronizace (od dneška dál).
List<NotionItem> cachedUpcoming(AppSettings settings, DateTime now) {
  final raw = settings.upcomingCacheJson;
  if (raw == null) return [];
  try {
    return (jsonDecode(raw) as List)
        .map((e) => NotionItem.fromJson(e as Map<String, dynamic>))
        .where((i) => i.date != null && !i.date!.isBefore(dateOnly(now)))
        .toList();
  } catch (_) {
    return [];
  }
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, data) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    try {
      final settings = await AppSettings.load();
      await updateStep(settings);
      await syncNow(settings);
      return true;
    } catch (_) {
      return false; // WorkManager to zkusí znovu
    }
  });
}

/// Android: synchronizace jednou za hodinu (WorkManager).
Future<void> registerBackgroundSync() async {
  if (!Platform.isAndroid) return;
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask(
    syncTaskName,
    syncTaskName,
    frequency: const Duration(hours: 1),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.update,
  );
}
