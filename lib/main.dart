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
import 'ui/timetable_page.dart';
import 'ui/upcoming_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  prague; // inicializace časových zón
  final app = await AppState.create();
  await app.updater.installOnStart(); // Windows: aplikace se případně restartuje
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
  Timer? _timer;

  /// Obrazovky si při změně šířky okna nechají rozepsaný text.
  final _pages = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Otevřená aplikace (hlavně na Windows, kde není synchronizace na pozadí).
    _timer = Timer.periodic(
        const Duration(minutes: 30), (_) => unawaited(widget.app.refreshAll()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.app.refreshAll());
    if (state == AppLifecycleState.paused && !widget.app.hasUnsavedInput) {
      unawaited(widget.app.updater.installWhenPaused());
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final pages = [
          HomePage(app: widget.app, onOpenTimetable: () => setState(() => _tab = 1)),
          TimetablePage(app: widget.app),
          UpcomingPage(app: widget.app),
          SettingsPage(app: widget.app),
        ];
        final count = widget.app.upcoming.length;
        Widget badge(IconData icon) => Badge(
            isLabelVisible: count > 0, label: Text('$count'), child: Icon(icon));
        final tabs = [
          ('Domů', const Icon(Icons.home_outlined), const Icon(Icons.home_rounded)),
          (
            'Rozvrh',
            const Icon(Icons.calendar_view_day_outlined),
            const Icon(Icons.calendar_view_day_rounded)
          ),
          ('Úkoly', badge(Icons.task_alt_outlined), badge(Icons.task_alt_rounded)),
          ('Nastavení', const Icon(Icons.settings_outlined), const Icon(Icons.settings_rounded)),
        ];
        void select(int i) => setState(() => _tab = i);
        final body = IndexedStack(key: _pages, index: _tab, children: pages);
        // Široké okno (Windows) má navigaci vlevo.
        if (MediaQuery.sizeOf(context).width >= 760) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: _tab,
                  onDestinationSelected: select,
                  labelType: NavigationRailLabelType.all,
                  minWidth: 92,
                  groupAlignment: -0.9,
                  destinations: [
                    for (final (label, icon, selected) in tabs)
                      NavigationRailDestination(
                        icon: icon,
                        selectedIcon: selected,
                        label: Text(label),
                        padding: const EdgeInsets.symmetric(vertical: 6),
                      ),
                  ],
                ),
                Expanded(child: body),
              ],
            ),
          );
        }
        return Scaffold(
          body: body,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: select,
            destinations: [
              for (final (label, icon, selected) in tabs)
                NavigationDestination(icon: icon, selectedIcon: selected, label: label),
            ],
          ),
        );
      },
    );
  }
}
