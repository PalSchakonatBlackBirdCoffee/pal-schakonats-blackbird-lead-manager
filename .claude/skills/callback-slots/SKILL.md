---
name: callback-slots
description: "Match a booker's Adversus callback queue to open times in the sales reps' calendars: which callbacks sit within 30 min drive of a booked meeting next to a free slot in the next 3 working days, at most 12 per slot; for callbacks set after a real conversation (call back in a month, after New Year), the next possible meetings from that date; offer to write the open times into each lead's note and to turn the rest into shared callbacks. Use this whenever the booker asks which callbacks to save, keep, prioritise or call first, wants callbacks matched to the calendar, open slots or free times, says anything like vilka callbacks ska jag spara, matcha mina återuppringningar mot kalendern, which of my callbacks fit an open slot, clean up my callback list, or pastes screenshots of the Adversus callback list together with the Outlook calendar. Read only until the booker says yes to a write."
---

# Callback slots

A booker's callback queue fills up with leads from many areas. A callback is worth keeping when a rep
already has a meeting close by with a free time next to it, because then the booker can offer a time
that suits the rep's route. This skill finds those, slot by slot, and offers to hand the rest over as
shared callbacks so they stop cluttering the booker's own queue.

Read only, until steps 6 and 7. Nothing is dialled and no lead page is opened.

## Fixed defaults

The booker settled these (2026-12-03). Use them without asking; only change them when the request
names other numbers.

- **Callbacks:** overdue plus those due by the end of tomorrow, and every callback the booker set after
  a real conversation (a call of 20 s or more, the same line as adversus-entry), whatever its date.
- **Spoke with them:** kept, never shared. Each gets the first open time at least one working day
  after the callback the customer asked for, within 14 days of it ("ring om en månad" lands a month
  out). A rep's free day counts only when no time next to a meeting fits (Pål, 2026-12-03). The callback
  then moves to 3 working days before that time, at the same time of day, never earlier than asked.
  It stays when that is not later than now ("already due, call now"), when it is already that close,
  or when there is no address or no open time in the 14 days.
- **Days:** the next 3 working days, from tomorrow.
- **Fit:** the booking map's rule. Within 30 min by car of the booked meeting before the slot and the
  one after it (one of them is enough when the slot has a meeting on one side only), or up to 1 h to
  the one with another free time in between. A meeting not on the map never counts. A free day: within
  2 h of the rep's base town. Times get the booking map's x1.10 traffic margin.
- **Slots:** 09:00, 10:30, 12:00, 13:30, 15:00, free by the booking map's own rule, no weekends or
  holidays, and next to a booked meeting. A rep's whole free day only as the fallback above.
- **Per slot:** at most 12. Each lead is listed once, under the slot it is nearest. Leads that fit but
  find every fitting slot full are reserves.
- **The rest:** offered as shared callbacks at 09:00 Swedish time, 3 working days ahead.

## Steps

Work in a new Chrome tab of your own. If Chrome is not connected, Adversus shows a login page, or a
script answers `STOP`, stop and say so. Never deliver a list that looks checked but was not. Working
files go in the session scratchpad, in a folder `callback-slots`.

1. **Booker.** The queue is the booker's own: ask who runs it the first time it matters, unless memory
   already says (Pål Schakonat for Pål). Do not assume a name.
2. **Adversus tab.** Open `https://app.adversus.io/adversus-api/v2/users` in a new tab and load the
   script by upload, so nothing long is pasted:
   ```js
   document.body.innerHTML = '<input type="file" id="cbIn" aria-label="callback slots input">';
   document.getElementById('cbIn').onchange = async e => { window.__in = await e.target.files[0].text(); };
   ```
   `find` "callback slots input", `file_upload` `scripts/queue.js`, then
   `(0,eval)(window.__in); await cbSetup('<booker name>')`.
3. **Queue.** `await cbQueue()`, then `get_page_text` and write the table, from the `id` header line
   to the `END` line, exactly as read, to `queue.txt` in the working folder. Do not retype or tidy it.
