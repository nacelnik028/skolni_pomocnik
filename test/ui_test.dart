import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skolni_planovac/app/app_state.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/main.dart';
import 'package:skolni_planovac/notion/notion_client.dart';
import 'package:skolni_planovac/notion/notion_config.dart';

/// Obrazovky se vykreslí na telefonu bez přetečení. S proměnnou `UI_SHOTS`
/// (složka) se navíc uloží obrázky.
void main() {
  final shots = Platform.environment['UI_SHOTS'];

  testWidgets('Přidat, Rozvrh, Úkoly a Nastavení na telefonu', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'), (_) async => 1);
    FlutterSecureStorage.setMockInitialValues({});

    final base = nowPragueWall();
    NotionItem item(String id, String title, String tag, String code, int days) => NotionItem(
          id: id,
          title: title,
          date: addDays(dateOnly(base), days),
          start: null,
          end: null,
          tags: [tag],
          done: false,
          url: '',
          subjectPageIds: [NotionIds.fallbackSubjectPages[code]!],
          bakalariId: tag == 'Úkol' ? id : null,
        );
    SharedPreferences.setMockInitialValues({
      'upcoming_cache': jsonEncode([
        item('1', 'DÚ z ČJL – čtenářský deník s hodně dlouhým zadáním na dva řádky', 'Úkol', 'CJL', 1).toJson(),
        item('2', 'Test z PSI – DHCP', 'Test', 'PSI', 2).toJson(),
      ]),
    });

    late AppState app;
    await tester.runAsync(() async {
      if (shots != null) await _loadFonts();
      app = await AppState.create();
    });
    expect(app.settings.bakalariClassName, '2.D');
    expect(app.upcoming.length, 2);
    await tester.pumpWidget(PlanovacApp(app: app));

    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      if (shots != null) {
        await expectLater(find.byType(PlanovacApp), matchesGoldenFile('$shots/$name.png'));
      }
    }

    await shot('domu');
    if (shots != null) {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pump();
      await shot('domu_tmave');
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pump();
    }
    for (final (label, name) in [('Rozvrh', 'rozvrh'), ('Úkoly', 'ukoly'), ('Nastavení', 'nastaveni')]) {
      await tester.tap(find.descendant(
          of: find.byType(NavigationBar), matching: find.text(label)));
      await tester.pump();
      await shot(name);
    }
    await tester.scrollUntilVisible(find.text('Úkoly z rozvrhu do Notionu'), 300,
        scrollable: find.byType(Scrollable).last);
    await shot('nastaveni_ukoly');

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Úkoly')));
    await tester.pump();
    await tester.tap(find.text('Testy 1'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Test z PSI – DHCP').hitTestable(), findsOneWidget);
    expect(find.textContaining('čtenářský deník').hitTestable(), findsNothing);

    // Velké písmo a široké okno (Windows) bez přetečení, rozepsaný text zůstane.
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Domů')));
    await tester.pump();
    await tester.enterText(find.byType(TextField).hitTestable().first, 'rozepsaná věta');
    expect(app.hasUnsavedInput, isTrue);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final label in ['Domů', 'Rozvrh', 'Úkoly', 'Nastavení']) {
      await tester.tap(
          find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
      await tester.pump();
      await shot('velke_$label');
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pump();
    for (final label in ['Rozvrh', 'Úkoly', 'Nastavení', 'Domů']) {
      await tester.tap(
          find.descendant(of: find.byType(NavigationRail), matching: find.text(label)));
      await tester.pump();
      await shot('siroke_$label');
    }
    expect(find.text('rozepsaná věta'), findsOneWidget);

    app.settings.latestReleaseJson =
        '{"version":"99.0.0","url":"https://github.com/nacelnik028/skolni_pomocnik/releases/tag/v99.0.0","assets":[]}';
    await tester.pumpWidget(PlanovacApp(key: UniqueKey(), app: app));
    expect(find.text('Je tu verze 99.0.0').hitTestable(), findsOneWidget);
    expect(find.text('Otevřít').hitTestable(), findsOneWidget);
    await shot('aktualizace');
    await tester.pumpWidget(const SizedBox()); // zruší periodický časovač
  });
}

Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT']!;
  final dir = '$root/bin/cache/artifacts/material_fonts';
  for (final (family, file) in [
    ('Roboto', 'Roboto-Regular.ttf'),
    ('MaterialIcons', 'MaterialIcons-Regular.otf'),
  ]) {
    final bytes = await File('$dir/$file').readAsBytes();
    await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}
