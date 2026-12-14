/**
 * Bakaláři → Google kalendář „Škola“ (zobrazený v Notion Calendari)
 * ===================================================================
 *
 * Každých 10 minut stáhne veřejný rozvrh třídy (tento a příští týden, bez
 * přihlášení) a upraví hodiny v kalendáři „Škola“ tak, aby odpovídaly
 * skutečnosti:
 *
 *   • zrušená hodina   → hodina zmizí a na jejím místě je červené „TVZ – odpadá“
 *                        (v popisu důvod); když místo ní přijde jiná hodina
 *                        nebo akce, „odpadá“ tam není,
 *   • přesun / výměna  → událost se přesune na nový čas („OBN · přesun“);
 *                        zůstane-li původní místo prázdné, je tam
 *                        „OBN – přesunuto → po 7. 12. 11:35“,
 *   • změna učebny     → přepíše se místo („NEJ · učebna U46“),
 *   • suplování        → přepíše se předmět / učitel („MAT · supl.“),
 *   • hodina navíc     → přidá se jednorázová událost („ANJ · navíc“),
 *   • akce (exkurze …) → událost „Exkurze“ místo hodin, oříznutá na dobu výuky
 *                        (hodiny v tu dobu zmizí; když mám v tu dobu hodiny dál,
 *                        akce je pro jinou skupinu),
 *   • volný den        → hodiny zmizí, místo nich událost „Vánoční prázdniny“
 *                        (název volna z Bakalářů) od první do poslední hodiny,
 *   • praxe            → jedna událost „Praxe“ bez ohledu na dílnu, učitele
 *                        a místnost; zmizí jen když v tu dobu nemá praxi
 *                        ani jedna dílna (D1, D2 i D3).
 *
 * Všechny změny jsou červené. Když změna z Bakalářů zmizí, hodina se vrátí
 * do původní podoby (všechno, na co skript sáhl, si pamatuje ve vlastnostech
 * skriptu). Na jiné události v kalendáři (ne-předměty) nesahá.
 *
 * Instalace (celý skript je jen tenhle jeden soubor):
 *   1. script.google.com → Nový projekt → do „Kód.gs“ vlož celý tenhle soubor
 *      (původní obsah smaž) → Ctrl+S.
 *   2. Vlevo „Služby“ → + → „Google Calendar API“ → Přidat (tím se v projektu
 *      zapne Calendar API; skript ho volá přímo přes CalApi).
 *   3. Nahoře vyber funkci „zkusitNanecisto“ → Spustit → povol přístup
 *      (kalendář, stahování rozvrhu, spouštěče). V protokolu uvidíš, co by se změnilo.
 *   4. Nahoře nech vybranou funkci „spustit“ → Spustit. Hotovo, dál to běží samo
 *      každých 10 minut.
 *
 * Funkce k ručnímu spuštění:
 *   spustit()            – VŠECHNO NAJEDNOU (stačí jen tohle tlačítko): zkontroluje
 *                          a nastaví spouštěč každých 10 min a hned synchronizuje
 *   nastavit()           – totéž co spustit() (starší název)
 *   synchronizovat()     – jedna synchronizace hned teď
 *   zkusitNanecisto()    – jen vypíše, co by se změnilo (nic nezapíše)
 *   vratitVse()          – vrátí kalendář do původního stavu a vypne spouštěč
 */

const CONFIG = {
  /** Adresa Bakalářů školy (bez /Timetable/...). */
  bakalariUrl: 'https://bakalari.spssol.cz/bakaweb',
  /** ID třídy z odkazu …/Timetable/Public/Actual/Class/39 */
  classId: '39',
  /** Název třídy a školní rok, kdy platí (2026 = 2026/2027). Od září se ročník posune
   *  sám (2.D → 3.D) a ID se v Bakalářích dohledá podle názvu. */
  className: '2.D',
  classYear: 2026,
  /** Tvoje skupiny. Hodiny celé třídy (bez skupiny) platí vždy. */
  groups: ['1'],
  /** Předměty, které se berou jako jedna hodina bez ohledu na skupinu/dílnu. */
  praxe: ['PRA'],
  /** Kalendář s rozvrhem – podle názvu (nebo vyplň calendarId). */
  calendarName: 'Škola',
  calendarId: '',
  timeZone: 'Europe/Prague',
  /** Barva změn (číslo barvy Google Kalendáře): 11 = rajčatová (červená). */
  changedColor: '11',
  cancelledColor: '11',
  akceColor: '11',
  /** Navazující hodiny stejného předmětu (přestávka ≤ N min) = jedna událost. */
  mergeGapMin: 15,
  /** true = jen vypsat, co by se stalo. */
  dryRun: false,
};

/** Jak se předmět jmenuje v kalendáři, když ho tam skript ještě neviděl. */
const SUBJECT_NAMES = { PRA: 'Praxe', CJL: 'ČJL' };

const STORE_PREFIX = 'bk:';
const DAY_NAMES = ['ne', 'po', 'út', 'st', 'čt', 'pá', 'so'];

// ===========================================================================
// Veřejné funkce

/** Jedno tlačítko na všechno: spouštěč každých 10 minut + synchronizace hned teď. */
function spustit() {
  ScriptApp.getProjectTriggers()
    .filter(t => t.getHandlerFunction() === 'synchronizovat')
    .forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('synchronizovat').timeBased().everyMinutes(10).create();
  Logger.log('1/2 Spouštěč nastaven: synchronizace každých 10 minut.');
  Logger.log('2/2 Synchronizace…');
  synchronizovat();
}

function nastavit() {
  spustit();
}

