// callback-slots, the Adversus part. Runs in a logged-in https://app.adversus.io tab (load it by file upload,
// see SKILL.md). Reads never dial or open a lead page. The writes are cbComment and cbShare, only after the booker's yes.
//   await cbSetup('Pål Schakonat')     the booker whose callback queue is read, exactly as named in Adversus
//   await cbQueue()                    callbacks due by the end of tomorrow, plus every later one where the booker spoke
//                                      with someone; cbQueue('2026-12-10') for another last day. One ' | '-separated row
//                                      per callback in <pre id="out">, for get_page_text.
//   await cbComment(text)              text: lines "id | comment" or "id | comment | 2026-12-09T13:39:00Z" (comments.txt
//                                      from match.ps1). Puts the comment in a new note in front of the lead's latest note.
//                                      The callback stays private and the booker's; it moves only to a time on the line.
//   await cbCommentCheck(text)         read them back, the same text (or a list of ids)
//   await cbShare([ids], '2026-12-07T08:00:00Z')   make these shared callbacks at that UTC time (09:00 Swedish winter time = 08:00Z)
//   await cbCheck([ids], '2026-12-07T08:00:00Z')   read them back
// Every call returns one short line. Anything starting with STOP means: stop and tell the booker.

window.CB_TALK = 20; // seconds: a call this long or longer counts as a conversation, the same rule as adversus-entry

window.cbSetup = async (userName) => {
  const H = {'Content-Type': 'application/json', 'Accept': 'application/json', 'X-Requested-With': 'XMLHttpRequest'};
  const u = await fetch('/adversus-api/v2/users', {headers: H});
  if (u.status !== 200 || !(u.headers.get('content-type') || '').includes('json')) return 'STOP: not logged in (users ' + u.status + ')';
  const users = (await u.json()).filter(x => x.name === userName);
  if (users.length !== 1) return 'STOP: ' + users.length + ' users named ' + userName;
  window.__cb = {H, userId: users[0].id, camps: {}};
  return 'booker ' + users[0].name + ' (' + users[0].id + ')';
};

window.cbRedials = async () => {
  const r = await fetch('/api/v2/users/' + window.__cb.userId + '/redials', {headers: window.__cb.H});
  if (r.status !== 200) return null;
  const j = await r.json();
  return Array.isArray(j) ? j : (j.data || []);
};

// The lead's timeline, newest first.
window.cbActivity = async (id) => {
  const r = await fetch('/api/v2/dialer/leads/' + id + '/activity', {headers: window.__cb.H});
  if (r.status !== 200) return null;
  const j = await r.json();
  return (Array.isArray(j) ? j : (j.data || [])).sort((x, y) => String(y.datetime).localeCompare(String(x.datetime)));
};

// A colleague's private or shared callback on the lead's latest session. An automatic redial belongs to nobody.
window.cbHeld = (act) => {
  const last = act.find(e => e.type === 'session');
  if (!last || !/redial/.test(last.statustype) || last.statustype === 'auto-redial') return '';
  if (String(last.userid) === String(window.__cb.userId)) return '';
  return last.statustype + ' by ' + last.logname;
};

const cbOneLine = (s) => String(s || '').replace(/[\r\n\t|]+/g, ' ').replace(/\s+/g, ' ').trim();
// A slot comment this skill wrote earlier, at the start of a note, up to and including its "Kalender läst" part and
// what follows it: " ▸ " (the one-line formats) or a line break (a test on 2026-12-03 that Adversus did not show).
// Strip it before cbOneLine, which turns line breaks into spaces.
const cbSlotPart = /^🗓[\s\S]*?📋 Kalender läst [^▸\r\n]*(\r?\n|\s*▸\s*)?/;
const cbUtc = (s) => new Date(s).toISOString().replace(/\.\d+Z$/, 'Z');

