---
name: weekly-report
description: "Build Pål's weekly lead report: every lead entered into Adversus from the call lists in one Mon-Fri week, new against old, dialled, booked, by day, region, booker and company type, saved as reports/<week> Lead analysis.html. Use when the user asks for the weekly report, veckorapport, lead analysis, week report, how last week's leads went, or when the Monday scheduled task runs. Read only in Adversus."
---

# Weekly lead report

One HTML report per week, built the same way every time, so weeks can be compared. It covers the
leads entered from the lists (`ringlistor/`) in one week, Monday to Sunday. It is run on Monday for the
week before, by the scheduled task `weekly-lead-report`, or by hand when asked.

Read only. Nothing is written to Adversus, no lead page is opened, no call is placed.

## What counts

- **Entered**: the lead's timeline has a private callback without a call and, within 3 minutes, a note
  from the reporter's login (Pål Schakonat, user 331590). That is what `adversus-entry` leaves behind.
  Counted once, on the first such day in the week.
- **New**: the lead was created in the same week. **Old**: it was already in Adversus.
- **Dialled**: any call record after entry, answered or not.
- **Booked**: status Succes and a booking in the timeline after entry. A booking with another status, or
  Succes without a booking, is not counted and is listed under "Read with care".
- **Booker**: the user of the latest session, so a moved lead follows the move.
- **Region**: Swedish län from the postcode (`references/postcodes-se.tsv`, from GeoNames), then the
  town, then the most common region of the list. Danish leads show as Denmark.
- **Type**: the list's `Typ` column, grouped by `references/type-groups.md`.

## Steps

Work in a new Chrome tab of your own. If Chrome is not connected, or Adversus shows a login page, or a
script answers `STOP`, stop, write `reports/<week> NOT RUN.txt` with the reason, and say so. Never
enter credentials. Never deliver a report that looks checked but was not.

1. **Week.** Default is the Monday of last week (on a Monday, 7 days back). Week label `YYYY-Www`, ISO.
2. **Lists.** From the project root:
   `powershell -NoProfile -ExecutionPolicy Bypass -File .claude/skills/weekly-report/scripts/extract.ps1 -Monday <yyyy-mm-dd>`
   It writes `reports/data/<week> rows.tsv`, `lists.tsv` and `keys.txt`. Note the "type Other" line.
3. **Adversus tab.** Open `https://app.adversus.io/adversus-api/v2/users` in a new tab. Make a file
   input and load the script by upload, so nothing long is pasted:
   ```js
   document.body.innerHTML = '<input type="file" id="bbIn" aria-label="weekly report input">';
   document.getElementById('bbIn').onchange = async e => { window.__in = await e.target.files[0].text(); };
   ```
   `find` "weekly report input", `file_upload` `scripts/collect.js` to it, then run
   `(0,eval)(window.__in); bbSetup()`.
4. **Collect.** `find` the input again (bbSetup makes a new one), `file_upload`
   `reports/data/<week> keys.txt`, then `bbWeek()` and `await bbWait()` until it says `done`.
   About 3,000 companies take 3 to 5 minutes.
5. **Save.** `get_page_text`, then write everything from `WEEK` to the `T` line, exactly as read, to
   `reports/data/<week> adversus.txt`. Do not retype or tidy it. `build.ps1` refuses a file without
   the `T` line.
6. **Earlier weeks.** For each week from 2026-W44 up to the week before, at most four, run
   `extract.ps1` for that Monday, upload its `keys.txt` and run `bbWeek({totals: true})`. Write one line
   per week to `reports/data/<week> previous.txt`: `<that week label> <the T line>`, for example
   `2026-W44 T leads 607 new 333 ...`. These show how earlier weeks stand now.
7. **Numbers.** `powershell -NoProfile -ExecutionPolicy Bypass -File .claude/skills/weekly-report/scripts/build.ps1 -Monday <yyyy-mm-dd> -Summary`
8. **Notes.** From the summary only, write `reports/data/<week> notes.md`:
   ```
   ## Headline
   One sentence with the week's main numbers, as in "608 leads went into Adversus this week and 27 are booked."
   ## Stands out
   - 4 or 5 bullets. Who has undialled leads, which lists, regions and types booked, new against old,
     lists with no dials, the change from earlier weeks.
   ## Types headline
   One sentence on which type booked best and which was biggest.
   ## Read with care
   - Only what the summary's "checks" show that the report does not already explain.
   ```
   Every number must come from the summary. Plain English, no em dashes.
9. **Build.** Run `build.ps1 -Monday <yyyy-mm-dd>` without `-Summary`. It writes
   `reports/<week> Lead analysis.html`. Close the tab you opened.
10. **Report** in one or two lines: the file, the headline, and anything under "Read with care" that
   needs Pål (for example a type to add to `type-groups.md`).

## Files

- `scripts/extract.ps1` lists to rows and keys. Local.
- `scripts/collect.js` the Adversus reads, in the tab. The result format is at the bottom of the file.
- `scripts/build.ps1` summary and HTML. Local. `scripts/template.css` is the look, from the week 44 report.
- `references/type-groups.md` company type groups. Change groups there.
- `references/postcodes-se.tsv` postcode to län.
- Output: `reports/<week> Lead analysis.html`, working files in `reports/data/`. Both stay local.

## Limits

- Adversus has no "created by" field, so a lead entered without one of these lists is not counted.
- Danish lists saved as `.xlsx` are not read.
- Rows without org.nr and without a lead id in the list cannot be looked up (the extract prints how many).
- Meeting dates are not checked.
