/// GBNF gramatika, která omezí výstup modelu na validní JSON podle části B
/// (včetně polí „ucitel“, „po_volnu“ a „pred_volnem“ z doplnění).
library;

import '../core/models.dart';
import '../core/schedule.dart';
import '../core/subjects.dart';

String _lit(String s) => '"\\"$s\\""';

String buildGrammar(SubjectDictionary dict, Schedule schedule) {
  final predmet = ['"null"', ...dict.codes.map(_lit)].join(' | ');
  final teachers = schedule.teachers.map((t) => t.surname).toSet();
  final ucitel = ['"null"', ...teachers.map(_lit)].join(' | ');
  final den = weekdayNames.map(_lit).join(' | ');
  final volno = holidayKinds.map(_lit).join(' | ');
  return '''
root ::= "{" ws "\\"polozky\\"" ws ":" ws "[" ws item ( ws "," ws item ){0,4} ws "]" ws "}"
item ::= "{" ws "\\"predmet\\"" ws ":" ws predmet ws "," ws "\\"ucitel\\"" ws ":" ws ucitel ws "," ws "\\"typ\\"" ws ":" ws typ ws "," ws "\\"nazev\\"" ws ":" ws text ws "," ws "\\"popis\\"" ws ":" ws text ws "," ws "\\"kdy\\"" ws ":" ws kdy ws "," ws "\\"nejasnosti\\"" ws ":" ws nejasnosti ws "}"
predmet ::= $predmet
ucitel ::= $ucitel
typ ::= "\\"test\\"" | "\\"ukol\\"" | "\\"odevzdat\\"" | "\\"projekt\\"" | "\\"jine\\""
kdy ::= "{" ws "\\"typ\\"" ws ":" ws kdytelo cas? ws "}"
kdytelo ::= "\\"dalsi_hodina\\"" | "\\"tento_tyden\\"" | "\\"neurceno\\"" | zahodin | relden | dentyden | zadny | zatydny | datum | povolnu | predvolnem
zahodin ::= "\\"za_hodin\\"" ws "," ws "\\"pocet\\"" ws ":" ws cislo
relden ::= "\\"relativni_den\\"" ws "," ws "\\"dny\\"" ws ":" ws cislo
dentyden ::= "\\"den_v_tydnu\\"" ws "," ws "\\"den\\"" ws ":" ws den ws "," ws "\\"posun_tydnu\\"" ws ":" ws [0-1]
zadny ::= "\\"za_dny\\"" ws "," ws "\\"pocet\\"" ws ":" ws cislo
zatydny ::= "\\"za_tydny\\"" ws "," ws "\\"pocet\\"" ws ":" ws cislo
datum ::= "\\"datum\\"" ws "," ws "\\"den\\"" ws ":" ws cislo ws "," ws "\\"mesic\\"" ws ":" ws cislo ws "," ws "\\"rok\\"" ws ":" ws ( rok | "null" )
povolnu ::= "\\"po_volnu\\"" ws "," ws "\\"volno\\"" ws ":" ws volno ws "," ws "\\"pocet\\"" ws ":" ws cislo
predvolnem ::= "\\"pred_volnem\\"" ws "," ws "\\"volno\\"" ws ":" ws volno
den ::= $den
volno ::= $volno
cas ::= ws "," ws "\\"cas\\"" ws ":" ws "\\"" [0-2] [0-9] ":" [0-5] [0-9] "\\""
nejasnosti ::= "[" ws ( nejasnost ( ws "," ws nejasnost ){0,3} )? ws "]"
nejasnost ::= "\\"predmet\\"" | "\\"kdy\\"" | "\\"typ\\"" | "\\"ucitel\\""
text ::= "\\"" znak{0,120} "\\""
znak ::= [^"\\\\\\x00-\\x1F] | "\\\\" ["\\\\/nt]
cislo ::= [0-9] | [1-9] [0-9] | [1-9] [0-9] [0-9]
rok ::= "20" [0-9] [0-9]
ws ::= " "?
''';
}