window.cbQueue = async (lastDay) => {
  if (!window.__cb) return 'STOP: run cbSetup first';
  const d = new Date(); d.setDate(d.getDate() + 1);
  const day = lastDay || d.toLocaleDateString('sv-SE');
  const until = new Date(day + 'T23:59:59');
  const all = await cbRedials();
  if (!all) return 'STOP: could not read the callback queue';
  all.sort((a, b) => new Date(a.nextCall) - new Date(b.nextCall));
  // " | " between fields, not tabs: get_page_text turns tabs into spaces.
  const rows = ['id | name | due | campaign | town | maxAttempts | held | longest | talked | said | dueUtc'];
  let spoke = 0;
  for (const x of all) {
    const act = await cbActivity(x.id);
    if (!act) return 'STOP: activity ' + x.id;
    const sessions = act.filter(e => e.type === 'session');
    const longest = Math.max(0, ...sessions.flatMap(e => (e.cdr_data || []).map(c => +c.billsec || 0)));
    const talk = sessions.find(e => (e.cdr_data || []).some(c => +c.billsec >= CB_TALK));
    if (new Date(x.nextCall) > until && !talk) continue;
    if (talk) spoke++;
    const pin = act.find(e => e.type === 'note' && /📍/.test(e.notecontent || ''));
    const town = pin ? (pin.notecontent.match(/📍\s*([^▸]*)/) || ['', ''])[1].replace(/\s+nära\s.*$/i, '').trim() : '';
    // What was said: the latest note written after the conversation that is not a list note (📍, RING:, Ringlista)
    // and not only a slot comment (🗓). Notes before the call are the list's contact details. A note typed during the
    // call can be saved a little before the call record, so 15 minutes before it still count.
    // Counted from the first conversation: a later call may only have been "call me next week".
    const when = (s) => new Date(String(s).replace(' ', 'T')).getTime();
    const first = [...sessions].reverse().find(e => (e.cdr_data || []).some(c => +c.billsec >= CB_TALK));
    const said = talk && act.find(e => {
      const t = cbOneLine(String(e.notecontent || '').replace(cbSlotPart, ''));
      return e.type === 'note' && when(e.datetime) >= when(first.datetime) - 15 * 60000 && t && !/📍|^(☎\s*)?RING\b|Ringlista|📋/.test(t);
    });
    rows.push([x.id, cbOneLine(x.leadName), new Date(x.nextCall).toLocaleString('sv-SE').slice(0, 16), cbOneLine(x.campaignName), town,
      x.maxContactAttemptsReached ? 1 : 0, cbHeld(act), longest,
      talk ? String(talk.datetime).slice(0, 10) + ' ' + cbOneLine(talk.logname) : '',
      said ? cbOneLine(String(said.notecontent).replace(cbSlotPart, '')).slice(0, 200) : '', cbUtc(x.nextCall)].join(' | '));
  }
  document.body.innerHTML = '<pre id="out"></pre>';
  document.getElementById('out').textContent = rows.join('\n') + '\nEND ' + (rows.length - 1);
  return (rows.length - 1) + ' of ' + all.length + ' callbacks (due by ' + day + ', or spoke with: ' + spoke + '), table in the page';
};

// Opens a session on the lead and closes it with the given changes. Fields outside the lead's campaign are
// refused by the server, so the data is filtered to those.
window.cbSave = async (id, changes) => {
  const H = window.__cb.H;
  const o = await fetch('/api/v2/dialer/sessions/createForLead', {method: 'POST', headers: H, body: JSON.stringify({lead: {id}})});
  const s = o.status === 200 ? await o.json() : null;
  if (!s || !s.lead) return 'STOP: open ' + id + ' ' + o.status;
  const cid = s.lead.campaignId;
  if (!window.__cb.camps[cid]) {
    const c = await (await fetch('/api/v2/dialer/campaigns/' + cid, {headers: H})).json();
    const cp = c.data || c;
    window.__cb.camps[cid] = cp.leadFields.concat(cp.resultFields).map(f => String(f.headingId));
  }
  const keep = window.__cb.camps[cid];
  const data = Object.fromEntries(Object.entries(s.lead.data || {}).filter(([k]) => keep.includes(String(k))));
  const lead = {...s.lead, data, note: '', status: 'Genopkald', blacklist: false, lastCalledBy: window.__cb.userId, vip: false,
    availabilityHour: s.lead.availabilityHour == null ? '0' : s.lead.availabilityHour, ...changes};
  const r = await fetch('/api/v2/dialer/sessions/' + s.id + '/close', {method: 'POST',
    headers: {...H, 'ADV-Update-Session-Expiration': 'true'}, body: JSON.stringify({...s, lead})});
  return r.status === 200 ? '' : 'STOP: save ' + id + ' ' + r.status + ' ' + (await r.text()).slice(0, 100);
};

