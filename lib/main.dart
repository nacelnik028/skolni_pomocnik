import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app/app_state.dart';
import 'core/prague_time.dart';
import 'notifications/notification_service.dart';
import 'notifications/sync_service.dart';
import 'ui/home_page.dart';
import 'ui/settings_page.dart';
import 'ui/theme.dart';
import 'ui/upcoming_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  prague; // inicializace časových zón
  final app = await AppState.create();
  runApp(PlanovacApp(app: app));
  unawaited(_afterStart(app));
}

Future<void> _afterStart(AppState app) async {
  try {
    await NotificationService.instance.init();
    if (app.settings.notificationsOnDevice) {
      final askBattery = !app.settings.batteryAsked;
      await NotificationService.instance.requestPermissions(askBattery: askBattery);
      app.settings.batteryAsked = true;
    }
    await registerBackgroundSync();
  } catch (e) {
    debugPrint('Inicializace upozornění selhala: $e');
  }
  await app.startBackgroundWork();
}

class PlanovacApp extends StatelessWidget {
  final AppState app;
  const PlanovacApp({super.key, required this.app});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Školní plánovač',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      locale: const Locale('cs', 'CZ'),
      supportedLocales: const [Locale('cs', 'CZ')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: _Shell(app: app),
    );
  }
}

class _Shell extends StatefulWidget {
  final AppState app;
  const _Shell({required this.app});
  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with WidgetsBindingObserver {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.app.refreshUpcoming());
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final pages = [
          HomePage(app: widget.app),
          UpcomingPage(app: widget.app),
          SettingsPage(app: widget.app),
        ];
        return Scaffold(
          body: IndexedStack(index: _tab, children: pages),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.add_circle_outline),
                selectedIcon: Icon(Icons.add_circle),
                label: 'Přidat',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: widget.app.upcoming.isNotEmpty,
                  label: Text('${widget.app.upcoming.length}'),
                  child: const Icon(Icons.event_note_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: widget.app.upcoming.isNotEmpty,
                  label: Text('${widget.app.upcoming.length}'),
                  child: const Icon(Icons.event_note),
                ),
                label: 'Nadcházející',
              ),
              const NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: 'Nastavení',
              ),
            ],
          ),
        );
      },
    );
  }
}
