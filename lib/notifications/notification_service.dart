import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/prague_time.dart';
import 'reminders.dart';

class NotificationService {
  static final NotificationService instance = NotificationService._();
  NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _channel = AndroidNotificationDetails(
    'pripominky',
    'Připomínky testů a úkolů',
    channelDescription: 'Upozornění den předem na testy a úkoly',
    importance: Importance.high,
    priority: Priority.high,
  );

  Future<void> init() async {
    if (_ready) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      windows: WindowsInitializationSettings(
        appName: 'Školní plánovač',
        appUserModelId: 'Vit.SkolniPlanovac',
        guid: '6f1d2c3a-8b7e-4f5a-9c2d-1e0b7a6c5d4f',
      ),
    );
    await _plugin.initialize(settings);
    _ready = true;
  }

  /// Android: oprávnění k notifikacím, přesným alarmům a výjimka z
  /// optimalizace baterie (Nothing OS jinak upozornění zdržuje).
  Future<void> requestPermissions({bool askBattery = false}) async {
    await init();
    if (!Platform.isAndroid) return;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
    if (await android?.canScheduleExactNotifications() == false) {
      await android?.requestExactAlarmsPermission();
    }
    if (askBattery) {
      final st = await Permission.ignoreBatteryOptimizations.status;
      if (!st.isGranted) await Permission.ignoreBatteryOptimizations.request();
    }
  }

  Future<bool> get batteryOptimizationDisabled async =>
      !Platform.isAndroid || await Permission.ignoreBatteryOptimizations.isGranted;

  /// Zruší všechna naplánovaná upozornění a naplánuje [reminders].
  Future<void> reschedule(List<Reminder> reminders) async {
    await init();
    if (Platform.isAndroid) {
      // Jen naplánovaná – zobrazená (změna rozvrhu, nový úkol) nechat být.
      await _plugin.cancelAllPendingNotifications();
    } else {
      await _plugin.cancelAll();
    }
    var exact = true;
    if (Platform.isAndroid) {
      exact = await _plugin
              .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin>()
              ?.canScheduleExactNotifications() ??
          false;
    }
    for (final r in reminders.take(60)) {
      try {
        await _plugin.zonedSchedule(
          r.id,
          r.title,
          r.body,
          toPragueInstant(r.at),
          const NotificationDetails(
              android: _channel, windows: WindowsNotificationDetails()),
          androidScheduleMode: exact
              ? AndroidScheduleMode.exactAllowWhileIdle
              : AndroidScheduleMode.inexactAllowWhileIdle,
        );
      } catch (e) {
        debugPrint('Upozornění se nepodařilo naplánovat: $e');
      }
    }
  }

  /// Okamžité upozornění (změna rozvrhu, nový úkol, nová verze). Mezi 22. a 6.
  /// hodinou přijde potichu. Chyba nesmí shodit synchronizaci.
  Future<void> showNow(String title, String body) async {
    final hour = nowPragueWall().hour;
    final quiet = hour >= 22 || hour < 6;
    try {
      await init();
      await _plugin.show(
        stableId('ihned#$title#$body'),
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            quiet ? 'novinky_tiche' : 'novinky',
            quiet ? 'Novinky v noci (potichu)' : 'Změny rozvrhu a nové úkoly',
            channelDescription: 'Změny rozvrhu, úkoly z rozvrhu a nová verze aplikace',
            importance: quiet ? Importance.low : Importance.high,
            priority: quiet ? Priority.low : Priority.high,
            styleInformation: BigTextStyleInformation(body),
          ),
          windows: const WindowsNotificationDetails(),
        ),
      );
    } catch (e) {
      debugPrint('Upozornění se nepodařilo zobrazit: $e');
    }
  }

  Future<void> cancelAll() async {
    await init();
    await _plugin.cancelAll();
  }
}