function synchronizovat() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(30000)) {
    Logger.log('Jiná synchronizace právě běží.');
    return null;
  }
  try {
    const res = sync_({});
    Logger.log(res.log.join('\n'));
    return res;
  } finally {
    lock.releaseLock();
  }
}

function zkusitNanecisto() {
  const res = sync_({ dryRun: true });
  Logger.log(res.log.join('\n'));
  return res;
}

/** Vrátí všechny hodiny, na které skript sáhl, smaže jeho události a vypne spouštěč. */
function vratitVse() {
  ScriptApp.getProjectTriggers()
    .filter(t => t.getHandlerFunction() === 'synchronizovat')
    .forEach(t => ScriptApp.deleteTrigger(t));
  const calId = calendarId_();
  const store = loadStore_();
  const masters = {};
  let restored = 0, deleted = 0;
  Object.keys(store).forEach(id => {
    const entry = store[id];
    const ev = getEvent_(calId, id);
    const orig = entry.rec
      ? origFromMaster_(calId, masters, entry.rec, entry.os)
      : entry.snap;
    if (orig) {
      writeEvent_(calId, id, ev, targetFromOrig_(orig), false, entry);
      restored++;
    }
    deleteStore_(id);
  });
  ['extra', 'summary', 'akce', 'odpada'].forEach(kind => {
    listEvents_(calId, { privateExtendedProperty: 'bk=' + kind }).forEach(ev => {
      CalApi.Events.remove(calId, ev.id);
      deleted++;
    });
  });
  Logger.log('Vráceno ' + restored + ' hodin, smazáno ' + deleted + ' událostí skriptu, spouštěč vypnut.');
}

// ===========================================================================
// Synchronizace

