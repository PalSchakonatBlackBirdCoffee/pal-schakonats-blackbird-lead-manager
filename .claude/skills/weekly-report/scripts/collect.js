// weekly-report collector. Read only: search POSTs and timeline GETs, nothing is saved, no call is placed.
// On a logged-in https://app.adversus.io/adversus-api/v2/users tab:
//   1. paste this whole file into javascript_tool, then run  bbSetup()
//   2. upload reports/data/<week> keys.txt to the file input it makes (file_upload, find "weekly report input")
//   3. bbWeek()  starts the run and returns at once. Poll with  await bbWait()  until it says done.
//   4. get_page_text gives the result block (format at the bottom of this file).
// For an earlier week, upload that week's keys.txt and run bbWeek({totals: true}): one T line, nothing else.

window.bbSetup = () => {
  document.body.innerHTML = '<input type="file" id="bbIn" aria-label="weekly report input"><pre id="bbOut"></pre>';
  window.__in = '';
  document.getElementById('bbIn').onchange = async e => { window.__in = await e.target.files[0].text(); };
  return 'ready: upload the keys file to the input "weekly report input"';
};

window.bbWait = async (s = 25) => {
  const w = window.__wk || {};
  for (let k = 0; k < s && w.state !== 'done' && !String(w.state).startsWith('STOP'); k++) await new Promise(r => setTimeout(r, 1000));
  return w.state + (w.state === 'done' ? ' | ' + w.summary : ' | ' + (w.progress || ''));
};

window.bbWeek = (opts = {}) => {
  const lines = (window.__in || '').trim().split(/\r?\n/);
  const head = (lines[0] || '').split(' ');
  if (head[0] !== 'WEEK' || !/^\d{4}-\d\d-\d\d$/.test(head[1])) return 'STOP: no keys file uploaded';
  const monday = head[1], reporter = String(head[2]), keys = lines.slice(1).map(s => s.trim());
  const w = window.__wk = {state: 'running', progress: 'starting', summary: '', text: ''};
  run(monday, reporter, keys, !!opts.totals, w).catch(e => { w.state = 'STOP: API error, nothing delivered (' + e.message + ')'; });
  return 'started ' + monday + ', ' + keys.length + ' companies. Poll with await bbWait()';
};

