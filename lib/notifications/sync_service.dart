import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../app/settings.dart';
import '../core/prague_time.dart';
import '../notion/notion_client.dart';
import '../notion/offline_queue.dart';
import 'notification_service.dart';
import 'reminders.dart';

const syncTaskName = 'planovac-sync';

class SyncResult {
  final List<NotionItem> items;
  final int flushed;
  const SyncResult(this.items, this.flushed);
}

/// Odešle offline frontu, načte nehotové položky na 14 dní a přeplánuje
/// upozornění (i pro položky přidané jinde, hotové se zruší).
Future<SyncResult?> syncNow(AppSettings settings) async {
  final token = await settings.readToken();
  if (token == null) return null;
  final client = NotionClient(token: token, version: settings.notionVersion);
  try {
    final flushed = await OfflineQueue().flush(client);
    final now = nowPragueWall();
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
    return SyncResult(items, flushed);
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
