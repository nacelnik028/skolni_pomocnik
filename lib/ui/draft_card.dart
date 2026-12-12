import 'package:flutter/material.dart';

import '../app/app_state.dart';
import '../core/draft.dart';
import '../core/models.dart';
import '../core/prague_time.dart';
import '../core/resolver.dart';
import '../core/schedule.dart';
import 'theme.dart';

/// Karta náhledu: „Test z PSI – DHCP · st 16. 12. 2026 · 8:50–9:35“.
class DraftCard extends StatelessWidget {
  final AppState app;
  final Draft draft;
  final bool saving;
  final ValueChanged<Draft> onChanged;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  const DraftCard({
    super.key,
    required this.app,
    required this.draft,
    required this.saving,
    required this.onChanged,
    required this.onSave,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final p = context.plan;
    final d = draft;
    final accent = p.forType(d.item.type);
    final subj = app.dict.byCode(d.subject);
    final sel = d.selected;
    final alternatives = d.resolution.alternatives.where((a) => a != sel).toList();
    final daySlots = sel == null ? const <LessonSlot>[] : app.schedule.slotsOn(sel.date);
    final room = sel?.slot?.lesson.room ?? '';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Hlavička v barvě typu.
          Container(
            color: accent.withOpacity(cs.brightness == Brightness.dark ? 0.16 : 0.09),
            padding: const EdgeInsets.fromLTRB(18, 16, 8, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _TypeBadge(type: d.item.type),
                      const SizedBox(height: 10),
                      Text(d.title, style: tt.titleLarge),
                      const SizedBox(height: 4),
                      Text(
                        sel == null ? 'Termín – vyber níže' : _when(sel),
                        style: tt.bodyLarge?.copyWith(
                          color: sel == null ? cs.error : cs.onSurfaceVariant,
                          fontWeight: sel == null ? FontWeight.w700 : null,
                          fontFeatures: tabular,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Zahodit',
                  onPressed: saving ? null : onCancel,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          if (sel != null &&
              !sel.allDay &&
              daySlots.any((s) => sel.slot != null ? sel.slot == s : sel.start == s.start))
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 14, 10, 0),
              child: _DayLine(slots: daySlots, selected: sel, color: accent),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _InfoRow(
                  label: 'Předmět',
                  value: subj == null
                      ? (d.noSubjectConfirmed ? 'Bez předmětu' : 'Neznámý')
                      : '${subj.display} – ${subj.name}',
                  error: d.needsSubject,
                ),
                if (d.teacherName != null) _InfoRow(label: 'Učitel', value: d.teacherName!),
                if (room.isNotEmpty) _InfoRow(label: 'Učebna', value: room),
                if (d.item.description.isNotEmpty)
                  _InfoRow(label: 'Popis', value: d.item.description),
                for (final w in d.warnings)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: NoticeBar(
                      icon: Icons.warning_amber_rounded,
                      color: p.odevzdat,
                      title: w,
                    ),
                  ),
                if (d.needsSubject) ...[
                  const SectionLabel('Který předmět?',
                      padding: EdgeInsets.fromLTRB(0, 16, 0, 8)),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (d.check.suggestion != null)
                        ActionChip(
                          avatar: Icon(Icons.lightbulb_outline_rounded, size: 18, color: p.odevzdat),
                          label: Text('Návrh: ${d.check.suggestion}'),
                          onPressed: () => onChanged(
                              app.drafts.withSubject(d, d.check.suggestion, app.now())),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.list_rounded, size: 18),
                        label: const Text('Vybrat…'),
                        onPressed: () => _pickSubject(context),
                      ),
                      ActionChip(
                        label: const Text('Bez předmětu'),
                        onPressed: () => onChanged(app.drafts.withSubject(d, null, app.now())),
                      ),
                    ],
                  ),
                ],
                if (alternatives.isNotEmpty) ...[
                  SectionLabel(sel == null ? 'Vyber termín' : 'Jiný termín',
                      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8)),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final a in alternatives.take(6))
                        ActionChip(
                          avatar: Icon(Icons.event_rounded, size: 18, color: accent),
                          label: Text(_altLabel(a),
                              style: const TextStyle(fontFeatures: tabular)),
                          onPressed: () => onChanged(app.drafts.select(d, a)),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 14, 14, 14),
            child: Row(
              children: [
                TextButton.icon(
                  onPressed: saving ? null : () => _edit(context),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  label: const Text('Upravit'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: (!d.canSave || saving) ? null : onSave,
                  icon: saving
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.4, color: cs.onPrimary))
                      : const Icon(Icons.check_rounded),
                  label: Text(saving ? 'Ukládám…' : 'Uložit do Notionu'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _when(TimeChoice s) {
    final date = formatDateCzLong(s.date);
    if (s.allDay) return '$date · celý den';
    return '$date · ${hhmm(s.start!)}–${hhmm(s.end!)}';
  }

  String _altLabel(TimeChoice a) {
    final subj = a.slot != null && a.slot!.subject != draft.subject ? '${a.slot!.subject} ' : '';
    final note = a.note != null && a.slot == null ? ' (${a.note})' : '';
    return '$subj${a.label}$note';
  }

  Future<void> _pickSubject(BuildContext context) async {
    final code = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          for (final s in app.dict.subjects)
            ListTile(
              leading: CircleAvatar(
                radius: 20,
                backgroundColor: Theme.of(ctx).colorScheme.surfaceContainerHigh,
                child: Text(s.display,
                    style: Theme.of(ctx).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800)),
              ),
              title: Text(s.name),
              onTap: () => Navigator.pop(ctx, s.code),
            ),
        ],
      ),
    );
    if (code != null) onChanged(app.drafts.withSubject(draft, code, app.now()));
  }

  Future<void> _edit(BuildContext context) async {
    final res = await showDialog<Draft>(
      context: context,
      builder: (_) => _EditDialog(app: app, draft: draft),
    );
    if (res != null) onChanged(res);
  }
}

