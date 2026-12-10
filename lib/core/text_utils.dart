/// Pomocné funkce pro práci s českým textem.
library;

const _diacritics = {
  'á': 'a', 'č': 'c', 'ď': 'd', 'é': 'e', 'ě': 'e', 'í': 'i', 'ň': 'n',
  'ó': 'o', 'ř': 'r', 'š': 's', 'ť': 't', 'ú': 'u', 'ů': 'u', 'ý': 'y',
  'ž': 'z', 'ä': 'a', 'ö': 'o', 'ü': 'u', 'ĺ': 'l', 'ľ': 'l',
  'ŕ': 'r', 'ô': 'o',
};

/// Malá písmena bez diakritiky.
String normalize(String input) {
  final lower = input.toLowerCase();
  final sb = StringBuffer();
  for (final rune in lower.runes) {
    final ch = String.fromCharCode(rune);
    sb.write(_diacritics[ch] ?? ch);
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

/// Porovná slovo z textu se slovem aliasu podle pravidel zadání:
/// krátké aliasy (< 5 znaků) jen jako celé slovo, delší podle společného
/// začátku slova (≥ 5 znaků), aby fungovalo české skloňování.
bool wordMatches(String token, String aliasWord) {
  if (aliasWord.length < 5) return token == aliasWord;
  if (token == aliasWord) return true;
  // Kořen: aspoň 5 znaků a nejvýš 3 znaky koncovky aliasu se smějí lišit
  // (databáze/databází, matika/matiky), ale „program“ ≠ „programování“.
  final need = aliasWord.length - 3 > 5 ? aliasWord.length - 3 : 5;
  return commonPrefixLength(token, aliasWord) >= need;
}