function sync_(opts) {
  const dry = !!(opts.dryRun || CONFIG.dryRun);
  const log = [];
  const ops = [];
  const today = formatLocal_(opts.now || new Date(), 'yyyy-MM-dd');

  // --- Bakaláři ------------------------------------------------------------
  const cls = resolveClass_(today);
  if (cls.error) {
    log.push(cls.error);
    return { log, ops };
  }
  const fetchPage = kind => fetchPage_(kind, cls.id);
  const permanent = extractTimetableData_(cls.permanentHtml);
  const known = { PRA: true };
  subjectsIn_(permanent).forEach(k => { known[k] = true; });
  const days = {};
  ['Actual', 'Next'].forEach(kind => {
    const week = parseWeek_(extractTimetableData_(fetchPage(kind)), today);
    week.subjects.forEach(k => { known[k] = true; });
    if (!week.reliable) {
      log.push('Týden ' + kind + ' vypadá prázdně – přeskočen.');
      return;
    }
    week.days.forEach(d => { days[d.date] = d; });
  });
  const dates = Object.keys(days).sort();
  if (!dates.length) {
    log.push('Bakaláři nevrátili žádný použitelný den – kalendář se nemění.');
    return { log, ops };
  }
  const inWindow = d => Object.prototype.hasOwnProperty.call(days, d);
  const winMin = localIso_(dates[0], 0);
  const winMax = localIso_(addDays_(dates[dates.length - 1], 1), 0);

  // --- Kalendář ------------------------------------------------------------
  const calId = calendarId_();
  const store = loadStore_();
  const masters = {};
  const events = listEvents_(calId, { timeMin: winMin, timeMax: winMax });
  const byId = {};
  events.forEach(ev => { byId[ev.id] = ev; });
  // Hodiny, na které skript už sáhl (i zrušené / přesunuté mimo okno).
  Object.keys(store).forEach(id => {
    const e = store[id];
    if (byId[id] || !inWindow(e.d)) return;
    const ev = getEvent_(calId, id);
    if (ev) byId[id] = ev;
    else if (e.rec) byId[id] = { id, status: 'cancelled', recurringEventId: e.rec };
  });

  const names = {}; // klíč předmětu → název v kalendáři
  const bases = [];
  Object.keys(byId).forEach(id => {
    const ev = byId[id];
    const priv = (ev.extendedProperties && ev.extendedProperties.private) || {};
    if (priv.bk) return; // vlastní události skriptu
    const entry = store[id];
    if (ev.status === 'cancelled' && !entry) return; // smazal někdo jiný
    if (ev.status !== 'cancelled' && !(ev.start && ev.start.dateTime)) return; // celodenní
    const orig = ev.recurringEventId
      ? origFromMaster_(calId, masters, ev.recurringEventId,
          entry && entry.os ? entry.os : timeMs_(ev.originalStartTime || ev.start))
      : (entry && entry.snap) || snapshot_(ev);
    if (!orig) return;
    const key = subjKey_(orig.summary);
    if (!known[key]) return; // není to hodina
    names[key] = names[key] || orig.summary;
    const origDate = formatLocal_(new Date(orig.start), 'yyyy-MM-dd');
    const curDate = ev.status === 'cancelled' ? origDate
      : formatLocal_(new Date(timeMs_(ev.start)), 'yyyy-MM-dd');
    if (!inWindow(origDate) && !inWindow(curDate)) return;
    bases.push({ id, ev, orig, key, origDate, origInWindow: inWindow(origDate), entry });
  });

  // --- Požadovaný stav -----------------------------------------------------
  const blocks = [];
  dates.forEach(d => days[d].blocks.forEach(b => blocks.push(b)));
  const pairs = pairBlocks_(blocks, bases);

  // Co v kalendáři po synchronizaci zabírá čas (hodiny, hodiny navíc, akce) a kde
  // naopak zůstalo po hodině prázdné místo.
  const covered = [];
  const gaps = [];
  const noteGap = (date, start, end, name, moved) => {
    if (!inWindow(date) || days[date].dayOff || end <= start) return; // volno má záznam v Notionu
    gaps.push({ date, start, end, name, moved });
  };

  pairs.forEach(p => {
    const t = targetFor_(p.block, p.base, names);
    const b = p.base;
    const op = writeEvent_(calId, b.id, b.ev, t, dry, b.entry || newEntry_(b));
    if (op) ops.push(op + ' ' + describe_(t));
    covered.push([t.start, t.end]);
    if (t.start !== b.orig.start) {
      noteGap(b.origDate, b.orig.start, b.orig.end, b.orig.summary,
        dayLabel_(p.block.date) + ' ' + hhmm_(t.start));
    } else if (t.end < b.orig.end) {
      noteGap(b.origDate, t.end, b.orig.end, b.orig.summary, null);
    }
  });

  bases.filter(b => !b.paired).forEach(b => {
    if (!b.origInWindow) {
      // Přesunutá dřív, teď už změna v Bakalářích není → zpět na původní místo.
      const op = writeEvent_(calId, b.id, b.ev, targetFromOrig_(b.orig), dry, b.entry || newEntry_(b));
      if (op) ops.push(op + ' ' + describe_(b.orig));
      return;
    }
    if (b.ev.status !== 'cancelled') {
      ops.push('odpadá ' + describe_(b.orig));
      if (!dry) {
        saveStore_(b.id, b.entry || newEntry_(b));
        CalApi.Events.remove(calId, b.id);
      }
    }
    noteGap(b.origDate, b.orig.start, b.orig.end, b.orig.summary, null);
  });

  // --- Akce (exkurze …) a volné dny místo hodin -------------------------------
  // Čas se ořízne na dobu, kdy bych měl podle kalendáře výuku (první až poslední hodina).
  const span = {};
  bases.forEach(b => {
    const s = span[b.origDate];
    span[b.origDate] = s ? [Math.min(s[0], b.orig.start), Math.max(s[1], b.orig.end)]
      : [b.orig.start, b.orig.end];
  });
  const wantAkce = {};
  const addAkce = (date, start, end, name, description) => {
    const key = date + '|' + hhmm_(start) + '|' + name;
    wantAkce[key] = { bkKey: key, start, end, summary: name, location: '', description, colorId: CONFIG.akceColor };
    covered.push([start, end]);
  };
  dates.forEach(d => {
    const day = days[d];
    const sp = span[d] || permanentSpan_(permanent, d);
    if (day.dayOff) {
      if (!sp) return; // ten den bych výuku stejně neměl
      const name = capitalize_(day.dayOffName || 'Volno');
      addAkce(d, sp[0], sp[1], name, 'Podle Bakalářů: ' + name + ' – výuka není.');
      return;
    }
    day.akce.forEach(a => {
      let start = a.start, end = a.end;
      if (sp && start < sp[1] && sp[0] < end) {
        start = Math.max(start, sp[0]);
        end = Math.min(end, sp[1]);
      }
      addAkce(d, start, end, a.name,
        'Akce podle Bakalářů: ' + a.name + ' (' + hhmm_(a.start) + '–' + hhmm_(a.end) + ').');
    });
  });
  syncManaged_(calId, 'akce', wantAkce, winMin, winMax, dry, ops);

  // --- Hodiny navíc --------------------------------------------------------
  const wantExtra = {};
  blocks.filter(bl => !bl.paired).forEach(bl => {
    const t = extraTarget_(bl, names);
    wantExtra[t.bkKey] = t;
    covered.push([t.start, t.end]);
  });
  syncManaged_(calId, 'extra', wantExtra, winMin, winMax, dry, ops);

  // --- „TVZ – odpadá“ / „OBN – přesunuto → …“ jen tam, kde nic jiného není ---
  const wantGap = {};
  gaps.forEach(g => subtract_([g.start, g.end], covered).forEach(r => {
    if (r[1] - r[0] < 5 * 60000) return;
    const summary = g.moved ? g.name + ' – přesunuto → ' + g.moved : g.name + ' – odpadá';
    const reason = reasonFor_(days[g.date], r[0], r[1]).replace(/^ – /, '');
    const key = g.date + '|' + hhmm_(r[0]) + '|' + summary;
    wantGap[key] = {
      bkKey: key, start: r[0], end: r[1], summary, location: '', free: true,
      colorId: CONFIG.cancelledColor,
      description: g.moved
        ? 'Hodina ' + g.name + ' se podle Bakalářů přesunula: ' + g.moved + '.'
        : 'Hodina ' + g.name + ' podle Bakalářů odpadá' + (reason ? ': ' + reason : '') + '.',
    };
  }));
  syncManaged_(calId, 'odpada', wantGap, winMin, winMax, dry, ops);
  // Dřívější celodenní souhrny „✕ Odpadá“ už se nepoužívají → smazat.
  syncManaged_(calId, 'summary', {}, winMin, winMax, dry, ops);

  // --- Úklid paměti --------------------------------------------------------
  if (!dry) {
    Object.keys(store).forEach(id => {
      const e = store[id];
      if (e.d < dates[0] && !(byId[id] && bases.some(b => b.id === id))) deleteStore_(id);
    });
  }

  log.push((dry ? '[NANEČISTO] ' : '') + 'Rozvrh ' + dates[0] + ' až ' + dates[dates.length - 1] +
    ': ' + (ops.length ? ops.length + ' změn' : 'beze změn') + '.');
  ops.forEach(o => log.push('  • ' + o));
  return { log, ops };
}

// ===========================================================================
// Párování hodin z Bakalářů s událostmi v kalendáři