/// Den jako linka: hodiny jsou stanice, vybraná hodina je velká zastávka.
class _DayLine extends StatelessWidget {
  final List<LessonSlot> slots;
  final TimeChoice selected;
  final Color color;
  const _DayLine({required this.slots, required this.selected, required this.color});

  bool _isSelected(LessonSlot s) =>
      selected.slot != null ? selected.slot == s : selected.start == s.start;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    const stationW = 54.0;
    return LayoutBuilder(builder: (context, c) {
      final w = (c.maxWidth / slots.length).clamp(stationW, 120.0);
      final total = w * slots.length;
      final row = SizedBox(
        width: total,
        height: 74,
        child: Stack(
          children: [
            Positioned(
              left: w / 2,
              right: w / 2,
              top: 19,
              child: Container(
                height: 6,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.35),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            for (var i = 0; i < slots.length; i++)
              Positioned(
                left: i * w,
                width: w,
                top: 0,
                child: _station(context, slots[i], i, cs, tt),
              ),
          ],
        ),
      );
      if (total <= c.maxWidth) return Center(child: row);
      final selIndex = slots.indexWhere(_isSelected);
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        controller: ScrollController(
          initialScrollOffset:
              selIndex < 0 ? 0 : (selIndex * w - c.maxWidth / 2 + w / 2).clamp(0, total - c.maxWidth),
        ),
        child: row,
      );
    });
  }

  Widget _station(BuildContext context, LessonSlot s, int i, ColorScheme cs, TextTheme tt) {
    final on = _isSelected(s);
    final size = on ? 30.0 : 16.0;
    return Column(
      children: [
        SizedBox(
          height: 44,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? color : cs.surfaceContainerLowest,
                border: Border.all(color: color, width: on ? 0 : 3.5),
                boxShadow: on
                    ? [BoxShadow(color: color.withOpacity(0.35), blurRadius: 10, offset: const Offset(0, 3))]
                    : null,
              ),
              child: on
                  ? Icon(Icons.flag_rounded, size: 16, color: context.plan.onType(color))
                  : null,
            ),
          ),
        ),
        Text(s.subject,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: tt.labelMedium?.copyWith(
              fontWeight: on ? FontWeight.w800 : FontWeight.w500,
              color: on ? cs.onSurface : cs.onSurfaceVariant,
            )),
        Text(hhmm(s.start),
            style: tt.labelSmall?.copyWith(
              color: cs.onSurfaceVariant.withOpacity(on ? 1 : 0.75),
              fontFeatures: tabular,
            )),
      ],
    );
  }
}

class _TypeBadge extends StatelessWidget {
  final ItemType type;
  const _TypeBadge({required this.type});
  @override
  Widget build(BuildContext context) {
    final p = context.plan;
    final c = p.forType(type);
    final icon = switch (type) {
      ItemType.test => Icons.quiz_outlined,
      ItemType.ukol => Icons.edit_note_rounded,
      ItemType.odevzdat => Icons.outbox_outlined,
      ItemType.projekt => Icons.rocket_launch_outlined,
      ItemType.jine => Icons.push_pin_outlined,
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: p.onType(c)),
          const SizedBox(width: 5),
          Text(itemTypeLabel(type),
              style: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(color: p.onType(c), fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final bool error;
  const _InfoRow({required this.label, required this.value, this.error = false});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(label, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ),
          Expanded(
            child: Text(value,
                style: tt.bodyLarge?.copyWith(
                  color: error ? cs.error : cs.onSurface,
                  fontWeight: error ? FontWeight.w700 : FontWeight.w500,
                )),
          ),
        ],
      ),
    );
  }
}

