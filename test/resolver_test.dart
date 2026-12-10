import 'package:flutter_test/flutter_test.dart';
import 'package:skolni_planovac/core/models.dart';
import 'package:skolni_planovac/core/prague_time.dart';
import 'package:skolni_planovac/core/resolver.dart';

import 'helpers.dart';

void main() {
  final schedule = loadSchedule();
  final resolver = Resolver(schedule);
  // „Teď“ = čtvrtek 10. 12. 2026 12:00 (Europe/Prague).
  final now = wall(2026, 12, 10, 12, 0);

  Resolution r(String? subj, WhenSpec w,
          {List<String> unclear = const [], String? teacher, DateTime? at}) =>
      resolver.resolve(item(subj, w, unclear: unclear, teacher: teacher),
          at ?? now);

  void expectLesson(Resolution res, DateTime start, DateTime end,
      {ResolveStatus status = ResolveStatus.ok}) {
    expect(res.status, status, reason: res.toString());
    expect(res.choice, isNotNull, reason: res.toString());
    expect(res.choice!.start, start, reason: res.toString());
    expect(res.choice!.end, end, reason: res.toString());
  }

  group('Příklady z části B', () {
    test('další hodinu PSI → st 16. 12. 8:50–9:35', () {
      final res = r('PSI', const WhenSpec(WhenKind.dalsiHodina));
      expectLesson(res, wall(2026, 12, 16, 8, 50), wall(2026, 12, 16, 9, 35));
      expect(res.choice!.label, 'st 16. 12. 2026 · 8:50–9:35');
    });

    test('za dva týdny MAT → týden s prázdninami, první MAT po nich', () {
      final res = r('MAT', const WhenSpec(WhenKind.zaTydny, count: 2));
      // Týden 21.–27. 12.: po+út MAT nemá, od 23. 12. Vánoční prázdniny.
      expectLesson(res, wall(2027, 1, 6, 8, 0), wall(2027, 1, 6, 8, 45),
          status: ResolveStatus.warning);
      expect(res.warnings.single, contains('Vánoční prázdniny'));
    });

    test('18. 12. ANJ → ten den ANJ není → nabídka před/po/celý den', () {
      final res =
          r('ANJ', const WhenSpec(WhenKind.datum, day: 18, month: 12));
      expect(res.status, ResolveStatus.needsInput);
      expect(res.choice, isNull);
      final starts = res.alternatives.map((a) => a.start).toList();
      expect(starts, [
        wall(2026, 12, 17, 10, 45), // čt před
        wall(2026, 12, 21, 12, 25), // po po
        null, // celodenní 18. 12.
      ]);
      expect(res.alternatives.last.date, wall(2026, 12, 18));
    });

    test('na čtvrtek ČJL (dnes čt, hodina už byla) → čt 17. 12. 8:00', () {
      final res = r('CJL',
          const WhenSpec(WhenKind.denVTydnu, weekday: 4, weekOffset: 0));
      expectLesson(res, wall(2026, 12, 17, 8, 0), wall(2026, 12, 17, 8, 45));
    });

    test('na čtvrtek ČJL ráno před hodinou → dnes', () {
      final res = r('CJL',
          const WhenSpec(WhenKind.denVTydnu, weekday: 4, weekOffset: 0),
          at: wall(2026, 12, 10, 7, 0));
      expectLesson(res, wall(2026, 12, 10, 8, 0), wall(2026, 12, 10, 8, 45));
    });

    test('zítra PRA → pá 11. 12. 12:25–14:00', () {
      final res = r('PRA', const WhenSpec(WhenKind.relativniDen, days: 1));
      expectLesson(res, wall(2026, 12, 11, 12, 25), wall(2026, 12, 11, 14, 0));
    });

    test('v pondělí KYB → po 14. 12. 10:45', () {
      final res = r('KYB',
          const WhenSpec(WhenKind.denVTydnu, weekday: 1, weekOffset: 0));
      expectLesson(res, wall(2026, 12, 14, 10, 45), wall(2026, 12, 14, 11, 30));
    });

    test('příští středu VWA → st 16. 12., VWA není → nabídka', () {
      final res = r('VWA',
          const WhenSpec(WhenKind.denVTydnu, weekday: 3, weekOffset: 1));
      expect(res.status, ResolveStatus.needsInput);
      expect(res.alternatives.map((a) => a.start), [
        wall(2026, 12, 14, 8, 0),
        wall(2026, 12, 21, 8, 0),
        null,
      ]);
      expect(res.alternatives.last.date, wall(2026, 12, 16));
    });

    test('za 14 dní OBN → 24. 12. prázdniny → nejbližší další + upozornění', () {
      final res = r('OBN', const WhenSpec(WhenKind.zaDny, count: 14));
      expectLesson(res, wall(2027, 1, 7, 8, 50), wall(2027, 1, 7, 9, 35),
          status: ResolveStatus.warning);
      expect(res.warnings.single, contains('volno'));
    });

    test('přespříští hodinu bez předmětu → dotaz na předmět', () {
      final res = r(null, const WhenSpec(WhenKind.zaHodin, count: 2),
          unclear: ['predmet']);
      expect(res.status, ResolveStatus.needsInput);
      expect(res.needsSubject, isTrue);
    });

    test('přespříští hodinu PSI → st 16. 12. 11:35 (druhá budoucí)', () {
      final res = r('PSI', const WhenSpec(WhenKind.zaHodin, count: 2));
      expectLesson(res, wall(2026, 12, 16, 11, 35), wall(2026, 12, 16, 12, 20));
    });

    test('příští týden ZDB → v týdnu 51 je PGR → 15. 1. 2027', () {
      final res = r('ZDB', const WhenSpec(WhenKind.zaTydny, count: 1));
      expectLesson(res, wall(2027, 1, 15, 8, 0), wall(2027, 1, 15, 9, 35),
          status: ResolveStatus.warning);
    });

    test('ve středu PSI → první z hodin, druhá nabídnuta k přepnutí', () {
      final res = r('PSI',
          const WhenSpec(WhenKind.denVTydnu, weekday: 3, weekOffset: 0));
      expectLesson(res, wall(2026, 12, 16, 8, 50), wall(2026, 12, 16, 9, 35));
      expect(res.alternatives.map((a) => a.start),
          [wall(2026, 12, 16, 8, 50), wall(2026, 12, 16, 11, 35)]);
    });

    test('příští hodinu PGR → pá 11. 12. je sudý týden (ZDB) → 18. 12.', () {
      final res = r('PGR', const WhenSpec(WhenKind.dalsiHodina));
      expectLesson(res, wall(2026, 12, 18, 8, 0), wall(2026, 12, 18, 9, 35));
    });

    test('za 3 týdny CIT → týden 28. 12. prázdniny → út 5. 1. 2027', () {
      final res = r('CIT', const WhenSpec(WhenKind.zaTydny, count: 3));
      expectLesson(res, wall(2027, 1, 5, 9, 45), wall(2027, 1, 5, 10, 30),
          status: ResolveStatus.warning);
    });

    test('PRG někdy v lednu → 3 nejbližší hodiny na výběr', () {
      final res = r('PRG', WhenSpec.unknown, unclear: ['kdy']);
      expect(res.status, ResolveStatus.needsInput);
      expect(res.alternatives.map((a) => a.start), [
        wall(2026, 12, 16, 9, 45),
        wall(2027, 1, 6, 9, 45),
        wall(2027, 1, 13, 9, 45),
      ]);
    });

    test('zítra slovíčka bez předmětu → celý den + dotaz na předmět', () {
      final res = r(null, const WhenSpec(WhenKind.relativniDen, days: 1),
          unclear: ['predmet']);
      expect(res.status, ResolveStatus.needsInput);
      expect(res.needsSubject, isTrue);
      expect(res.choice!.allDay, isTrue);
      expect(res.choice!.date, wall(2026, 12, 11));
    });

    test('5. 1. 2027 v 10:45 EKO → explicitní čas má přednost', () {
      final res = r('EKO',
          const WhenSpec(WhenKind.datum,
              day: 5, month: 1, year: 2027, time: '10:45'));
      expectLesson(res, wall(2027, 1, 5, 10, 45), wall(2027, 1, 5, 11, 30),
          status: ResolveStatus.warning);
    });
  });

  group('Doplňková pravidla', () {
    test('bez předmětu (vrátit knihu) → celodenní, bez dotazu', () {
      final res = r(null, const WhenSpec(WhenKind.relativniDen, days: 1));
      expect(res.status, ResolveStatus.ok);
      expect(res.choice!.allDay, isTrue);
      expect(res.needsSubject, isFalse);
    });

    test('tento týden MAT → pá 11. 12. 9:45', () {
      final res = r('MAT', const WhenSpec(WhenKind.tentoTyden));
      expectLesson(res, wall(2026, 12, 11, 9, 45), wall(2026, 12, 11, 10, 30));
    });

    test('tento týden HW (jen pondělí) → nabídka', () {
      final res = r('HW', const WhenSpec(WhenKind.tentoTyden));
      expect(res.status, ResolveStatus.needsInput);
      expect(res.alternatives.first.start, wall(2026, 12, 14, 9, 45));
    });

    test('datum bez roku v minulosti → příští rok', () {
      final res = r('MAT', const WhenSpec(WhenKind.datum, day: 9, month: 12));
      // 9. 12. 2027 je čtvrtek, ale mimo školní rok.
      expect(res.choice!.date, wall(2027, 12, 9));
      expect(res.warnings.any((w) => w.contains('mimo školní rok')), isTrue);
    });

    test('neexistující datum 31. 2. → dotaz', () {
      final res = r('MAT', const WhenSpec(WhenKind.datum, day: 31, month: 2));
      expect(res.status, ResolveStatus.needsInput);
    });

    test('předmět mimo rozvrh → dotaz', () {
      final res = r('DEJ', const WhenSpec(WhenKind.relativniDen, days: 1));
      expect(res.status, ResolveStatus.needsInput);
      expect(res.needsSubject, isTrue);
    });

    test('prázdniny: zítra v době prázdnin žádná hodina', () {
      final res = r('MAT', const WhenSpec(WhenKind.relativniDen, days: 1),
          at: wall(2026, 12, 22, 12, 0)); // zítra 23. 12.
      expect(res.status, ResolveStatus.needsInput);
      expect(res.warnings.single, contains('Vánoční prázdniny'));
    });

    test('lichý/sudý týden: pá 11. 12. 2026 = týden 50 = ZDB', () {
      expect(isoWeekNumber(wall(2026, 12, 11)), 50);
      final slots = schedule.slotsOn(wall(2026, 12, 11));
      expect(slots.first.subject, 'ZDB');
      final odd = schedule.slotsOn(wall(2026, 12, 18));
      expect(odd.first.subject, 'PGR');
    });

    test('ISO týden přes přelom roku', () {
      expect(isoWeekNumber(wall(2027, 1, 1)), 53); // pátek, týden 53/2026
      expect(isoWeekNumber(wall(2027, 1, 4)), 1);
    });

    test('letní čas: offset +01:00 v zimě, +02:00 od 28. 3. 2027', () {
      expect(toIsoWithPragueOffset(wall(2026, 12, 16, 8, 50)),
          '2026-12-16T08:50:00+01:00');
      expect(toIsoWithPragueOffset(wall(2027, 3, 26, 8, 0)),
          '2027-03-26T08:00:00+01:00');
      expect(toIsoWithPragueOffset(wall(2027, 3, 29, 8, 0)),
          '2027-03-29T08:00:00+02:00');
      expect(toIsoWithPragueOffset(wall(2027, 4, 7, 8, 50)),
          '2027-04-07T08:50:00+02:00');
    });

    test('hodina přes letní čas: dalsi_hodina MAT z 26. 3. 2027', () {
      final res = r('MAT', const WhenSpec(WhenKind.dalsiHodina),
          at: wall(2027, 3, 24, 12, 0)); // st po MAT; 25., 26., 29. 3. volno
      expect(res.choice!.start, wall(2027, 3, 31, 8, 0));
      expect(toIsoWithPragueOffset(res.choice!.start!),
          '2027-03-31T08:00:00+02:00');
    });
  });

  group('Doplnění: učitelé a prázdniny', () {
    test('ZDB po Vánocích → pá 15. 1. 2027 8:00–9:35 (8. 1. je lichý týden)', () {
      final res = r('ZDB',
          const WhenSpec(WhenKind.poVolnu, holiday: 'vanocni', count: 1));
      expectLesson(res, wall(2027, 1, 15, 8, 0), wall(2027, 1, 15, 9, 35));
    });

    test('VWA před jarními prázdninami → po 1. 2. 2027 8:00–9:35', () {
      final res =
          r('VWA', const WhenSpec(WhenKind.predVolnem, holiday: 'jarni'));
      expectLesson(res, wall(2027, 2, 1, 8, 0), wall(2027, 2, 1, 9, 35));
    });

    test('po_volnu nejblizsi pocet 2 → druhá hodina po volnu, ne od teď', () {
      final res = r('MAT',
          const WhenSpec(WhenKind.poVolnu, holiday: 'nejblizsi', count: 2));
      // MAT po Vánocích: st 6. 1. (1.), čt 7. 1. (2.); od teď by to byl pá 11. 12.
      expectLesson(res, wall(2027, 1, 7, 9, 45), wall(2027, 1, 7, 10, 30));
    });

    test('po Velikonocích přeskočí i Velký pátek a Velikonoční pondělí', () {
      final res = r('VWA',
          const WhenSpec(WhenKind.poVolnu, holiday: 'velikonocni', count: 1));
      expectLesson(res, wall(2027, 4, 5, 8, 0), wall(2027, 4, 5, 9, 35));
    });

    test('„u Havelky“ bez předmětu → MAT', () {
      final res = r(null,
          const WhenSpec(WhenKind.denVTydnu, weekday: 4, weekOffset: 0),
          teacher: 'Havelka');
      expect(res.subject, 'MAT');
      expect(res.teacher!.name, 'Tomáš Havelka');
      expectLesson(res, wall(2026, 12, 17, 9, 45), wall(2026, 12, 17, 10, 30));
    });

    test('skloňovaný tvar bez diakritiky: „burešový“ → Burešová → ČJL', () {
      final res = r(null, const WhenSpec(WhenKind.relativniDen, days: 1),
          teacher: 'buresovy');
      expect(res.subject, 'CJL');
      expect(res.teacher!.name, 'Jana Burešová');
    });

    test('„Rollerovi do pátku“ → Roller v pátek neučí → volba po OSY / st PSI',
        () {
      final res = r(null,
          const WhenSpec(WhenKind.denVTydnu, weekday: 5, weekOffset: 0),
          unclear: ['predmet'], teacher: 'Roller');
      expect(res.status, ResolveStatus.needsInput);
      expect(res.choice, isNull);
      final lessons = res.alternatives.where((a) => a.slot != null).toList();
      expect(lessons.first.slot!.subject, 'OSY');
      expect(lessons.first.start, wall(2026, 12, 14, 13, 15));
      expect(lessons[1].slot!.subject, 'PSI');
      expect(lessons[1].start, wall(2026, 12, 16, 8, 50));
    });

    test('Roller ve středu → učí jen PSI → PSI', () {
      final res = r(null,
          const WhenSpec(WhenKind.denVTydnu, weekday: 3, weekOffset: 0),
          teacher: 'Roller');
      expect(res.subject, 'PSI');
      expect(res.choice!.start, wall(2026, 12, 16, 8, 50));
    });

    test('Čamek příští hodinu (den neznámý) → volba mezi VWA/PRG/PGR', () {
      final res =
          r(null, const WhenSpec(WhenKind.dalsiHodina), teacher: 'Čamek');
      expect(res.status, ResolveStatus.needsInput);
      expect(res.alternatives.map((a) => a.slot!.subject).toSet(),
          {'VWA', 'PRG', 'PGR'});
    });

    test('předmět a učitel nesedí → upozornění', () {
      final res = r('MAT', const WhenSpec(WhenKind.dalsiHodina),
          teacher: 'Roller');
      expect(res.status, ResolveStatus.warning);
      expect(res.subject, 'MAT');
      expect(res.warnings.first, contains('Vladimír Roller neučí MAT'));
    });
  });
}
