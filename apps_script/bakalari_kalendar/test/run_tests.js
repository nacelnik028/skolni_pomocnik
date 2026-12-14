// node apps_script/bakalari_kalendar/test/run_tests.js [složka s Actual.html, Next.html, Permanent.html]
// Výchozí jsou ořezané skutečné veřejné stránky Bakalářů z 11. 12. 2026 (třída 2.D) v fixtures/.
'use strict';
const fs = require('fs');
const path = require('path');
const assert = require('assert');
const { FakeCalendar, buildCalendar, loadScript } = require('./harness');

const dir = process.argv[2] || path.join(__dirname, 'fixtures');
const read = k => fs.readFileSync(path.join(dir, k + '.html'), 'utf8');
const RAW = { Actual: read('Actual'), Next: read('Next'), Permanent: read('Permanent') };
const NOW = new Date('2026-12-11T10:00:00+01:00');
const MONDAYS = ['2026-11-30', '2026-12-07', '2026-12-14', '2026-12-21'];

const MARK = 'const timetableData = ';
function dataOf(html) {
  const i = html.indexOf(MARK) + MARK.length;
  let depth = 0, inStr = false;
  for (let k = i; k < html.length; k++) {
    const c = html[k];
    if (inStr) { if (c === '\\') k++; else if (c === '"') inStr = false; continue; }
    if (c === '"') inStr = true; else if (c === '{') depth++;
    else if (c === '}' && --depth === 0) return { data: JSON.parse(html.slice(i, k + 1)), from: i, to: k + 1 };
  }
}
function withData(html, fn) {
  const { data, from, to } = dataOf(html);
  fn(data);
  return html.slice(0, from) + JSON.stringify(data) + html.slice(to);
}
const clone = o => JSON.parse(JSON.stringify(o));
const permanent = dataOf(RAW.Permanent).data;

function setup() {
  const cal = new FakeCalendar();
  buildCalendar(cal, permanent, MONDAYS, { VWA: 'https://app.notion.com/p/x' });
  const pages = Object.assign({}, RAW);
  const script = loadScript({ cal, pages, now: NOW });
  return { cal, pages, script };
}
const at = (cal, date, hhmm) => [...cal.events.values()].filter(e => e.status !== 'cancelled' &&
  e.start.dateTime && e.start.dateTime.startsWith(`${date}T${hhmm}`));
const allDay = (cal, date) => [...cal.events.values()].filter(e => e.status !== 'cancelled' &&
  e.start.date === date);
const state = cal => JSON.stringify([...cal.events.values()]
  .filter(e => e.status !== 'cancelled')
  .map(e => [e.summary, e.start.dateTime || e.start.date, e.end.dateTime || e.end.date, e.location || '',
    e.description || '', e.colorId || null])
  .sort());
const dayOf = (data, date) => data.Days.find(d => d.Date === date);

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
  console.log('✓ ' + name);
}

// Týden 7. 12. bez změn: po–čt z „Next“ (14. 12., beze změn) s posunutými daty,
// pátek ze skutečného týdne (sudý týden = ZDB, ne PGR; změny v něm nejsou).
function cleanActual(pages) {
  const next = dataOf(RAW.Next).data;
  return withData(RAW.Actual, d => {
    d.Days = clone(next.Days).slice(0, 4).map((day, i) => Object.assign(day, { Date: `${7 + i}.12.` }))
      .concat([d.Days[4]]);
  });
}

test('nanečisto nic nezapíše', () => {
  const { cal, script } = setup();
  const before = state(cal);
  const res = script.sync({ dryRun: true });
  assert.ok(res.ops.length > 0);
  assert.strictEqual(state(cal), before);
  assert.strictEqual(script.props.size, 0);
  console.log(res.log.join('\n'));
});

