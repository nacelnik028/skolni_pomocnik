import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_state.dart';
import '../app/parse_service.dart';
import '../core/draft.dart';
import '../core/llm_output.dart';
import '../notion/notion_client.dart';
import '../notion/offline_queue.dart';
import 'day_hero.dart';
import 'draft_card.dart';
import 'model_status.dart';
import 'theme.dart';
import 'update_card.dart';

class HomePage extends StatefulWidget {
  final AppState app;
  final VoidCallback onOpenTimetable;
  const HomePage({super.key, required this.app, required this.onOpenTimetable});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _text = TextEditingController();
  final _speech = SpeechToText();
  bool _speechReady = false;
  bool _listening = false;
  bool _busy = false;
  String? _info;
  ParseResult? _result;
  List<Draft> _drafts = [];
  final _saving = <int>{};

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    _text.addListener(_markUnsaved);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _markUnsaved() =>
      app.hasUnsavedInput = _busy || _drafts.isNotEmpty || _text.text.trim().isNotEmpty;

  /// Diktování se inicializuje až po klepnutí na mikrofon, aby aplikace
  /// nežádala o oprávnění hned při startu.
  Future<void> _toggleListen() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }
    if (!_speechReady) {
      try {
        _speechReady = await _speech.initialize(onStatus: (s) {
          if (s == 'done' || s == 'notListening') {
            if (mounted) setState(() => _listening = false);
          }
        });
      } catch (_) {
        _speechReady = false;
      }
      if (!_speechReady) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Diktování není dostupné (chybí oprávnění k mikrofonu?).')));
        }
        return;
      }
    }
    setState(() => _listening = true);
    await _speech.listen(
      onResult: (r) => setState(() => _text.text = r.recognizedWords),
      listenOptions: SpeechListenOptions(partialResults: true, localeId: 'cs_CZ'),
    );
  }

  Future<void> _submit() async {
    final text = _text.text.trim();
    if (text.isEmpty || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _info = null;
      _result = null;
    });
    try {
      final now = app.now();
      final r = await app.parser.parse(text, now,
          useModel: app.settings.useModel, modelId: app.settings.modelId);
      final drafts = r.items.map((it) {
        final check = r.fromModel ? checkSubject(it, text, app.dict) : null;
        return app.drafts.build(it, text, now, check: check);
      }).toList();
      setState(() {
        _drafts = drafts;
        _result = r;
        _info = r.fromModel
            ? 'Rozebráno modelem ${r.modelLabel ?? ''} (${(r.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s)'
            : 'Rozebráno pravidly, ne modelem';
      });
    } catch (e) {
      setState(() => _info = 'Chyba: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(int index) async {
    final d = _drafts[index];
    final messenger = ScaffoldMessenger.of(context);
    final client = await app.client();
    if (client == null) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Nejdřív zadej Notion token v Nastavení.')));
      return;
    }
    setState(() => _saving.add(index));
    final entry = app.drafts.toEntry(d, app.settings.subjectPages);
    try {
      final dups = await client.findDuplicates(entry);
      if (dups.isNotEmpty && mounted) {
        final go = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Možná duplicita'),
            content: Text('Ten den už v Notionu je:\n'
                '${dups.map((x) => '• ${x.title}').join('\n')}\n\nPřesto uložit?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Ne')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Uložit')),
            ],
          ),
        );
        if (go != true) return;
      }
      final page = await client.createPage(entry);
      _remove(d);
      messenger.showSnackBar(SnackBar(
        content: Text('Uloženo: ${d.previewLine}'),
        duration: const Duration(seconds: 6),
        action: page.url.isEmpty
            ? null
            : SnackBarAction(
                label: 'Otevřít v Notionu',
                onPressed: () => launchUrl(Uri.parse(page.url),
                    mode: LaunchMode.externalApplication)),
      ));
      unawaited(app.refreshUpcoming());
    } on NotionOfflineException {
      await OfflineQueue().add(entry);
      _remove(d);
      await app.updateQueueCount();
      messenger.showSnackBar(const SnackBar(
          content: Text('Bez internetu – uloženo do fronty, odešle se později.')));
    } on NotionException catch (e) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Zápis do Notionu selhal'),
            content: Text(e.message),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
            ],
          ),
        );
      }
    } finally {
      client.close();
      if (mounted) setState(() => _saving.remove(index));
    }
  }

  void _remove(Draft d) {
    if (!mounted) return;
    setState(() {
      _drafts = _drafts.where((x) => !identical(x, d)).toList();
      _saving.clear();
      if (_drafts.isEmpty) _text.clear();
    });
  }

  static const _examples = [
    'zítra test z matiky',
    'do pátku DÚ z angličtiny',
    'příští HW odevzdat referát',
  ];

  static const _mesice = [
    'ledna', 'února', 'března', 'dubna', 'května', 'června',
    'července', 'srpna', 'září', 'října', 'listopadu', 'prosince'
  ];
  static const _dny = [
    'Pondělí', 'Úterý', 'Středa', 'Čtvrtek', 'Pátek', 'Sobota', 'Neděle'
  ];

  @override
  Widget build(BuildContext context) {
    _markUnsaved();
    final cs = Theme.of(context).colorScheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.overlayFor(cs.brightness),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: LayoutBuilder(builder: (context, c) {
            final wide = c.maxWidth >= 900;
            final hero = DayHero(app: app, onOpen: widget.onOpenTimetable);
            final entry = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_composer(context), ..._results(context)],
            );
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                ContentWidth(
                  max: wide ? 1080 : 640,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(context),
                      UpdateCard(app: app, padding: const EdgeInsets.only(bottom: 14)),
                      if (!app.hasToken)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: NoticeBar(
                            icon: Icons.key_rounded,
                            color: context.plan.odevzdat,
                            title: 'Chybí Notion token',
                            body: 'Zadej ho v Nastavení, jinak nejde ukládat.',
                          ),
                        ),
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: entry),
                            const SizedBox(width: 20),
                            Expanded(child: hero),
                          ],
                        )
                      else ...[
                        // Při rozebírání věty uvolní místo návrhům.
                        AnimatedSize(
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: _busy || _drafts.isNotEmpty
                              ? const SizedBox(width: double.infinity)
                              : Padding(
                                  padding: const EdgeInsets.only(bottom: 14), child: hero),
                        ),
                        entry,
                      ],
                    ],
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final now = app.now();
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_dny[now.weekday - 1],
              style: tt.displaySmall?.copyWith(
                  fontWeight: FontWeight.w800, letterSpacing: -1.2, height: 1.05)),
          Text('${now.day}. ${_mesice[now.month - 1]}',
              style: tt.titleLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ModelStatusChip(parser: app.parser),
              if (app.queued > 0)
                Tooltip(
                  message: 'Čeká na odeslání do Notionu',
                  child: Chip(
                    avatar: Icon(Icons.cloud_upload_outlined,
                        size: 18, color: context.plan.odevzdat),
                    label: Text('${app.queued} ve frontě'),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _results(BuildContext context) => [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topLeft, children: [...previous, if (current != null) current]),
          child: _busy
              ? _ParsingCard(key: const ValueKey('busy'), parser: app.parser)
              : _drafts.isEmpty
                  ? _exampleChips(context)
                  : const SizedBox.shrink(key: ValueKey('none')),
        ),
        if (!_busy && _result != null && _drafts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ParseSourceBanner(result: _result!),
          ),
        for (var i = 0; i < _drafts.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: DraftCard(
              key: ObjectKey(_drafts[i]),
              app: app,
              draft: _drafts[i],
              saving: _saving.contains(i),
              onChanged: (d) => setState(() => _drafts[i] = d),
              onSave: () => _save(i),
              onCancel: () => _remove(_drafts[i]),
            ),
          ),
      ];

  Widget _composer(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final p = context.plan;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _text,
            minLines: 3,
            maxLines: 6,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submit(),
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w500, height: 1.35),
            decoration: InputDecoration(
              hintText: 'např. „další hodinu PSI píšu test z DHCP“',
              hintStyle: tt.titleMedium?.copyWith(
                  fontWeight: FontWeight.w400, color: cs.onSurfaceVariant.withOpacity(0.8)),
              fillColor: cs.surface,
              contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(21),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(21),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(21),
                borderSide: BorderSide(color: p.spark, width: 2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 0, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _listening
                        ? 'Poslouchám…'
                        : (_info ?? 'Napiš nebo nadiktuj, co se chystá.'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                if (Platform.isAndroid) ...[
                  IconButton(
                    tooltip: _listening ? 'Zastavit diktování' : 'Diktovat',
                    onPressed: _toggleListen,
                    style: IconButton.styleFrom(
                      backgroundColor:
                          _listening ? p.test : cs.surfaceContainer,
                      foregroundColor: _listening ? p.onType(p.test) : cs.onSurface,
                      minimumSize: const Size(48, 48),
                    ),
                    icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_none_rounded),
                  ),
                  const SizedBox(width: 6),
                ],
                FilledButton.icon(
                  onPressed: _busy ? null : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: p.spark,
                    foregroundColor: p.onSpark,
                    disabledBackgroundColor: p.spark.withOpacity(0.55),
                    disabledForegroundColor: p.onSpark.withOpacity(0.8),
                  ),
                  icon: _busy
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2.4, color: p.onSpark))
                      : const Icon(Icons.auto_awesome_rounded, size: 20),
                  label: Text(_busy ? 'Rozebírám…' : 'Rozebrat'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _exampleChips(BuildContext context) => Padding(
        key: const ValueKey('hint'),
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in _examples)
              ActionChip(
                label: Text(e),
                onPressed: () => setState(() {
                  _text.text = e;
                  _text.selection = TextSelection.collapsed(offset: e.length);
                }),
              ),
          ],
        ),
      );
}

/// Karta, která drží místo, než parser vrátí výsledek.
class _ParsingCard extends StatelessWidget {
  final ParseService parser;
  const _ParsingCard({super.key, required this.parser});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Rozebírám větu…', style: tt.titleMedium),
              const SizedBox(height: 4),
              ValueListenableBuilder<ModelStatus>(
                valueListenable: parser.status,
                builder: (context, st, _) => Text(
                    switch (st.phase) {
                      ModelPhase.loading =>
                        'Čekám, až se načte model ${st.modelLabel ?? ''} (po startu i minutu).',
                      ModelPhase.working =>
                        'Přemýšlí lokální model ${st.modelLabel ?? ''}, obvykle do půl minuty.',
                      _ => 'Jen okamžik.',
                    },
                    style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              ),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: const LinearProgressIndicator(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
