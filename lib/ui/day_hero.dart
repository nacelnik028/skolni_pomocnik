import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../core/day_view.dart';
import '../core/prague_time.dart';
import 'theme.dart';
import 'timetable_page.dart';

/// Nejbližší školní den jako linka: hodiny jsou zastávky v barvě předmětu.
/// Během výuky ukazuje, co je teď a kolik zbývá.
class DayHero extends StatefulWidget {
  final AppState app;
  final VoidCallback onOpen;
  const DayHero({super.key, required this.app, required this.onOpen});
  @override
  State<DayHero> createState() => _DayHeroState();
}

class _DayHeroState extends State<DayHero> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final now = app.now();
    final day = nextSchoolDay(app.schedule, now);
    if (day == null) return const SizedBox.shrink();
    final view = app.dayView(day);
    final p = context.plan;
    final tt = Theme.of(context).textTheme;
    final soft = p.onComposer.withOpacity(0.74);
    final h = describeDay(view, now, (c) => app.dict.byCode(c)?.name ?? c);
    final items = [...view.lessons.expand((l) => l.items), ...view.other];
    final cancelled = view.lessons.where((l) => l.state == LessonState.cancelled).length;

    return Material(
      color: p.composer,
      borderRadius: BorderRadius.circular(30),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(h.eyebrow,
                              style: tt.titleSmall?.copyWith(color: p.spark)),
                        ),
                        Text(
                            '${hhmm(view.running.first.start)}–${hhmm(view.running.last.end)}',
                            style: tt.titleSmall
                                ?.copyWith(color: soft, fontFeatures: tabular)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(h.title,
                        style: tt.headlineMedium
                            ?.copyWith(color: p.onComposer, height: 1.15)),
                    if (h.detail.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(h.detail,
                          style:
                              tt.bodyLarge?.copyWith(color: soft, fontFeatures: tabular)),
                    ],
                    if (h.progress != null) ...[
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: h.progress,
                          minHeight: 6,
                          color: p.spark,
                          backgroundColor: p.onComposer.withOpacity(0.16),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _Line(app: app, lessons: view.lessons, now: now),
              if (cancelled > 0 || items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (cancelled > 0)
                        Text('Odpadá: $cancelled',
                            style: tt.titleSmall?.copyWith(color: PlanColors.dark.test)),
                      for (final it in items)
                        ItemLine(it, textColor: p.onComposer, colors: PlanColors.dark),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Texty úvodní karty podle toho, kolik je hodin.
({String eyebrow, String title, String detail, double? progress}) describeDay(
    DayView view, DateTime now, String Function(String code) name) {
  final running = view.running.toList();
  final first = running.first;
  final diff = view.date.difference(dateOnly(now)).inDays;
  String cap(String s) => s[0].toUpperCase() + s.substring(1);
  String left(Duration d) {
    final min = (d.inSeconds / 60).ceil();
    return min < 60 ? '$min min' : '${min ~/ 60} h${min % 60 == 0 ? '' : ' ${min % 60} min'}';
  }

  if (diff == 0 && !now.isBefore(first.start)) {
    for (final l in running) {
      if (now.isBefore(l.start)) {
        return (
          eyebrow: 'Přestávka',
          title: name(l.code),
          detail: ['za ${left(l.start.difference(now))}', if (l.room.isNotEmpty) l.room].join(' · '),
          progress: null
        );
      }
      if (now.isBefore(l.end)) {
        final total = l.end.difference(l.start).inSeconds;
        return (
          eyebrow: 'Teď',
          title: name(l.code),
          detail: [
            'ještě ${left(l.end.difference(now))}',
            if (l.room.isNotEmpty) l.room
          ].join(' · '),
          progress: total <= 0 ? null : now.difference(l.start).inSeconds / total
        );
      }
    }
  }
  final start = 'První je ${name(first.code)}';
  return switch (diff) {
    0 => (
        eyebrow: 'Dnes ve škole',
        title: 'Začínáš v ${hhmm(first.start)}',
        detail: 'za ${left(first.start.difference(now))} · ${name(first.code)}',
        progress: null
      ),
    1 => (
        eyebrow: 'Zítra ve škole',
        title: 'Začínáš v ${hhmm(first.start)}',
        detail: start,
        progress: null
      ),
    _ => (
        eyebrow: 'Další škola za $diff ${diff < 5 ? 'dny' : 'dní'}',
        title: cap(formatDateCzLong(view.date).replaceFirst(RegExp(r' \d{4}$'), '')),
        detail: start,
        progress: null
      ),
  };
}

class _Line extends StatelessWidget {
  final AppState app;
  final List<DayLesson> lessons;
  final DateTime now;
  const _Line({required this.app, required this.lessons, required this.now});

  @override
  Widget build(BuildContext context) {
    // Větší písmo potřebuje širší zastávky, pak se linka posouvá do strany.
    final minWidth = MediaQuery.textScalerOf(context).scale(40);
    return LayoutBuilder(builder: (context, c) {
      final fits = minWidth * lessons.length <= c.maxWidth - 24;
      final row = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < lessons.length; i++)
            fits
                ? Expanded(child: _stop(context, i))
                : SizedBox(width: minWidth + 6, child: _stop(context, i)),
        ],
      );
      if (fits) return Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: row);
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: row,
      );
    });
  }

  Widget _stop(BuildContext context, int i) {
    final l = lessons[i];
    final p = context.plan;
    final tt = Theme.of(context).textTheme;
    final cancelled = l.state == LessonState.cancelled;
    final current = !cancelled && !now.isBefore(l.start) && now.isBefore(l.end);
    final past = !now.isBefore(l.end);
    final color = subjectColor(l.code, onDark: true);
    final size = current ? 26.0 : 18.0;
    Widget half(bool visible) => Expanded(
          child: Container(
              height: 4,
              color: visible ? p.onComposer.withOpacity(0.24) : Colors.transparent),
        );
    return Opacity(
      opacity: past ? 0.55 : 1,
      child: Column(
        children: [
          SizedBox(
            height: 28,
            child: Row(
              children: [
                half(i > 0),
                Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: cancelled ? Colors.transparent : color,
                    border: cancelled
                        ? Border.all(color: PlanColors.dark.test, width: 2.5)
                        : current
                            ? Border.all(color: p.onComposer, width: 4)
                            : null,
                  ),
                  child: cancelled
                      ? Icon(Icons.close_rounded, size: 12, color: PlanColors.dark.test)
                      : null,
                ),
                half(i < lessons.length - 1),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(app.dict.byCode(l.code)?.display ?? l.code,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              style: tt.labelMedium?.copyWith(
                color: p.onComposer,
                fontWeight: FontWeight.w800,
                decoration: cancelled ? TextDecoration.lineThrough : null,
                decorationColor: PlanColors.dark.test,
              )),
          Text(hhmm(l.start),
              maxLines: 1,
              softWrap: false,
              style: tt.labelSmall?.copyWith(
                  letterSpacing: 0,
                  color: p.onComposer.withOpacity(0.74),
                  fontFeatures: tabular)),
        ],
      ),
    );
  }
}