test('skutečné změny z Bakalářů (týden 7.–11. 12.)', () => {
  const { cal, script } = setup();
  const res = script.sync();
  console.log(res.log.join('\n'));
  // st 9. 12.: TVZ zrušen → hodina zmizí, na jejím místě „TVZ odpadá“
  const s9 = at(cal, '2026-12-09', '13:15');
  assert.strictEqual(s9.length, 1, 'jen „odpadá“, hodina zmizí');
  assert.strictEqual(s9[0].summary, 'TVZ – odpadá');
  assert.strictEqual(s9[0].extendedProperties.private.bk, 'odpada');
  assert.ok(s9[0].end.dateTime.startsWith('2026-12-09T14:50'));
  assert.strictEqual(s9[0].colorId, '11');
  assert.strictEqual(s9[0].transparency, 'transparent');
  assert.match(s9[0].description, /odpadá: Zrušeno \(TVZ, Jambor Ivo\)/);
  assert.strictEqual(allDay(cal, '2026-12-09').length, 0, 'žádné celodenní souhrny');
  // výměna OBN (čt 8:50) ↔ ČJL (po 11:35)
  const obn = at(cal, '2026-12-07', '11:35');
  assert.strictEqual(obn.length, 1);
  assert.strictEqual(obn[0].summary, 'OBN · přesun');
  assert.strictEqual(obn[0].colorId, '11');
  assert.ok(obn[0].id.endsWith('20261210'), 'přesune se původní čtvrteční OBN');
  const cjl = at(cal, '2026-12-10', '08:50');
  assert.strictEqual(cjl.length, 1);
  assert.strictEqual(cjl[0].summary, 'ČJL · přesun');
  assert.ok(cjl[0].id.endsWith('20261207'));
  assert.strictEqual(at(cal, '2026-12-10', '08:00')[0].summary, 'ČJL', 'ČJL v 8:00 beze změny');
  // místa obou hodin jsou obsazená → žádné „odpadá“ ani „přesunuto“
  const managed = [...cal.events.values()].filter(e => e.status !== 'cancelled' &&
    ((e.extendedProperties || {}).private || {}).bk);
  assert.deepStrictEqual(managed.map(e => e.summary), ['TVZ – odpadá']);
  // změny učebny
  const nej = at(cal, '2026-12-08', '08:50')[0];
  assert.strictEqual(nej.summary, 'NEJ · učebna U46');
  assert.strictEqual(nej.location, 'U46');
  assert.match(nej.description, /^⚠ Změna podle Bakalářů: Změna místnosti/);
  assert.strictEqual(at(cal, '2026-12-10', '10:45')[0].summary, 'ANJ · učebna U46');
  // pátek a příští týden beze změn, praxe beze změn
  assert.strictEqual(at(cal, '2026-12-11', '12:25')[0].summary, 'Praxe');
  assert.strictEqual(at(cal, '2026-12-11', '12:25')[0].location, 'Dílny DI1–DI3');
  assert.strictEqual(at(cal, '2026-12-11', '08:00')[0].summary, 'ZDB');
  assert.strictEqual(at(cal, '2026-12-16', '13:15')[0].summary, 'TVZ');
  assert.strictEqual(at(cal, '2026-12-09', '15:00')[0].summary, 'Exkurze do Prahy');
  // mimo okno nic
  assert.strictEqual(at(cal, '2026-12-02', '13:15')[0].summary, 'TVZ');
  // druhé spuštění: nic
  const again = script.sync();
  assert.strictEqual(again.ops.length, 0, again.log.join('\n'));
});

test('když změny z Bakalářů zmizí, všechno se vrátí', () => {
  const { cal, pages, script } = setup();
  const initial = state(cal);
  script.sync();
  assert.notStrictEqual(state(cal), initial);
  pages.Actual = cleanActual(pages);
  const res = script.sync();
  console.log(res.log.join('\n'));
  assert.strictEqual(state(cal), initial);
  assert.strictEqual(script.sync().ops.length, 0);
});

test('vratitVse() vrátí kalendář do původního stavu', () => {
  const { cal, script } = setup();
  const initial = state(cal);
  script.sync();
  script.vratitVse();
  assert.strictEqual(state(cal), initial);
  assert.strictEqual(script.props.size, 0);
});