async function run(monday, reporter, keys, totalsOnly, w) {
  const H = {'Content-Type': 'application/json', 'Accept': 'application/json', 'X-Requested-With': 'XMLHttpRequest'};
  const login = await fetch('/adversus-api/v2/users', {headers: H});
  if (login.status !== 200 || !(login.headers.get('content-type') || '').includes('json')) {
    w.state = 'STOP: not logged in or API changed (users ' + login.status + ')'; return;
  }
  const users = await login.json();
  const names = {};
  for (const u of (Array.isArray(users) ? users : (users.data || []))) {
    names[String(u.id)] = u.name || u.displayName || [u.firstname || u.firstName, u.lastname || u.lastName].filter(Boolean).join(' ');
  }
  const day = (s, n) => { const d = new Date(s + 'T00:00:00Z'); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
  const next = day(monday, 7);
  const ms = s => Date.parse(String(s).replace(' ', 'T') + 'Z');
  const inWeek = s => s >= monday && s < next;

  const search = async q => {
    const r = await fetch('/adversus-api/v2/search/leads', {method: 'POST', headers: H,
      body: JSON.stringify({query: q, fields: [112622], projections: []})});
    if (r.status !== 200) throw new Error('search ' + r.status);
    return r.json();
  };
  const timeline = async id => {
    const r = await fetch('/api/v2/dialer/leads/' + id + '/activity', {headers: H});
    if (r.status !== 200) throw new Error('activity ' + r.status);
    const a = await r.json();
    return (Array.isArray(a) ? a : (a.data || [])).slice().sort((x, y) => String(x.datetime).localeCompare(String(y.datetime)));
  };

  // 1. Every company by its ID (exact value only), or the lead id the list gave when it had no ID
  const hits = [];
  for (let k = 0; k < keys.length; k += 25) {
    await Promise.all(keys.slice(k, k + 25).map(async (key, j) => {
      const i = k + j;
      if (!key) return;
      if (key.startsWith('L')) { hits.push({i, id: key.slice(1), status: null, createdAt: null}); return; }
      for (const h of await search(key)) if (h.value === key) hits.push({i, id: String(h.id), status: h.status, createdAt: h.createdAt});
    }));
    w.progress = 'searched ' + Math.min(k + 25, keys.length) + ' of ' + keys.length;
  }
  // 2. The timeline of every hit
  for (let k = 0; k < hits.length; k += 10) {
    await Promise.all(hits.slice(k, k + 10).map(async h => { h.tl = await timeline(h.id); }));
    w.progress = 'timelines ' + Math.min(k + 10, hits.length) + ' of ' + hits.length;
  }

  // 3. Entered = private callback without a call, with a note from the reporter's login within 3 minutes
  const owners = [], ownerIx = {}, L = [], B = [], X = [];
  const T = {leads: 0, new: 0, old: 0, dialledNew: 0, dialledOld: 0, bookedNew: 0, bookedOld: 0};
  const seen = {};
  for (const h of hits) {
    if (seen[h.id]) continue;
    seen[h.id] = 1;
    const tl = h.tl;
    const sessions = tl.filter(e => e.type === 'session');
    const noCall = sessions.filter(e => e.statustype === 'private-redial' && !(e.cdr_data || []).length);
    const notes = tl.filter(e => e.type === 'note' && String(e.userid) === reporter).map(e => ms(e.datetime));
    const entries = noCall.filter(e => notes.some(n => Math.abs(n - ms(e.datetime)) <= 180000));
    const week = entries.filter(e => inWeek(e.datetime));
    if (!week.length) {
      if (!entries.length && noCall.some(e => inWeek(e.datetime))) X.push(h.i + ' ' + h.id + ' callback-without-note');
      continue;
    }
    const at = week[0].datetime;
    const last = sessions[sessions.length - 1];
    const lastUser = sessions.filter(e => +e.userid > 0).pop();
    let status = h.status;
    if (status === null) status = last && last.statustype === 'success' ? 'Succes' : (last ? last.statustype : '');
    const isNew = !!h.createdAt && inWeek(h.createdAt);
    const dialled = sessions.some(e => (e.cdr_data || []).length && e.datetime > at);
    const bookings = tl.filter(e => e.type === 'booking' && e.datetime >= at);
    const booked = bookings.length > 0 && status === 'Succes';
    const owner = String(lastUser ? lastUser.userid : 0);
    if (!(owner in ownerIx)) { ownerIx[owner] = owners.length; owners.push(owner); }
    let flags = (isNew ? 'n' : 'o') + (dialled ? 'd' : '') + (booked ? 'b' : '');
    if (entries.some(e => e.datetime < monday)) flags += 'e';
    if (week.some(e => ms(e.datetime) - ms(at) > 600000)) flags += 't';
    const dayIx = Math.round((ms(at.slice(0, 10) + ' 00:00:00') - ms(monday + ' 00:00:00')) / 86400000);
    L.push('L ' + h.i + ' ' + dayIx + ' ' + flags + ' ' + ownerIx[owner]);
    T.leads++; T[isNew ? 'new' : 'old']++;
    if (dialled) T[isNew ? 'dialledNew' : 'dialledOld']++;
    if (booked) {
      T[isNew ? 'bookedNew' : 'bookedOld']++;
      const b = bookings[bookings.length - 1];
      B.push('B ' + h.i + ' ' + h.id + ' ' + String(b.datetime).slice(0, 10) + ' ' + String(b.organizedAt || '').slice(0, 10) + ' ' + String(b.userid));
    }
    if (bookings.length && status !== 'Succes') X.push(h.i + ' ' + h.id + ' booking-but-status ' + status);
    if (!bookings.length && status === 'Succes') X.push(h.i + ' ' + h.id + ' succes-without-booking');
  }

  const t = 'T leads ' + T.leads + ' new ' + T.new + ' old ' + T.old + ' dialledNew ' + T.dialledNew +
    ' dialledOld ' + T.dialledOld + ' bookedNew ' + T.bookedNew + ' bookedOld ' + T.bookedOld;
  const now = new Date().toLocaleString('sv-SE', {timeZone: 'Europe/Stockholm'}).slice(0, 16);
  const out = ['WEEK ' + monday + ' reporter ' + reporter + ' read ' + now + ' companies ' + keys.length + ' hits ' + hits.length];
  if (!totalsOnly) {
    owners.forEach((o, k) => out.push('O ' + k + ' ' + o + ' ' + (names[o] || 'unknown')));
    out.push(...L, ...B, ...X.map(x => 'X ' + x));
    for (const b of B) { const u = b.split(' ')[5]; if (!out.some(l => l.startsWith('U ' + u + ' '))) out.push('U ' + u + ' ' + (names[u] || 'unknown')); }
  }
  out.push(t);
  w.text = out.join('\n');
  w.summary = t;
  const pre = document.getElementById('bbOut');
  if (pre) pre.textContent = '-----BEGIN-----\n' + w.text + '\n-----END-----';
  w.state = 'done';
}

// Result block, one item per line, between -----BEGIN----- and -----END-----:
//   WEEK <monday> reporter <user id> read <Swedish time> companies <n> hits <n>
//   O <owner ix> <user id> <name>                   owner = user of the lead's latest session
//   L <key ix> <day 0-6 from Monday> <flags> <owner ix>
//       flags: n new (created this week) or o old, d dialled after entry, b booked (status Succes and a
//       booking in the timeline after entry), e also entered in an earlier week, t entered twice this week
//   B <key ix> <lead id> <booked on> <meeting date> <user id who booked>
//   X <key ix> <lead id> <what>                      for "Read with care"
//   U <user id> <name>                                names of the users who booked
//   T leads .. new .. old .. dialledNew .. dialledOld .. bookedNew .. bookedOld ..