/// Úprava názvu, předmětu, data a hodiny.
class _EditDialog extends StatefulWidget {
  final AppState app;
  final Draft draft;
  const _EditDialog({required this.app, required this.draft});
  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final TextEditingController _title =
      TextEditingController(text: widget.draft.title);
  late Draft _d = widget.draft;
  late DateTime _date = widget.draft.selected?.date ?? dateOnly(widget.app.now());
  late bool _allDay = widget.draft.selected?.allDay ?? true;
  late TimeOfDay _start = _tod(widget.draft.selected?.start) ?? const TimeOfDay(hour: 8, minute: 0);
  late TimeOfDay _end = _tod(widget.draft.selected?.end) ?? const TimeOfDay(hour: 8, minute: 45);

  static TimeOfDay? _tod(DateTime? w) =>
      w == null ? null : TimeOfDay(hour: w.hour, minute: w.minute);

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final lessons = app.schedule.slotsOn(_date);
    return AlertDialog(
      title: const Text('Upravit položku'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _title,
                decoration: const InputDecoration(labelText: 'Název'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                value: _d.subject,
                decoration: const InputDecoration(labelText: 'Předmět'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Bez předmětu')),
                  for (final s in app.dict.subjects)
                    DropdownMenuItem(value: s.code, child: Text('${s.display} – ${s.name}')),
                ],
                onChanged: (v) => setState(() {
                  _d = app.drafts.withSubject(_d, v, app.now());
                  if (!_d.titleEdited) _title.text = _d.title;
                  if (_d.selected != null) {
                    _date = _d.selected!.date;
                    _allDay = _d.selected!.allDay;
                    _start = _tod(_d.selected!.start) ?? _start;
                    _end = _tod(_d.selected!.end) ?? _end;
                  }
                }),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today),
                title: Text(formatDateCzLong(_date)),
                subtitle: app.schedule.holidayOn(_date) != null
                    ? Text(app.schedule.holidayOn(_date)!.name)
                    : null,
                onTap: () async {
                  final p = await showDatePicker(
                    context: context,
                    initialDate: DateTime(_date.year, _date.month, _date.day),
                    firstDate: DateTime(2025),
                    lastDate: DateTime(2028),
                  );
                  if (p != null) setState(() => _date = DateTime.utc(p.year, p.month, p.day));
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Celý den'),
                value: _allDay,
                onChanged: (v) => setState(() => _allDay = v),
              ),
              if (!_allDay) ...[
                if (lessons.isNotEmpty) ...[
                  Text('Hodiny v ten den:', style: Theme.of(context).textTheme.labelLarge),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final l in lessons)
                        ChoiceChip(
                          label: Text('${l.subject} ${hhmm(l.start)}'),
                          selected: _start.hour == l.start.hour &&
                              _start.minute == l.start.minute,
                          onSelected: (_) => setState(() {
                            _start = TimeOfDay(hour: l.start.hour, minute: l.start.minute);
                            _end = TimeOfDay(hour: l.end.hour, minute: l.end.minute);
                          }),
                        ),
                    ],
                  ),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        icon: const Icon(Icons.schedule),
                        label: Text('Od ${_start.format(context)}'),
                        onPressed: () async {
                          final t = await showTimePicker(context: context, initialTime: _start);
                          if (t != null) setState(() => _start = t);
                        },
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        icon: const Icon(Icons.schedule),
                        label: Text('Do ${_end.format(context)}'),
                        onPressed: () async {
                          final t = await showTimePicker(context: context, initialTime: _end);
                          if (t != null) setState(() => _end = t);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Zrušit')),
        FilledButton(
          onPressed: () {
            var d = app.drafts.withManualTime(
              _d,
              _date,
              start: _allDay ? null : (_start.hour, _start.minute),
              end: _allDay ? null : (_end.hour, _end.minute),
            );
            final edited = _title.text.trim() != d.title;
            d = d.copyWith(
                title: _title.text.trim(),
                titleEdited: d.titleEdited || edited,
                noSubjectConfirmed: _d.subject == null ? true : null);
            Navigator.pop(context, d);
          },
          child: const Text('Použít'),
        ),
      ],
    );
  }
}
