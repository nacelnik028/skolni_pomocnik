import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_state.dart';
import '../app/update_check.dart';
import '../bakalari/bakalari_client.dart';
import '../bakalari/public_timetable.dart';
import '../llm/model_manager.dart';
import '../notion/notion_client.dart';
import '../notion/offline_queue.dart';
import '../notifications/notification_service.dart';
import 'model_status.dart';
import 'theme.dart';
import 'update_card.dart';

class SettingsPage extends StatefulWidget {
  final AppState app;
  const SettingsPage({super.key, required this.app});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppState get app => widget.app;
  final _token = TextEditingController();
  late final _version = TextEditingController(text: app.settings.notionVersion);
  bool _obscure = true;
  String? _tokenStatus;
  final _ready = <String, bool>{};
  String? _downloading;
  DownloadProgress? _progress;
  StreamSubscription<DownloadProgress>? _sub;
  String? _modelError;
  bool? _batteryOk;
  final _bakaLink = TextEditingController();
  bool _updateBusy = false;
  bool _bakaBusy = false;
  String? _bakaMsg;

  @override
  void initState() {
    super.initState();
    _refreshModels();
    NotificationService.instance.batteryOptimizationDisabled
        .then((v) => mounted ? setState(() => _batteryOk = v) : null)
        .catchError((_) => null);
  }

