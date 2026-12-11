// Lokální test Code.gs: falešné Google API (Calendar, UrlFetchApp, PropertiesService …)
// a kalendář „Škola“ poskládaný ze stálého rozvrhu stejně jako ten skutečný.
// Spuštění: node apps_script/bakalari_kalendar/test/run_tests.js <složka s Actual/Next/Permanent.html>
'use strict';
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const TZ = 'Europe/Prague';

function formatDate(date, tz, pattern) {
  const parts = {};
  new Intl.DateTimeFormat('en-GB', {
    timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23', timeZoneName: 'longOffset',
  }).formatToParts(date).forEach(p => { parts[p.type] = p.value; });
  let off = parts.timeZoneName.replace('GMT', '') || '+00:00';
  if (off === 'Z') off = '+00:00';
  const map = {
    "yyyy-MM-dd'T'HH:mm:ssXXX": `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}:${parts.second}${off}`,
    'yyyy-MM-dd': `${parts.year}-${parts.month}-${parts.day}`,
    'H:mm': `${+parts.hour}:${parts.minute}`,
    XXX: off,
  };
  if (!(pattern in map)) throw new Error('formatDate: neznámý vzor ' + pattern);
  return map[pattern];
}

class FakeCalendar {
  constructor() {
    this.events = new Map(); // id → event (instance nebo jednorázová)
    this.masters = new Map();
    this.seq = 0;
    this.calls = [];
  }
  ms(t) { return t.dateTime ? Date.parse(t.dateTime) : Date.parse(t.date + 'T00:00:00+01:00'); }
  clone(o) { return o == null ? o : JSON.parse(JSON.stringify(o)); }
  api() {
    const self = this;
    return {
      CalendarList: {
        list: () => ({ items: [{ id: 'skola@cal', summary: 'Škola', accessRole: 'owner' },
          { id: 'jine@cal', summary: 'Osobní', accessRole: 'owner' }] }),
      },
      Events: {
        list(calId, p) {
          self.calls.push(['list', p.privateExtendedProperty || '']);
          let items = [...self.events.values()].filter(e => p.showDeleted || e.status !== 'cancelled');
          if (p.timeMin) items = items.filter(e => self.ms(e.end) > Date.parse(p.timeMin));
          if (p.timeMax) items = items.filter(e => self.ms(e.start) < Date.parse(p.timeMax));
          if (p.privateExtendedProperty) {
            const [k, v] = p.privateExtendedProperty.split('=');
            items = items.filter(e => ((e.extendedProperties || {}).private || {})[k] === v);
          }
          return { items: items.map(e => self.clone(e)) };
        },
        get(calId, id) {
          if (self.masters.has(id)) return self.clone(self.masters.get(id));
          const e = self.events.get(id);
          if (!e) throw new Error('404');
          if (e.status === 'cancelled') {
            return e.recurringEventId
              ? { id, status: 'cancelled', recurringEventId: e.recurringEventId, originalStartTime: e.originalStartTime }
              : { id, status: 'cancelled' };
          }
          return self.clone(e);
        },
        update(res, calId, id) {
          self.calls.push(['update', id]);
          const e = self.events.get(id);
          if (!e) throw new Error('404 update');
          if (e.status === 'cancelled' && !e.recurringEventId) throw new Error('410 deleted');
          const next = Object.assign({}, self.clone(res), { id, recurringEventId: e.recurringEventId,
            originalStartTime: e.originalStartTime });
          if (!('colorId' in res)) delete next.colorId;
          self.events.set(id, next);
          return self.clone(next);
        },
        insert(res, calId) {
          self.calls.push(['insert', res.summary]);
          const id = 'new' + (++self.seq);
          const e = Object.assign(self.clone(res), { id, status: 'confirmed' });
          self.events.set(id, e);
          return self.clone(e);
        },
        remove(calId, id) {
          self.calls.push(['remove', id]);
          const e = self.events.get(id);
          if (!e || e.status === 'cancelled') throw new Error('410');
          if (e.recurringEventId) {
            self.events.set(id, { id, status: 'cancelled', recurringEventId: e.recurringEventId,
              originalStartTime: e.originalStartTime, start: e.start, end: e.end });
          } else {
            self.events.set(id, { id, status: 'cancelled', start: e.start, end: e.end });
          }
        },
      },
    };
  }
}