function pairBlocks_(blocks, bases) {
  const pairs = [];
  const overlap = (bl, b) => Math.min(bl.end, b.orig.end) - Math.max(bl.start, b.orig.start);
  const pass = (ok, score) => {
    blocks.forEach(bl => {
      if (bl.paired) return;
      let best = null, bestScore = Infinity;
      bases.forEach(b => {
        if (b.paired || !ok(bl, b)) return;
        const s = score(bl, b);
        if (s < bestScore) { best = b; bestScore = s; }
      });
      if (best) {
        bl.paired = best.paired = true;
        pairs.push({ block: bl, base: best });
      }
    });
  };
  // 1) stejný předmět, stejný den, překryv
  pass((bl, b) => bl.key === b.key && bl.date === b.origDate && overlap(bl, b) > 0, (bl, b) => -overlap(bl, b));
  // 2) stejný předmět, stejný den, jiný čas
  pass((bl, b) => bl.key === b.key && bl.date === b.origDate, (bl, b) => Math.abs(bl.start - b.orig.start));
  // 3) výměna: hodina, odkud Bakaláři píšou „Výměna z 10.12., 08:50“
  pass((bl, b) => bl.key === b.key && bl.from != null && bl.from === b.orig.start, () => 0);
  // 4) suplování: jiný předmět ve stejnou dobu
  pass((bl, b) => bl.changed && bl.date === b.origDate && overlap(bl, b) > 0, (bl, b) => -overlap(bl, b));
  // 5) stejný předmět jiný den (přesun bez udání odkud) – nejbližší
  pass((bl, b) => bl.key === b.key, (bl, b) => Math.abs(bl.start - b.orig.start));
  return pairs;
}

function targetFor_(bl, b, names) {
  const same = bl.key === b.key;
  const isPraxe = CONFIG.praxe.indexOf(bl.key) >= 0;
  const markers = [];
  if (!same) markers.push('supl.');
  else if (bl.start !== b.orig.start) markers.push('přesun');
  else if (bl.end !== b.orig.end) markers.push(bl.end < b.orig.end ? 'zkráceno' : 'prodlouženo');
  let location = b.orig.location || '';
  if (!isPraxe && bl.changed && bl.rooms.length) {
    const loc = bl.rooms.join(' / ');
    if (norm_(loc) !== norm_(location)) {
      location = loc;
      markers.push('učebna ' + loc);
    }
  }
  if (same && !isPraxe && bl.changed && bl.teachers.length &&
      !bl.teachers.every(t => teacherIn_(b.orig.description, t))) {
    markers.push('supl.');
  }
  const name = same ? b.orig.summary : displayName_(bl, names);
  const uniq = markers.filter((m, i) => markers.indexOf(m) === i);
  let description = b.orig.description || '';
  if (uniq.length) {
    const head = ['⚠ Změna podle Bakalářů' + (bl.infos.length ? ': ' + bl.infos.join('; ') : '')];
    if (!same) {
      head.push('Původně: ' + b.orig.summary);
      description = bl.teachers.length ? 'Učitel: ' + bl.teachers.join(', ') : '';
    } else if (uniq.indexOf('supl.') >= 0) {
      head.push('Učí: ' + bl.teachers.join(', '));
    }
    description = head.join('\n') + (description ? '\n\n' + description : '');
  }
  return {
    start: bl.start,
    end: bl.end,
    summary: uniq.length ? name + ' · ' + uniq.join(' · ') : name,
    location,
    description,
    colorId: uniq.length ? CONFIG.changedColor : (b.orig.colorId || null),
  };
}

function targetFromOrig_(o) {
  return {
    start: o.start, end: o.end, summary: o.summary, location: o.location || '',
    description: o.description || '', colorId: o.colorId || null,
  };
}

function extraTarget_(bl, names) {
  const info = bl.infos.join('; ');
  const label = /supl/i.test(info) ? 'supl.' : /výměn|přesun|presun|vymen/i.test(info) ? 'přesun' : 'navíc';
  const isPraxe = CONFIG.praxe.indexOf(bl.key) >= 0;
  return {
    bkKey: bl.date + '|' + hhmm_(bl.start) + '|' + bl.key,
    start: bl.start,
    end: bl.end,
    summary: displayName_(bl, names) + ' · ' + label,
    location: isPraxe ? '' : bl.rooms.join(' / '),
    description: ['⚠ Změna podle Bakalářů' + (info ? ': ' + info : ' (hodina navíc)'),
      bl.teachers.length ? 'Učitel: ' + bl.teachers.join(', ') : ''].filter(Boolean).join('\n'),
    colorId: CONFIG.changedColor,
  };
}

function displayName_(bl, names) {
  return names[bl.key] || SUBJECT_NAMES[bl.key] || bl.abbrev;
}

function reasonFor_(day, start, end) {
  if (!day) return '';
  const infos = [];
  day.removed.forEach(r => {
    if (r.start < end && start < r.end && r.info && infos.indexOf(r.info) < 0) infos.push(r.info);
  });
  if (!infos.length && day.dayOffName) infos.push(day.dayOffName);
  return infos.length ? ' – ' + infos.join('; ') : '';
}

// ===========================================================================
// Zápis do kalendáře

function newEntry_(b) {
  return b.ev.recurringEventId
    ? { d: b.origDate, rec: b.ev.recurringEventId, os: b.orig.start }
    : { d: b.origDate, snap: b.orig };
}

