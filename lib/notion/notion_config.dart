/// ID a názvy vlastností z části D zadání.
library;

class NotionIds {
  /// Databáze „Testy & úkoly“ (zapisuje se sem).
  static const testsDatabaseId = '27dbceb1-e413-80d1-8c5f-cf8421ee4997';
  static const testsDataSourceId = '27dbceb1-e413-8051-83ab-000bcbd409cc';

  /// Databáze „Zápisy 2.D (2026/2027)“ (stránky předmětů).
  static const subjectsDataSourceId = '692bceb1-e413-838f-9884-0786552534d0';

  /// Aktuální verze API (ověřeno v changelogu 10. 12. 2026).
  static const defaultVersion = '2026-12-01';

  /// Od této verze se zapisuje přes data source.
  static const firstDataSourceVersion = '2025-09-03';

  /// Záložní mapování kód → ID stránky předmětu (když načtení z API selže).
  static const fallbackSubjectPages = <String, String>{
    'VWA': '3d4bceb1e41380f0bc07c10356bb58a2',
    'HW': '3d4bceb1e4138014be39cfee8e1cb94d',
    'CJL': '3d0bceb1e413803f8ea9d7b1a85764a7',
    'ANJ': '3f4bceb1e4138106b143e6e976dbe748',
    'OSY': '3e4bceb1e41380dcab38cf918ed3e8d8',
    'NEJ': '3f4bceb1e41381aa95f6f16c6aee4345',
    'CIT': '3d0bceb1e41380cea94ac2f2a243850f',
    'PSI': '3d6bceb1e41380c98e65f535e1b94f00',
    'PRG': '3d6bceb1e41380529958ef4c47c520ae',
    'PGR': '3f4bceb1e41381f8a8c2e61ce9255393',
    'ZDB': '3dfbceb1e413807a9cd7e4801a014c83',
    'OBN': '3d7bceb1e4138042ab5ff0204d1cfb06',
    'EKO': '3d1bceb1e41380e6b27fdd2b32ef22b8',
  };
}

class NotionProps {
  static const name = 'Name';
  static const date = 'Date';
  static const tags = 'Tags';
  static const subject = 'Předmět';
  static const done = 'Hotovo';

  /// Textová vlastnost, kterou si aplikace přidá sama (ID úkolu z Bakalářů).
  static const bakalariId = 'Bakaláři ID';
}

/// Porovnání verzí ve tvaru YYYY-MM-DD.
bool usesDataSource(String version) =>
    version.compareTo(NotionIds.firstDataSourceVersion) >= 0;
