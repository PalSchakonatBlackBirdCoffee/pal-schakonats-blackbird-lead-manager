# weekly-report, last step: turn the list rows and the Adversus result into the report. Local only.
#   powershell -NoProfile -File build.ps1 -Monday 2026-11-02 -Summary   numbers as text, to write notes.md from
#   powershell -NoProfile -File build.ps1 -Monday 2026-11-02            writes reports/<week> Lead analysis.html
# Reads from reports/data:
#   <week> rows.tsv, <week> lists.tsv   from extract.ps1
#   <week> adversus.txt                 the result block from collect.js, saved as it was read
#   <week> previous.txt                 optional, one line per earlier week: "<week> T leads .. new .. ..."
#   <week> notes.md                     optional, written by Claude: "## Headline", "## Stands out",
#                                       "## Read with care", "## Types headline", each followed by its text or bullets
# Kept ASCII only: Windows PowerShell 5.1 misreads UTF-8 scripts without a BOM.
param(
  [Parameter(Mandatory = $true)][string]$Monday,
  [switch]$Summary
)
$ErrorActionPreference = 'Stop'
$skill = Split-Path $PSScriptRoot -Parent
$root = Split-Path (Split-Path (Split-Path $skill -Parent) -Parent) -Parent
$utf8 = New-Object Text.UTF8Encoding($false)
$inv = [Globalization.CultureInfo]::InvariantCulture

$mon = [datetime]::ParseExact($Monday, 'yyyy-MM-dd', $null)
$wk = $inv.Calendar.GetWeekOfYear($mon, 'FirstFourDayWeek', 'Monday')
$label = '{0}-W{1:00}' -f $mon.AddDays(3).Year, $wk
$data = Join-Path $root 'reports\data'
$f = { param($n) Join-Path $data "$label $n" }

$rows = Import-Csv -Delimiter "`t" -Encoding UTF8 (& $f 'rows.tsv')
$lists = Import-Csv -Delimiter "`t" -Encoding UTF8 (& $f 'lists.tsv')
$adv = [IO.File]::ReadAllLines((& $f 'adversus.txt'), $utf8) | Where-Object { $_ -match '^[A-Z] |^WEEK ' }
$head = $adv | Where-Object { $_ -like 'WEEK *' } | Select-Object -First 1
if (-not $head -or $head -notmatch "^WEEK $Monday ") { throw "adversus.txt is not for the week of $Monday" }
if (-not ($adv | Where-Object { $_ -like 'T *' })) { throw 'adversus.txt has no T line, the result block is cut off' }
$readAt = if ($head -match 'read (\S+ \S+)') { $Matches[1] } else { '' }

$byI = @{}; foreach ($r in $rows) { $k = [int]$r.i; if (-not $byI.ContainsKey($k)) { $byI[$k] = @() }; $byI[$k] += $r }
$owners = @{}; $users = @{}
foreach ($l in $adv) {
  $p = $l.Split(' ')
  if ($p[0] -eq 'O') { $owners[$p[1]] = @{ id = $p[2]; name = ($p[3..($p.Count - 1)] -join ' ') } }
  if ($p[0] -eq 'U') { $users[$p[1]] = ($p[2..($p.Count - 1)] -join ' ') }
}
# Short booker names: first name, plus the last name's initial when two share a first name
$first = @{}; foreach ($o in $owners.Values) { $fn = ($o.name -split ' ')[0]; $first[$fn] = 1 + [int]$first[$fn] }
foreach ($o in $owners.Values) {
  $parts = $o.name -split ' '; $o.short = $parts[0]
  if ($first[$parts[0]] -gt 1 -and $parts.Count -gt 1) { $o.short = $parts[0] + ' ' + $parts[-1].Substring(0, 1) + '.' }
}