/** Upraví událost na cílový stav. Vrací popis operace, nebo null, když se nic nemění. */
function writeEvent_(calId, id, ev, t, dry, entry) {
  ev = ev || { id, status: 'cancelled' };
  const cancelled = ev.status === 'cancelled';
  const same = !cancelled &&
    timeMs_(ev.start) === t.start && timeMs_(ev.end) === t.end &&
    (ev.summary || '') === t.summary && (ev.location || '') === t.location &&
    (ev.description || '') === t.description && (ev.colorId || null) === t.colorId;
  if (same) return null;
  const op = cancelled ? 'obnoveno' : 'upraveno';
  if (dry) return op;
  saveStore_(id, entry);
  const res = Object.assign({}, ev, {
    start: { dateTime: isoMs_(t.start), timeZone: CONFIG.timeZone },
    end: { dateTime: isoMs_(t.end), timeZone: CONFIG.timeZone },
    summary: t.summary,
    location: t.location,
    description: t.description,
    status: 'confirmed',
  });
  if (t.colorId) res.colorId = t.colorId; else delete res.colorId;
  try {
    CalApi.Events.update(res, calId, id);
  } catch (err) {
    if (!cancelled || entry.rec) throw err;
    // Smazanou jednorázovou hodinu už nejde obnovit → založit znovu.
    ['id', 'etag', 'iCalUID', 'htmlLink', 'status', 'sequence'].forEach(k => delete res[k]);
    const created = CalApi.Events.insert(res, calId);
    deleteStore_(id);
    saveStore_(created.id, entry);
  }
  return op;
}

/** Vlastní události skriptu (hodiny navíc, akce, „odpadá“) – vytvořit / upravit / smazat. */
function syncManaged_(calId, kind, want, winMin, winMax, dry, ops) {
  const have = {};
  listEvents_(calId, { privateExtendedProperty: 'bk=' + kind, timeMin: winMin, timeMax: winMax })
    .forEach(ev => {
      const key = ev.extendedProperties.private.bkKey;
      if (have[key] || !want[key]) {
        ops.push('smazáno ' + ev.summary);
        if (!dry) CalApi.Events.remove(calId, ev.id);
        return;
      }
      have[key] = ev;
    });
  Object.keys(want).forEach(key => {
    const t = want[key];
    const res = {
      summary: t.summary,
      description: t.description,
      location: t.location || '',
      colorId: t.colorId,
      extendedProperties: { private: { bk: kind, bkKey: key } },
    };
    if (t.free) {
      // „odpadá“ neblokuje čas a nepřipomíná se
      res.transparency = 'transparent';
      res.reminders = { useDefault: false };
    }
    if (t.allDay) {
      res.start = { date: t.allDay };
      res.end = { date: addDays_(t.allDay, 1) };
      res.transparency = 'transparent';
      res.reminders = { useDefault: false };
    } else {
      res.start = { dateTime: isoMs_(t.start), timeZone: CONFIG.timeZone };
      res.end = { dateTime: isoMs_(t.end), timeZone: CONFIG.timeZone };
    }
    const ev = have[key];
    if (!ev) {
      ops.push('přidáno ' + t.summary + (t.allDay ? ' (' + dayLabel_(t.allDay) + ')' : ' ' + describeTime_(t)));
      if (!dry) CalApi.Events.insert(res, calId);
      return;
    }
    const same = (ev.summary || '') === res.summary && (ev.description || '') === res.description &&
      (ev.location || '') === res.location && (ev.colorId || null) === res.colorId &&
      (t.allDay ? ev.start.date === t.allDay
        : timeMs_(ev.start) === t.start && timeMs_(ev.end) === t.end);
    if (same) return;
    ops.push('upraveno ' + t.summary);
    if (!dry) CalApi.Events.update(Object.assign({}, ev, res), calId, ev.id);
  });
}

// ===========================================================================
// Bakaláři – stažení a rozbor

function fetchPage_(kind, classId) {
  const url = CONFIG.bakalariUrl.replace(/\/+$/, '') + '/Timetable/Public/' + kind + '/Class/' +
    encodeURIComponent(classId);
  const res = UrlFetchApp.fetch(url, {
    followRedirects: false,
    muteHttpExceptions: true,
    headers: { 'User-Agent': 'Mozilla/5.0 (Skolni planovac; Google Apps Script)' },
  });
  if (res.getResponseCode() !== 200) {
    throw new Error('Bakaláři vrátili ' + res.getResponseCode() + ' pro ' + url);
  }
  return res.getContentText('UTF-8');
}

/** Třídy z výběru na stránce: [{id, name, selected}]. */
function classOptions_(html) {
  const i = html.indexOf('id="selectedClass"');
  if (i < 0) return [];
  const part = html.substring(i, html.indexOf('</select>', i));
  const out = [];
  const re = /<option\s+value="([^"]*)"([^>]*)>([\s\S]*?)<\/option>/g;
  let m;
  while ((m = re.exec(part))) {
    const name = m[3].replace(/<[^>]*>/g, '').trim();
    if (m[1] && name) out.push({ id: m[1], name, selected: /selected/.test(m[2]) });
  }
  return out;
}

/** Název třídy pro dnešní školní rok: 2.D zadaná pro 2026/27 → v září 2027 „3.D“. */
function expectedClass_(today) {
  const y = +today.slice(0, 4), mo = +today.slice(5, 7);
  const diff = (mo >= 9 ? y : y - 1) - CONFIG.classYear;
  const m = /^(\D*)(\d+)(.*)$/.exec(CONFIG.className);
  return diff > 0 && m ? m[1] + (+m[2] + diff) + m[3] : CONFIG.className;
}

/** Ověří, že ID patří mé třídě; nový školní rok → dohledá třídu podle názvu. */
function resolveClass_(today) {
  const props = PropertiesService.getScriptProperties();
  const expected = expectedClass_(today);
  const n = s => s.replace(/\s/g, '').toUpperCase();
  let id = props.getProperty('classId') || CONFIG.classId;
  let html = fetchPage_('Permanent', id);
  const opts = classOptions_(html);
  const sel = opts.find(o => o.selected);
  if (!sel || n(sel.name) !== n(expected)) {
    const hit = opts.find(o => n(o.name) === n(expected));
    if (!hit) {
      return { error: 'Třída ' + expected + ' v Bakalářích (zatím) není – kalendář se nemění. ' +
        'Na začátku školního roku to může pár dní trvat.' };
    }
    id = hit.id;
    props.setProperty('classId', id);
    html = fetchPage_('Permanent', id);
  }
  return { id, name: expected, permanentHtml: html };
}

