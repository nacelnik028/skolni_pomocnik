import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_state.dart';
import '../core/prague_time.dart';
import '../notion/notion_client.dart';
import 'theme.dart';

class UpcomingPage extends StatelessWidget {
  final AppState app;
  const UpcomingPage({super.key, required this.app});

  @override
  Widget build(BuildContext context) {
    final items = app.upcoming;
    final today = dateOnly(app.now());

    // Seskupení podle dne; položky bez data na konec.
    final groups = <DateTime?, List<NotionItem>>{};
    for (final it in items) {
      groups.putIfAbsent(it.date == null ? null : dateOnly(it.date!), () => []).add(it);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) => a == null ? 1 : b == null ? -1 : a.compareTo(b));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nadcházející'),
        actions: [
          IconButton(
            tooltip: 'Obnovit',
            onPressed: app.loadingUpcoming ? null : app.refreshUpcoming,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 4),
        ],
        bottom: app.loadingUpcoming
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4), child: LinearProgressIndicator())
            : null,
      ),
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
                  if (app.hasToken && items.isEmpty && !app.loadingUpcoming)
                    const _Empty(),
                  for (final k in keys) ...[
                    SectionLabel(_dayLabel(k, today)),
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (var i = 0; i < groups[k]!.length; i++) ...[
                            if (i > 0) const Divider(indent: 60),
                            _ItemTile(app: app, item: groups[k]![i]),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _dayLabel(DateTime? d, DateTime today) {
    if (d == null) return 'Bez data';
    final diff = d.difference(today).inDays;
    final date = formatDateCzLong(d);
    return switch (diff) {
      < 0 => 'Prošlé · $date',
      0 => 'Dnes · $date',
      1 => 'Zítra · $date',
      2 => 'Pozítří · $date',
      < 5 => 'Za $diff dny · $date',
      _ => 'Za $diff dní · $date',
    };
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
    try {
      await app.setDone(item, v);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Nepodařilo se: $e')));
      }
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
        padding: const EdgeInsets.fromLTRB(6, 8, 8, 8),
        child: Row(
          children: [
            Tooltip(
              message: item.done ? 'Označit jako nehotové' : 'Hotovo',
              child: Checkbox(
                value: item.done,
                activeColor: color,
                side: BorderSide(color: color, width: 2),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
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
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: p.forTags([t]).withOpacity(0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(t,
                              style: tt.labelSmall?.copyWith(
                                  color: p.forTags([t]), fontWeight: FontWeight.w800)),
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