test('praxe: zmizí jen když nemá praxi ani jedna dílna', () => {
  const { cal, pages, script } = setup();
  // jen D1 odpadá, jiná místnost a učitel u D2 → beze změny
  pages.Next = withData(RAW.Next, d => {
    dayOf(d, '18.12.').Hours.forEach(h => h.Atoms.forEach(a => {
      if (a.SubjectAbbrev !== 'PRA') return;
      if (a.GroupsNames === 'D1') Object.assign(a, { Type: 'removed', SubjectAbbrev: null, ChangeInfo: 'Zrušeno (PRA, Čulík)' });
      if (a.GroupsNames === 'D2') Object.assign(a, { Room: 'XYZ', TeacherFullname: 'Ing. Jan Novák', HasChanged: true, ChangeInfo: 'Suplování' });
    }));
  });
  script.sync();
  const p = at(cal, '2026-12-18', '12:25');
  assert.strictEqual(p.length, 1);
  assert.strictEqual(p[0].summary, 'Praxe');
  assert.strictEqual(p[0].location, 'Dílny DI1–DI3');
  assert.strictEqual(at(cal, '2026-12-18', '12:25').length, 1, 'žádné „odpadá“');
  // všechny tři dílny odpadají → praxe zmizí
  pages.Next = withData(RAW.Next, d => {
    dayOf(d, '18.12.').Hours.forEach(h => h.Atoms.forEach(a => {
      if (a.SubjectAbbrev === 'PRA') Object.assign(a, { Type: 'removed', SubjectAbbrev: null, ChangeInfo: 'Zrušeno (PRA)' });
    }));
  });
  script.sync();
  const pr = at(cal, '2026-12-18', '12:25');
  assert.strictEqual(pr.length, 1);
  assert.strictEqual(pr[0].summary, 'Praxe – odpadá');
  assert.ok(pr[0].end.dateTime.startsWith('2026-12-18T14:00'));
});

test('suplování, hodina navíc a zkrácená dvouhodinovka', () => {
  const { cal, pages, script } = setup();
  pages.Next = withData(RAW.Next, d => {
    const mon = dayOf(d, '14.12.');
    mon.Hours.forEach(h => h.Atoms.forEach(a => {
      if (a.SubjectAbbrev === 'HW') {
        Object.assign(a, { SubjectAbbrev: 'MAT', SubjectText: 'Matematika', TeacherFullname: 'Mgr. Tomáš Havelka',
          HasChanged: true, ChangeInfo: 'Suplování: HW, Hruška Vlastimil' });
      }
    }));
    const tue = dayOf(d, '15.12.');
    const anj = tue.Hours.flatMap(h => h.Atoms).find(a => a.SubjectAbbrev === 'ANJ' && a.GroupsNames === '1');
    tue.Hours.push({ Begin: '12:25:00', End: '13:10:00', Atoms: [Object.assign(clone(anj),
      { Begin: '12:25:00', End: '13:10:00', HasChanged: true, ChangeInfo: 'Přidaná hodina' })] });
    const wed = dayOf(d, '16.12.');
    wed.Hours.forEach(h => h.Atoms.forEach(a => {
      if (a.SubjectAbbrev === 'TVZ' && a.Begin === '14:05:00') {
        Object.assign(a, { Type: 'removed', SubjectAbbrev: null, ChangeInfo: 'Zrušeno (TVZ, Jambor Ivo)' });
      }
    }));
  });
  const res = script.sync();
  console.log(res.log.join('\n'));
  const sup = at(cal, '2026-12-14', '09:45')[0];
  assert.strictEqual(sup.summary, 'MAT · supl.');
  assert.match(sup.description, /Původně: HW/);
  assert.match(sup.description, /Učitel: Tomáš Havelka/);
  assert.strictEqual(at(cal, '2026-12-16', '08:00')[0].summary, 'MAT', 'středeční MAT zůstane');
  const extra = at(cal, '2026-12-15', '12:25')[0];
  assert.strictEqual(extra.summary, 'ANJ · navíc');
  assert.strictEqual(extra.extendedProperties.private.bk, 'extra');
  const tvz = at(cal, '2026-12-16', '13:15')[0];
  assert.strictEqual(tvz.summary, 'TVZ · zkráceno');
  assert.ok(tvz.end.dateTime.startsWith('2026-12-16T14:00'));
  const tail = at(cal, '2026-12-16', '14:00');
  assert.strictEqual(tail.length, 1);
  assert.strictEqual(tail[0].summary, 'TVZ – odpadá');
  assert.ok(tail[0].end.dateTime.startsWith('2026-12-16T14:50'));
  assert.strictEqual(at(cal, '2026-12-14', '09:45').length, 1, 'za suplovanou HW žádné „odpadá“');
  assert.strictEqual(script.sync().ops.length, 0);
  // vše zpět
  pages.Next = RAW.Next;
  script.sync();
  assert.strictEqual(at(cal, '2026-12-14', '09:45')[0].summary, 'HW');
  assert.strictEqual(at(cal, '2026-12-15', '12:25').length, 0);
  assert.strictEqual(at(cal, '2026-12-16', '13:15')[0].summary, 'TVZ');
  assert.strictEqual(at(cal, '2026-12-16', '14:00').length, 0);
});

