/// Oprava překlepů: slovo z věty → slovo, které rozpoznávání zná.
///
/// Opravuje se jen pro účely rozpoznání, v názvu a popisu zůstává, co člověk
/// napsal. Raději nic než špatně: první písmeno musí sedět (nebo být jen
/// prohozené s druhým) a běžná česká slova podobná klíčovým se nechávají být.
library;

/// Vzdálenost slov: vložené, chybějící, jiné písmeno nebo dvě prohozená.
/// S [prefix] smí za [a] v [b] zůstat koncovka (nejvýš 3 písmena).
int typoDistance(String a, String b, {bool prefix = false}) {
  final d = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
  for (var i = 0; i <= a.length; i++) {
    d[i][0] = i;
  }
  for (var j = 0; j <= b.length; j++) {
    d[0][j] = j;
  }
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      final same = a[i - 1] == b[j - 1];
      var v = d[i - 1][j - 1] + (same ? 0 : 1);
      if (d[i - 1][j] + 1 < v) v = d[i - 1][j] + 1;
      if (d[i][j - 1] + 1 < v) v = d[i][j - 1] + 1;
      if (i > 1 &&
          j > 1 &&
          a[i - 1] == b[j - 2] &&
          a[i - 2] == b[j - 1] &&
          d[i - 2][j - 2] + 1 < v) {
        v = d[i - 2][j - 2] + 1;
      }
      d[i][j] = v;
    }
  }
  if (!prefix) return d[a.length][b.length];
  var best = d[a.length][b.length];
  for (var j = b.length - 3; j < b.length; j++) {
    if (j >= 1 && d[a.length][j] < best) best = d[a.length][j];
  }
  return best;
}

bool _sameStart(String a, String b) =>
    a[0] == b[0] ||
    (a.length > 1 && b.length > 1 && a[0] == b[1] && a[1] == b[0]);

/// Slova pro termín a druh povinnosti, na která se překlepy opravují.
const _keywords = [
  'zitra', 'zejtra', 'pozitri', 'pozejtri', 'dneska',
  'pondeli', 'utery', 'streda', 'stredu', 'stredy', 'ctvrtek', 'ctvrtka',
  'ctvrtku', 'patek', 'patku', 'sobota', 'sobotu', 'nedele', 'nedeli',
  'pristi', 'priste', 'prespristi', 'dalsi', 'hodina', 'hodinu', 'hodiny',
  'tyden', 'tydne', 'tydny', 'tydnu', 'prazdninach', 'prazdninami',
  'vanocich', 'vanoci', 'vanoce', 'jarnich', 'velikonocich',
  'test', 'testu', 'pisemka', 'pisemku', 'pisemky', 'piseme', 'zkouseni',
  'ctvrtletka', 'ctvrtletku', 'proverka', 'diktat',
  'ukol', 'ukoly', 'domaci', 'odevzdat', 'odevzdani', 'projekt',
  'referat', 'prezentace', 'prezentaci', 'cviceni', 'prinest', 'precist',
  'vypracovat', 'dodelat', 'udelat',
];

/// Běžná slova, která se klíčovým nebo předmětům jen podobají.
const _realWords = {
  'text', 'texty', 'textu', 'tesat', 'teste', 'tese', 'teze',
  'cesta', 'cesty', 'cestu', 'ceste', 'cestou', 'ceske', 'cesky',
  'matka', 'matky', 'matku', 'matce', 'matkou', 'matek',
  'stred', 'stredni', 'stredova', 'stredove', 'strelu', 'strecha', 'strechu',
  'pasek', 'pater', 'patere', 'patro', 'patra', 'paty', 'pata', 'patri',
  'pisen', 'pisne', 'pismo', 'pisma', 'pismeno', 'pismena', 'piseme',
  'ukon', 'ukony', 'ukaz', 'ukazky', 'tydnem', 'hodne', 'hodnota',
  'hodnoty', 'hodnotu', 'hodnot', 'projekce', 'projekci', 'priprava',
  'prist', 'pristup', 'pristupy', 'prostudovat', 'delat', 'dodat', 'dodavat',
  'udelam', 'udaj', 'udaje', 'sobe', 'soboty', 'nemec', 'nemci', 'nemcu',
  'elektrarna', 'elektrarny', 'elektrarnu', 'elektrarne',
  'program', 'programy', 'programu', 'graf', 'grafy', 'grafu', 'grafem',
  'literal', 'literaly', 'litera', 'mapa', 'mapy', 'praze', 'prace', 'praci',
  'praha', 'prahy', 'pravo', 'prava', 'operace', 'operaci', 'opera', 'opery',
  'operator', 'operatory', 'elektron', 'elektrony', 'elektronu', 'domacnost',
  'komponent', 'ekolog', 'ekologie', 'ekologii', 'ekonom', 'obcan', 'obcane',
  'obcanu', 'obcansky', 'obcanske', 'obcanska', 'mluvnici', 'anglie',
  'anglii', 'anglicky', 'anglicke', 'anglican', 'nemecko', 'nemecky',
  'hardcore', 'kyberneticky', 'kyberneticka', 'slova', 'slovo',
};

/// Klíčové slovo, na které je [word] nejspíš překlep, jinak null.
String? fixKeyword(String word) {
  if (word.length < 3 || word.contains(RegExp(r'[0-9#]'))) return null;
  if (_keywords.contains(word) || _realWords.contains(word)) return null;
  String? best;
  var bestD = 99;
  for (final k in _keywords) {
    if ((k.length - word.length).abs() > 2 || !_sameStart(word, k)) continue;
    final d = typoDistance(k, word);
    final limit = k.length >= 8 ? 2 : 1;
    if (d > limit || d >= bestD) continue;
    // U krátkých slov jen chybějící, zdvojené nebo prohozené písmeno
    // („tset“, „tes“); jiné písmeno už bývá jiné slovo („text“).
    if (k.length <= 4 && word.length == k.length && !_swapped(k, word)) continue;
    if (word.length > k.length && k.length <= 4 && !_doubled(k, word)) continue;
    best = k;
    bestD = d;
  }
  return best;
}

bool _swapped(String a, String b) =>
    (a.split('')..sort()).join() == (b.split('')..sort()).join();

bool _doubled(String k, String word) {
  for (var i = 1; i < word.length; i++) {
    if (word[i] == word[i - 1] &&
        word.replaceRange(i, i + 1, '') == k) {
      return true;
    }
  }
  return false;
}

/// Alias předmětu nebo příjmení, na které je [word] nejspíš překlep.
/// Koncovka se nepočítá, aby fungovalo skloňování („databzai“ → „databáze“).
/// Když sedí stejně dobře víc různých cílů, vrátí null.
/// [minLength]: kratší aliasy se nezkoušejí.
String? fixName(String word, Map<String, String> aliasToTarget, {int minLength = 5}) {
  if (word.length < 5 || _realWords.contains(word)) return null;
  String? best;
  var bestD = 99;
  var tie = false;
  for (final e in aliasToTarget.entries) {
    final alias = e.key;
    if (alias.length < minLength || !_sameStart(word, alias)) continue;
    final stem = alias.substring(0, alias.length - 1);
    if (word.length < stem.length - 1 || word.length > alias.length + 3) continue;
    final d = typoDistance(stem, word, prefix: true);
    if (d > (stem.length >= 7 ? 2 : 1)) continue;
    if (d < bestD) {
      best = alias;
      bestD = d;
      tie = false;
    } else if (d == bestD && aliasToTarget[best] != e.value) {
      tie = true;
    }
  }
  return tie ? null : best;
}