  @override
  void dispose() {
    _bakaLink.dispose();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _refreshModels() async {
    for (final m in availableModels) {
      _ready[m.id] = await app.parser.models.isReady(m);
    }
    if (mounted) setState(() {});
  }

  void _snack(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  // --- Notion ----------------------------------------------------------------
  Future<void> _saveToken() async {
    final t = _token.text.trim();
    if (t.isEmpty) return;
    await app.setToken(t);
    _token.clear();
    setState(() => _tokenStatus = 'Token uložen do zabezpečeného úložiště.');
    await _testConnection();
  }

  Future<void> _testConnection() async {
    final c = await app.client();
    if (c == null) {
      setState(() => _tokenStatus = 'Token není zadaný.');
      return;
    }
    setState(() => _tokenStatus = 'Ověřuji…');
    try {
      await c.checkAccess();
      setState(() => _tokenStatus = 'Připojení funguje, integrace má přístup k databázím.');
      unawaited(app.refreshSubjectPages());
    } on NotionOfflineException {
      setState(() => _tokenStatus = 'Bez připojení k internetu.');
    } on NotionException catch (e) {
      setState(() => _tokenStatus = e.message);
    } finally {
      c.close();
    }
  }

  // --- Bakaláři -------------------------------------------------------------
  Future<void> _bakaConnect() async {
    if (_bakaLink.text.trim().isEmpty) {
      setState(() => _bakaMsg = 'Vlož odkaz na veřejný rozvrh třídy.');
      return;
    }
    setState(() {
      _bakaBusy = true;
      _bakaMsg = 'Připojuji…';
    });
    try {
      final info = await app.connectBakalari(_bakaLink.text);
      _bakaLink.clear();
      setState(() => _bakaMsg = 'Třída ${info.className}, skupina '
          '${info.groups.isEmpty ? 'celá třída' : info.groups.join(', ')}. '
          '${app.lastBakalariError ?? app.settings.bakalariStatus ?? ''}');
    } on BakalariOfflineException catch (e) {
      setState(() => _bakaMsg = e.toString());
    } on PublicTimetableException catch (e) {
      setState(() => _bakaMsg = e.message);
    } on FormatException {
      setState(() => _bakaMsg = 'Rozvrh ze stránky se nepodařilo přečíst.');
    } finally {
      if (mounted) setState(() => _bakaBusy = false);
    }
  }

  // --- Nová verze ------------------------------------------------------------
  Future<void> _checkUpdate() async {
    setState(() => _updateBusy = true);
    try {
      await app.checkUpdate(force: true);
    } finally {
      if (mounted) setState(() => _updateBusy = false);
    }
  }

  Future<void> _editGithubToken() async {
    final ctrl = TextEditingController();
    final token = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('GitHub token'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Na GitHubu: Settings → Developer settings → Fine-grained tokens. '
                'Vyber jen repozitář skolni_pomocnik a právo Contents: Read-only. '
                'Uloží se do zabezpečeného úložiště.'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Token'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Smazat uložený')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Uložit')),
        ],
      ),
    );
    if (token == null || !mounted) return;
    await app.settings.writeGithubToken(token);
    await _checkUpdate();
  }

  Future<void> _bakaToggleGroup(String g, bool on) async {
    final groups = app.settings.bakalariGroups.toSet();
    on ? groups.add(g) : groups.remove(g);
    setState(() {
      _bakaBusy = true;
      _bakaMsg = 'Načítám rozvrh pro skupiny ${groups.isEmpty ? '–' : groups.join(', ')}…';
    });
    try {
      await app.setBakalariGroups(groups);
      setState(() => _bakaMsg = app.lastBakalariError ?? app.settings.bakalariStatus);
    } finally {
      if (mounted) setState(() => _bakaBusy = false);
    }
  }

  Future<void> _bakaSync() async {
    setState(() {
      _bakaBusy = true;
      _bakaMsg = 'Načítám rozvrh…';
    });
    try {
      final err = await app.syncBakalariNow();
      setState(() => _bakaMsg = err ?? app.settings.bakalariStatus);
    } finally {
      if (mounted) setState(() => _bakaBusy = false);
    }
  }

  // --- Model -----------------------------------------------------------------
  Future<void> _refreshStatus() => app.parser.refreshStatus(
      useModel: app.settings.useModel, modelId: app.settings.modelId);

  void _download(ModelInfo m) {
    setState(() {
      _downloading = m.id;
      _progress = const DownloadProgress(0, 1);
      _modelError = null;
    });
    _sub = app.parser.models.download(m).listen(
      (p) => setState(() => _progress = p),
      onError: (Object e) => setState(() {
        _modelError = e.toString();
        _downloading = null;
      }),
      onDone: () async {
        setState(() => _downloading = null);
        await _refreshModels();
        if (_ready[m.id] == true) {
          // Stažený model se rovnou vybere, když ten vybraný stažený není.
          if (_ready[app.settings.modelId] != true) {
            setState(() => app.settings.modelId = m.id);
          }
          if (app.settings.modelId == m.id) {
            await app.parser.worker.stop();
            unawaited(app.parser.warmUp(m.id).catchError((_) {}));
          }
        }
        await _refreshStatus();
      },
      cancelOnError: true,
    );
  }

  Future<void> _cancelDownload() async {
    await _sub?.cancel();
    setState(() => _downloading = null);
  }

  // --- JSON ------------------------------------------------------------------
  Future<void> _editJson(String title, String current, String fallback,
      void Function(String) save) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _JsonEditor(title: title, initial: current, fallback: fallback, onSave: save),
    ));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = app.settings;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final p = context.plan;
    Widget group(List<Widget> children) => Card(
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        );
    Widget status(IconData icon, Color color, String text) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: tt.bodyMedium)),
            ],
          ),
        );

    return Scaffold(
      appBar: const PageBar('Nastavení', showRefresh: false),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionLabel('Notion', padding: EdgeInsets.fromLTRB(4, 8, 4, 10)),
                group([
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(app.hasToken ? Icons.verified_user_rounded : Icons.key_rounded,
                                color: app.hasToken ? p.projekt : p.odevzdat),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(app.hasToken ? 'Token je uložený' : 'Token chybí',
                                  style: tt.titleMedium),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          app.hasToken
                              ? 'Bezpečně v Android Keystore / Windows DPAPI.'
                              : 'Vytvoř interní integraci, zkopíruj token a v Notionu u databází '
                                  '„Testy & úkoly“ a „Zápisy 2.D (2026/2027)“ dej ••• → Connections → přidat integraci.',
                          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            icon: const Icon(Icons.open_in_new_rounded, size: 18),
                            label: const Text('notion.so/profile/integrations'),
                            onPressed: () => launchUrl(
                                Uri.parse('https://www.notion.so/profile/integrations'),
                                mode: LaunchMode.externalApplication),
                          ),
                        ),
                        const SizedBox(height: 4),
                        TextField(
                          controller: _token,
                          obscureText: _obscure,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            labelText:
                                app.hasToken ? 'Nový token (nahradí uložený)' : 'Notion token',
                            suffixIcon: IconButton(
                              tooltip: _obscure ? 'Zobrazit' : 'Skrýt',
                              icon: Icon(_obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined),
                              onPressed: () => setState(() => _obscure = !_obscure),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton(onPressed: _saveToken, child: const Text('Uložit token')),
                            OutlinedButton(
                                onPressed: _testConnection, child: const Text('Ověřit připojení')),
                            if (app.hasToken)
                              TextButton(
                                style: TextButton.styleFrom(foregroundColor: cs.error),
                                onPressed: () async {
                                  await app.setToken(null);
                                  setState(() => _tokenStatus = 'Token smazán.');
                                },
                                child: const Text('Smazat token'),
                              ),
                          ],
                        ),
                        if (_tokenStatus != null)
                          status(Icons.info_outline_rounded, cs.primary, _tokenStatus!),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _version,
                          decoration: const InputDecoration(
                            labelText: 'Notion-Version',
                            helperText: 'Od 2025-09-03 se zapisuje přes data source.',
                          ),
                          onSubmitted: (v) {
                            if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v.trim())) {
                              s.notionVersion = v.trim();
                              _snack('Verze API uložena.');
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  if (app.queued > 0) ...[
                    const Divider(),
                    ListTile(
                      leading: Icon(Icons.cloud_upload_outlined, color: p.odevzdat),
                      title: Text('Ve frontě: ${app.queued}'),
                      trailing: TextButton(
                        onPressed: () async {
                          final c = await app.client();
                          if (c == null) return;
                          try {
                            final n = await OfflineQueue().flush(c);
                            _snack('Odesláno: $n');
                          } catch (e) {
                            _snack('$e');
                          } finally {
                            c.close();
                            await app.updateQueueCount();
                          }
                        },
                        child: const Text('Odeslat teď'),
                      ),
                    ),
                  ],
                ]),

                const SectionLabel('Bakaláři – rozvrh a úkoly'),
                group([
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(app.hasBakalari ? Icons.event_available_rounded : Icons.school_outlined,
                                color: app.hasBakalari ? p.projekt : cs.onSurfaceVariant),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                  app.hasBakalari
                                      ? 'Třída ${expectedClassName(s.bakalariClassName ?? '', s.bakalariClassYear, app.now())}'
                                      : 'Nepřipojeno',
                                  style: tt.titleMedium),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          app.hasBakalari
                              ? 'Veřejný rozvrh třídy – bez přihlášení. Stálý rozvrh se bere z Bakalářů, '
                                  'změny na tento a příští týden. Od září se třída sama posune o ročník '
                                  '(${s.bakalariClassName ?? ''} → '
                                  '${bumpGrade(expectedClassName(s.bakalariClassName ?? '', s.bakalariClassYear, app.now()), 1) ?? '?'}).'
                              : 'Na webu školy otevři Rozvrhy → Třídy → svoje třída a zkopíruj odkaz '
                                  '(…/bakaweb/Timetable/Public/Permanent/Class/…). Žádné heslo není potřeba.',
                          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        if (!app.hasBakalari) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _bakaLink,
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: 'Odkaz na veřejný rozvrh třídy',
                              hintText: 'https://bakalari.skola.cz/bakaweb/Timetable/Public/Permanent/Class/39',
                            ),
                            onSubmitted: (_) => _bakaBusy ? null : _bakaConnect(),
                          ),
                        ],
                        if (app.hasBakalari && s.bakalariKnownGroups.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text('Moje skupiny', style: tt.titleSmall),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              for (final g in s.bakalariKnownGroups)
                                FilterChip(
                                  label: Text(g),
                                  selected: s.bakalariGroups.contains(g),
                                  onSelected: _bakaBusy ? null : (v) => _bakaToggleGroup(g, v),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Hodiny celé třídy platí vždy. Dílny (D1–D3) se střídají, '
                            'ty není nutné vybírat.',
                            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (!app.hasBakalari)
                              FilledButton(
                                  onPressed: _bakaBusy ? null : _bakaConnect,
                                  child: const Text('Připojit')),
                            if (app.hasBakalari) ...[
                              FilledButton(
                                  onPressed: _bakaBusy ? null : _bakaSync,
                                  child: const Text('Načíst změny teď')),
                              TextButton(
                                style: TextButton.styleFrom(foregroundColor: cs.error),
                                onPressed: _bakaBusy
                                    ? null
                                    : () async {
                                        await app.disconnectBakalari();
                                        setState(() => _bakaMsg = 'Odpojeno – platí zase rozvrh.json.');
                                      },
                                child: const Text('Odpojit'),
                              ),
                            ],
                          ],
                        ),
                        if (_bakaBusy) const Padding(
                            padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
                        if ((_bakaMsg ?? s.bakalariStatus) != null)
                          status(Icons.info_outline_rounded, cs.primary, (_bakaMsg ?? s.bakalariStatus)!),
                      ],
                    ),
                  ),
                  const Divider(),
                  SwitchListTile(
                    secondary: const TileIcon(Icons.edit_calendar_outlined),
                    title: const Text('Upravovat Notion podle změn'),
                    subtitle: const Text('Test na odpadlé hodině přesune na další hodinu předmětu; '
                        'volno a odpadlé hodiny zapíše se štítkem „Změna rozvrhu“.'),
                    value: s.bakalariAdjustNotion,
                    onChanged: (v) => setState(() => s.bakalariAdjustNotion = v),
                  ),
                  const Divider(),
                  SwitchListTile(
                    secondary: const TileIcon(Icons.assignment_outlined),
                    title: const Text('Úkoly z rozvrhu do Notionu'),
                    subtitle: Text('Úkoly a písemky, které učitel napíše k hodině ve veřejném '
                        'rozvrhu, se samy zapíšou do kalendáře.'
                        '${s.tasksToNotion && s.taskStatus != null ? '\n${s.taskStatus}' : ''}'),
                    value: s.tasksToNotion,
                    onChanged: (v) => setState(() => s.tasksToNotion = v),
                  ),
                ]),

                const SectionLabel('Lokální model (AI)'),
                group([
                  SwitchListTile(
                    secondary: const TileIcon(Icons.auto_awesome_outlined),
                    title: const Text('Poznat předmět podle tématu'),
                    subtitle: const Text('Když předmět ve větě chybí, doplní ho model v zařízení. '
                        'Zbytek rozeznají pravidla hned.'),
                    value: s.useModel,
                    onChanged: (v) {
                      setState(() => s.useModel = v);
                      if (v) {
                        unawaited(app.parser.warmUp(s.modelId).catchError((_) {}));
                      }
                      unawaited(_refreshStatus());
                    },
                  ),
                  ModelStatusTile(parser: app.parser),
                  if (s.learnedTopics.isNotEmpty)
                    ListTile(
                      leading: const TileIcon(Icons.school_outlined),
                      title: Text('Naučená slova: ${s.learnedTopics.length}'),
                      subtitle: Text(
                          s.learnedTopics.entries
                              .toList()
                              .reversed
                              .take(6)
                              .map((e) => '${e.key} → ${e.value}')
                              .join(', '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                      trailing: IconButton(
                        tooltip: 'Zapomenout naučená slova',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () => setState(app.forgetLearned),
                      ),
                    ),
                  const Divider(),
                  for (final m in availableModels)
                    RadioListTile<String>(
                      value: m.id,
                      groupValue: s.modelId,
                      onChanged: (v) {
                        setState(() => s.modelId = v!);
                        unawaited(app.parser.worker.stop().then((_) {
                          if (s.useModel && _ready[v] == true) {
                            return app.parser.warmUp(v!).catchError((_) {});
                          }
                        }).then((_) => _refreshStatus()));
                      },
                      title: Text(m.label),
                      subtitle: Text(
                          '${m.sizeLabel} · ${_ready[m.id] == true ? 'staženo a ověřeno' : 'nestaženo'}'),
                      secondary: _downloading == m.id
                          ? IconButton(
                              tooltip: 'Zrušit stahování',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: _cancelDownload)
                          : _ready[m.id] == true
                              ? IconButton(
                                  tooltip: 'Smazat model',
                                  icon: const Icon(Icons.delete_outline_rounded),
                                  onPressed: () async {
                                    await app.parser.worker.stop();
                                    await app.parser.models.delete(m);
                                    await _refreshModels();
                                    await _refreshStatus();
                                  })
                              : IconButton.filledTonal(
                                  tooltip: 'Stáhnout',
                                  icon: const Icon(Icons.download_rounded),
                                  onPressed: _downloading == null ? () => _download(m) : null),
                    ),
                  if (_downloading != null && _progress != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                                value: _progress!.verifying ? null : _progress!.fraction),
                          ),
                          const SizedBox(height: 6),
                          Text(
                              _progress!.verifying
                                  ? 'Ověřuji SHA256…'
                                  : '${(_progress!.received / 1048576).toStringAsFixed(0)} / '
                                      '${(_progress!.total / 1048576).toStringAsFixed(0)} MB',
                              style: tt.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant, fontFeatures: tabular)),
                        ],
                      ),
                    ),
                  if (_modelError != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: NoticeBar(
                          icon: Icons.error_outline_rounded, color: cs.error, title: _modelError!),
                    ),
                ]),

                const SectionLabel('Upozornění'),
                group([
                  SwitchListTile(
                    secondary: const TileIcon(Icons.notifications_outlined),
                    title: const Text('Upozornění na tomto zařízení'),
                    subtitle: const Text('Aby nechodila dvakrát na PC i na mobil.'),
                    value: s.notificationsOnDevice,
                    onChanged: (v) async {
                      setState(() => s.notificationsOnDevice = v);
                      if (v) {
                        await NotificationService.instance
                            .requestPermissions(askBattery: Platform.isAndroid);
                      }
                      await app.rescheduleNotifications();
                    },
                  ),
                  const Divider(),
                  ListTile(
                    leading: const TileIcon(Icons.nightlight_outlined),
                    title: const Text('Den předem v'),
                    trailing: _TimePill(_hm(s.reminderHour, s.reminderMinute)),
                    onTap: () async {
                      final t = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(hour: s.reminderHour, minute: s.reminderMinute));
                      if (t != null) {
                        setState(() => s.setReminderTime(t.hour, t.minute));
                        await app.rescheduleNotifications();
                      }
                    },
                  ),
                  const Divider(),
                  SwitchListTile(
                    secondary: const TileIcon(Icons.published_with_changes_rounded),
                    title: const Text('Změna rozvrhu'),
                    subtitle: const Text('Odpadlá hodina, suplování, jiný začátek nebo konec dne. '
                        'V noci přijde potichu.'),
                    value: s.notifyScheduleChanges,
                    onChanged: s.notificationsOnDevice
                        ? (v) => setState(() => s.notifyScheduleChanges = v)
                        : null,
                  ),
                  const Divider(),
                  SwitchListTile(
                    secondary: const TileIcon(Icons.quiz_outlined),
                    title: const Text('U testů i ráno v den testu'),
                    value: s.morningReminderForTests,
                    onChanged: (v) async {
                      setState(() => s.morningReminderForTests = v);
                      await app.rescheduleNotifications();
                    },
                  ),
                  if (s.morningReminderForTests)
                    ListTile(
                      leading: const TileIcon(Icons.wb_sunny_outlined),
                      title: const Text('Ráno v'),
                      trailing: _TimePill(_hm(s.morningHour, s.morningMinute)),
                      onTap: () async {
                        final t = await showTimePicker(
                            context: context,
                            initialTime: TimeOfDay(hour: s.morningHour, minute: s.morningMinute));
                        if (t != null) {
                          setState(() => s.setMorningTime(t.hour, t.minute));
                          await app.rescheduleNotifications();
                        }
                      },
                    ),
                  if (Platform.isAndroid) ...[
                    const Divider(),
                    ListTile(
                      leading: const TileIcon(Icons.battery_saver_outlined),
                      title: const Text('Optimalizace baterie'),
                      subtitle: Text(_batteryOk == true
                          ? 'Vypnutá – upozornění chodí včas.'
                          : 'Na Nothing OS ji pro aplikaci vypni, jinak mohou upozornění chodit pozdě.'),
                      trailing: _batteryOk == true
                          ? Icon(Icons.check_circle_rounded, color: p.projekt)
                          : TextButton(
                              onPressed: () async {
                                await NotificationService.instance
                                    .requestPermissions(askBattery: true);
                                final ok =
                                    await NotificationService.instance.batteryOptimizationDisabled;
                                setState(() => _batteryOk = ok);
                              },
                              child: const Text('Vypnout'),
                            ),
                    ),
                  ],
                ]),

                const SectionLabel('Aplikace'),
                group([
                  ListTile(
                    leading: const TileIcon(Icons.system_update_rounded),
                    title: const Text('Verze $appVersion'),
                    subtitle: Text(app.update != null
                        ? 'Na GitHubu je novější ${app.update!.version}.'
                        : s.updateError ??
                            (s.updateCheckedAt == null
                                ? 'Zatím nezkontrolováno.'
                                : 'Máš nejnovější verzi.')),
                    trailing: TextButton(
                        onPressed: _updateBusy ? null : _checkUpdate,
                        child: const Text('Zkontrolovat')),
                  ),
                  UpdateCard(app: app, padding: const EdgeInsets.fromLTRB(12, 0, 12, 12)),
                  const Divider(),
                  SwitchListTile(
                    secondary: const TileIcon(Icons.autorenew_rounded),
                    title: const Text('Aktualizovat automaticky'),
                    subtitle: Text(Platform.isWindows
                        ? 'Nová verze se stáhne na pozadí a nainstaluje při příštím spuštění.'
                        : 'Nová verze se stáhne na Wi-Fi. První instalaci potvrdíš, '
                            'další proběhnou samy, když aplikaci odložíš.'),
                    value: s.autoUpdate,
                    onChanged: (v) {
                      setState(() => s.autoUpdate = v);
                      if (v) unawaited(app.updater.prepare());
                    },
                  ),
                  const Divider(),
                  ListTile(
                    leading: const TileIcon(Icons.key_rounded),
                    title: const Text('GitHub token'),
                    subtitle: const Text('Jen když je repozitář soukromý. Stačí právo číst obsah.'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _editGithubToken,
                  ),
                ]),

                const SectionLabel('Rozvrh, prázdniny, učitelé a předměty'),
                group([
                  ListTile(
                    leading: const TileIcon(Icons.calendar_view_week_outlined),
                    title: const Text('Rozvrh, prázdniny a učitelé'),
                    subtitle: Text('${app.schedule.lessons.length} hodin · '
                        '${app.schedule.holidays.length} volna · ${app.schedule.teachers.length} učitelů'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _editJson('Rozvrh (rozvrh.json)',
                        s.scheduleJson ?? app.defaultScheduleJson, app.defaultScheduleJson,
                        (v) => app.updateData(scheduleJson: v)),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const TileIcon(Icons.translate_rounded),
                    title: const Text('Předměty a aliasy'),
                    subtitle: Text('${app.dict.subjects.length} předmětů'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _editJson('Předměty (predmety.json)',
                        s.subjectsJson ?? app.defaultSubjectsJson, app.defaultSubjectsJson,
                        (v) => app.updateData(subjectsJson: v)),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const TileIcon(Icons.restore_rounded),
                    title: const Text('Obnovit výchozí rozvrh a předměty'),
                    onTap: () {
                      app.updateData(reset: true);
                      _snack('Obnoveno.');
                    },
                  ),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _hm(int h, int m) => '$h:${m.toString().padLeft(2, '0')}';
}

class _TimePill extends StatelessWidget {
  final String text;
  const _TimePill(this.text);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontFeatures: tabular)),
    );
  }
}