test('suplování ve stejném předmětu: suplující jen v ChangeInfo', () => {
  const { cal, pages, script } = setup();
  pages.Next = withData(RAW.Next, d => {
    dayOf(d, '14.12.').Hours.forEach(h => h.Atoms.forEach(a => {
      if (a.SubjectAbbrev === 'OSY') Object.assign(a, { HasChanged: true, ChangeInfo: 'Suplování: Geprt Martin (Gp)' });
    }));
  });
  script.sync();
  const osy = at(cal, '2026-12-14', '13:15')[0];
  assert.strictEqual(osy.summary, 'OSY · supl.');
  assert.match(osy.description, /Učí: Martin Geprt/);
  assert.strictEqual(osy.colorId, '11');
  assert.strictEqual(script.sync().ops.length, 0);
  pages.Next = RAW.Next;
  script.sync();
  assert.strictEqual(at(cal, '2026-12-14', '13:15')[0].summary, 'OSY');
});

test('volný den: místo hodin událost s názvem volna přes dobu výuky', () => {
  const { cal, pages, script } = setup();
  pages.Next = withData(RAW.Next, d => {
    const thu = dayOf(d, '17.12.');
    thu.DayOff = true;
    thu.DayOffName = 'Ředitelské volno';
    thu.Hours = [];
  });
  script.sync();
  ['08:50', '09:45', '10:45'].forEach(t => assert.strictEqual(at(cal, '2026-12-17', t).length, 0,
    'žádné hodiny ani „odpadá“'));
  const off = at(cal, '2026-12-17', '08:00');
  assert.strictEqual(off.length, 1);
  assert.strictEqual(off[0].summary, 'Ředitelské volno');
  assert.ok(off[0].end.dateTime.startsWith('2026-12-17T11:30'));
  assert.strictEqual(off[0].extendedProperties.private.bk, 'akce');
  assert.strictEqual(at(cal, '2026-12-18', '09:45')[0].summary, 'MAT');
  assert.strictEqual(script.sync().ops.length, 0);
  pages.Next = RAW.Next;
  script.sync();
  assert.strictEqual(at(cal, '2026-12-17', '08:00')[0].summary, 'ČJL', 'volno zrušeno → hodiny zpět');
  assert.strictEqual(at(cal, '2026-12-17', '08:00').length, 1);
});

test('jednorázová hodina (ZDB): zrušit a znovu obnovit', () => {
  const { cal, pages, script } = setup();
  pages.Actual = withData(RAW.Actual, d => {
    dayOf(d, '11.12.').Hours.forEach(h => h.Atoms.forEach(a => {
      if (a.SubjectAbbrev === 'ZDB') Object.assign(a, { Type: 'removed', SubjectAbbrev: null, ChangeInfo: 'Zrušeno (ZDB, Gáliková)' });
    }));
  });
  script.sync();
  const z0 = at(cal, '2026-12-11', '08:00');
  assert.strictEqual(z0.length, 1);
  assert.strictEqual(z0[0].summary, 'ZDB – odpadá');
  pages.Actual = RAW.Actual;
  script.sync();
  const z = at(cal, '2026-12-11', '08:00');
  assert.strictEqual(z.length, 1);
  assert.strictEqual(z[0].summary, 'ZDB');
  assert.ok(z[0].end.dateTime.startsWith('2026-12-11T09:35'));
  assert.strictEqual(script.sync().ops.length, 0);
});

