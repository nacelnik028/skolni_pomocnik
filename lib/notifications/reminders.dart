/// Výpočet upozornění – čistá logika (testovatelná bez pluginu).
library;

import '../core/prague_time.dart';
import '../notion/notion_client.dart';

class Reminder {
  final int id;
  final String title;
  final String body;
  final DateTime at; // nástěnný pražský čas
  const Reminder(this.id, this.title, this.body, this.at);
  @override
  String toString() => '$at $title';
}

/// Stabilní 31bitové ID (FNV-1a), `String.hashCode` se mezi spuštěními mění.
int stableId(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h & 0x7fffffff;
}

List<Reminder> computeReminders(
  List<NotionItem> items,
  DateTime nowWall, {
  int eveningHour = 18,
  int eveningMinute = 0,
  bool morningForTests = false,
  int morningHour = 7,
  int morningMinute = 0,
}) {
  final out = <Reminder>[];
  for (final it in items) {
    if (it.done || it.date == null) continue;
    final when = it.allDay ? 'celý den' : 'v ${hhmm(it.start!)}';
    final evening = addDays(it.date!, -1)
        .add(Duration(hours: eveningHour, minutes: eveningMinute));
    if (evening.isAfter(nowWall)) {
      out.add(Reminder(stableId('${it.id}#vecer'), 'Zítra: ${it.title}',
          '${formatDateCz(it.date!)} $when', evening));
    }
    if (morningForTests && it.tags.contains('Test')) {
      final morning =
          it.date!.add(Duration(hours: morningHour, minutes: morningMinute));
      final beforeStart = it.start == null || morning.isBefore(it.start!);
      if (morning.isAfter(nowWall) && beforeStart) {
        out.add(Reminder(stableId('${it.id}#rano'), 'Dnes: ${it.title}',
            'Dnes $when', morning));
      }
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}
