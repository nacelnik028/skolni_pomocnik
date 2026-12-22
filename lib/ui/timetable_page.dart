import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_state.dart';
import '../core/day_view.dart';
import '../core/prague_time.dart';
import '../notion/notion_client.dart';
import 'theme.dart';

const _dnyKratce = ['Po', 'Út', 'St', 'Čt', 'Pá'];

/// Rozvrh na tento a příští týden se změnami z Bakalářů, testy a úkoly.
class TimetablePage extends StatefulWidget {
  final AppState app;
  const TimetablePage({super.key, required this.app});
  @override
  State<TimetablePage> createState() => _TimetablePageState();
}

class _TimetablePageState extends State<TimetablePage> {
  DateTime? _picked;

  AppState get app => widget.app;

  @override
  Widget build(BuildContext context) {
    final now = app.now();
    final today = dateOnly(now);
    // O víkendu začíná přehled až dalším týdnem.
    final monday = today.weekday > 5 ? addDays(mondayOf(today), 7) : mondayOf(today);
    final days = [
      for (var w = 0; w < 2; w++)
        for (var d = 0; d < 5; d++) addDays(monday, w * 7 + d),
    ];
    final next = nextSchoolDay(app.schedule, now);
    final selected = days.contains(_picked)
        ? _picked!
        : days.contains(next)
            ? next!
            : days.firstWhere((d) => !d.isBefore(today), orElse: () => days.first);
    final view = app.dayView(selected);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: PageBar('Rozvrh', busy: app.busy, onRefresh: app.refreshAll),
      body: RefreshIndicator(
        onRefresh: app.refreshAll,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            ContentWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var w = 0; w < 2; w++) ...[
                    if (w > 0) const SizedBox(height: 6),
                    Row(
                      children: [
                        for (final d in days.skip(w * 5).take(5))
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: _DayButton(
                                view: app.dayView(d),
                                selected: d == selected,
                                today: d == today,
                                onTap: () => setState(() => _picked = d),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  SectionLabel(_title(selected)),
                  if (view.dayOff != null)
                    NoticeBar(
                      icon: Icons.celebration_outlined,
                      color: context.plan.projekt,
                      title: view.dayOff!,
                    ),
                  if (view.lessons.isNotEmpty)
                    for (var i = 0; i < view.lessons.length; i++)
                      _LessonRow(
                        app: app,
                        lesson: view.lessons[i],
                        now: now,
                        first: i == 0,
                        last: i == view.lessons.length - 1,
                      ),
                  if (view.other.isNotEmpty) ...[
                    const SectionLabel('Další ten den'),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [for (final it in view.other) ItemLine(it)],
                        ),
                      ),
                    ),
                  ],
                  if (app.actual.fetchedAt != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                      child: Text(
                        'Změny z Bakalářů: ${_ago(DateTime.now().difference(app.actual.fetchedAt!))}',
                        style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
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

  static String _title(DateTime d) {
    final s = formatDateCzLong(d);
    return s[0].toUpperCase() + s.substring(1);
  }

  static String _ago(Duration d) {
    if (d.inMinutes < 2) return 'právě teď';
    if (d.inMinutes < 60) return 'před ${d.inMinutes} min';
    if (d.inHours < 48) return 'před ${d.inHours} h';
    return 'před ${d.inDays} dny';
  }
}

class _DayButton extends StatelessWidget {
  final DayView view;
  final bool selected;
  final bool today;
  final VoidCallback onTap;
  const _DayButton(
      {required this.view, required this.selected, required this.today, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final changed = view.lessons.any((l) => l.state != LessonState.normal);
    final fg = selected
        ? context.plan.onComposer
        : view.hasSchool
            ? cs.onSurface
            : cs.onSurfaceVariant;
    Widget dot(Color c) => Container(
          width: 6,
          height: 6,
          margin: const EdgeInsets.symmetric(horizontal: 1.5),
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        );
    final info = [
      if (!view.hasSchool) 'volno',
      if (changed) 'změna rozvrhu',
      if (view.itemCount > 0) 'zapsáno: ${view.itemCount}',
    ];
    return Semantics(
      button: true,
      selected: selected,
      label: [formatDateCzLong(view.date), ...info].join(', '),
      excludeSemantics: true,
      child: Material(
        color: selected
            ? context.plan.composer
            : view.hasSchool
                ? cs.surfaceContainerLowest
                : cs.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: today && !selected
              ? BorderSide(color: cs.primary, width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              children: [
                Text(_dnyKratce[view.date.weekday - 1], style: tt.labelMedium?.copyWith(color: fg)),
                Text('${view.date.day}.',
                    style: tt.titleLarge?.copyWith(color: fg, fontFeatures: tabular)),
                const SizedBox(height: 4),
                SizedBox(
                  height: 6,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (changed) dot(selected ? PlanColors.dark.test : context.plan.test),
                      if (view.itemCount > 0)
                        dot(selected ? context.plan.spark : context.plan.ukol),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LessonRow extends StatelessWidget {
  final AppState app;
  final DayLesson lesson;
  final DateTime now;
  final bool first;
  final bool last;
  const _LessonRow(
      {required this.app,
      required this.lesson,
      required this.now,
      required this.first,
      required this.last});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final red = context.plan.test;
    final cancelled = lesson.state == LessonState.cancelled;
    final running = !cancelled && !now.isBefore(lesson.start) && now.isBefore(lesson.end);
    final subject = app.dict.byCode(lesson.code);
    final color = subjectColor(lesson.code, onDark: cs.brightness == Brightness.dark);
    final muted = tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant);
    final where = [lesson.room, lesson.teacher].where((s) => s.isNotEmpty).join(' · ');
    Widget track(bool visible) =>
        Container(width: 4, color: visible ? cs.outlineVariant : Colors.transparent);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(46),
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(hhmm(lesson.start),
                      style: tt.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800, fontFeatures: tabular)),
                  Text(hhmm(lesson.end),
                      style: tt.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant, fontFeatures: tabular)),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 38,
            child: Column(
              children: [
                SizedBox(height: 17, child: track(!first)),
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: cancelled || running ? cs.surface : color,
                    border: Border.all(color: cancelled ? red : color, width: running ? 5 : 3),
                  ),
                ),
                Expanded(child: track(!last)),
              ],
            ),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(
                color: running
                    ? Color.alphaBlend(color.withOpacity(0.16), cs.surfaceContainerLowest)
                    : cs.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(subject?.name ?? lesson.code,
                                style: tt.titleMedium?.copyWith(
                                  height: 1.25,
                                  color: cancelled ? cs.onSurfaceVariant : null,
                                  decoration: cancelled ? TextDecoration.lineThrough : null,
                                )),
                            if (where.isNotEmpty) Text(where, style: muted),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      IntrinsicWidth(
                        child: SubjectBadge(
                            code: lesson.code,
                            label: subject?.display ?? lesson.code,
                            faded: cancelled),
                      ),
                    ],
                  ),
                  if (running)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                          'Teď · ještě ${(lesson.end.difference(now).inSeconds / 60).ceil()} min',
                          style: tt.labelLarge),
                    ),
                  if (lesson.state != LessonState.normal)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                          [cancelled ? 'Odpadá' : 'Změna', if (lesson.note.isNotEmpty) lesson.note]
                              .join(' – '),
                          style: tt.labelLarge?.copyWith(color: red)),
                    ),
                  if (lesson.items.isNotEmpty) const SizedBox(height: 6),
                  for (final it in lesson.items) ItemLine(it),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Test / úkol na jednom řádku, klepnutím se otevře v Notionu.
class ItemLine extends StatelessWidget {
  final NotionItem item;
  final Color? textColor;
  final PlanColors? colors;
  const ItemLine(this.item, {super.key, this.textColor, this.colors});
  @override
  Widget build(BuildContext context) {
    final color = (colors ?? context.plan).forTags(item.tags);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: item.url.isEmpty
          ? null
          : () => launchUrl(Uri.parse(item.url), mode: LaunchMode.externalApplication),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Container(
                width: 10,
                height: 10,
                decoration:
                    BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(item.title,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600, color: textColor)),
            ),
          ],
        ),
      ),
    );
  }
}