test('přesun na jiný den: na prázdném místě „přesunuto →“', () => {
  const { cal, pages, script } = setup();
  pages.Next = withData(RAW.Next, d => {
    const thu = dayOf(d, '17.12.');
    let obn;
    thu.Hours.forEach(h => h.Atoms.forEach(a => {
      if (a.SubjectAbbrev === 'OBN') {
        obn = clone(a);
        Object.assign(a, { Type: 'removed', SubjectAbbrev: null, ChangeInfo: 'Přesun na 15.12., 12:25 (OBN, Abbrentová Aneta)' });
      }
    }));
    dayOf(d, '15.12.').Hours.push({ Begin: '12:25:00', End: '13:10:00', Atoms: [Object.assign(obn,
      { Begin: '12:25:00', End: '13:10:00', HasChanged: true, ChangeInfo: 'Přesun z  17.12., 08:50: OBN, Abbrentová Aneta, U46' })] });
  });
  script.sync();
  const moved = at(cal, '2026-12-15', '12:25');
  assert.strictEqual(moved.length, 1);
  assert.strictEqual(moved[0].summary, 'OBN · přesun');
  assert.ok(moved[0].id.includes('20261217'), 'přesune se čtvrteční OBN');
  const gap = at(cal, '2026-12-17', '08:50');
  assert.strictEqual(gap.length, 1);
  assert.strictEqual(gap[0].summary, 'OBN – přesunuto → út 15. 12. 12:25');
  assert.strictEqual(gap[0].colorId, '11');
  assert.strictEqual(script.sync().ops.length, 0);
  pages.Next = RAW.Next;
  script.sync();
  assert.strictEqual(at(cal, '2026-12-17', '08:50')[0].summary, 'OBN');
  assert.strictEqual(at(cal, '2026-12-15', '12:25').length, 0);
});

// Skutečný záznam exkurze ze stránky třídy 2.A (10. 12. 2026).
const EXKURZE = {
  HourIndex: 2, Start: 425, Duration: 570, Caption: 'ex', CssX: '2.90%', CssWidth: '94.20%',
  TooltipDetails: '{"removedinfo":"exkurze","day":"17.12.2026 (čtvrtek)","time":"7:05 - 16:35","isSupervision":false}',
  Begin: '07:05:00', End: '16:35:00', StudentAbsenceKind: '', IsSupervision: false,
};

test('volný den bez hodin v kalendáři: doba výuky ze stálého rozvrhu', () => {
  const { cal, pages, script } = setup();
  for (const [id, e] of [...cal.events]) {
    if (e.start.dateTime && e.start.dateTime.startsWith('2026-12-17')) cal.events.delete(id);
  }
  pages.Next = withData(RAW.Next, d => {
    const thu = dayOf(d, '17.12.');
    thu.DayOff = true;
    thu.DayOffName = 'vánoční prázdniny';
    thu.Hours = [];
  });
  script.sync();
  const off = at(cal, '2026-12-17', '08:00');
  assert.strictEqual(off.length, 1);
  assert.strictEqual(off[0].summary, 'Vánoční prázdniny');
  assert.ok(off[0].end.dateTime.startsWith('2026-12-17T11:30'));
  assert.strictEqual(script.sync().ops.length, 0);
});

