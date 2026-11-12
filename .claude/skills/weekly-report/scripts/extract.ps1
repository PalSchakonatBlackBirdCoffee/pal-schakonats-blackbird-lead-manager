# weekly-report, step 1: read the call lists. Local only, nothing goes to Adversus.
#   powershell -NoProfile -File extract.ps1 -Monday 2026-11-02 [-Reporter 331590]
# Reads every list in ringlistor/se and ringlistor/dk dated from 10 days before Monday to Sunday,
# takes the rows of every table except the already worked ones, and writes to reports/data:
#   <week> rows.tsv   one line per list row: i, key, org, lead, name, list, listdate, country, typ, group, region, staff
#   <week> lists.tsv  one line per list: list, date, country, file, checked counts, entry notes
#   <week> keys.txt   "WEEK <monday> <reporter>", then one company ID (or L<lead id>) per line, for collect.js
# Kept ASCII only: Windows PowerShell 5.1 misreads UTF-8 scripts without a BOM.
param(
  [Parameter(Mandatory = $true)][string]$Monday,
  [int]$Reporter = 331590
)
$ErrorActionPreference = 'Stop'
$skill = Split-Path $PSScriptRoot -Parent
$root = Split-Path (Split-Path (Split-Path $skill -Parent) -Parent) -Parent
$utf8 = New-Object Text.UTF8Encoding($false)

$mon = [datetime]::ParseExact($Monday, 'yyyy-MM-dd', $null)
if ($mon.DayOfWeek -ne 'Monday') { throw "$Monday is not a Monday" }
$cal = [Globalization.CultureInfo]::InvariantCulture.Calendar
$wk = $cal.GetWeekOfYear($mon, 'FirstFourDayWeek', 'Monday')
$yr = $mon.AddDays(3).Year
$label = '{0}-W{1:00}' -f $yr, $wk
$from = $mon.AddDays(-10); $to = $mon.AddDays(6)

# Postcode and town to lan (Swedish only)
$p3 = @{}; $p5 = @{}; $town = @{}
foreach ($l in [IO.File]::ReadAllLines((Join-Path $skill 'references\postcodes-se.tsv'), $utf8)) {
  if ($l.StartsWith('#')) { continue }
  $f = $l.Split("`t")
  switch ($f[0]) { 'P3' { $p3[$f[1]] = $f[2] } 'P5' { $p5[$f[1]] = $f[2] } 'T' { $town[$f[1]] = $f[2] } }
}
function Get-Region($country, $addr) {
  if ($country -eq 'DK') { return 'Denmark' }
  $m = [regex]::Matches($addr, '(?<![\d])(\d{3}) ?(\d{2})(?![\d])\s*([^,\d][^,]*)?')
  if ($m.Count) {
    $g = $m[$m.Count - 1].Groups; $pc = $g[1].Value + $g[2].Value
    if ($p5.ContainsKey($pc)) { return $p5[$pc] }
    if ($p3.ContainsKey($pc.Substring(0, 3))) { return $p3[$pc.Substring(0, 3)] }
    $t = $g[3].Value.Trim().ToLower()
    if ($t -and $town.ContainsKey($t)) { return $town[$t] }
    return ''
  }
  $t = ($addr -split ',')[-1].Trim().ToLower()
  if ($t -and $town.ContainsKey($t)) { return $town[$t] }
  return ''
}

# Type groups, first match wins
$groups = @()
foreach ($l in [IO.File]::ReadAllLines((Join-Path $skill 'references\type-groups.md'), $utf8)) {
  if ($l -notmatch '^\| ' -or $l -match '^\| Group' -or $l -match '^\|---') { continue }
  $c = $l.Trim('|').Split('|') | ForEach-Object { $_.Trim() }
  $pats = $c[2].Split(';') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
  $groups += , @($c[0], $pats)
}
function Get-Group($typ) {
  if (-not $typ) { return 'Other' }
  foreach ($g in $groups) { foreach ($p in $g[1]) { if ($typ -match "(?i)$p") { return $g[0] } } }
  return 'Other'
}