$days = @(); $dayNames = @('Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun')
$leads = @()
foreach ($l in $adv | Where-Object { $_ -like 'L *' }) {
  $p = $l.Split(' ')
  $i = [int]$p[1]; $day = [int]$p[2]; $fl = $p[3]
  $date = $mon.AddDays($day)
  $cands = @($byI[$i])
  $pick = $cands | Where-Object { $_.listdate -le $date.ToString('yyyy-MM-dd') } | Sort-Object listdate -Descending | Select-Object -First 1
  if (-not $pick) { $pick = $cands[0] }
  $leads += [pscustomobject]@{
    i = $i; day = $day; isNew = $fl.StartsWith('n'); dialled = $fl.Contains('d'); booked = $fl.Contains('b')
    earlier = $fl.Contains('e'); twice = $fl.Contains('t'); owner = $owners[$p[4]].short
    name = $pick.name; list = $pick.list; listdate = $pick.listdate; typ = $pick.typ; group = $pick.group
    region = $(if ($pick.region) { $pick.region } else { 'not captured' }); byList = ($pick.byList -eq '1')
    staff = $pick.staff; country = $pick.country; lead = ''
  }
}
foreach ($l in $adv | Where-Object { $_ -like 'B *' }) {
  $p = $l.Split(' ')
  $x = $leads | Where-Object { $_.i -eq [int]$p[1] -and $_.booked -and -not $_.lead } | Select-Object -First 1
  if ($x) { $x.lead = $p[2] }
}

function Pct($a, $b) { if ($b -eq 0) { return 0 } [math]::Round(100.0 * $a / $b) }
function W($a, $b) { if ($b -eq 0) { return '0' } (100.0 * $a / $b).ToString('0.##', $inv) }
function E($s) { [Net.WebUtility]::HtmlEncode([string]$s) }
function Stats($set) {
  $s = @($set)
  [pscustomobject]@{
    n = $s.Count; new = @($s | Where-Object isNew).Count; old = @($s | Where-Object { -not $_.isNew }).Count
    dialled = @($s | Where-Object dialled).Count
    dNew = @($s | Where-Object { $_.isNew -and $_.dialled }).Count; dOld = @($s | Where-Object { -not $_.isNew -and $_.dialled }).Count
    bNew = @($s | Where-Object { $_.isNew -and $_.booked }).Count; bOld = @($s | Where-Object { -not $_.isNew -and $_.booked }).Count
  }
}
$all = Stats $leads
$booked = $all.bNew + $all.bOld
# The saved block must add up to its own T line, which catches a line lost or changed in the copy
$tl = ($adv | Where-Object { $_ -like 'T *' } | Select-Object -First 1)
$mine = "T leads $($all.n) new $($all.new) old $($all.old) dialledNew $($all.dNew) dialledOld $($all.dOld) bookedNew $($all.bNew) bookedOld $($all.bOld)"
if ($tl.Trim() -ne $mine) { throw "adversus.txt does not add up. File says: $tl  Lines give: $mine" }
$bCount = @($adv | Where-Object { $_ -like 'B *' }).Count
if ($bCount -ne $booked) { throw "adversus.txt has $bCount B lines for $booked booked leads" }
$missing = @($leads | Where-Object { -not $_.name }).Count
if ($missing) { throw "$missing L lines point at no row in rows.tsv: wrong week or old rows.tsv" }
$undialled = @($leads | Where-Object { -not $_.dialled })
$usedLists = $leads | Group-Object list, listdate
$xs = $adv | Where-Object { $_ -like 'X *' }

# Previous weeks, as they stand now
$prev = @()
if (Test-Path (& $f 'previous.txt')) {
  foreach ($l in [IO.File]::ReadAllLines((& $f 'previous.txt'), $utf8)) {
    if ($l -match '^(\S+) T leads (\d+) new (\d+) old (\d+) dialledNew (\d+) dialledOld (\d+) bookedNew (\d+) bookedOld (\d+)') {
      $prev += [pscustomobject]@{ week = $Matches[1]; n = [int]$Matches[2]; new = [int]$Matches[3]; old = [int]$Matches[4]
        dNew = [int]$Matches[5]; dOld = [int]$Matches[6]; bNew = [int]$Matches[7]; bOld = [int]$Matches[8] }
    }
  }
}

# Entry notes in the lists against what the timelines show
$noteDiff = @()
foreach ($li in $lists) {
  $found = @($leads | Where-Object { $_.list -eq $li.list -and $_.listdate -eq $li.date }).Count
  $sum = 0; $known = $false
  foreach ($n in ($li.notes -split ' ' | Where-Object { $_ })) {
    $d, $c = $n.Split(':')
    if ($d -ge $Monday -and $d -lt $mon.AddDays(7).ToString('yyyy-MM-dd') -and $c -ne '?') { $sum += [int]$c; $known = $true }
  }
  if ($known -and $sum -ne $found) { $noteDiff += "$($li.list) ($($li.date)): note says $sum, timelines show $found" }
}

