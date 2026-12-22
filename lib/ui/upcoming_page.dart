import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_state.dart';
import '../core/prague_time.dart';
import '../notion/notion_client.dart';
import 'theme.dart';

enum _Filter { all, tests, tasks }

class UpcomingPage extends StatefulWidget {
  final AppState app;
  const UpcomingPage({super.key, required this.app});
  @override
  State<UpcomingPage> createState() => _UpcomingPageState();
}

class _UpcomingPageState extends State<UpcomingPage> {
  _Filter _filter = _Filter.all;

  AppState get app => widget.app;

  static bool _matches(NotionItem i, _Filter f) => switch (f) {
        _Filter.all => true,
        _Filter.tests => i.tags.contains('Test'),
        _Filter.tasks => i.tags.contains('Úkol') || i.tags.contains('Projekt'),
      };

  @override
  Widget build(BuildContext context) {
    final items = app.upcoming.where((i) => _matches(i, _filter)).toList();
    final today = dateOnly(app.now());

    // Seskupení podle dne; položky bez data na konec.
    final groups = <DateTime?, List<NotionItem>>{};
    for (final it in items) {
      groups.putIfAbsent(it.date == null ? null : dateOnly(it.date!), () => []).add(it);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) => a == null ? 1 : b == null ? -1 : a.compareTo(b));

    return Scaffold(
      appBar: PageBar('Testy a úkoly',
          busy: app.loadingUpcoming, onRefresh: app.refreshUpcoming),
      body: RefreshIndicator(
        onRefresh: app.refreshUpcoming,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            ContentWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!app.hasToken)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: NoticeBar(
                        icon: Icons.key_rounded,
                        color: context.plan.odevzdat,
                        title: 'Chybí Notion token',
                        body: 'Zadej ho v Nastavení a uvidíš tu, co tě čeká.',
                      ),
                    ),
                  if (app.upcomingError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: NoticeBar(
                        icon: Icons.cloud_off_rounded,
                        color: Theme.of(context).colorScheme.error,
                        title: app.upcomingError!,
                      ),
                    ),
                  if (app.upcoming.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final (f, label) in const [
                          (_Filter.all, 'Vše'),
                          (_Filter.tests, 'Testy'),
                          (_Filter.tasks, 'Úkoly'),
                        ])
                          ChoiceChip(
                            label: Text(
                                '$label ${app.upcoming.where((i) => _matches(i, f)).length}'),
                            selected: _filter == f,
                            onSelected: (_) => setState(() => _filter = f),
                          ),
                      ],
                    ),
                  if (app.hasToken && items.isEmpty && !app.loadingUpcoming)
                    const _Empty(),
                  const SizedBox(height: 8),
                  for (final k in keys)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _DateBlock(date: k, today: today),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Card(
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                children: [
                                  for (var i = 0; i < groups[k]!.length; i++) ...[
                                    if (i > 0) const Divider(indent: 56),
                                    _ItemTile(app: app, item: groups[k]![i]),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Datum vlevo od položek; dnešek a zítřek jsou zvýrazněné.
class _DateBlock extends StatelessWidget {
  final DateTime? date;
  final DateTime today;
  const _DateBlock({required this.date, required this.today});

  static const _dny = ['Po', 'Út', 'St', 'Čt', 'Pá', 'So', 'Ne'];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final p = context.plan;
    final d = date;
    final width = MediaQuery.textScalerOf(context).scale(62);
    if (d == null) {
      return SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text('Bez data', textAlign: TextAlign.center, style: tt.labelLarge),
        ),
      );
    }
    final diff = d.difference(today).inDays;
    final near = diff == 0 || diff == 1;
    final fg = near ? p.onSpark : cs.onSurface;
    final relative = switch (diff) {
      < 0 => 'prošlé',
      0 => 'dnes',
      1 => 'zítra',
      < 5 => 'za $diff dny',
      _ => 'za $diff dní',
    };
    return Semantics(
      label: '${formatDateCzLong(d)}, $relative',
      excludeSemantics: true,
      child: Container(
        width: width,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: near ? p.spark : cs.surfaceContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          children: [
            Text(_dny[d.weekday - 1], style: tt.labelMedium?.copyWith(color: fg)),
            Text('${d.day}. ${d.month}.',
                maxLines: 1,
                softWrap: false,
                style: tt.titleMedium
                    ?.copyWith(color: fg, fontWeight: FontWeight.w800, fontFeatures: tabular)),
            Text(relative,
                maxLines: 1,
                softWrap: false,
                style: tt.labelSmall?.copyWith(
                    letterSpacing: 0, color: diff < 0 ? cs.error : fg)),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 72),
      child: Column(
        children: [
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              color: context.plan.projekt.withOpacity(0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.celebration_outlined, size: 40, color: context.plan.projekt),
          ),
          const SizedBox(height: 18),
          Text('Volno!', style: tt.titleLarge),
          const SizedBox(height: 6),
          Text('Na 14 dní dopředu nic nehotového.',
              textAlign: TextAlign.center,
              style: tt.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  final AppState app;
  final NotionItem item;
  const _ItemTile({required this.app, required this.item});

  Future<void> _toggle(BuildContext context, bool v) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await app.setDone(item, v);
      if (!v) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text('Hotovo: ${item.title}'),
        action: SnackBarAction(
          label: 'Vrátit',
          onPressed: () async {
            try {
              await app.setDone(item, false);
            } catch (e) {
              messenger.showSnackBar(SnackBar(content: Text('Nepodařilo se: $e')));
            }
          },
        ),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Nepodařilo se: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final p = context.plan;
    final color = p.forTags(item.tags);
    final time = item.date == null
        ? null
        : item.allDay
            ? 'celý den'
            : item.end != null
                ? '${hhmm(item.start!)}–${hhmm(item.end!)}'
                : hhmm(item.start!);

    return InkWell(
      onTap: item.url.isEmpty
          ? null
          : () => launchUrl(Uri.parse(item.url), mode: LaunchMode.externalApplication),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 12, 14, 12),
        child: Row(
          children: [
            Tooltip(
              message: item.done ? 'Označit jako nehotové' : 'Hotovo',
              child: Checkbox(
                value: item.done,
                activeColor: color,
                side: BorderSide(color: color, width: 2),
                shape: const CircleBorder(),
                onChanged: (v) => _toggle(context, v ?? false),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.title,
                      style: tt.titleMedium?.copyWith(
                        decoration: item.done ? TextDecoration.lineThrough : null,
                        color: item.done ? cs.onSurfaceVariant : cs.onSurface,
                      )),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final t in item.tags)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: p.forTags([t]).withOpacity(0.14),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(t,
                              style: tt.labelSmall?.copyWith(
                                  color: p.forTags([t]), fontWeight: FontWeight.w800)),
                        ),
                      if (item.bakalariId != null)
                        Tooltip(
                          message: 'Z rozvrhu v Bakalářích',
                          child: Icon(Icons.school_outlined, size: 16, color: cs.onSurfaceVariant),
                        ),
                      if (time != null)
                        Text(time,
                            style: tt.bodyMedium?.copyWith(
                                color: cs.onSurfaceVariant, fontFeatures: tabular)),
                    ],
                  ),
                ],
              ),
            ),
            if (item.url.isNotEmpty)
              Icon(Icons.open_in_new_rounded, size: 18, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
