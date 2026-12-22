/// Pomocné funkce pro práci s českým textem.
library;

const _diacritics = {
  'á': 'a', 'č': 'c', 'ď': 'd', 'é': 'e', 'ě': 'e', 'í': 'i', 'ň': 'n',
  'ó': 'o', 'ř': 'r', 'š': 's', 'ť': 't', 'ú': 'u', 'ů': 'u', 'ý': 'y',
  'ž': 'z', 'ä': 'a', 'ö': 'o', 'ü': 'u', 'ĺ': 'l', 'ľ': 'l',
  'ŕ': 'r', 'ô': 'o',
};

/// Malá písmena bez diakritiky. Délka textu zůstává stejná, takže pozice
/// v normalizovaném textu platí i v původním.
String normalize(String input) {
  final sb = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    final low = ch.toLowerCase();
    sb.write(_diacritics[low] ?? (low.length == ch.length ? low : ch));
  }
  return sb.toString();
}

/// Token = souvislý úsek písmen, číslic nebo `#` (kvůli „c#“).
final _tokenRe = RegExp(r'[a-z0-9#]+');

class Token {
  final String text;
  final int start;
  final int end;
  const Token(this.text, this.start, this.end);
  @override
  String toString() => text;
}

/// Rozdělí (už normalizovaný) text na tokeny s pozicemi.
List<Token> tokenize(String normalized) => _tokenRe
    .allMatches(normalized)
    .map((m) => Token(m.group(0)!, m.start, m.end))
    .toList();

int commonPrefixLength(String a, String b) {
  final n = a.length < b.length ? a.length : b.length;
  var i = 0;
  while (i < n && a.codeUnitAt(i) == b.codeUnitAt(i)) {
    i++;
  }
  return i;
}

/// Porovná slovo z textu se slovem aliasu: zkratky do 3 znaků jen přesně,
/// čtyřpísmenná slova smějí mít krátkou koncovku („gimp“ → „gimpu“), delší
/// se porovnají podle společného začátku, aby fungovalo české skloňování.
///
/// [maxExtra]: o kolik smí být slovo delší než alias („elektro“ má platit
/// pro „elektra“, ne pro „elektrárnu“).
bool wordMatches(String token, String aliasWord, {int maxExtra = 4}) {
  if (token == aliasWord) return true;
  if (token.length > aliasWord.length + maxExtra) return false;
  if (aliasWord.length < 4) return false;
  if (aliasWord.length == 4) {
    return token.length <= 6 && token.startsWith(aliasWord);
  }
  // Kořen: aspoň 5 znaků a nejvýš 2 znaky koncovky aliasu se smějí lišit
  // (databáze/databází, matika/matiky), ale „program“ ≠ „programování“
  // a „elektrárna“ ≠ „elektřina“.
  final need = aliasWord.length - 2 > 5 ? aliasWord.length - 2 : 5;
  return commonPrefixLength(token, aliasWord) >= need;
}
