# callback-slots, the matching part. Local, read only. Keep this file ASCII: Windows PowerShell 5.1 reads a
# script without BOM as ANSI, so letters like a-ring in a literal here would silently stop matching. Swedish letters
# and symbols for the Adversus comment are built from [char] codes below.
#   powershell -NoProfile -ExecutionPolicy Bypass -File .claude/skills/callback-slots/scripts/match.ps1 -Queue <queue.txt> -OutDir <folder>
# In:  queue.txt as cbQueue wrote it (id | name | due | campaign | town | maxAttempts | held | longest | talked | said | dueUtc).
# Out: matches.md (the report for chat), comments.txt ("id | comment" or "id | comment | new callback UTC" for cbComment),
#      rest.tsv (ids for cbShare), caches.
# The rules for a free time are the booking map's (reach-map/my-calendar-map.html: openSlots, busyFlag, sureSlots,
# around, maxMin, freeReps, holiday). Change them there first, then here.
param(
  [Parameter(Mandatory)][string]$Queue,
  [Parameter(Mandatory)][string]$OutDir,
  [int]$Days = 3,          # working days ahead, from tomorrow, for callbacks not yet spoken with
  [int]$MaxMin = 30,       # max drive from each booked meeting next to the slot (LEAD_MIN)
  [int]$FarMin = 60,       # or this, for the meeting with another free time in between (FAR_MIN)
  [int]$AreaMin = 120,     # a rep with a free day: the lead within this of their base town (AREA_MIN)
  [int]$PerSlot = 12,      # max leads per open slot
  [int]$Window = 14,       # spoke with them: look for a slot this many days from their callback, else leave it
  [int]$Ahead = 3,         # spoke with them: the new callback this many working days before the slot
  [int]$Next = 3,          # open times named in a comment
  [double]$Factor = 1.10,  # traffic margin on routing times, the booking map's default
  [switch]$KeepTimes       # comments only: no new callback times in comments.txt
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288
$ic = [cultureinfo]::InvariantCulture
$sv = [cultureinfo]::GetCultureInfo('sv-SE')
$utf8 = New-Object Text.UTF8Encoding($false)
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path
$geoKey = '0755e6d29e834dedaa80f48e300d6795'   # same Geoapify key as reach-map/build-calendar.ps1
New-Item -ItemType Directory -Force $OutDir | Out-Null
function Km($a, $b) { $r = [math]::PI / 180; $x = ($b.lon - $a.lon) * $r * [math]::Cos(($a.lat + $b.lat) / 2 * $r); $y = ($b.lat - $a.lat) * $r; 6371 * [math]::Sqrt($x * $x + $y * $y) }
# Some call lists hold UTF-8 read as Latin-1 ("SeldonsvA&#164;gen"): turn it back.
function Fix-Text($s) { if ($s -match [char]0xC3) { $l1 = [Text.Encoding]::GetEncoding(28591); [Text.Encoding]::UTF8.GetString($l1.GetBytes($s)) } else { $s } }
function HH($t) { '{0:00}:{1:00}' -f [math]::Floor($t / 60), ($t % 60) }
function Load-Cache($f) { $h = @{}; if (Test-Path $f) { (Get-Content -Raw -Encoding UTF8 $f | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $h[$_.Name] = $_.Value } }; $h }
$geoFile = Join-Path $OutDir 'geo-cache.json'; $geo = Load-Cache $geoFile
function Geo($q) {
  if (-not $geo.ContainsKey($q)) {
    $r = Invoke-RestMethod ('https://api.geoapify.com/v1/geocode/search?format=json&limit=1&filter=countrycode:se,dk&apiKey=' + $geoKey + '&text=' + [uri]::EscapeDataString($q))
    $h = @($r.results)[0]
    $geo[$q] = if ($h) { @{ lat = $h.lat; lon = $h.lon } } else { @{ lat = $null } }
    Start-Sleep -Milliseconds 250
  }
  if ($null -ne $geo[$q].lat) { $geo[$q] }
}
# Swedish public holidays and the eves taken off, never offered (the booking map's holiday()).
function Holiday($dt) {
  if (@('01-01', '01-06', '05-01', '06-06', '12-24', '12-25', '12-26', '12-31') -contains $dt.ToString('MM-dd', $ic)) { return $true }
  $y = $dt.Year; $ya = $y % 19; $yb = [math]::Floor($y / 100); $yc = $y % 100; $yd = [math]::Floor($yb / 4); $ye = $yb % 4
  $yf = [math]::Floor(($yb + 8) / 25); $yg = [math]::Floor(($yb - $yf + 1) / 3); $yh = (19 * $ya + $yb - $yd - $yg + 15) % 30
  $yi = [math]::Floor($yc / 4); $yk = $yc % 4; $yl = (32 + 2 * $ye + 2 * $yi - $yh - $yk) % 7; $ym = [math]::Floor(($ya + 11 * $yh + 22 * $yl) / 451)
  $easter = New-Object DateTime($y, [int][math]::Floor(($yh + $yl - 7 * $ym + 114) / 31), [int](($yh + $yl - 7 * $ym + 114) % 31 + 1))
  foreach ($o in -2, 1, 39) { if ($easter.AddDays($o) -eq $dt.Date) { return $true } }
  $dt.Month -eq 6 -and $dt.DayOfWeek -eq 'Friday' -and $dt.Day -ge 19 -and $dt.Day -le 25   # Midsummer Eve
}
function Workday($dt) { $dt.DayOfWeek -ne 'Saturday' -and $dt.DayOfWeek -ne 'Sunday' -and -not (Holiday $dt) }
function Add-Workdays($dt, $n) { $x = $dt.Date; $left = [math]::Abs($n); while ($left -gt 0) { $x = $x.AddDays([math]::Sign($n)); if (Workday $x) { $left-- } }; $x }
$now = Get-Date
$tomorrow = $now.Date.AddDays(1)

# ---------- 1. Callbacks, with address and org.nr from the call lists ----------
$lines = @([IO.File]::ReadAllLines($Queue, [Text.Encoding]::UTF8) | Where-Object { $_ -and $_ -notmatch '^(id \||END )' })
if (-not $lines.Count) { throw 'STOP: no callbacks in the queue file' }
$lists = @{}
$dirs = @((Join-Path $root 'ringlistor'), (Join-Path $root '..\ringlistor')) | Where-Object { Test-Path $_ }
foreach ($f in (Get-ChildItem -Recurse -Filter *.md $dirs | Sort-Object Name -Descending)) {   # newest list wins
  $hdr = $null
  foreach ($line in [IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8)) {
    if ($line -notmatch '^\|') { $hdr = $null; continue }
    if ($line -match '^\|\s*-') { continue }
    $c = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
    if (-not $hdr) { $hdr = $c; continue }
    $ai = [Array]::IndexOf($hdr, 'Adress'); if ($ai -lt 0) { $ai = [Array]::IndexOf($hdr, 'Adresse') }
    if ($ai -lt 0 -or $ai -ge $c.Count -or $c[$ai] -match '^(ej hittad|ikke fundet)?$') { continue }
    $oi = [Array]::IndexOf($hdr, 'Org.nr'); if ($oi -lt 0) { $oi = [Array]::IndexOf($hdr, 'CVR') }
    $name = ($c[0] -replace '\s*\(.*$', '').Trim().ToLower()
    if ($name -and -not $lists.ContainsKey($name)) { $lists[$name] = @{ addr = (Fix-Text $c[$ai]); orgnr = $(if ($oi -ge 0 -and $oi -lt $c.Count) { $c[$oi] } else { '' }) } }
  }
}
$leads = foreach ($l in $lines) {
  $p = @($l -split '\s*\|\s*') + @('', '', '', '', '', '', '', '', '', '', '')
  $hit = $lists[$p[1].Trim().ToLower()]
  $q = if ($hit) { $hit.addr } elseif ($p[4]) { $p[4] + ', Sverige' } else { '' }
  $pos = if ($q) { Geo $q }
  $dueAt = [datetime]::ParseExact($p[2].Substring(0, 16), 'yyyy-MM-dd HH:mm', $ic)
  [pscustomobject]@{ id = $p[0]; name = $p[1]; due = $p[2]; dueAt = $dueAt; held = $p[6]; maxed = ($p[5] -eq '1')
    longest = $p[7]; talked = $p[8]; said = $p[9]; spoke = [bool]$p[8]
    from = $(if ($dueAt.Date -gt $tomorrow) { $dueAt.Date } else { $tomorrow })   # a callback after a conversation: from its own date on
    addr = $(if ($hit) { $hit.addr } elseif ($p[4]) { $p[4] + ' (town only)' } else { '' }); orgnr = $(if ($hit -and $hit.orgnr) { $hit.orgnr } else { 'ej hittad' })
    lat = $(if ($pos) { $pos.lat }); lon = $(if ($pos) { $pos.lon }) }
}
$placed = @($leads | Where-Object { $null -ne $_.lat })

# ---------- 2. Open slots, from the Outlook read packed into the booking map ----------
$html = [IO.File]::ReadAllText((Join-Path $root 'reach-map\my-calendar-map.html'), [Text.Encoding]::UTF8)
$b64 = [regex]::Match($html, '/\*CALENDAR-START\*/"([^"]+)"').Groups[1].Value
if (-not $b64) { throw 'STOP: no calendar data in reach-map/my-calendar-map.html' }
$gz = New-Object IO.Compression.GZipStream((New-Object IO.MemoryStream(, [Convert]::FromBase64String($b64))), [IO.Compression.CompressionMode]::Decompress)
$D = (New-Object IO.StreamReader($gz, [Text.Encoding]::UTF8)).ReadToEnd() | ConvertFrom-Json   # never name another variable $d
$d0 = [datetime]::ParseExact($D.d0, 'yyyy-MM-dd', $ic)
$calEnd = [datetime]::ParseExact($D.until, 'yyyy-MM-dd', $ic)
# Each rep's base town, as the booking map has it (REP_BASE). A rep not listed gets no free-day suggestions.
$repBase = @{}
foreach ($mm in [regex]::Matches([regex]::Match($html, 'const REP_BASE = \{([\s\S]*?)\};').Groups[1].Value, "'([^']+)':\s*'([^']+)'")) { $repBase[$mm.Groups[1].Value] = $mm.Groups[2].Value }
$TIMES = 540, 630, 720, 810, 900   # 09:00 10:30 12:00 13:30 15:00. Not $SLOTS: PowerShell names ignore case, $slots is below.
$NODRIVE = 'privat|private|daily meeting|sales ?training|salgstr|lunch|no meetings|inga m.ten'
$AWAY = 'private appointment|privat|ledig|semester|sjuk|vab|ferie|in spain|^away$'
$mIdx = @{}; foreach ($m in $D.m) { $k = "$($m[0])|$($m[2])"; if (-not $mIdx.ContainsKey($k)) { $mIdx[$k] = New-Object Collections.ArrayList }; [void]$mIdx[$k].Add($m) }
$bIdx = @{}; foreach ($b in $D.b) { $k = "$($b[0])|$($b[1])"; if (-not $bIdx.ContainsKey($k)) { $bIdx[$k] = New-Object Collections.ArrayList }; [void]$bIdx[$k].Add($b) }
$away = @{}; foreach ($a in $D.a) { if ($a[2] -match $AWAY) { $away["$($a[0])|$($a[1])"] = $true } }
# A free standard time with no warning (openSlots + busyFlag = sureSlots): an hour between meetings for the drive,
# other busy time must not overlap, and no time within an hour of busy time that may be a visit somewhere.
function Free-Time($t, $day, $bs) {
  foreach ($m in $day) { if (-not ($t + 90 -le $m[3] -or $t -ge $m[4] + 60)) { return $false } }
  foreach ($b in $bs) { if (-not ($t + 30 -le $b[2] -or $t -ge $b[3])) { return $false } }
  foreach ($b in $bs) { $bt = if ($null -ne $b[4]) { $D.s[$b[4]] } else { '' }; if ($bt -notmatch $NODRIVE -and $t + 90 -gt $b[2] -and $t -lt $b[3] + 60) { return $false } }
  $true
}
$work = @(); $cur = $tomorrow
while ($cur -le $calEnd) { if (Workday $cur) { $work += $cur }; $cur = $cur.AddDays(1) }
$near = @($work | Select-Object -First $Days)
$slots = New-Object Collections.ArrayList     # free times next to a booked meeting
$freeDays = New-Object Collections.ArrayList  # reps with no meetings that day, from their base town
foreach ($dt in $work) {
  $di = ($dt - $d0).Days
  for ($r = 0; $r -lt $D.reps.Count; $r++) {
    $k = "$r|$di"
    if ($away.ContainsKey($k)) { continue }
    $bs = if ($bIdx.ContainsKey($k)) { @($bIdx[$k]) } else { @() }
    $rep = $D.reps[$r]
    if (-not $mIdx.ContainsKey($k)) {
      $town = $repBase[$rep]
      $free = @($TIMES | Where-Object { Free-Time $_ @() $bs })
      if ($town -and $free.Count) { $bp = Geo "$town, Sverige"
        if ($bp) { [void]$freeDays.Add([pscustomobject]@{ when = $dt; date = $dt.ToString('yyyy-MM-dd'); day = $dt.ToString('ddd d MMM', $ic); time = (HH $free[0]); rep = $rep; near = $false; free = $true
          around = @([pscustomobject]@{ time = ''; company = $town; address = $town; lat = $bp.lat; lon = $bp.lon; town = $true; side = 'base'; max = $AreaMin }) }) } }
      continue
    }
    $day = @($mIdx[$k] | Sort-Object { $_[3] })
    $free = @($TIMES | Where-Object { Free-Time $_ $day $bs })
    foreach ($t in $free) {
      $before = @($day | Where-Object { $_[4] -le $t }) | Select-Object -Last 1
      $after = @($day | Where-Object { $_[3] -ge $t + 30 }) | Select-Object -First 1
      $two = @(@($before, $after) | Where-Object { $_ })
      # Only slots next to a booked meeting; a meeting that is not on the map never counts as near (the map's near()).
      if (-not $two.Count -or @($two | Where-Object { $null -eq $_[6] }).Count) { continue }
      # 30 min to each, or 1 h to the meeting with another free time in between, when only one side has one (maxMin).
      $gapB = $false; $gapA = $false
      if ($two.Count -eq 2) { $gapB = [bool]@($free | Where-Object { $_ -lt $t -and $_ -ge $before[4] }).Count; $gapA = [bool]@($free | Where-Object { $_ -gt $t -and $_ -lt $after[3] }).Count }
      $around = @(foreach ($m in $two) {
        $isB = ($m[4] -le $t)
        $far = $two.Count -eq 2 -and $gapB -ne $gapA -and $(if ($isB) { $gapB } else { $gapA })
        [pscustomobject]@{ time = (HH $m[3]); company = $m[1]; address = $m[5]; lat = $m[6]; lon = $m[7]; town = ($m[8] -eq 1); side = $(if ($isB) { 'from' } else { 'to' }); max = $(if ($far) { $FarMin } else { $MaxMin }) } })
      [void]$slots.Add([pscustomobject]@{ when = $dt; date = $dt.ToString('yyyy-MM-dd'); day = $dt.ToString('ddd d MMM', $ic); time = (HH $t); rep = $rep; near = ($near -contains $dt); free = $false; around = $around; leads = New-Object Collections.ArrayList })
    }
  }
}
$geo | ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 $geoFile
# The slots each lead is looked at for: the next working days, or the window from its own callback date after a conversation.
function Slots-For($l, $list) { if ($l.spoke) { @($list | Where-Object { $_.when -ge $l.from -and $_.when -le $l.from.AddDays($Window + 1) }) } else { @($list | Where-Object { $_.near }) } }

# ---------- 3. Drive times ----------
# Valhalla (the booking map's routing). Where it fails or leaves a trip out (it does for long drives), Geoapify, put
# on Valhalla's scale like the booking map does. Cached per place and lead.
$dtFile = Join-Path $OutDir 'drive-cache.json'; $drive = Load-Cache $dtFile
$script:failed = 0
function Get-Drives($l, $targets, $kmOf) {
  $want = @{}
  foreach ($m in $targets) { $mk = "$($m.lat),$($m.lon)"; if (-not $drive.ContainsKey("$mk|$($l.id)") -and (Km $m $l) -le (& $kmOf $m)) { $want[$mk] = $m } }
  $todo = @($want.Values)
  for ($c0 = 0; $c0 -lt $todo.Count; $c0 += 40) {
    $part = @($todo[$c0..([math]::Min($c0 + 39, $todo.Count - 1))])
    $mins = @(for ($i = 0; $i -lt $part.Count; $i++) { -1 })
    try {
      $body = @{ sources = @(@{ lat = $l.lat; lon = $l.lon }); targets = @($part | ForEach-Object { @{ lat = $_.lat; lon = $_.lon } }); costing = 'auto' } | ConvertTo-Json -Depth 5 -Compress
      $row = @(@((Invoke-RestMethod -Method Post -Uri 'https://valhalla1.openstreetmap.de/sources_to_targets' -ContentType 'application/json' -Body $utf8.GetBytes($body) -TimeoutSec 15).sources_to_targets)[0])
      for ($i = 0; $i -lt $part.Count; $i++) { if ($null -ne $row[$i].time) { $mins[$i] = $row[$i].time / 60 } }
    } catch { }
    $miss = @(for ($i = 0; $i -lt $part.Count; $i++) { if ($mins[$i] -lt 0) { $i } })
    if ($miss.Count) {
      try {
        $body = @{ mode = 'drive'; sources = @(@{ location = @($l.lon, $l.lat) }); targets = @($miss | ForEach-Object { @{ location = @($part[$_].lon, $part[$_].lat) } }) } | ConvertTo-Json -Depth 5 -Compress
        $row = @(@((Invoke-RestMethod -Method Post -Uri ('https://api.geoapify.com/v1/routematrix?apiKey=' + $geoKey) -ContentType 'application/json' -Body $utf8.GetBytes($body) -TimeoutSec 15).sources_to_targets)[0])
        for ($j = 0; $j -lt $miss.Count; $j++) { if ($null -ne $row[$j].time) { $mins[$miss[$j]] = 1.13 * $row[$j].time / 60 + 3 } }
      } catch { $script:failed++; continue }
    }
    for ($i = 0; $i -lt $part.Count; $i++) { $drive["$($part[$i].lat),$($part[$i].lon)|$($l.id)"] = $(if ($mins[$i] -ge 0) { [math]::Round($mins[$i] * $Factor) } else { -1 }) }
    Start-Sleep -Milliseconds 1100   # the public Valhalla server asks for about one call a second
  }
}
$meetKm = { param($m) $m.max * 1.5 }
foreach ($l in $placed) { Get-Drives $l @(foreach ($s in (Slots-For $l $slots)) { $s.around }) $meetKm }

# ---------- 4. Fits ----------
function Fits-For($l, $list) {
  foreach ($s in $list) {
    $mins = @(foreach ($m in $s.around) { $k = "$($m.lat),$($m.lon)|$($l.id)"; if ($drive.ContainsKey($k)) { $drive[$k] } else { 999 } })
    $bad = $false; for ($i = 0; $i -lt $mins.Count; $i++) { if ($mins[$i] -lt 0 -or $mins[$i] -gt $s.around[$i].max) { $bad = $true } }
    if ($bad) { continue }
    [pscustomobject]@{ lead = $l; slot = $s; mins = $mins; worst = ($mins | Measure-Object -Maximum).Maximum }
  }
}
# Not spoken with yet: each lead once, nearest slot first, at most $PerSlot a slot.
$cold = @($placed | Where-Object { -not $_.spoke })
$fits = @(foreach ($l in $cold) { Fits-For $l (Slots-For $l $slots) })
$taken = @{}; $reserve = New-Object Collections.ArrayList
foreach ($f in @($fits | Sort-Object worst, { $_.slot.date }, { $_.slot.time })) {
  if ($taken.ContainsKey($f.lead.id)) { continue }
  if ($f.slot.leads.Count -lt $PerSlot) { [void]$f.slot.leads.Add($f); $taken[$f.lead.id] = $true }
}
foreach ($f in $fits) { if (-not $taken.ContainsKey($f.lead.id)) { $taken[$f.lead.id] = $true; [void]$reserve.Add($f) } }

# Spoke with them: the first open time at least one working day after the callback they asked for, within $Window
# days; a rep's free day only when no time next to a meeting fits. The new callback goes $Ahead working days before
# that time, never earlier than the callback they asked for, at the same time of day (they may have named one).
$warm = @($leads | Where-Object { $_.spoke })
$baseKm = { param($m) 220 }   # the booking map's FAR_KM: further in a straight line is over 2 h by car
$plan = @{}
foreach ($l in $warm) {
  $start = if ($l.dueAt -gt $now) { $l.dueAt } else { $now }
  $first = Add-Workdays $start.Date 1; $last = $start.Date.AddDays($Window)
  $p = @{ fit = $null; also = @(); newAt = $null; why = '' }
  if ($null -eq $l.lat) { $p.why = 'stays: no address' }
  elseif ($first -gt $calEnd) { $p.why = "stays: calendar read only to $($D.until)" }
  else {
    $inWin = { param($s) $s.when -ge $first -and $s.when -le $last }
    $mf = @(Fits-For $l @($slots | Where-Object { & $inWin $_ }) | Sort-Object { $_.slot.date }, { $_.slot.time }, worst)
    $p.fit = $mf | Select-Object -First 1
    if (-not $p.fit) {
      $fd = @($freeDays | Where-Object { & $inWin $_ })
      Get-Drives $l @($fd | ForEach-Object { $_.around }) $baseKm
      $p.fit = @(Fits-For $l $fd | Sort-Object { $_.slot.date }, worst) | Select-Object -First 1
    }
    if (-not $p.fit) { $p.why = "stays: no open time within $Window days" + $(if ($last -gt $calEnd) { " (calendar read to $($D.until))" }) }
    else {
      $seen = @{}; $seen[$p.fit.slot.date] = 1
      $p.also = @($mf | Where-Object { if ($seen.ContainsKey($_.slot.date)) { $false } else { $seen[$_.slot.date] = 1; $true } } | Select-Object -First ($Next - 1))
      $newDay = Add-Workdays $p.fit.slot.when (-$Ahead)
      if ($newDay -lt $l.dueAt.Date) { $newDay = $l.dueAt.Date }
      $newAt = $newDay.Add($l.dueAt.TimeOfDay)
      if ($newDay -le $now.Date -or $newAt -le $l.dueAt) { $p.why = $(if ($l.dueAt -le $now.Date.AddDays(1)) { 'stays: already due, call now' } else { 'stays: already close to the time' }) }
      else { $p.newAt = $newAt }
    }
  }
  $plan[$l.id] = $p
}
$drive | ConvertTo-Json | Set-Content -Encoding UTF8 $dtFile

# ---------- 5. The Adversus comment, in the format Pal confirmed on 2026-12-03 ----------
# "<calendar> LEDIGA TIDER m<a>n 7/12 09:00 Christian Lingebrand, ca 2 min till K<a>rarp Timber AB 10:30 <dot> ... <arrow> <clipboard> Kalender l<a>st tor 3/12 09:07"
$CAL = [char]::ConvertFromUtf32(0x1F5D3); $ARROW = [string][char]0x25B8; $CLIP = [char]::ConvertFromUtf32(0x1F4CB); $DOT = [string][char]0xB7
$FRAN = 'fr' + [char]0xE5 + 'n'; $LAST = 'l' + [char]0xE4 + 'st'
$fetched = if ($D.fetched -is [datetime]) { $D.fetched } else { [datetime]::Parse([string]$D.fetched, $ic, [Globalization.DateTimeStyles]::RoundtripKind) }
$fetched = $fetched.ToLocalTime()
function SvDay($dt) { $dt.ToString('ddd', $sv).TrimEnd('.') + ' ' + $dt.Day + '/' + $dt.Month }
# "Christian L.", like the booking map.
function Short-Rep($n) { $w = @($n -split '\s+'); if ($w.Count -gt 1) { $w[0] + ' ' + $w[-1].Substring(0, 1) + '.' } else { $n } }
# One line (Adversus drops line breaks), a number before each open time, in time order, no booked meetings named,
# only the drive to them; two numbers are the drive to the meeting before and after (Pal, 2026-12-03):
#   <cal> LEDIGT <1> mon 7/12 09:00 Christian L. 10 min <2> mon 14/12 13:30 Pontus G. 44/21 min <arrow> <clip> Kalender last tor 3/12 10:33
#   a free day: <3> fre 11/12 09:00 Christian L. ledig dag 44 min fran Falkenberg
function Slot-Text($f) {
  $base = @($f.slot.around | Where-Object { $_.side -eq 'base' })
  $tail = if ($base.Count) { 'ledig dag ' + $f.mins[0] + ' min ' + $FRAN + ' ' + $base[0].company } else { ($f.mins -join '/') + ' min' }
  (SvDay $f.slot.when) + ' ' + $f.slot.time + ' ' + (Short-Rep $f.slot.rep) + ' ' + $tail
}
function Keycap($n) { [string]$n + [char]0xFE0F + [char]0x20E3 }
function Comment($list) {
  $i = 0
  "$CAL LEDIGT " + ((@($list | Sort-Object { $_.slot.date }, { $_.slot.time }) | ForEach-Object { $i++; (Keycap $i) + ' ' + (Slot-Text $_) }) -join ' ') +
    " $ARROW $CLIP Kalender $LAST " + (SvDay $fetched) + ' ' + $fetched.ToString('HH:mm')
}
function Short($f) { "$($f.slot.day) $($f.slot.time) $($f.slot.rep) ($($f.mins -join '/') min$(if ($f.slot.free) { ' from ' + $f.slot.around[0].company + ', free day' }))" }
$comments = New-Object Collections.ArrayList
foreach ($s in $slots) { foreach ($f in $s.leads) {
  # Every slot in the next days the lead fits, the one it is listed under first, at most three.
  $all = @(@($f) + @($fits | Where-Object { $_.lead.id -eq $f.lead.id -and $_.slot -ne $f.slot } | Sort-Object worst) | Select-Object -First $Next)
  [void]$comments.Add("$($f.lead.id) | $(Comment $all)") } }
$moved = 0
foreach ($id in $plan.Keys) { $p = $plan[$id]; if ($p.fit) {
  $line = "$id | $(Comment (@($p.fit) + @($p.also)))"
  if ($p.newAt -and -not $KeepTimes) { $line += ' | ' + $p.newAt.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:00'Z'", $ic); $moved++ }
  [void]$comments.Add($line) } }

# ---------- 6. Out ----------
$md = New-Object Collections.ArrayList
[void]$md.Add("Calendar: Outlook read $($fetched.ToString('yyyy-MM-dd HH:mm')), meetings up to $($D.until). Next days: $(($near | ForEach-Object { $_.ToString('ddd d MMM', $ic) }) -join ', '). Callbacks: $($leads.Count) ($($warm.Count) spoke with, $($leads.Count - $warm.Count) not), placed $($placed.Count).")
if ($script:failed) { [void]$md.Add("ROUTING FAILED for $($script:failed) calls: some leads are not rated.") }
[void]$md.Add('')
[void]$md.Add("## Spoke with them: new callback $Ahead working days before the first open time ($moved move)")
[void]$md.Add('')
[void]$md.Add('| Company | Org.nr | Callback now | New callback | Open time | Your note |')
[void]$md.Add('|---|---|---|---|---|---|')
foreach ($l in @($warm | Sort-Object dueAt)) {
  $p = $plan[$l.id]
  $tags = $(if ($l.maxed) { ' (max attempts)' }) + $(if ($l.held) { ' (held: ' + $l.held + ')' })
  $new = if ($p.newAt) { $p.newAt.ToString('ddd d MMM HH:mm', $ic) } else { $p.why }
  $slotTxt = if ($p.fit) { Short $p.fit } else { '' }
  [void]$md.Add("| $($l.name)$tags | $($l.orgnr) | $($l.dueAt.ToString('ddd d MMM yyyy HH:mm', $ic)) | $new | $slotTxt | $(if ($l.said) { $l.said } else { 'not captured' }) |")
}
[void]$md.Add('')
[void]$md.Add('## Not spoken with yet: open slots in the next days')
foreach ($s in @($slots | Where-Object { $_.leads.Count } | Sort-Object date, time)) {
  [void]$md.Add('')
  [void]$md.Add("### $($s.day) $($s.time), $($s.rep)")
  [void]$md.Add((($s.around | ForEach-Object { $_.time + ' ' + $_.company + ' (' + $_.address + $(if ($_.town) { ', town only' }) + ')' + $(if ($_.max -gt $MaxMin) { ', up to ' + $_.max + ' min' }) }) -join ' / '))
  [void]$md.Add('')
  [void]$md.Add('| Company | Org.nr | Address | Drive | Due | Dialled |')
  [void]$md.Add('|---|---|---|---|---|---|')
  foreach ($f in @($s.leads | Sort-Object worst)) { [void]$md.Add("| $($f.lead.name)$(if ($f.lead.maxed) { ' (max attempts)' })$(if ($f.lead.held) { ' (held: ' + $f.lead.held + ')' }) | $($f.lead.orgnr) | $($f.lead.addr) | $($f.mins -join '/') min | $($f.lead.due) | $(if ([int]$f.lead.longest -gt 0) { 'yes, longest ' + $f.lead.longest + ' s' } else { 'no answer yet' }) |") }
}
$rest = @($cold | Where-Object { -not $taken.ContainsKey($_.id) })
$noaddr = @($leads | Where-Object { $null -eq $_.lat -and -not $_.spoke })
[void]$md.Add('')
[void]$md.Add("Reserves (fit, but the slot was full): " + $(if ($reserve.Count) { ($reserve | ForEach-Object { "$($_.lead.name) ($($_.slot.day) $($_.slot.time), $($_.worst) min)" }) -join '; ' } else { 'none' }))
[void]$md.Add("No slot within $MaxMin min ($($rest.Count)): " + $(if ($rest.Count) { ($rest | ForEach-Object { $_.name + $(if ($_.held) { ' [held: ' + $_.held + ']' }) }) -join '; ' } else { 'none' }))
[void]$md.Add("No address ($($noaddr.Count)): " + $(if ($noaddr.Count) { ($noaddr | ForEach-Object { if ($_.name) { $_.name } else { "(no name, lead $($_.id))" } }) -join '; ' } else { 'none' }))
[void]$md.Add("Comments ready for Adversus: $($comments.Count), of them $moved with a new callback time (comments.txt).")
[IO.File]::WriteAllLines((Join-Path $OutDir 'matches.md'), [string[]]$md, $utf8)
[IO.File]::WriteAllLines((Join-Path $OutDir 'comments.txt'), [string[]]$comments, $utf8)
[IO.File]::WriteAllLines((Join-Path $OutDir 'rest.tsv'), [string[]]@($rest | Where-Object { -not $_.held } | ForEach-Object { "$($_.id)`t$($_.name)" }), $utf8)
$md