class _JsonEditor extends StatefulWidget {
  final String title;
  final String initial;
  final String fallback;
  final void Function(String) onSave;
  const _JsonEditor(
      {required this.title, required this.initial, required this.fallback, required this.onSave});
  @override
  State<_JsonEditor> createState() => _JsonEditorState();
}

class _JsonEditorState extends State<_JsonEditor> {
  late final _c = TextEditingController(text: widget.initial);
  String? _error;

  void _save() {
    try {
      final pretty = const JsonEncoder.withIndent('  ').convert(jsonDecode(_c.text));
      widget.onSave(pretty);
      Navigator.pop(context);
    } catch (e) {
      setState(() => _error = 'Neplatný JSON: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: 'Export (zkopírovat)',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _c.text));
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('Zkopírováno do schránky.')));
              }
            },
          ),
          IconButton(
            tooltip: 'Import (vložit ze schránky)',
            icon: const Icon(Icons.paste),
            onPressed: () async {
              final d = await Clipboard.getData('text/plain');
              if (d?.text != null) setState(() => _c.text = d!.text!);
            },
          ),
          IconButton(
            tooltip: 'Výchozí',
            icon: const Icon(Icons.restore),
            onPressed: () => setState(() => _c.text = widget.fallback),
          ),
          IconButton(tooltip: 'Uložit', icon: const Icon(Icons.save), onPressed: _save),
        ],
      ),
      body: Column(
        children: [
          if (_error != null)
            MaterialBanner(content: Text(_error!), actions: [
              TextButton(onPressed: () => setState(() => _error = null), child: const Text('OK')),
            ]),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: TextField(
                controller: _c,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.45),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
