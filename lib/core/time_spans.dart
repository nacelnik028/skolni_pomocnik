/// Hledání časových údajů v (normalizované) větě i s jejich polohou.
library;

import 'models.dart';

/// Kus věty, který říká „kdy“. [spec] null = údaj je jen neurčitý
/// („někdy v lednu“) nebo jde jen o hodinu ([clock]).
class TimeSpan {
  final int start;
  final int end;
  final WhenSpec? spec;
  final String? clock;
  const TimeSpan(this.start, this.end, {this.spec, this.clock});
}

const _numbers = {
  'jeden': 1, 'jednu': 1, 'jedna': 1, 'jedno': 1, 'dva': 2, 'dve': 2,
  'tri': 3, 'ctyri': 4, 'pet': 5, 'sest': 6, 'sedm': 7, 'osm': 8,
  'devet': 9, 'deset': 10, 'jedenact': 11, 'dvanact': 12, 'trinact': 13,
  'ctrnact': 14, 'patnact': 15, 'dvacet': 20, 'tricet': 30,
};
final _num = '(\\d{1,3}|${_numbers.keys.join('|')})';
int _toInt(String s) => int.tryParse(s) ?? _numbers[s] ?? 1;

const _months = {
  'led': 1, 'unor': 2, 'brez': 3, 'dub': 4, 'kvet': 5, 'cerven': 6,
  'cervn': 6, 'cervenc': 7, 'srp': 8, 'zari': 9, 'rij': 10, 'listopad': 11,
  'prosin': 12,
};
const _monthRe = r'(led(?:en|na)|unora?|brez(?:en|na)|dub(?:en|na)|'
    r'kvet(?:en|na)|cervence?|cerve?na?|srp(?:en|na)|zari|rij(?:en|na)|'
    r'listopadu?|prosin(?:ec|ce))';

int _month(String s) {
  var best = '';
  for (final k in _months.keys) {
    if (s.startsWith(k) && k.length > best.length) best = k;
  }
  return _months[best]!;
}

const _ordinals = {
  'prvniho': 1, 'druheho': 2, 'tretiho': 3, 'ctvrteho': 4, 'pateho': 5,
  'sesteho': 6, 'sedmeho': 7, 'osmeho': 8, 'devateho': 9, 'desateho': 10,
  'jedenacteho': 11, 'dvanacteho': 12, 'trinacteho': 13, 'ctrnacteho': 14,
  'patnacteho': 15, 'sestnacteho': 16, 'sedmnacteho': 17,
  'osmnacteho': 18, 'devatenacteho': 19, 'dvacateho': 20, 'tricateho': 30,
};

/// Slova, za kterými číslo není datum, ale strana, cvičení, kapitola…
final _pageBefore = RegExp(
    r'(?:^|[^a-z])(?:s|str|strana|strany|strane|cv|cvic|cviceni|uloha|ulohu|'
    r'ulohy|priklad|priklady|pr|kap|kapitola|kapitolu|kapitoly|lekce|lekci|'
    r'unit|bod|body|verze|otazky|otazka|otazku|c|cislo|tab|obr|'
    r'workbook|wb|sb)\.?\s*(?:[\d/]+[a-z]?\s*(?:[-–,]|a)\s*)*$');

const _wd = r'(pondel(?:i|ka|ku|kem|ek|ni|nim)|uter(?:y|ek|ka|ku|ni|nim|ym)|'
    r'stred(?:a|u|y|e|ou|ecni|ecnim)|ctvrt(?:ek|ka|ku|kem|ecni|ecnim)|'
    r'pat(?:ek|ku|kem|ecni|ecnim)|sobot(?:a|u|y|e|ou|ni)|nedel(?:e|i|ni))';
const _wdShort = r'(po|ut|st|ct|pa|so|ne)';

int _weekday(String s) {
  const stems = ['po', 'ut', 'st', 'ct', 'pa', 'so', 'ne'];
  return stems.indexOf(s.substring(0, 2)) + 1;
}

const _holidayWord =
    r'(vanoc\w*(?:\s+prazdnin\w*)?|novem\s+roce|novym\s+rokem|novy\s+rok|'
    r'(?:jarn|podzimn|letn|hlavn|pololetn|velikonocn)\w*(?:\s+prazdnin\w*)?|'
    r'pololet\w*|velikonoc\w*|podzim\w*|prazdnin\w*|svatk\w*|svatc\w*|volnu|volnem)';