4. **Match.** From the project root:
   `powershell -NoProfile -ExecutionPolicy Bypass -File .claude/skills/callback-slots/scripts/match.ps1 -Queue <queue.txt> -OutDir <working folder>`
   It finds each company's address and org.nr in the local call lists (`ringlistor/`), falls back to
   the town in the Adversus note, reads the open slots and asks for the drive times. About a minute.
   If it prints `ROUTING FAILED`, say which leads are not rated; do not call them a non-fit.
5. **Report** in chat, from `matches.md`. First the callbacks after a conversation: the ones that move
   (callback now, new callback, the open time, the booker's note verbatim or `not captured`), then the
   ones that stay, grouped by why. Then the others: one
   table per slot with the booked meetings around it, the reserves, the callbacks with no slot, and
   those with no address. Say when Outlook was read (the first line): a meeting booked since then is
   not in it, so a slot may already be gone. Flag `(max attempts)` and `(held: ...)` rows. Keep the
   Org.nr column.
6. **Comments and new callback times.** Offer to put the open times in front of each lead's note in
   Adversus and move the callbacks that move, from `comments.txt` (a line ending in a UTC time moves
   that callback; the others keep their time). Show the moves and two or three comments in chat first
   and wait for a yes. The callback stays private and the booker's. Upload `comments.txt` through the
   same file input (it lands in `window.__in`), test one moving line with
   `await cbComment(<that line>)` and `await cbCommentCheck(<that line>)`, then run the whole file
   with `await cbComment(window.__in)` and `await cbCommentCheck(window.__in)`. A later run replaces
   the old open times instead of stacking them. To refresh only the comments and leave every callback
   time as it is, run step 4 with `-KeepTimes`.

   The comment is one line, since Adversus shows no line breaks: a number before each open time, in
   time order, no booked meetings named (Pål, 2026-12-03), then the old note after ` ▸ `, unchanged:
   ```
   🗓 LEDIGT 1️⃣ mån 7/12 09:00 Christian L. 10 min 2️⃣ mån 14/12 13:30 Pontus G. 44/21 min 3️⃣ fre 11/12 09:00 Christian L. ledig dag 44 min från Falkenberg ▸ 📋 Kalender läst tor 3/12 10:33 ▸ 📍 HALMSTAD ▸ ...
   ```
   The minutes are the drive to the booked meeting; two numbers are the meeting before and after.
7. **The rest.** Offer to make the callbacks in `rest.tsv` shared callbacks at 09:00 on the third
   working day (UTC: `08:00:00Z` in winter, `07:00:00Z` in summer). Show how many and the time, and
   wait for a clear yes. Then test on one lead, `await cbShare([<first id>], '<time>')` and
   `await cbCheck([<first id>], '<time>')`, and run the others only if that read back is right. Report
   the `cbCheck` line for all of them. Close the tab.

## Why the rules are as they are

- **A colleague's callback is never moved.** `cbShare` skips a lead whose latest session is a
  colleague's private or shared callback, overdue or not, and names it. Pål often places leads in a
  colleague's queue himself (memory: Check callback owner first).
- **Re-run after a change in the calendar.** If the booker says a slot is now booked ("John's Friday is
  full"), the leads matched to it have no slot any more. Run step 4 again on a fresh Outlook read, or
  move those leads with the rest in step 7 when the booker asks for that.
- **A callback after a conversation is the booker's promise.** Someone said "ring i januari", so the
  lead stays in the booker's own queue at the time they set. `cbShare` skips it even if asked.
- **The Outlook read is the booking map's.** `reach-map/my-calendar-map.html` holds the reps' meetings,
  refreshed by the scheduled tasks at about 09:00, 10:30, 12:05 and 14:20 on weekdays. To read Outlook
  again by hand, follow `reach-map/REFRESH.md`, only when the booker asks.
- **The rules are the booking map's** (https://blackbird-booking-map.pages.dev/, same code as
  `reach-map/my-calendar-map.html`): times, gaps, the 30 min and 1 h limits, base towns (`REP_BASE`,
  read from the file) and holidays. Change a rule in the map first, then in `match.ps1`.
- **Never earlier than the customer asked.** A new callback is only ever later than the old one.

## Files

- `scripts/queue.js` the Adversus reads, the comment and shared callback writes and their read backs, in the tab.
- `scripts/match.ps1` addresses, open slots, drive times and the tables. Local, read only. Keep it ASCII.
