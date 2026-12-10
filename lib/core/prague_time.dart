/// Práce s časem v zóně Europe/Prague.
///
/// Celá logika aplikace pracuje s „nástěnným“ pražským časem uloženým
/// v `DateTime.utc(...)` (jen jako kontejner bez zóny), aby výpočty dnů
/// nezávisely na zóně zařízení. Offset (+01:00 / +02:00) se dopočítá
/// až při zápisu do Notionu nebo plánování upozornění.
library;

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

bool _initialized = false;

tz.Location get prague {
  if (!_initialized) {
    tzdata.initializeTimeZones();
    _initialized = true;
  }
  return tz.getLocation('Europe/Prague');
}

/// Nástěnný čas (kontejner UTC) z hodnot.
DateTime wall(int y, int m, int d, [int h = 0, int min = 0]) =>
    DateTime.utc(y, m, d, h, min);

/// Datum bez času.
DateTime dateOnly(DateTime w) => DateTime.utc(w.year, w.month, w.day);

DateTime addDays(DateTime w, int n) =>
    DateTime.utc(w.year, w.month, w.day + n, w.hour, w.minute);

/// Aktuální pražský čas jako nástěnný čas.
DateTime nowPragueWall() {
  final n = tz.TZDateTime.now(prague);
  return DateTime.utc(n.year, n.month, n.day, n.hour, n.minute, n.second);
}

/// Převod nástěnného pražského času na skutečný okamžik.
tz.TZDateTime toPragueInstant(DateTime w) =>
    tz.TZDateTime(prague, w.year, w.month, w.day, w.hour, w.minute);

String _two(int n) => n.toString().padLeft(2, '0');

/// ISO 8601 s pražským offsetem, např. `2026-12-16T08:50:00+01:00`.
String toIsoWithPragueOffset(DateTime w) {
  final t = toPragueInstant(w);
  final off = t.timeZoneOffset;
  final sign = off.isNegative ? '-' : '+';
  final mins = off.inMinutes.abs();
  return '${t.year.toString().padLeft(4, '0')}-${_two(t.month)}-${_two(t.day)}'
      'T${_two(t.hour)}:${_two(t.minute)}:00'
      '$sign${_two(mins ~/ 60)}:${_two(mins % 60)}';
}

String isoDate(DateTime w) =>
    '${w.year.toString().padLeft(4, '0')}-${_two(w.month)}-${_two(w.day)}';

String hhmm(DateTime w) => '${w.hour}:${_two(w.minute)}';

/// Číslo týdne podle ISO 8601.
int isoWeekNumber(DateTime w) {
  final d = dateOnly(w);
  final thursday = d.add(Duration(days: 4 - d.weekday));
  final jan1 = DateTime.utc(thursday.year, 1, 1);
  final dayOfYear = thursday.difference(jan1).inDays + 1;
  return (dayOfYear - 1) ~/ 7 + 1;
}

/// Pondělí týdne, ve kterém leží datum.
DateTime mondayOf(DateTime w) => dateOnly(w).subtract(Duration(days: w.weekday - 1));

const _dny = ['po', 'út', 'st', 'čt', 'pá', 'so', 'ne'];
const _dnyDlouhe = [
  'pondělí', 'úterý', 'středa', 'čtvrtek', 'pátek', 'sobota', 'neděle'
];

/// „st 16. 12. 2026“
String formatDateCz(DateTime w) =>
    '${_dny[w.weekday - 1]} ${w.day}. ${w.month}. ${w.year}';

/// „čtvrtek 10. 12. 2026“
String formatDateCzLong(DateTime w) =>
    '${_dnyDlouhe[w.weekday - 1]} ${w.day}. ${w.month}. ${w.year}';

/// Parsuje "HH:MM" na (h, m).
(int, int)? parseHhmm(String? s) {
  if (s == null) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  if (h > 23 || min > 59) return null;
  return (h, min);
}

/// Skutečný okamžik → nástěnný pražský čas.
DateTime toPragueWallFromInstant(DateTime instant) {
  final t = tz.TZDateTime.from(instant, prague);
  return DateTime.utc(t.year, t.month, t.day, t.hour, t.minute);
}