String _holiday(String w) {
  if (w.startsWith('vanoc') || w.startsWith('nov')) return 'vanocni';
  if (w.startsWith('jarn')) return 'jarni';
  if (w.startsWith('pololet')) return 'pololetni';
  if (w.startsWith('velikonoc')) return 'velikonocni';
  if (w.startsWith('podzim')) return 'podzimni';
  if (w.startsWith('letn') || w.startsWith('hlavn')) return 'letni';
  return 'nejblizsi';
}

const _pre = r'(?:(?:nejpozdeji|hned|uz|az|asi|tak|behem|termin)\s+)*'
    r'(?:(?:v|ve|na|do|od|ode|o|k|ke|pro|pres|dne)\s+)?';
const _daytime = r'(?:\s+(?:rano|dopoledne|odpoledne|vecer))?';

/// Všechny časové údaje ve větě, seřazené podle polohy.
///
/// [stopWord] řekne, jestli slovo na dané pozici už patří k něčemu jinému
/// (předmět, druh povinnosti, předložka) – jen pak je samotné „20.“ den.
List<TimeSpan> findTimes(String n, {required bool Function(int pos) stopWord}) {
  final out = <TimeSpan>[];
  bool free(int s, int e) => out.every((t) => e <= t.start || s >= t.end);
  void add(String re, WhenSpec? Function(RegExpMatch m) f,
      {bool vague = false, bool page = false}) {
    for (final m in RegExp('(?<![a-z0-9#])$re').allMatches(n)) {
      if (!free(m.start, m.end)) continue;
      if (page && _pageBefore.hasMatch(n.substring(0, m.start))) continue;
      final w = f(m);
      if (w == null && !vague) continue;
      out.add(TimeSpan(m.start, m.end, spec: w));
    }
  }

  WhenSpec? date(int d, int? mo, [int? y]) =>
      d < 1 || d > 31 || (mo != null && (mo < 1 || mo > 12))
          ? null
          : WhenSpec(WhenKind.datum, day: d, month: mo, year: y);
  int? year(String? s) => s == null ? null : int.parse(s);

  // --- Datum ---------------------------------------------------------------
  add('$_pre(\\d{4})-(\\d{1,2})-(\\d{1,2})\\b',
      (m) => date(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!)));
  add('$_pre(\\d{1,2})\\.\\s?(\\d{1,2})\\.(?:\\s?(\\d{4}|\\d{2})(?![\\d.:/]))?',
      (m) => date(int.parse(m[1]!), int.parse(m[2]!), year(m[3])),
      page: true);
  add('$_pre(\\d{1,2})/(\\d{1,2})(?:/(\\d{4}|\\d{2}))?(?![\\d/])',
      (m) => date(int.parse(m[1]!), int.parse(m[2]!), year(m[3])),
      page: true);
  add('$_pre(\\d{1,2})\\.?\\s*$_monthRe\\b(?:\\s+(\\d{4}))?',
      (m) => date(int.parse(m[1]!), _month(m[2]!), year(m[3])));
  add('$_pre(?:(dvacateho|tricateho)\\s+)?(${_ordinals.keys.join('|')})\\s+$_monthRe\\b',
      (m) => date((_ordinals[m[1]] ?? 0) + _ordinals[m[2]!]!, _month(m[3]!)));

  // --- Hodina na hodinkách -------------------------------------------------
  void clock(String re, (int, int)? Function(RegExpMatch m) f) {
    for (final m in RegExp('(?<![a-z0-9#])$re').allMatches(n)) {
      if (!free(m.start, m.end)) continue;
      final t = f(m);
      if (t == null || t.$1 > 23 || t.$2 > 59) continue;
      String two(int v) => v.toString().padLeft(2, '0');
      out.add(TimeSpan(m.start, m.end, clock: '${two(t.$1)}:${two(t.$2)}'));
    }
  }

  clock('(?:(?:v|ve|od|do|na|k|ke)\\s+)?(\\d{1,2}):(\\d{2})(?![\\d.:])$_daytime',
      (m) => (int.parse(m[1]!), int.parse(m[2]!)));
  clock('(?:v|ve|od)\\s+(\\d{1,2})\\.(\\d{2})(?![\\d.:])$_daytime',
      (m) => (int.parse(m[1]!), int.parse(m[2]!)));
  clock(
      '(?:v|ve|od)\\s+(\\d{1,2})(?:\\s*(hod\\w*|h)\\b)?(?![.:/\\d])(\\s+(?:rano|dopoledne|odpoledne|vecer))?',
      (m) {
    final h = int.parse(m[1]!);
    if (h < 1) return null;
    var next = m.end;
    while (next < n.length && n[next] == ' ') {
      next++;
    }
    final explicit = m[2] != null || m[3] != null;
    final ends = next >= n.length || !RegExp(r'[a-z0-9]').hasMatch(n[next]);
    if (!explicit && !ends && !stopWord(next)) return null; // „ve 3 krocích“
    final morning = (m[3] ?? '').contains('rano') || (m[3] ?? '').contains('dopol');
    return (h < 7 && !morning ? h + 12 : h, 0); // „ve 3“ = 15:00
  });

  // „18.12“ bez tečky na konci (až po čase, „v 10.45“ je hodina).
  add('$_pre(\\d{1,2})\\.(\\d{1,2})(?![\\d.:/])',
      (m) => date(int.parse(m[1]!), int.parse(m[2]!)),
      page: true);

  // --- Prázdniny -----------------------------------------------------------
  add('(?:v\\s+)?(?:posledni\\s+hodin\\w*\\s+)?(?:(?:tesne|jeste|do|hned)\\s+)?pred\\s+$_holidayWord',
      (m) => WhenSpec(WhenKind.predVolnem, holiday: _holiday(m[1]!)));
  add('(?:(prvni|druh\\w+|treti)\\s+hodin\\w*\\s+)?(?:(?:hned|az)\\s+)?po\\s+$_holidayWord',
      (m) {
    final h = m[1] ?? '';
    return WhenSpec(WhenKind.poVolnu,
        holiday: _holiday(m[2]!),
        count: h.startsWith('druh') ? 2 : (h == 'treti' ? 3 : 1));
  });

  // --- Hodiny předmětu -----------------------------------------------------
  add('$_pre(?:prespristi)\\s+hodin\\w*',
      (_) => const WhenSpec(WhenKind.zaHodin, count: 2));
  add('za\\s+$_num\\s+hodin\\w*',
      (m) => WhenSpec(WhenKind.zaHodin, count: _toInt(m[1]!)));
  add('$_pre(?:dalsi|pristi)\\s+hodin\\w*|na\\s+hodinu\\b|(?:na\\s+)?priste\\b(?:\\s+na\\s+hodinu\\b)?',
      (_) => const WhenSpec(WhenKind.dalsiHodina));

  // --- Dny -----------------------------------------------------------------
  add('$_pre(?:pozitr\\w*|pozejtr\\w*)$_daytime',
      (_) => const WhenSpec(WhenKind.relativniDen, days: 2));
  add('$_pre(?:zitr\\w*|zejtr\\w*)$_daytime',
      (_) => const WhenSpec(WhenKind.relativniDen, days: 1));
  add('$_pre(?:dnes|dneska|dnesni\\w*|dnesk\\w*)\\b$_daytime',
      (_) => const WhenSpec(WhenKind.relativniDen, days: 0));

  WhenSpec wd(String day, {bool next = false}) => WhenSpec(WhenKind.denVTydnu,
      weekday: _weekday(day), weekOffset: next ? 1 : 0);
  add('$_pre(?:(pristi\\w*|dalsi\\w*|tent\\w*|tuto|tuhle|toto|tohle|tuhl\\w*|teto|nejblizsi\\w*)\\s+)?$_wd\\b(\\s+za\\s+tyden)?$_daytime',
      (m) => wd(m[2]!, next: (m[1] ?? '').startsWith('pristi') || m[3] != null));
  add('(?:nejpozdeji\\s+|uz\\s+|az\\s+)?(?:v|ve|na|do|pristi)\\s+$_wdShort\\b(?!\\s+(?:vanoc|prazdn|jarn|obed))\\.?',
      (m) => wd(m[1]!, next: m[0]!.startsWith('pristi')));
  // Zkratka bez předložky jen na začátku nebo konci („út test z mat“).
  for (final re in ['^\\s*(ut|st|ct|pa)\\b\\.?', '\\b(ut|ct|pa)\\s*\$']) {
    final m = RegExp(re, multiLine: true).firstMatch(n);
    if (m != null && free(m.start, m.end)) {
      out.add(TimeSpan(m.start, m.end, spec: wd(m[1]!)));
    }
  }

  // --- Víkend a týdny ------------------------------------------------------
  add('(?:do|pred)\\s+(?:konce?\\s+tydne|vikend\\w*)|(?:na\\s+)?kon\\w+\\s+tydne',
      (_) => const WhenSpec(WhenKind.denVTydnu, weekday: 5, weekOffset: 0));
  add('po\\s+vikendu',
      (_) => const WhenSpec(WhenKind.denVTydnu, weekday: 1, weekOffset: 0));
  add('(?:o|pres|na)\\s+vikend\\w*',
      (_) => const WhenSpec(WhenKind.denVTydnu, weekday: 6, weekOffset: 0));
  add('za\\s+$_num\\s+(?:dni|dny|den|dnu)\\b',
      (m) => WhenSpec(WhenKind.zaDny, count: _toInt(m[1]!)));
  add('do\\s+$_num\\s+(?:dni|dnu)\\b',
      (m) => WhenSpec(WhenKind.zaDny, count: _toInt(m[1]!)));
  add('za\\s+$_num\\s+tyd\\w*',
      (m) => WhenSpec(WhenKind.zaTydny, count: _toInt(m[1]!)));
  add('$_pre(?:prespristi\\w*)\\s+tyd\\w*',
      (_) => const WhenSpec(WhenKind.zaTydny, count: 2));
  add('za\\s+mesic', (_) => const WhenSpec(WhenKind.zaTydny, count: 4));
  add('za\\s+tyden|do\\s+tydne|$_pre(?:pristi\\w*|dalsi\\w*)\\s+tyd\\w*',
      (_) => const WhenSpec(WhenKind.zaTydny, count: 1));
  add('(?:jeste\\s+)?$_pre(?:tent\\w*|tohoto|tomto|tomhle|tohohle)\\s+tyd\\w*',
      (_) => const WhenSpec(WhenKind.tentoTyden));

  // --- Jen den v měsíci: „na 20.“, „20. test z matiky“ ----------------------
  for (final m in RegExp(
          '(?<![a-z0-9#.])(?:((?:nejpozdeji\\s+|az\\s+)?(?:na|do|od|dne))\\s+)?(\\d{1,2})(?:\\.(?:teho)?|\\s?teho)(?![\\d.:])')
      .allMatches(n)) {
    if (!free(m.start, m.end)) continue;
    if (_pageBefore.hasMatch(n.substring(0, m.start))) continue;
    final d = date(int.parse(m[2]!), null);
    if (d == null) continue;
    var next = m.end;
    while (next < n.length && n[next] == ' ') {
      next++;
    }
    final ends = next >= n.length || !RegExp(r'[a-z0-9]').hasMatch(n[next]);
    if (ends || stopWord(next)) out.add(TimeSpan(m.start, m.end, spec: d));
  }

  // --- Neurčité ------------------------------------------------------------
  add('(?:nekdy\\s+)?(?:zacatkem|koncem|pulkou|v\\s+pulce|na\\s+zacatku|na\\s+konci|v|ve|behem)\\s+'
      '(?:ledn[ua]|unor[ua]|brezn[ua]|dubn[ua]|kvetn[ua]|cervn[ua]|cervenc[ie]|zari|rijn[ua]|listopadu|prosinc[ie])\\b',
      (_) => null, vague: true);
  add('(?:nekdy|brzy|brzo|casem)\\b', (_) => null, vague: true);

  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