// Kalendář ze stálého rozvrhu (skupina 1, spojené dvouhodinovky, praxe jako jedna událost,
// ZDB/PGR po týdnech jako jednorázové události) pro zadané pondělky.
function buildCalendar(cal, permanent, mondays, notionLinks) {
  const names = { CJL: 'ČJL', PRA: 'Praxe' };
  const days = permanent.Days;
  days.forEach((day, di) => {
    const items = [];
    day.Hours.forEach(h => (h.Atoms || []).forEach(a => {
      if (a.Type !== 'atom' || !a.SubjectAbbrev) return;
      const g = (a.GroupsNames || '').split(',').map(x => x.trim()).filter(Boolean);
      const isPra = a.SubjectAbbrev === 'PRA';
      if (!isPra && g.length && !g.includes('1')) return;
      if (isPra && !g.includes('D1')) return;
      items.push({ s: a.Begin.slice(0, 5), e: a.End.slice(0, 5), subj: a.SubjectAbbrev,
        room: isPra ? 'Dílny DI1–DI3' : a.Room, teacher: a.TeacherFullname,
        cycle: (a.CycleAbbreviations || []).join('') });
    }));
    items.sort((a, b) => a.cycle.localeCompare(b.cycle) || a.s.localeCompare(b.s));
    const merged = [];
    items.forEach(it => {
      const l = merged[merged.length - 1];
      const gap = l && (toMin(it.s) - toMin(l.e));
      if (l && l.subj === it.subj && l.cycle === it.cycle && gap >= 0 && gap <= 15) {
        l.e = it.e;
        if (!l.room.split(' / ').includes(it.room)) l.room += ' / ' + it.room;
        return;
      }
      merged.push(Object.assign({}, it));
    });
    merged.forEach((m, mi) => {
      const summary = names[m.subj] || m.subj;
      const desc = m.subj === 'PRA' ? 'Skupina se mění: Štěpán Čulík / Radim Holík / Petr Solovský'
        : 'Učitel: ' + m.teacher.replace(/^\S+\.\s+/, '') + (notionLinks[m.subj] ? '\nZápisy: ' + notionLinks[m.subj] : '');
      if (m.cycle) {
        mondays.forEach(mon => {
          const date = addDays(mon, di);
          const week = isoWeek(date);
          const even = week % 2 === 0;
          if ((m.cycle === 'S') !== even) return;
          const id = `single_${m.subj}_${date.replace(/-/g, '')}`;
          cal.events.set(id, ev(id, summary, m.room, desc, date, m.s, m.e));
        });
        return;
      }
      const rid = `series_${di}_${mi}_${m.subj}`;
      cal.masters.set(rid, Object.assign(ev(rid, summary, m.room, desc, addDays(mondays[0], di), m.s, m.e),
        { recurrence: ['RRULE:FREQ=WEEKLY'] }));
      mondays.forEach(mon => {
        const date = addDays(mon, di);
        const e = ev(`${rid}_${date.replace(/-/g, '')}`, summary, m.room, desc, date, m.s, m.e);
        e.recurringEventId = rid;
        e.originalStartTime = Object.assign({}, e.start);
        cal.events.set(e.id, e);
      });
    });
  });
  // Událost, která není hodina – nesmí se jí nic stát.
  const other = ev('other1', 'Exkurze do Prahy', 'Praha', '', addDays(mondays[1], 2), '15:00', '18:00');
  cal.events.set(other.id, other);
}

