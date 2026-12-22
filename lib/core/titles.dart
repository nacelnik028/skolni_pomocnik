import 'models.dart';
import 'subjects.dart';

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Opraví „z ZDB“ → „ze ZDB“ apod.
String fixPrepositions(String title, SubjectDictionary dict) {
  var out = title;
  for (final s in dict.subjects) {
    if (s.fromPreposition != 'ze') continue;
    out = out.replaceAllMapped(
        RegExp('(^|\\s)([zZ]) (${RegExp.escape(s.display)})\\b'),
        (m) => '${m[1]}${m[2]}e ${m[3]}');
  }
  return out;
}

/// Název položky: model ho většinou dodá, jinak se poskládá podle typu.
String buildTitle(ParsedItem item, SubjectDictionary dict) {
  final given = item.title.trim();
  if (given.isNotEmpty) return fixPrepositions(given, dict);
  final s = dict.byCode(item.subject);
  final desc = item.description.trim();
  final suffix = desc.isEmpty ? '' : ' – $desc';
  if (s == null) {
    return switch (item.type) {
      ItemType.test => '${item.noun ?? 'Test'}$suffix',
      ItemType.projekt => '${item.noun ?? 'Projekt'}$suffix',
      ItemType.odevzdat => 'Odevzdat$suffix',
      _ => desc.isEmpty ? itemTypeLabel(item.type) : _cap(desc),
    };
  }
  final x = s.display;
  final z = s.fromPreposition;
  return switch (item.type) {
    ItemType.test => '${item.noun ?? 'Test'} $z $x$suffix',
    ItemType.ukol => 'DÚ $z $x$suffix',
    ItemType.odevzdat => desc.isEmpty ? 'Odevzdat – $x' : 'Odevzdat $desc – $x',
    ItemType.projekt =>
      item.noun == null ? 'Projekt – $x$suffix' : '${item.noun} $z $x$suffix',
    ItemType.jine => desc.isEmpty ? x : '${_cap(desc)} ($x)',
  };
}