function extractTimetableData_(html) {
  const marker = 'const timetableData = ';
  const i = html.indexOf(marker);
  if (i < 0) throw new Error('Stránka neobsahuje rozvrh (změnili se Bakaláři?).');
  const start = i + marker.length;
  let depth = 0, inStr = false;
  for (let k = start; k < html.length; k++) {
    const c = html.charCodeAt(k);
    if (inStr) {
      if (c === 0x5c) k++;
      else if (c === 0x22) inStr = false;
      continue;
    }
    if (c === 0x22) inStr = true;
    else if (c === 0x7b) depth++;
    else if (c === 0x7d && --depth === 0) return JSON.parse(html.substring(start, k + 1));
  }
  throw new Error('Rozvrh ve stránce se nepodařilo přečíst.');
}

function s_(v) { return v == null ? '' : String(v).trim(); }

function groupsOf_(a) {
  return s_(a.GroupsNames).split(',').map(g => g.trim()).filter(Boolean);
}

/** Atom platí pro mě: celá třída, moje skupina, nebo praxe (jakákoli dílna). */
function isMine_(a) {
  if (s_(a.Type) !== 'atom' || !s_(a.SubjectAbbrev)) return false;
  if (CONFIG.praxe.indexOf(subjKey_(a.SubjectAbbrev)) >= 0) return true;
  const g = groupsOf_(a);
  return !g.length || g.some(x => CONFIG.groups.indexOf(x) >= 0);
}

/**
 * Doba výuky podle stálého rozvrhu (moje skupiny) v den týdne data d: [začátek, konec] v ms,
 * nebo null. Pro dny, kdy v kalendáři hodiny nejsou (třeba vynechané prázdniny).
 */
function permanentSpan_(data, d) {
  const dow = DAY_NAMES[new Date(d + 'T12:00:00Z').getUTCDay()];
  let s = null, e = null;
  (data.Days || []).forEach(day => {
    if (s_(day.DayAbbrev).toLowerCase() !== dow) return;
    (day.Hours || []).forEach(h => (h.Atoms || []).forEach(a => {
      if (!isMine_(a)) return;
      const as = minutes_(a.Begin || h.Begin), ae = minutes_(a.End || h.End);
      if (as == null || ae == null) return;
      s = s == null ? as : Math.min(s, as);
      e = e == null ? ae : Math.max(e, ae);
    }));
  });
  return s == null ? null : [Date.parse(localIso_(d, s)), Date.parse(localIso_(d, e))];
}

function subjectsIn_(data) {
  const out = {};
  (data.Days || []).forEach(day => (day.Hours || []).forEach(h => (h.Atoms || []).forEach(a => {
    if (s_(a.SubjectAbbrev)) out[subjKey_(a.SubjectAbbrev)] = true;
  })));
  return Object.keys(out);
}

function minutes_(t) {
  const m = /^(\d{1,2}):(\d{2})/.exec(s_(t));
  return m ? +m[1] * 60 + +m[2] : null;
}

function stripTitles_(name) {
  return s_(name).split(/\s+/).filter(w => w && !/\.$/.test(w) && w.indexOf(',') < 0).join(' ');
}

/**
 * „Suplování: Geprt Martin (Gp)“ → „Martin Geprt“. U suplování ve stejném předmětu
 * mají Bakaláři v TeacherFullname dál původního učitele, suplující je jen tady.
 */
function substituteOf_(info) {
  const m = /^\s*supl\S*\s*:\s*([^,(]+?)\s*(?:\([^)]*\)\s*)?$/i.exec(s_(info));
  if (!m) return '';
  const parts = m[1].split(/\s+/);
  return parts.length > 1 ? parts.slice(1).concat(parts[0]).join(' ') : parts[0];
}

