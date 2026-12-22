/// Struktury, které vrací rozbor věty a které používá resolver.
library;

enum ItemType { test, ukol, odevzdat, projekt, jine }

/// Mapování typu na Notion `Tags`.
String notionTagFor(ItemType t) => switch (t) {
      ItemType.test => 'Test',
      ItemType.projekt => 'Projekt',
      ItemType.ukol || ItemType.odevzdat || ItemType.jine => 'Úkol',
    };

String itemTypeLabel(ItemType t) => switch (t) {
      ItemType.test => 'Test',
      ItemType.ukol => 'Úkol',
      ItemType.odevzdat => 'Odevzdání',
      ItemType.projekt => 'Projekt',
      ItemType.jine => 'Jiné',
    };

/// Druhy volna pro `po_volnu` / `pred_volnem`.
const holidayKinds = [
  'podzimni', 'vanocni', 'pololetni', 'jarni', 'velikonocni', 'letni',
  'nejblizsi'
];

const weekdayNames = [
  'pondeli', 'utery', 'streda', 'ctvrtek', 'patek', 'sobota', 'nedele'
];

/// `DateTime.weekday` (1 = pondělí) ← název dne.
int? weekdayFromName(String? name) {
  final i = weekdayNames.indexOf(name ?? '');
  return i < 0 ? null : i + 1;
}

enum WhenKind {
  dalsiHodina('dalsi_hodina'),
  zaHodin('za_hodin'),
  relativniDen('relativni_den'),
  denVTydnu('den_v_tydnu'),
  zaDny('za_dny'),
  zaTydny('za_tydny'),
  tentoTyden('tento_tyden'),
  datum('datum'),
  poVolnu('po_volnu'),
  predVolnem('pred_volnem'),
  neurceno('neurceno');

  final String json;
  const WhenKind(this.json);
}

/// Čas z věty: jen DRUH časového údaje, žádné datum.
class WhenSpec {
  final WhenKind kind;
  final int? count; // pocet (za_hodin, za_dny, za_tydny)
  final int? days; // dny (relativni_den)
  final int? weekday; // 1–7 (den_v_tydnu)
  final int? weekOffset; // posun_tydnu
  final int? day; // datum
  final int? month;
  final int? year;
  final String? time; // "HH:MM"
  final String? holiday; // volno (po_volnu, pred_volnem)

  const WhenSpec(
    this.kind, {
    this.count,
    this.days,
    this.weekday,
    this.weekOffset,
    this.day,
    this.month,
    this.year,
    this.time,
    this.holiday,
  });

  static const unknown = WhenSpec(WhenKind.neurceno);

  WhenSpec copyWith({String? time, bool clearTime = false}) => WhenSpec(kind,
      count: count,
      days: days,
      weekday: weekday,
      weekOffset: weekOffset,
      day: day,
      month: month,
      year: year,
      time: clearTime ? null : (time ?? this.time),
      holiday: holiday);

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{'typ': kind.json};
    switch (kind) {
      case WhenKind.zaHodin:
      case WhenKind.zaDny:
      case WhenKind.zaTydny:
        m['pocet'] = count;
      case WhenKind.relativniDen:
        m['dny'] = days;
      case WhenKind.denVTydnu:
        m['den'] = weekdayNames[(weekday ?? 1) - 1];
        m['posun_tydnu'] = weekOffset ?? 0;
      case WhenKind.datum:
        m['den'] = day;
        m['mesic'] = month;
        m['rok'] = year;
      case WhenKind.poVolnu:
        m['volno'] = holiday;
        m['pocet'] = count ?? 1;
      case WhenKind.predVolnem:
        m['volno'] = holiday;
      default:
        break;
    }
    if (time != null) m['cas'] = time;
    return m;
  }

  @override
  String toString() => toJson().toString();
}

/// Jedna povinnost rozebraná z věty.
class ParsedItem {
  final String? subject; // kód, např. "PSI"
  final String? teacher; // příjmení v 1. pádě, např. "Roller"
  final ItemType type;
  final String title;

  /// Jak povinnosti říkat v názvu („Písemka“, „Referát“), null = podle typu.
  final String? noun;
  final String description;
  final WhenSpec when;
  final List<String> unclear; // "predmet", "kdy", "typ"

  const ParsedItem({
    required this.subject,
    this.teacher,
    required this.type,
    required this.title,
    this.noun,
    required this.description,
    required this.when,
    this.unclear = const [],
  });

  ParsedItem copyWith({
    String? subject,
    bool clearSubject = false,
    String? teacher,
    bool clearTeacher = false,
    ItemType? type,
    String? title,
    String? noun,
    bool clearNoun = false,
    String? description,
    WhenSpec? when,
    List<String>? unclear,
  }) =>
      ParsedItem(
        subject: clearSubject ? null : (subject ?? this.subject),
        teacher: clearTeacher ? null : (teacher ?? this.teacher),
        type: type ?? this.type,
        title: title ?? this.title,
        noun: clearNoun ? null : (noun ?? this.noun),
        description: description ?? this.description,
        when: when ?? this.when,
        unclear: unclear ?? this.unclear,
      );

  Map<String, dynamic> toJson() => {
        'predmet': subject,
        'ucitel': teacher,
        'typ': type.name,
        'nazev': title,
        'popis': description,
        'kdy': when.toJson(),
        'nejasnosti': unclear,
      };

  @override
  String toString() => toJson().toString();
}