test('exkurze: místo hodin akce, žádné „Odpadá“', () => {
  const { cal, pages, script } = setup();
  pages.Next = withData(RAW.Next, d => {
    const thu = dayOf(d, '17.12.');
    thu.Hours.forEach(h => { h.Atoms = []; });
    thu.Absences = [clone(EXKURZE)];
  });
  const res = script.sync();
  console.log(res.log.join('\n'));
  ['08:50', '09:45', '10:45'].forEach(t => assert.strictEqual(at(cal, '2026-12-17', t).length, 0));
  assert.strictEqual(at(cal, '2026-12-17', '07:05').length, 0, 'akce se ořízne na dobu výuky');
  const ex = at(cal, '2026-12-17', '08:00');
  assert.strictEqual(ex.length, 1);
  assert.strictEqual(ex[0].summary, 'Exkurze');
  assert.ok(ex[0].end.dateTime.startsWith('2026-12-17T11:30'), 'do konce poslední hodiny');
  assert.strictEqual(ex[0].colorId, '11');
  assert.strictEqual(ex[0].extendedProperties.private.bk, 'akce');
  assert.strictEqual([...cal.events.values()].filter(e => e.status !== 'cancelled' &&
    ((e.extendedProperties || {}).private || {}).bk === 'odpada' &&
    e.start.dateTime.startsWith('2026-12-17')).length, 0, 'exkurze hodiny nahradila');
  assert.strictEqual(script.sync().ops.length, 0);
  // akce zrušena → hodiny zpět, exkurze pryč
  pages.Next = RAW.Next;
  script.sync();
  assert.strictEqual(at(cal, '2026-12-17', '07:05').length, 0);
  assert.strictEqual(at(cal, '2026-12-17', '08:00')[0].summary, 'ČJL');
});

test('akce jiné skupiny (moje hodiny běží dál) se nepřidá', () => {
  const { cal, pages, script } = setup();
  pages.Next = withData(RAW.Next, d => {
    dayOf(d, '17.12.').Absences = [Object.assign(clone(EXKURZE), { Begin: '08:00:00', End: '09:35:00' })];
  });
  script.sync();
  assert.strictEqual(at(cal, '2026-12-17', '08:00').length, 1);
  assert.strictEqual(at(cal, '2026-12-17', '08:00')[0].summary, 'ČJL');
  assert.strictEqual([...cal.events.values()].filter(e => ((e.extendedProperties || {}).private || {}).bk === 'akce').length, 0);
});

test('nový školní rok: 2.D → 3.D se dohledá podle názvu', () => {
  const { script } = setup();
  script.sync({ now: new Date('2027-09-10T10:00:00+02:00') });
  assert.strictEqual(script.props.get('classId'), '33', 'ID třídy 3.D');
  assert.ok(script.urls.slice(1).every(u => u.endsWith('/Class/33')), script.urls.join('\n'));
});

test('třída v Bakalářích ještě není → kalendář se nemění', () => {
  const { cal, script } = setup();
  const before = state(cal);
  const res = script.sync({ now: new Date('2030-09-02T10:00:00+02:00') });
  assert.match(res.log.join('\n'), /Třída 6\.D v Bakalářích \(zatím\) není/);
  assert.strictEqual(res.ops.length, 0);
  assert.strictEqual(state(cal), before);
});

test('staré celodenní souhrny z dřívější verze se smažou', () => {
  const { cal, script } = setup();
  cal.events.set('oldsum', { id: 'oldsum', status: 'confirmed', summary: '✕ Odpadá: TVZ',
    start: { date: '2026-12-09' }, end: { date: '2026-12-10' },
    extendedProperties: { private: { bk: 'summary', bkKey: '2026-12-09' } } });
  script.sync();
  assert.strictEqual(allDay(cal, '2026-12-09').length, 0);
  assert.strictEqual(at(cal, '2026-12-09', '13:15')[0].summary, 'TVZ – odpadá');
});

test('prázdný týden v Bakalářích se ignoruje', () => {
  const { cal, pages, script } = setup();
  const before = state(cal);
  pages.Next = withData(RAW.Next, d => d.Days.forEach(day => { day.Hours.forEach(h => { h.Atoms = []; }); }));
  pages.Actual = cleanActual(pages);
  const res = script.sync();
  assert.match(res.log.join('\n'), /Týden Next vypadá prázdně/);
  assert.strictEqual(state(cal), before);
});

console.log(`\nVšech ${passed} testů prošlo.`);