function capitalize_(text) {
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/** „7.12.“ → nejbližší takové datum k dnešku (yyyy-MM-dd). */
function dateNear_(text, today) {
  const m = /(\d{1,2})\.\s*(\d{1,2})\.(?:\s*(\d{4}))?/.exec(s_(text));
  if (!m) return null;
  const pad = n => String(n).padStart(2, '0');
  const ty = +today.slice(0, 4);
  const years = m[3] ? [+m[3]] : [ty - 1, ty, ty + 1];
  let best = null, bestDiff = Infinity;
  years.forEach(y => {
    const key = y + '-' + pad(m[2]) + '-' + pad(m[1]);
    const diff = Math.abs(Date.parse(key) - Date.parse(today));
    if (diff < bestDiff) { best = key; bestDiff = diff; }
  });
  return best;
}

/** „Výměna z 10.12., 08:50: …“ → čas původní hodiny (ms), jinak null. */
function fromOf_(info, today) {
  const m = /z\s+(\d{1,2}\.\s*\d{1,2}\.(?:\s*\d{4})?)\s*,?\s*(\d{1,2}:\d{2})/i.exec(info);
  if (!m) return null;
  const date = dateNear_(m[1], today);
  const min = minutes_(m[2]);
  return date && min != null ? Date.parse(localIso_(date, min)) : null;
}

/** Jeden týden skutečného rozvrhu → dny s bloky (spojené navazující hodiny). */
function parseWeek_(data, today) {
  const out = { days: [], subjects: [], reliable: true };
  const subjects = {};
  let workDays = 0, hoursSeen = 0;
  (data.Days || []).forEach(day => {
    const date = dateNear_(day.Date, today);
    if (!date) return;
    const dayOff = day.DayOff === true;
    if (!dayOff) workDays++;
    const items = [];
    const removed = [];
    (day.Hours || []).forEach(h => {
      const atoms = h.Atoms || [];
      if (atoms.length) hoursSeen++;
      const seen = {};
      atoms.forEach(a => {
        const s = minutes_(a.Begin || h.Begin), e = minutes_(a.End || h.End);
        if (s == null || e == null) return;
        const start = Date.parse(localIso_(date, s)), end = Date.parse(localIso_(date, e));
        if (s_(a.Type) === 'removed' || !s_(a.SubjectAbbrev)) {
          if (s_(a.ChangeInfo)) removed.push({ start, end, info: s_(a.ChangeInfo) });
          return;
        }
        const key = subjKey_(a.SubjectAbbrev);
        subjects[key] = true;
        if (!isMine_(a)) return;
        const id = key + '|' + s;
        const isPraxe = CONFIG.praxe.indexOf(key) >= 0;
        if (seen[id]) {
          // stejná hodina pro víc dílen → jedna
          return;
        }
        seen[id] = true;
        const info = s_(a.ChangeInfo);
        items.push({
          date, key, abbrev: s_(a.SubjectAbbrev), start, end,
          room: isPraxe ? '' : s_(a.Room),
          teacher: isPraxe ? '' : substituteOf_(info) || stripTitles_(a.TeacherFullname),
          changed: !isPraxe && a.HasChanged === true,
          info: isPraxe ? '' : info,
          from: isPraxe ? null : fromOf_(info, today),
        });
      });
      const hi = s_(h.InfoRemoved) || s_(h.HourText);
      const hs = minutes_(h.Begin), he = minutes_(h.End);
      if (hi && hs != null && he != null) {
        removed.push({ start: Date.parse(localIso_(date, hs)), end: Date.parse(localIso_(date, he)), info: hi });
      }
    });
    items.sort((a, b) => a.start - b.start || (a.key < b.key ? -1 : 1));
    const blocks = [];
    items.forEach(it => {
      const last = blocks[blocks.length - 1];
      if (last && last.key === it.key && last.changed === it.changed && it.start >= last.end &&
          it.start - last.end <= CONFIG.mergeGapMin * 60000) {
        last.end = it.end;
        addUniq_(last.rooms, it.room);
        addUniq_(last.teachers, it.teacher);
        addUniq_(last.infos, it.info);
        return;
      }
      blocks.push({
        date, key: it.key, abbrev: it.abbrev, start: it.start, end: it.end, changed: it.changed,
        rooms: it.room ? [it.room] : [], teachers: it.teacher ? [it.teacher] : [],
        infos: it.info ? [it.info] : [], from: it.from,
      });
    });
    // Akce (exkurze, výlet …): Bakaláři je mají u dne v „Absences“ a hodiny v tu dobu
    // vynechají. Když mám v tu dobu dál hodiny, akce je pro jinou skupinu → přeskočit.
    const akce = [];
    (day.Absences || []).forEach(ab => {
      if (ab.IsSupervision) return;
      const s = minutes_(ab.Begin), e = minutes_(ab.End);
      if (s == null || e == null) return;
      let info = '';
      try { info = s_(JSON.parse(ab.TooltipDetails || '{}').removedinfo); } catch (err) { /* nic */ }
      const name = info || s_(ab.Caption) || 'Akce';
      const start = Date.parse(localIso_(date, s)), end = Date.parse(localIso_(date, e));
      if (blocks.some(b => b.start < end && start < b.end)) return;
      akce.push({ date, start, end, name: capitalize_(name) });
      removed.push({ start, end, info: name });
    });
    out.days.push({ date, dayOff, dayOffName: s_(day.DayOffName), blocks, removed, akce });
  });
  out.subjects = Object.keys(subjects);
  if (workDays > 0 && hoursSeen === 0) out.reliable = false;
  return out;
}

/** Interval [od, do] bez úseků zabraných jinými událostmi. */
function subtract_(range, covers) {
  let parts = [range];
  covers.forEach(c => {
    parts = parts.flatMap(p => (c[1] <= p[0] || c[0] >= p[1]) ? [p]
      : [[p[0], c[0]], [c[1], p[1]]].filter(x => x[1] > x[0]));
  });
  return parts;
}

function addUniq_(arr, v) { if (v && arr.indexOf(v) < 0) arr.push(v); }

// ===========================================================================
// Google Kalendář přes webové API (Calendar API musí být v projektu zapnuté: Služby → Google Calendar API)

const CAL_API = 'https://www.googleapis.com/calendar/v3';

function calApi_(method, path, query, body) {
  const qs = Object.keys(query || {})
    .filter(k => query[k] !== undefined && query[k] !== null)
    .map(k => encodeURIComponent(k) + '=' + encodeURIComponent(String(query[k])))
    .join('&');
  const opts = {
    method,
    muteHttpExceptions: true,
    headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() },
  };
  if (body) {
    opts.contentType = 'application/json';
    opts.payload = JSON.stringify(body);
  }
  const res = UrlFetchApp.fetch(CAL_API + path + (qs ? '?' + qs : ''), opts);
  const code = res.getResponseCode();
  const text = res.getContentText();
  if (code >= 400) throw new Error('Google Kalendář ' + code + ': ' + text.slice(0, 300));
  return text ? JSON.parse(text) : null;
}

