/// Otázka na lokální model: ke kterému předmětu povinnost patří?
///
/// Termín, druh i téma rozeznají pravidla spolehlivěji než malý model. Ptát
/// se ho má smysl jen na to, co ve větě není napsané a chce to znalosti
/// („test na sonety“ → čeština). Krátký prompt je navíc hned zpracovaný.
library;

import '../core/subjects.dart';

const _none = 'NIC';

String _about(Subject s) {
  final a = s.about.isNotEmpty ? s.about : s.topics.take(10).join(', ');
  return a.isEmpty ? '' : ': $a';
}

String _system(SubjectDictionary dict) {
  final lines = [
    for (final s in dict.subjects)
      '${s.code} = ${s.name}${_about(s)}',
  ];
  return '''
Jsi pomocník žáka střední školy, obor informační technologie. Dostaneš poznámku o úkolu nebo testu.
Podle tématu urči, do kterého předmětu patří.

PŘEDMĚTY:
${lines.join('\n')}

Odpověz jen zkratkou předmětu. Když poznámka není o škole (nákup, úřad, lékař, oslava) nebo se téma do žádného předmětu nehodí, odpověz $_none.

PŘÍKLADY:
zítra test na Shakespeara → CJL
v úterý test na zlomky → MAT
zítra vyzvednout balík → $_none
v pátek test na firewall → KYB
do středy napsat dopis kamarádovi v angličtině → ANJ
v sobotu výlet na hory → $_none''';
}

/// Neměnný začátek promptu, model ho zpracuje jednou a pak si ho pamatuje.
String subjectPrefix(SubjectDictionary dict) =>
    '<|im_start|>system\n${_system(dict)}<|im_end|>\n<|im_start|>user\n';

/// Celý prompt. Přemýšlení modelu Qwen3.5 se přeskočí, stojí desítky sekund.
String subjectPrompt(SubjectDictionary dict, String text) =>
    '${subjectPrefix(dict)}${text.trim().replaceAll(RegExp(r'\s+'), ' ')} →<|im_end|>\n'
    '<|im_start|>assistant\n<think>\n\n</think>\n\n';

/// Model smí odpovědět jen kódem předmětu (z [only], jsou-li) nebo NIC.
String subjectGrammar(SubjectDictionary dict, {List<String>? only}) {
  final codes = only == null
      ? dict.codes
      : dict.codes.where((c) => only.contains(c.toUpperCase()));
  return 'root ::= ${[...codes, _none].map((c) => '"$c"').join(' | ')}\n';
}

/// Kód předmětu z odpovědi, null = nejde poznat.
String? parseSubjectAnswer(String raw, SubjectDictionary dict) =>
    dict.byCode(raw.trim())?.code;