$groupOrder = @{}; $k = 0
foreach ($l in [IO.File]::ReadAllLines((Join-Path $skill 'references\type-groups.md'), $utf8)) {
  if ($l -match '^\| ([^|]+?) \| ([^|]*?) \|' -and $l -notmatch '^\| Group' -and $l -notmatch '^\|---') { $groupOrder[$Matches[1]] = $Matches[2] }
}

if ($Summary) {
  "$label  read $readAt"
  "total $($all.n): new $($all.new) old $($all.old), dialled $($all.dialled), booked $booked (new $($all.bNew) of $($all.new), old $($all.bOld) of $($all.old)); dialled new $($all.dNew) old $($all.dOld)"
  "not dialled $($undialled.Count): " + (($undialled | Group-Object owner | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) $($_.Count)" }) -join ', ')
  ''
  'by day'; $leads | Group-Object day | Sort-Object { [int]$_.Name } | ForEach-Object { $s = Stats $_.Group; "  $($dayNames[[int]$_.Name]) $($mon.AddDays([int]$_.Name).ToString('d MMM', $inv)): $($s.n) leads, dialled $($s.dialled), new $($s.bNew)/$($s.new), old $($s.bOld)/$($s.old)" }
  'by region'; $leads | Group-Object region | ForEach-Object { $s = Stats $_.Group; [pscustomobject]@{ k = $_.Name; s = $s; b = $s.bNew + $s.bOld } } | Sort-Object @{e = 'b'; d = $true }, @{e = { $_.s.n }; d = $true } | ForEach-Object { "  $($_.k): $($_.s.n) leads, dialled $($_.s.dialled), new $($_.s.bNew)/$($_.s.new), old $($_.s.bOld)/$($_.s.old)" }
  'by booker'; $leads | Group-Object owner | Sort-Object Count -Descending | ForEach-Object { $s = Stats $_.Group; "  $($_.Name): $($s.n) leads, dialled $($s.dialled), new $($s.bNew)/$($s.new), old $($s.bOld)/$($s.old)" }
  'by type'; $leads | Group-Object group | Sort-Object Count -Descending | ForEach-Object { $s = Stats $_.Group; "  $($_.Name): $($s.n) leads, new $($s.bNew)/$($s.new), old $($s.bOld)/$($s.old)" }
  'by list'; $usedLists | Sort-Object Count -Descending | ForEach-Object { $s = Stats $_.Group; "  $($_.Name): $($s.n) leads, dialled $($s.dialled), booked $($s.bNew + $s.bOld)" }
  'lists with no dials'; ($usedLists | Where-Object { -not ($_.Group | Where-Object dialled) } | ForEach-Object { "  $($_.Name) ($($_.Count))" })
  'previous weeks'; $prev | ForEach-Object { "  $($_.week): $($_.n) leads, booked new $($_.bNew)/$($_.new), old $($_.bOld)/$($_.old)" }
  'checks (entry notes are parsed loosely: open the list before calling a difference real)'
  $noteDiff | ForEach-Object { "  $_" }; $xs | ForEach-Object { "  $_" }
  "  entered twice this week $(@($leads | Where-Object twice).Count), also entered an earlier week $(@($leads | Where-Object earlier).Count), region by list $(@($leads | Where-Object byList).Count)"
  "  type Other: " + (($leads | Where-Object { $_.group -eq 'Other' } | ForEach-Object { $_.typ } | Sort-Object -Unique) -join '; ')
  return
}

# Notes written by Claude
$notes = @{}
if (Test-Path (& $f 'notes.md')) {
  $cur = $null
  foreach ($l in [IO.File]::ReadAllLines((& $f 'notes.md'), $utf8)) {
    if ($l -match '^## (.+)$') { $cur = $Matches[1].Trim(); $notes[$cur] = @(); continue }
    if ($cur -and $l.Trim()) { $notes[$cur] += $l.Trim() }
  }
}
function Note($name, $fallback) { if ($notes[$name]) { ($notes[$name] | ForEach-Object { $_ -replace '^- ', '' }) } else { $fallback } }
function Li($items) { ($items | ForEach-Object { "<li>$(E $_)</li>" }) -join "`n" }

function Bar($s) {
  $n = $s.n; $nb = $s.new - $s.bNew; $ob = $s.old - $s.bOld
  $parts = @(@('bn', $s.bNew), @('n', $nb), @('bo', $s.bOld), @('o', $ob)) | Where-Object { $_[1] -gt 0 }
  '<div class="bar">' + (($parts | ForEach-Object { "<span class=""$($_[0])"" style=""width:$(W $_[1] $n)%""></span>" }) -join '') + '</div>'
}
function Val($s) {
  $b = $s.bNew + $s.bOld
  $t = { param($x, $y) if ($x) { "<strong>$x of $y</strong>" } else { "$x of $y" } }
  "<div class=""val"">booked $(& $t $b $s.n) &middot; new $(& $t $s.bNew $s.new) &middot; old $(& $t $s.bOld $s.old)</div>"
}
function Row($lab, $small, $s) { "<div class=""row""><div class=""lab"">$(E $lab) <small>$(E $small)</small></div>$(Bar $s)$(Val $s)</div>" }

$friday = $mon.AddDays(4)
$range = "$($mon.Day) to $($friday.ToString('d MMM yyyy', $inv))"
if ($mon.Month -ne $friday.Month) { $range = "$($mon.ToString('d MMM', $inv)) to $($friday.ToString('d MMM yyyy', $inv))" }
$headline = Note 'Headline' "$($all.n) leads went into Adversus in week $wk and $booked are booked."
$countries = $leads | Group-Object { if ($_.country -eq 'DK') { 'Denmark' } else { 'Sweden' } } | ForEach-Object { "$($_.Name) $($_.Count)" }
$nBookers = @($leads | Group-Object owner).Count

$b = New-Object Text.StringBuilder
$add = { param($s) [void]$b.AppendLine($s) }
& $add '<section class="sheet"><div>'
& $add "<div class=""eyebrow"">Lead analysis &middot; Leads entered in Adversus &middot; Week $wk, $range</div>"
& $add "<h1>$(E ($headline -join ' '))</h1>"
& $add "<div class=""by"">Prepared for P&aring;l Schakonat &middot; read from Adversus $(E $readAt)</div></div>"
& $add "<p><strong>About the data.</strong> The leads come from $($usedLists.Count) call lists. A lead is counted once, on the day it was first entered this week, so a list dated before Monday still counts if its leads went in this week. <strong>New leads</strong> were created this week. <strong>Old leads</strong> were already in Adversus and were put on callback this week. $($all.dialled) of the $($all.n) have had a dial since they were entered. A lead counts as booked when its Adversus status is Succes and its timeline has a booking.</p>"
& $add '<div class="tiles">'
& $add "<div class=""tile""><b>$($all.n)</b><span>leads entered: <strong>$($all.new) new</strong> and <strong>$($all.old) old</strong>. $(E ($countries -join ', ')). $nBookers bookers</span></div>"
& $add "<div class=""tile n""><b>$(Pct $all.bNew $all.new)%</b><span>booked on <strong>new leads</strong>, $($all.bNew) of $($all.new). Of those dialled, $($all.bNew) of $($all.dNew) ($(Pct $all.bNew $all.dNew)%)</span></div>"
& $add "<div class=""tile o""><b>$(Pct $all.bOld $all.old)%</b><span>booked on <strong>old leads</strong>, $($all.bOld) of $($all.old). Of those dialled, $($all.bOld) of $($all.dOld) ($(Pct $all.bOld $all.dOld)%)</span></div>"
& $add "<div class=""tile""><b>$(Pct $booked $all.dialled)%</b><div class=""bar"" style=""height:8px;margin:7px 0 6px""><span class=""bn"" style=""width:$(W $all.bNew $booked)%""></span><span class=""bo"" style=""width:$(W $all.bOld $booked)%""></span></div><span>booked of the leads dialled, <strong>$booked of $($all.dialled)</strong>: <strong>$($all.bNew) new</strong> and <strong>$($all.bOld) old</strong></span></div>"
& $add '</div>'
$legend = '<div class="legend"><span><i class="sw-bn"></i>New, booked</span><span><i class="sw-n"></i>New, not booked</span><span><i class="sw-bo"></i>Old, booked</span><span><i class="sw-o"></i>Old, not booked</span></div>'
& $add $legend

& $add '<div class="chart"><div class="sub">By the day the lead was entered <span>bar length = share of that day</span></div>'
foreach ($g in $leads | Group-Object day | Sort-Object { [int]$_.Name }) {
  $s = Stats $g.Group; $d = [int]$g.Name
  & $add (Row "$($dayNames[$d]) $($mon.AddDays($d).ToString('d MMM', $inv))" "$($s.n) leads, $($s.dialled) dialled" $s)
}
& $add '</div>'

& $add "<div class=""chart""><div class=""sub"">By region <span>$($all.n) leads, bar length = share of the region, most bookings first</span></div>"
$regions = $leads | Group-Object region | ForEach-Object { $s = Stats $_.Group; [pscustomobject]@{ k = $_.Name; s = $s; b = $s.bNew + $s.bOld } } |
  Sort-Object @{e = 'b'; d = $true }, @{e = { $_.s.n }; d = $true }
foreach ($r in $regions) { & $add (Row $r.k "$($r.s.dialled) dialled" $r.s) }
& $add '</div>'

$chk = @(); foreach ($g in $usedLists) {
  $li = $lists | Where-Object { $_.list -eq $g.Group[0].list -and $_.date -eq $g.Group[0].listdate } | Select-Object -First 1
  if ($li -and $li.checked) { $c = $li.checked.Split(','); $tot = [int]$c[0] + [int]$c[1] + [int]$c[2]; if ($tot) { $chk += [pscustomobject]@{ list = $li.list; date = $li.date; miss = [int]$c[0]; tot = $tot } } }
}
if ($chk.Count) {
  $dup = $chk | Group-Object list | Where-Object Count -gt 1 | ForEach-Object Name
  & $add "<div class=""chart""><div class=""sub"">Not in Adversus when the list was built <span>share of the companies each list checked. The other $($usedLists.Count - $chk.Count) lists do not give the numbers: not captured</span></div>"
  foreach ($c in $chk | Sort-Object { $_.miss / $_.tot } -Descending) {
    $small = if ($dup -contains $c.list) { ([datetime]$c.date).ToString('d MMM', $inv) } else { '' }
    & $add "<div class=""row""><div class=""lab"">$(E $c.list) <small>$small</small></div><div class=""bar track""><span style=""width:$(W $c.miss $c.tot)%""></span></div><div class=""val""><strong>$(Pct $c.miss $c.tot)%</strong> $($c.miss) of $($c.tot) missing</div></div>"
  }
  & $add '</div>'
}

if ($prev.Count) {
  & $add '<div><h2>Earlier weeks, as they stand now</h2><div class="tbl"><table><tr><th>Week</th><th class="n">Leads</th><th class="n">New</th><th class="n">Booked new</th><th class="n">Old</th><th class="n">Booked old</th><th class="n">Booked of dialled</th></tr>'
  foreach ($p in $prev) { $bb = $p.bNew + $p.bOld; $dd = $p.dNew + $p.dOld
    & $add "<tr><td>$(E $p.week)</td><td class=""n"">$($p.n)</td><td class=""n"">$($p.new)</td><td class=""n""><strong>$($p.bNew)</strong></td><td class=""n"">$($p.old)</td><td class=""n""><strong>$($p.bOld)</strong></td><td class=""n"">$bb of $dd ($(Pct $bb $dd)%)</td></tr>" }
  & $add "<tr><td><strong>$label</strong></td><td class=""n"">$($all.n)</td><td class=""n"">$($all.new)</td><td class=""n""><strong>$($all.bNew)</strong></td><td class=""n"">$($all.old)</td><td class=""n""><strong>$($all.bOld)</strong></td><td class=""n"">$booked of $($all.dialled) ($(Pct $booked $all.dialled)%)</td></tr>"
  & $add '</table></div></div>'
}

& $add '<div class="cols"><div><h2>By booker</h2><div class="tbl"><table><tr><th>Booker</th><th class="n">Leads</th><th class="n">Dialled</th><th class="n">New</th><th class="n">Booked new</th><th class="n">Old</th><th class="n">Booked old</th></tr>'
$num = { param($x) if ($x) { "<strong>$x</strong>" } else { "$x" } }
foreach ($g in $leads | Group-Object owner | Sort-Object Count -Descending) { $s = Stats $g.Group
  & $add "<tr><td>$(E $g.Name)</td><td class=""n"">$($s.n)</td><td class=""n"">$($s.dialled)</td><td class=""n"">$($s.new)</td><td class=""n"">$(& $num $s.bNew)</td><td class=""n"">$($s.old)</td><td class=""n"">$(& $num $s.bOld)</td></tr>" }
& $add '</table></div></div>'
$autoStand = @("$($undialled.Count) leads have no dial yet: " + (($undialled | Group-Object owner | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) $($_.Count)" }) -join ', ') + '.')
& $add "<div><h2>What stands out</h2><ul>$(Li (Note 'Stands out' $autoStand))</ul></div></div>"
& $add "<div class=""foot""><span>Sources: $($usedLists.Count) call lists, Adversus lead search and lead timelines, read $(E $readAt).</span><span>1 / 2</span></div></section>"

# Sheet 2
$types = $leads | Group-Object group | Sort-Object Count -Descending
$topType = $types | ForEach-Object { $s = Stats $_.Group; [pscustomobject]@{ k = $_.Name; s = $s; b = $s.bNew + $s.bOld } } | Sort-Object @{e = 'b'; d = $true }, @{e = { $_.s.n }; d = $false } | Select-Object -First 1
& $add '<section class="sheet"><div><div class="eyebrow">Company types</div>'
& $add "<h1>$(E ((Note 'Types headline' "$($topType.k) booked best, $($topType.b) of $($topType.s.n).") -join ' '))</h1></div>"
& $add $legend
& $add '<div class="tbl"><table><tr><th>Type</th><th class="n">Leads</th><th class="n">New</th><th class="n">Old</th><th class="n">Booked new</th><th class="n">Booked old</th><th style="min-width:160px">New and old</th></tr>'
foreach ($g in $types) { $s = Stats $g.Group; $desc = $groupOrder[$g.Name]
  & $add "<tr><td>$(E $g.Name) <span class=""by"">$(E $desc)</span></td><td class=""n"">$($s.n)</td><td class=""n"">$($s.new)</td><td class=""n"">$($s.old)</td><td class=""n"">$(& $num $s.bNew)</td><td class=""n"">$(& $num $s.bOld)</td><td>$(Bar $s)</td></tr>" }
& $add "<tr><td><strong>All types</strong></td><td class=""n""><strong>$($all.n)</strong></td><td class=""n""><strong>$($all.new)</strong></td><td class=""n""><strong>$($all.old)</strong></td><td class=""n""><strong>$($all.bNew)</strong></td><td class=""n""><strong>$($all.bOld)</strong></td><td>$(Bar $all)</td></tr></table></div>"

& $add "<div><h2>The $booked bookings</h2><div class=""tbl""><table><tr><th>Company</th><th>Lead</th><th>Type</th><th class=""n"">Staff</th><th>List</th><th>Booker</th><th>Entered</th><th>Lead id</th></tr>"
foreach ($x in $leads | Where-Object booked | Sort-Object @{e = { -not $_.isNew } }, day, name) {
  $pill = if ($x.isNew) { '<span class="pill pn">new</span>' } else { '<span class="pill po">old</span>' }
  & $add "<tr><td>$(E $x.name)</td><td>$pill</td><td>$(E $x.typ)</td><td class=""n"">$(E $x.staff)</td><td>$(E $x.list)</td><td>$(E $x.owner)</td><td>$($mon.AddDays($x.day).ToString('d MMM', $inv))</td><td class=""id"">$(E $x.lead)</td></tr>"
}
& $add '</table></div></div>'

$companies = ([IO.File]::ReadAllLines((& $f 'keys.txt'), $utf8)).Count - 1
$how = @(
  "Took $companies companies from table 1 of every list dated $($mon.AddDays(-10).ToString('d MMM', $inv)) to $($mon.AddDays(6).ToString('d MMM', $inv)).",
  'Looked each one up in Adversus by org.nr or CVR without the dash, or by the lead id in the list when it had no org.nr, and read the call timeline of every hit.',
  "A lead counts as entered when its timeline shows a private callback without a call and a note from your login within 3 minutes, during the week. That found $($all.n) leads.",
  'Compared the result with the entry notes in each list. Differences are under "Read with care".',
  'The region is the Swedish lan of the lead''s postcode (GeoNames table). Leads without a postcode are placed by town, then by the most common region of their list. Danish leads show as Denmark.',
  'The booker is the latest owner, so moved leads follow the move. Type comes from the list''s Typ column, grouped by type-groups.md.'
) -replace 'Swedish lan', ('Swedish l' + [char]0xE4 + 'n')
$care = @(
  'Days are not equal. Monday''s leads have had a week, Friday''s only the weekend, and many leads are still on callback, so all counts can grow.',
  "Small numbers. One more booking moves the new rate by $(([math]::Round(100.0 / [math]::Max(1, $all.new), 1)).ToString('0.0', $inv)) points and the old rate by $(([math]::Round(100.0 / [math]::Max(1, $all.old), 1)).ToString('0.0', $inv)) points.",
  '"Dialled" means any call record after entry, answered or not. It does not mean a conversation.'
)
$tw = @($leads | Where-Object twice).Count; if ($tw) { $care += "$tw leads were entered twice this week and count once, on the first date." }
$ea = @($leads | Where-Object earlier).Count; if ($ea) { $care += "$ea leads were also entered in an earlier week and count again here." }
$bl = @($leads | Where-Object byList).Count; if ($bl) { $care += "$bl leads had no usable address in their list and were placed in the most common region of the list." }
$cwn = @($xs | Where-Object { $_ -like '*callback-without-note' }).Count
if ($cwn) { $care += "$cwn leads from the lists had a private callback without a call this week but no note from your login. They look like bookers moving their own callbacks and are not counted." }
foreach ($x in $xs | Where-Object { $_ -like '*booking-but-status*' }) { $p = $x.Split(' '); $r = @($byI[[int]$p[1]])[0]
  $care += "$($r.name) (lead $($p[2])) has a booking but its status is now $($p[4..($p.Count - 1)] -join ' '), so it is not counted." }
foreach ($x in $xs | Where-Object { $_ -like '*succes-without-booking*' }) { $p = $x.Split(' '); $r = @($byI[[int]$p[1]])[0]
  $care += "$($r.name) (lead $($p[2])) has status Succes but no booking in its timeline, so it is not counted." }
$oth = ($leads | Where-Object { $_.group -eq 'Other' } | ForEach-Object { if ($_.typ) { $_.typ } else { 'no type' } } | Sort-Object -Unique) -join ', '
if ($oth) { $care += "Type Other: $oth. Add a pattern to type-groups.md to place them." }
$care += Note 'Read with care' @()
$care += 'Meeting dates are not checked. Adversus has no "created by" field, so leads entered without one of these lists are not counted. Danish lists saved as .xlsx are not read.'
& $add "<div class=""cols""><div><h2>How it was checked</h2><ol>$(Li $how)</ol></div><div><h2>Read with care</h2><ul>$(Li $care)</ul></div></div>"
& $add "<div class=""foot""><span>Sources: $($usedLists.Count) call lists, Adversus lead search and lead timelines, read $(E $readAt).</span><span>2 / 2</span></div></section>"

$css = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'template.css'), $utf8)
$html = "<!doctype html><html lang=""en""><head><meta charset=""utf-8""><meta name=""viewport"" content=""width=device-width,initial-scale=1"">`n" +
  "<title>Lead Analysis Week $wk</title>`n<link rel=""preconnect"" href=""https://fonts.googleapis.com"">`n" +
  "<link rel=""stylesheet"" href=""https://fonts.googleapis.com/css2?family=Source+Sans+3:wght@400;600;700&family=IBM+Plex+Mono:wght@400;500&display=swap"">`n" +
  "<style>`n$css`n</style></head><body>`n" + $b.ToString() + '</body></html>'
$out = Join-Path $root "reports\$label Lead analysis.html"
[IO.File]::WriteAllText($out, $html, $utf8)
"wrote $out"