function Find-Col($cols, $pattern) {
  for ($k = 0; $k -lt $cols.Count; $k++) { if ($cols[$k] -match $pattern) { return $k } }
  return -1
}

$rows = New-Object Collections.ArrayList
$lists = New-Object Collections.ArrayList
$keys = New-Object Collections.ArrayList
$keyIndex = @{}
$skipped = 0
foreach ($cc in @('se', 'dk')) {
  $dir = Join-Path $root "ringlistor\$cc"
  if (-not (Test-Path $dir)) { continue }
  foreach ($file in Get-ChildItem $dir -Filter '*.md') {
    if ($file.Name -notmatch '^(\d{4}-\d{2}-\d{2}) Ringe?lista? (.+)\.md$' -and
        $file.Name -notmatch '^(\d{4}-\d{2}-\d{2}) Ring\w* (.+)\.md$') { continue }
    $d = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd', $null)
    $name = $Matches[2]
    if ($d -lt $from -or $d -gt $to) { continue }
    $country = $cc.ToUpper()
    $text = [IO.File]::ReadAllText($file.FullName, $utf8)
    $inOne = $true; $cols = $null; $n = 0; $first = $rows.Count
    foreach ($line in $text -split "`r?`n") {
      if ($line -match '^#{2,4}\s+(.+)$') {
        # Every table except the already worked ones and the opt-outs. Older lists number their tables
        # differently (1 to 6), so the heading text decides, not the number.
        $inOne = $Matches[1] -notmatch '(?i)(bearbetade|bearbejde|bortval|fravalg|ikke relevant)'; $cols = $null; continue
      }
      if (-not $inOne -or -not $line.StartsWith('|')) { continue }
      if ($line -match '^\|\s*-') { continue }
      $cells = $line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }
      if ($cells[0] -match '^(F.retag|Virksomhed|Firma)$') { $cols = $cells; continue }
      if (-not $cols) { continue }
      $iName = Find-Col $cols '^(F.retag|Virksomhed|Firma)$'
      $iOrg = Find-Col $cols '^(Org\.?nr|CVR)'
      $iAdv = Find-Col $cols '^Adversus'
      $iTyp = Find-Col $cols '^(Typ|Type|Bransch|Branche)$'
      $iAdr = Find-Col $cols '^(Adress|Adresse)$'
      if ($iAdr -lt 0) { $iAdr = Find-Col $cols '^(Ort|By)$' }
      $iStaff = Find-Col $cols '^(Anst|Ansatte)'
      $get = { param($k) if ($k -ge 0 -and $k -lt $cells.Count) { $cells[$k] } else { '' } }
      $org = (& $get $iOrg) -replace '\D', ''
      if (-not (($country -eq 'SE' -and $org.Length -eq 10) -or ($country -eq 'DK' -and $org.Length -eq 8))) { $org = '' }
      $lead = ''
      if ((& $get $iAdv) -match 'lead (\d{9,10})') { $lead = $Matches[1] }
      $key = if ($org) { $org } elseif ($lead) { "L$lead" } else { '' }
      if (-not $key) { $skipped++; continue }
      if (-not $keyIndex.ContainsKey($key)) { $keyIndex[$key] = $keys.Count; [void]$keys.Add($key) }
      $typ = & $get $iTyp
      [void]$rows.Add([pscustomobject]@{
        i = $keyIndex[$key]; key = $key; org = $org; lead = $lead
        name = ((& $get $iName) -replace '\[([^\]]*)\]\([^)]*\)', '$1')
        list = $name; listdate = $d.ToString('yyyy-MM-dd'); country = $country
        typ = $typ; group = (Get-Group $typ); region = (Get-Region $country (& $get $iAdr))
        staff = (& $get $iStaff); byList = 0
      })
      $n++
    }
    # A row with no usable address gets the most common region of its list
    $mine = @(); for ($k = $first; $k -lt $rows.Count; $k++) { $mine += $rows[$k] }
    $top = $mine | Where-Object { $_.region } | Group-Object region | Sort-Object Count -Descending | Select-Object -First 1
    $fill = if ($top) { $top.Name } else { '' }
    if (-not $fill -and $country -eq 'SE') {
      # No row has an address: try the place in the list's name, "Skogas 3" -> "skogas"
      foreach ($t in ($name -split '[-, ]' | Where-Object { $_ -notmatch '^\d+$' })) { if ($town.ContainsKey($t.ToLower())) { $fill = $town[$t.ToLower()]; break } }
    }
    if ($fill) { foreach ($r in $mine) { if (-not $r.region) { $r.region = $fill; $r.byList = 1 } } }
    # Checked counts, as adversus-check writes them: "N nya, N (i Adversus) utan samtal, N bearbetade"
    $chk = ''
    $m = [regex]::Match($text, '(\d+) nya, (\d+) [^,\n]*?utan samtal, (\d+) bearbetade')
    if ($m.Success) { $chk = '{0},{1},{2}' -f $m.Groups[1].Value, $m.Groups[2].Value, $m.Groups[3].Value }
    # Entry notes: date and count of every "Inlagt i Adversus" / "Lagt ind i Adversus" / "inlagda" line
    $notes = @()
    foreach ($line in $text -split "`r?`n") {
      if ($line.StartsWith('|') -or $line -notmatch '(?i)(inlag|lagt ind|lagt in i adversus)') { continue }
      $dm = [regex]::Match($line, '(20\d\d-\d\d-\d\d)')
      if (-not $dm.Success) { continue }
      $cm = [regex]::Match($line, '(?i)\b(?:all[ae]?|samtliga) (\d+)\b|\b(\d+) (?:leads|nya och|st\b)')
      if ($cm.Success -and -not $cm.Groups[1].Value) { $cm = [regex]::Match($cm.Value, '(\d+)') }
      $notes += ($dm.Value + ':' + $(if ($cm.Success) { $cm.Groups[1].Value } else { '?' }))
    }
    [void]$lists.Add([pscustomobject]@{
      list = $name; date = $d.ToString('yyyy-MM-dd'); country = $country; file = $file.Name
      rows = $n; checked = $chk; notes = ($notes -join ' ')
    })
  }
}