const CalApi = {
  CalendarList: {
    list: q => calApi_('get', '/users/me/calendarList', q),
  },
  Events: {
    list: (calId, q) => calApi_('get', '/calendars/' + encodeURIComponent(calId) + '/events', q),
    get: (calId, id) => calApi_('get', '/calendars/' + encodeURIComponent(calId) + '/events/' +
      encodeURIComponent(id)),
    insert: (res, calId) => calApi_('post', '/calendars/' + encodeURIComponent(calId) + '/events', null, res),
    update: (res, calId, id) => calApi_('put', '/calendars/' + encodeURIComponent(calId) + '/events/' +
      encodeURIComponent(id), null, res),
    remove: (calId, id) => calApi_('delete', '/calendars/' + encodeURIComponent(calId) + '/events/' +
      encodeURIComponent(id)),
  },
};

/** Nikdy se nevolá – jen podle ní Apps Script pozná, že má požádat o přístup ke kalendáři. */
function opravneniKalendare_() {
  CalendarApp.createCalendar('nepouziva se');
}

// ===========================================================================
// Kalendář – pomocné funkce

function calendarId_() {
  if (CONFIG.calendarId) return CONFIG.calendarId;
  let token;
  do {
    const page = CalApi.CalendarList.list({ maxResults: 250, pageToken: token });
    const hit = (page.items || []).find(c => c.summary === CONFIG.calendarName &&
      (c.accessRole === 'owner' || c.accessRole === 'writer'));
    if (hit) return (CONFIG.calendarId = hit.id);
    token = page.nextPageToken;
  } while (token);
  throw new Error('Kalendář „' + CONFIG.calendarName + '“ nenalezen (nebo do něj nejde zapisovat).');
}

function listEvents_(calId, params) {
  const out = [];
  let token;
  do {
    const page = CalApi.Events.list(calId, Object.assign({
      singleEvents: true, showDeleted: false, maxResults: 2500, pageToken: token,
    }, params));
    (page.items || []).forEach(e => out.push(e));
    token = page.nextPageToken;
  } while (token);
  return out;
}

function getEvent_(calId, id) {
  try {
    return CalApi.Events.get(calId, id);
  } catch (err) {
    return null;
  }
}

function origFromMaster_(calId, masters, recId, origStartMs) {
  if (!(recId in masters)) masters[recId] = getEvent_(calId, recId);
  const m = masters[recId];
  if (!m || !m.start || !m.start.dateTime || origStartMs == null) return null;
  const dur = timeMs_(m.end) - timeMs_(m.start);
  return {
    summary: m.summary || '', location: m.location || '', description: m.description || '',
    colorId: m.colorId || null, start: origStartMs, end: origStartMs + dur,
  };
}

function snapshot_(ev) {
  return {
    summary: ev.summary || '', location: ev.location || '', description: ev.description || '',
    colorId: ev.colorId || null, start: timeMs_(ev.start), end: timeMs_(ev.end),
  };
}

function loadStore_() {
  const all = PropertiesService.getScriptProperties().getProperties();
  const out = {};
  Object.keys(all).forEach(k => {
    if (k.indexOf(STORE_PREFIX) !== 0) return;
    try { out[k.slice(STORE_PREFIX.length)] = JSON.parse(all[k]); } catch (e) { /* poškozené */ }
  });
  return out;
}

function saveStore_(id, entry) {
  PropertiesService.getScriptProperties().setProperty(STORE_PREFIX + id, JSON.stringify(entry));
}

function deleteStore_(id) {
  PropertiesService.getScriptProperties().deleteProperty(STORE_PREFIX + id);
}

// ===========================================================================
// Čas a text

function timeMs_(t) {
  if (!t) return null;
  if (t.dateTime) return Date.parse(t.dateTime);
  if (t.date) return Date.parse(localIso_(t.date, 0));
  return null;
}

function formatLocal_(date, pattern) {
  return Utilities.formatDate(date, CONFIG.timeZone, pattern);
}

/** yyyy-MM-dd + minuty od půlnoci → ISO s posunem Prahy (+01:00 / +02:00). */
function localIso_(date, min) {
  const off = Utilities.formatDate(new Date(Date.parse(date + 'T12:00:00Z')), CONFIG.timeZone, 'XXX');
  const pad = n => String(n).padStart(2, '0');
  return date + 'T' + pad(Math.floor(min / 60)) + ':' + pad(min % 60) + ':00' + off;
}

function isoMs_(ms) {
  return formatLocal_(new Date(ms), "yyyy-MM-dd'T'HH:mm:ssXXX");
}

function addDays_(date, n) {
  const d = new Date(Date.parse(date + 'T12:00:00Z') + n * 86400000);
  return d.toISOString().slice(0, 10);
}

function hhmm_(ms) {
  return formatLocal_(new Date(ms), 'H:mm');
}

function dayLabel_(date) {
  const d = new Date(Date.parse(date + 'T12:00:00Z'));
  return DAY_NAMES[d.getUTCDay()] + ' ' + d.getUTCDate() + '. ' + (d.getUTCMonth() + 1) + '.';
}

function describeTime_(t) {
  const date = formatLocal_(new Date(t.start), 'yyyy-MM-dd');
  return dayLabel_(date) + ' ' + hhmm_(t.start) + '–' + hhmm_(t.end);
}

function describe_(t) {
  return (t.summary || '') + ' (' + describeTime_(t) + ')';
}

function norm_(s) {
  return s_(s).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/\s+/g, ' ');
}

/** Klíč předmětu: „ČJL“ = „CJL“, „Praxe“ = „PRA“, „OBN · přesun“ = „OBN“. */
function subjKey_(s) {
  const k = norm_(s).split(' · ')[0].trim();
  return k === 'PRAXE' ? 'PRA' : k;
}

function teacherIn_(description, teacher) {
  const surname = teacher.split(/\s+/).pop();
  return !!surname && norm_(description).indexOf(norm_(surname)) >= 0;
}
