import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../app/data_loader.dart';
import '../app/settings.dart';
import '../bakalari/bakalari_client.dart';
import '../bakalari/public_timetable.dart';
import '../bakalari/schedule_sync.dart';
import '../core/prague_time.dart';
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
  try {
    return await _bakalariStep(settings, client, nowPragueWall());
  } finally {
    client?.close();
  }
}

/// Odešle offline frontu, načte nehotové položky na 14 dní a přeplánuje
/// upozornění (i pro položky přidané jinde, hotové se zruší).
Future<SyncResult?> syncNow(AppSettings settings) async {
  final token = await settings.readToken();
  if (token == null) {
    await syncBakalariOnly(settings);
    return null;
  }
  final client = NotionClient(token: token, version: settings.notionVersion);
  try {
    final flushed = await OfflineQueue().flush(client);
    final now = nowPragueWall();
    final (baka, bakaErr) = await _bakalariStep(settings, client, now);
    final items = await client.upcoming(dateOnly(now), days: 14);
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
  }
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, data) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    try {
      await syncNow(await AppSettings.load());
      return true;
    } catch (_) {
      return false; // WorkManager to zkusí znovu
    }
  });
}

/// Android: synchronizace jednou za 4 hodiny (WorkManager).
Future<void> registerBackgroundSync() async {
  if (!Platform.isAndroid) return;
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask(
    syncTaskName,
    syncTaskName,
    frequency: const Duration(hours: 4),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.keep,
  );
}