$out = Join-Path $root 'reports\data'
New-Item -ItemType Directory -Force $out | Out-Null
$tsv = { param($objs, $props) (, ($props -join "`t")) + ($objs | ForEach-Object { $o = $_; ($props | ForEach-Object { ([string]$o.$_) -replace "[`t`r`n]", ' ' }) -join "`t" }) }
[IO.File]::WriteAllLines((Join-Path $out "$label rows.tsv"), [string[]](& $tsv $rows @('i', 'key', 'org', 'lead', 'name', 'list', 'listdate', 'country', 'typ', 'group', 'region', 'byList', 'staff')), $utf8)
[IO.File]::WriteAllLines((Join-Path $out "$label lists.tsv"), [string[]](& $tsv $lists @('list', 'date', 'country', 'file', 'rows', 'checked', 'notes')), $utf8)
[IO.File]::WriteAllLines((Join-Path $out "$label keys.txt"), [string[]](@("WEEK $Monday $Reporter") + $keys), $utf8)

$noRegion = ($rows | Where-Object { $_.country -eq 'SE' -and -not $_.region }).Count
$other = ($rows | Where-Object { $_.group -eq 'Other' } | ForEach-Object { $_.typ } | Sort-Object -Unique) -join '; '
"$label  lists $($lists.Count)  rows $($rows.Count)  companies $($keys.Count)  skipped (no org.nr or lead id) $skipped"
"no region: $noRegion rows"
"type Other: $other"
"keys: reports\data\$label keys.txt"