window.cbComment = async (text) => {
  if (!window.__cb) return 'STOP: run cbSetup first';
  const queue = await cbRedials();
  if (!queue) return 'STOP: could not read the callback queue';
  const done = [], skipped = [];
  for (const line of String(text).split(/\r?\n/).filter(l => /^\d+ \| /.test(l))) {
    const [id, comment, time] = line.split(' | ').map(s => s.trim());
    if (time && !/^\d{4}-\d\d-\d\dT\d\d:\d\d:00Z$/.test(time)) return 'STOP: bad time on ' + id + ' after ' + done.length + ' done';
    const q = queue.find(x => String(x.id) === id);
    if (!q) { skipped.push(id + ' not in your queue'); continue; }
    const act = await cbActivity(id);
    if (!act) return 'STOP: activity ' + id + ' after ' + done.length + ' done';
    const held = cbHeld(act);
    if (held) { skipped.push(id + ' ' + held); continue; }
    const latest = act.find(e => e.type === 'note');
    const rest = latest ? cbOneLine(String(latest.notecontent || '').replace(cbSlotPart, '')) : '';
    // One line: Adversus shows no line breaks. The old note follows after " ▸ ", as in ADVERSUS-TEMPLATE.md.
    // The callback stays private and the booker's; its time moves only when the line gives a new one.
    const err = await cbSave(id, {note: comment + (rest ? ' ▸ ' + rest : ''), nextCall: {type: 'fixed', timestamp: time || cbUtc(q.nextCall)}, commonRedial: false});
    if (err) return err + ' after ' + done.length + ' done';
    done.push(id);
    await new Promise(res => setTimeout(res, 300));
  }
  window.__cbDone = done;
  return 'commented ' + done.length + (skipped.length ? ', skipped ' + skipped.length + ': ' + skipped.join('; ') : '');
};

// Commented means: the latest note starts with 🗓, and the lead is still in the booker's own queue, at the new time
// when the line gave one. Takes the same text as cbComment, or a list of ids.
window.cbCommentCheck = async (input) => {
  const queue = await cbRedials();
  if (!queue) return 'STOP: could not read the callback queue';
  const rows = Array.isArray(input) ? input.map(id => [String(id)]) : String(input).split(/\r?\n/).filter(l => /^\d+ \| /.test(l)).map(l => l.split(' | ').map(s => s.trim())).map(p => [p[0], p[2]]);
  const odd = [];
  for (const [id, time] of rows) {
    const act = await cbActivity(id);
    const note = act && act.find(e => e.type === 'note');
    const q = queue.find(x => String(x.id) === id);
    if (!note || !/^🗓/.test(note.notecontent || '') || !q) odd.push(id + (q ? ' no comment' : ' not in your queue'));
    else if (time && new Date(q.nextCall).getTime() !== new Date(time).getTime()) odd.push(id + ' callback ' + cbUtc(q.nextCall));
  }
  return (rows.length - odd.length) + ' of ' + rows.length + ' commented and still your callbacks' + (odd.length ? '; check: ' + odd.join('; ') : '');
};

window.cbShare = async (ids, timestamp) => {
  if (!window.__cb) return 'STOP: run cbSetup first';
  if (!/^\d{4}-\d\d-\d\dT\d\d:\d\d:00Z$/.test(timestamp)) return 'STOP: timestamp must look like 2026-12-07T08:00:00Z';
  const done = [], skipped = [];
  for (const id of ids) {
    const act = await cbActivity(id);
    if (!act) return 'STOP: activity ' + id + ' after ' + done.length + ' done';
    const held = cbHeld(act);
    if (held) { skipped.push(id + ' ' + held); continue; }
    const talk = act.some(e => e.type === 'session' && (e.cdr_data || []).some(c => +c.billsec >= CB_TALK));
    if (talk) { skipped.push(id + ' spoke with them, your own callback'); continue; }
    const err = await cbSave(id, {nextCall: {type: 'fixed', timestamp}, commonRedial: true});
    if (err) return err + ' after ' + done.length + ' done';
    done.push(id);
    await new Promise(res => setTimeout(res, 300));
  }
  window.__cbDone = done;
  return 'shared ' + done.length + (skipped.length ? ', skipped ' + skipped.length + ': ' + skipped.join('; ') : '');
};

// Shared means: latest session common-redial at that time, and gone from the booker's own queue.
window.cbCheck = async (ids, timestamp) => {
  const queue = await cbRedials();
  if (!queue) return 'STOP: could not read the callback queue';
  const odd = [];
  for (const id of ids) {
    const act = await cbActivity(id);
    const last = act && act.find(e => e.type === 'session');
    const ok = last && last.statustype === 'common-redial' && new Date(String(last.redialtime).replace(' ', 'T') + (/Z|\+/.test(last.redialtime) ? '' : 'Z')).getTime() === new Date(timestamp).getTime()
      && !queue.some(x => String(x.id) === String(id));
    if (!ok) odd.push(id + ' ' + (last ? last.statustype + ' ' + last.redialtime : 'no session'));
  }
  return (ids.length - odd.length) + ' of ' + ids.length + ' shared at ' + timestamp + (odd.length ? '; check: ' + odd.join('; ') : '');
};