/// Spojí údaje z jednoho úseku: „příští týden“ + „ve středu“ → příští středa,
/// „v pátek“ + „15.1.“ → datum. Vrací i to, jestli si dva údaje odporují.
(WhenSpec?, bool conflict) combineTimes(Iterable<TimeSpan> spans) {
  final specs = spans.map((s) => s.spec).whereType<WhenSpec>().toList();
  final clock = spans.map((s) => s.clock).whereType<String>().firstOrNull;
  if (specs.isEmpty) return (null, false);
  WhenSpec done(WhenSpec w) => clock == null ? w : w.copyWith(time: clock);

  final dates = specs.where((w) => w.kind == WhenKind.datum).toList();
  if (dates.isNotEmpty) {
    return (done(dates.first), dates.length > 1);
  }
  final days = specs.where((w) => w.kind == WhenKind.denVTydnu).toList();
  final weeks = specs
      .where((w) => w.kind == WhenKind.zaTydny || w.kind == WhenKind.tentoTyden)
      .toList();
  if (days.isNotEmpty) {
    var d = days.first;
    if (weeks.isNotEmpty && (d.weekOffset ?? 0) == 0) {
      d = WhenSpec(WhenKind.denVTydnu,
          weekday: d.weekday, weekOffset: weeks.first.count ?? 0);
    }
    final others = specs.length - days.length - weeks.length;
    return (done(d), days.length > 1 || others > 0);
  }
  return (done(specs.first), specs.length > 1);
}