function toMin(hhmm) { const [h, m] = hhmm.split(':').map(Number); return h * 60 + m; }
function addDays(date, n) { return new Date(Date.parse(date + 'T12:00:00Z') + n * 864e5).toISOString().slice(0, 10); }
function isoWeek(date) {
  const d = new Date(date + 'T12:00:00Z');
  const day = (d.getUTCDay() + 6) % 7;
  d.setUTCDate(d.getUTCDate() - day + 3);
  const first = new Date(Date.UTC(d.getUTCFullYear(), 0, 4));
  return 1 + Math.round(((d - first) / 864e5 - 3 + ((first.getUTCDay() + 6) % 7)) / 7);
}
function ev(id, summary, location, description, date, s, e) {
  const off = formatDate(new Date(date + 'T12:00:00Z'), TZ, 'XXX');
  return { id, status: 'confirmed', summary, location, description,
    start: { dateTime: `${date}T${s}:00${off}`, timeZone: TZ },
    end: { dateTime: `${date}T${e}:00${off}`, timeZone: TZ } };
}

function loadScript({ cal, pages, now }) {
  const props = new Map();
  const logs = [];
  const urls = [];
  const api = cal.api();
  // Falešné webové API Google Kalendáře (https://www.googleapis.com/calendar/v3/…).
  function calendarRest(url, opts) {
    if (opts.headers.Authorization !== 'Bearer test-oauth-token') throw new Error('chybí token');
    const u = new URL(url);
    const q = Object.fromEntries(u.searchParams);
    ['singleEvents', 'showDeleted'].forEach(k => { if (k in q) q[k] = q[k] === 'true'; });
    const p = u.pathname.replace('/calendar/v3', '').split('/').map(decodeURIComponent);
    const body = opts.payload ? JSON.parse(opts.payload) : null;
    const m = (opts.method || 'get').toLowerCase();
    let out;
    try {
      if (p[1] === 'users') out = api.CalendarList.list(q);
      else if (p.length === 4 && m === 'get') out = api.Events.list(p[2], q);
      else if (p.length === 4 && m === 'post') out = api.Events.insert(body, p[2]);
      else if (m === 'get') out = api.Events.get(p[2], p[4]);
      else if (m === 'put') out = api.Events.update(body, p[2], p[4]);
      else if (m === 'delete') { api.Events.remove(p[2], p[4]); out = null; }
      else throw new Error('neznámé volání ' + m + ' ' + url);
    } catch (err) {
      const code = /^(\d{3})/.exec(err.message);
      if (!code) throw err;
      return { getResponseCode: () => +code[1], getContentText: () => '{"error":"' + err.message + '"}' };
    }
    return { getResponseCode: () => (out == null ? 204 : 200), getContentText: () => (out == null ? '' : JSON.stringify(out)) };
  }
  const sandbox = {
    console,
    UrlFetchApp: {
      fetch(url, opts) {
        if (!url.startsWith('https://')) throw new Error('jen https');
        if (url.startsWith('https://www.googleapis.com/calendar/v3/')) return calendarRest(url, opts);
        urls.push(url);
        if (opts.followRedirects !== false) throw new Error('přesměrování musí být vypnuté');
        const kind = /Public\/(\w+)\/Class/.exec(url)[1];
        return { getResponseCode: () => 200, getContentText: () => pages[kind] };
      },
    },
    PropertiesService: {
      getScriptProperties: () => ({
        getProperties: () => Object.fromEntries(props),
        getProperty: k => (props.has(k) ? props.get(k) : null),
        setProperty: (k, v) => { if (v.length > 9000) throw new Error('vlastnost moc dlouhá'); props.set(k, v); },
        deleteProperty: k => props.delete(k),
      }),
    },
    Utilities: { formatDate },
    Logger: { log: s => logs.push(String(s)) },
    LockService: { getScriptLock: () => ({ tryLock: () => true, releaseLock: () => {} }) },
    ScriptApp: { getOAuthToken: () => 'test-oauth-token', getProjectTriggers: () => [], deleteTrigger: () => {},
      newTrigger: () => ({ timeBased: () => ({ everyMinutes: () => ({ create: () => {} }) }) }) },
  };
  vm.createContext(sandbox);
  const code = fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8');
  vm.runInContext(code + '\n;this.__sync = sync_; this.__vratitVse = vratitVse;', sandbox);
  return {
    sync: (opts = {}) => sandbox.__sync(Object.assign({ now }, opts)),
    vratitVse: () => sandbox.__vratitVse(),
    props, logs, urls,
  };
}

module.exports = { FakeCalendar, buildCalendar, loadScript, formatDate, addDays };
