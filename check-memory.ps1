# candidates: n/a - this repository is the tool's home; it is not a workspace-local script.
# check-memory.ps1 - read-only hygiene check for AGENTS.md and memory\INDEX.md.
#
# Checks:
#   1. line budgets (optional tools\checks\memory-budgets.json, else flags/defaults)
#   2. every backticked path in AGENTS.md / INDEX.md resolves on disk
#   3. memory\*.md files that nothing references (orphans, warning only)
#   4. every tools\*.ps1 declares a "# candidates:" line (optional process gate)
#   5. tool-version ledger rows older than -LedgerMaxDays (default 90)
#   6. dangling R<sec>.<n> rule-id references in AGENTS.md / memory / modes
#
# Exit code: 0 = no errors (warnings allowed), 1 = errors. -Strict makes warnings fatal too.
# Output is ASCII-only on purpose (Windows PowerShell 5.1 decodes non-ASCII source as GBK).
param(
    [string]$Root,
    [int]$MaxAgentsLines = 0,
    [int]$MaxIndexLines = 0,
    [int]$LedgerMaxDays = 0,
    [string]$AgentsFile = 'AGENTS.md',
    [string]$IndexFile = 'memory\INDEX.md',
    [string]$MemoryDir = 'memory',
    [string]$ToolsDir = 'tools',
    [switch]$Strict,
    [switch]$ShowOrphans
)
$ErrorActionPreference = 'Stop'

if (-not $Root) {
    # Public layout keeps this script at the repo root; local layout keeps it under tools\.
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'AGENTS.md')) { $Root = $PSScriptRoot }
    else { $Root = Split-Path -Parent $PSScriptRoot }
}
$Root = (Resolve-Path -LiteralPath $Root).Path
$budgetPath = Join-Path $Root 'tools\checks\memory-budgets.json'
$budget = $null
if (Test-Path -LiteralPath $budgetPath) {
    $budget = Get-Content -LiteralPath $budgetPath -Raw -Encoding UTF8 | ConvertFrom-Json
}
if ($MaxAgentsLines -le 0) { if ($budget) { $MaxAgentsLines = [int]$budget.agents_max_lines } else { $MaxAgentsLines = 150 } }
if ($MaxIndexLines -le 0) { if ($budget) { $MaxIndexLines = [int]$budget.index_max_lines } else { $MaxIndexLines = 50 } }
if ($LedgerMaxDays -le 0) { if ($budget) { $LedgerMaxDays = [int]$budget.tool_version_ledger_max_days } else { $LedgerMaxDays = 90 } }
$agentsPath = Join-Path $Root $AgentsFile
$indexPath = Join-Path $Root $IndexFile
$memDir = Join-Path $Root $MemoryDir

$errors = @()
$warns = @()

function Read-Utf8([string]$p) {
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    return (Get-Content -LiteralPath $p -Raw -Encoding UTF8)
}

function Get-BacktickTokens([string]$text) {
    if (-not $text) { return @() }
    $out = @()
    foreach ($m in [regex]::Matches($text, '`([^`\r\n]+)`')) { $out += $m.Groups[1].Value.Trim() }
    return $out
}

function Test-Target([string]$token) {
    # returns $null when the token is not a path candidate, else $true/$false
    # Backticked tokens often look like "python tools\x.py" or "pwsh -File tools\x.ps1 -Keep 12".
    # Extract the first known-extension, whitespace-free fragment; do not treat commands/flags as paths.
    if ($token -match '([A-Za-z]:)?[^\s`"]*\.(?:md|ps1|psm1|json|txt|exe|yaml|yml|py|mjs|js|cjs)') {
        $token = $Matches[0]
    }
    if ($token -match '[<>*]') { return $null }
    if ($token -match '^/') { return $null }                       # switches: /qn /S /VERYSILENT
    $isAbs = $token -match '^[A-Za-z]:[\\/]'
    $hasSep = $token -match '[\\/]'
    $hasExt = $token -match '\.(md|ps1|psm1|json|txt|exe|yaml|yml|py|mjs|js|cjs)$'
    if (-not $isAbs) {
        # bare names are only checked for documents; a bare "powershell.exe" is a
        # command name, not a path. Executables need a separator or a drive letter.
        $bareDoc = ($token -match '\.(md|ps1|psm1|json|txt|yaml|yml)$') -and (-not $hasSep) -and ($token -notmatch '^\.')
        if (-not ($hasSep -and $hasExt) -and -not $bareDoc) { return $null }
    }
    # known files that live in a repo, not in this workspace
    if ($token -match '^docs[\\/]') { return $null }
    # Generic project-root document names (not a concrete path).
    if ($token -in @('SURVEY.md','ACCEPTANCE.md','STATUS.md','CURRENT.md','BRIEF.md')) { return $null }

    $p = $token -replace '/', '\'
    $p = $p.TrimEnd('\')
    if ($p.StartsWith('.\')) { $p = $p.Substring(2) }

    $cands = @()
    if ($isAbs) {
        $cands += $p
    } else {
        $cands += (Join-Path $Root $p)
        foreach ($sub in @($MemoryDir, 'modes', $ToolsDir, 'projects')) {
            $cands += (Join-Path (Join-Path $Root $sub) $p)
        }
        # Project-root docs (ACCEPTANCE.md / STATUS.md / SURVEY.md) live under projects\<name>\.
        if (-not $hasSep) {
            $projDir = Join-Path $Root 'projects'
            if (Test-Path -LiteralPath $projDir) {
                Get-ChildItem -LiteralPath $projDir -Directory -ErrorAction SilentlyContinue |
                    ForEach-Object { $cands += (Join-Path $_.FullName $p) }
            }
        }
    }
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return $true } }
    return $false
}

Write-Output "[check-memory] root: $Root"

# ---- 1. sizes -------------------------------------------------------------
Write-Output '[1/6] line budgets'
$agentsText = Read-Utf8 $agentsPath
$indexText = Read-Utf8 $indexPath

if (-not $agentsText) { $errors += 'AGENTS.md not found'; Write-Output '  AGENTS.md  MISSING' }
else {
    # Not Get-Content: under powershell.exe 5.1 the default encoding mis-decodes
    # UTF-8 and reports 36 lines for a 110-line file. ReadAllLines is correct in both.
    $n = [IO.File]::ReadAllLines($agentsPath).Count
    if ($n -gt $MaxAgentsLines) { $warns += "AGENTS.md $n lines > $MaxAgentsLines"; $flag = 'OVER' } else { $flag = 'ok' }
    Write-Output ("  AGENTS.md  {0,4} lines  limit {1,4}  {2}" -f $n, $MaxAgentsLines, $flag)
}
if (-not $indexText) { $errors += 'memory\INDEX.md not found'; Write-Output '  INDEX.md   MISSING' }
else {
    $n = [IO.File]::ReadAllLines($indexPath).Count
    if ($n -gt $MaxIndexLines) { $warns += "INDEX.md $n lines > $MaxIndexLines"; $flag = 'OVER' } else { $flag = 'ok' }
    Write-Output ("  INDEX.md   {0,4} lines  limit {1,4}  {2}" -f $n, $MaxIndexLines, $flag)
}

# ---- 2. backticked paths --------------------------------------------------
Write-Output '[2/6] backticked targets'
$tokens = @(Get-BacktickTokens $agentsText) + @(Get-BacktickTokens $indexText)
$checked = 0
$missing = @()
foreach ($t in ($tokens | Sort-Object -Unique)) {
    $r = Test-Target $t
    if ($null -eq $r) { continue }
    $checked++
    if (-not $r) { $missing += $t }
}
foreach ($m in $missing) { $errors += "missing target: $m"; Write-Output "  MISSING  $m" }
Write-Output ("  checked {0} path-like tokens, {1} missing" -f $checked, $missing.Count)

# ---- 3. orphan memory files ----------------------------------------------
Write-Output '[3/6] unreferenced memory files'
$orphans = @()
if (Test-Path -LiteralPath $memDir) {
    $hay = "$agentsText`n$indexText"
    foreach ($f in (Get-ChildItem -LiteralPath $memDir -Filter '*.md' -File)) {
        if ($f.Name -match '^(handoff-|\u89C4\u5219\u4F53\u68C0-)') { continue }   # dated snapshots / generated health reports are one-offs by design
        if ($hay -notmatch [regex]::Escape($f.Name)) { $orphans += $f.Name }
    }
}
if ($orphans.Count -eq 0) { Write-Output '  none' }
else {
    foreach ($o in $orphans) { $warns += "orphan: memory\$o"; Write-Output "  ORPHAN   memory\$o" }
    if (-not $ShowOrphans) { Write-Output '  (orphans are warnings; route them from INDEX.md or delete)' }
}

# ---- 4. tool header declarations ------------------------------------------
Write-Output '[4/6] tool header declarations'
$toolsDir = Join-Path $Root $ToolsDir
$noDecl = @()
if (Test-Path -LiteralPath $toolsDir) {
    foreach ($f in (Get-ChildItem -LiteralPath $toolsDir -Filter '*.ps1' -File)) {
        $head = ([IO.File]::ReadAllLines($f.FullName) | Select-Object -First 25) -join "`n"
        if ($head -notmatch '(?m)^#\s*candidates:') { $noDecl += $f.Name }
    }
}
if ($noDecl.Count -eq 0) { Write-Output '  all declared' }
else {
    foreach ($d in $noDecl) { $errors += "no candidates line: tools\$d"; Write-Output "  NO-DECL  tools\$d" }
}

# ---- 5. stale tool-version ledger -----------------------------------------
Write-Output '[5/6] stale tool version ledger'
$ledgerTools = @('ffmpeg','ffprobe','pwsh','git','powershell.exe','node')
$stale = @()
$ledgerFiles = @()
$ledgerFiles += Get-ChildItem -LiteralPath $Root -Filter '*.md' -File
if (Test-Path -LiteralPath $memDir) {
    $ledgerFiles += Get-ChildItem -LiteralPath $memDir -Filter '*.md' -File
}
foreach ($f in $ledgerFiles) {
    foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
        if ($line -notmatch '^\|') { continue }
        $cols = @(($line.Trim() -replace '^\|','' -replace '\|$','') -split '\|' | ForEach-Object { $_.Trim() })
        if ($cols.Count -lt 4) { continue }
        if ($ledgerTools -notcontains $cols[0]) { continue }
        if ($cols[3] -notmatch '^\d{4}-\d{2}-\d{2}$') {
            $warns += "bad ledger date: $($f.Name): $($cols[0]) => '$($cols[3])'"
            Write-Output "  BAD-DATE  $($f.Name): $($cols[0]) => '$($cols[3])'"
            continue
        }
        try { $d = [datetime]::ParseExact($cols[3], 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } catch { continue }
        if ($d -lt (Get-Date).AddDays(-$LedgerMaxDays)) { $stale += "$($f.Name): $($cols[0]) checked $($cols[3])" }
    }
}
if ($stale.Count -eq 0) { Write-Output "  all fresh (< $LedgerMaxDays days)" }
else { foreach ($s in $stale) { $errors += "stale ledger: $s"; Write-Output "  STALE  $s" } }

# ---- 6. rule-id references ------------------------------------------------
# AGENTS.md defines rules as "**R<sec>.<n> ...**"; rules may also be lowered to
# memory rule-detail markdown as "## R<sec>.<n> ...". A reference is valid if it
# resolves to either source. Added after a section renumber left dangling references.
Write-Output '[6/6] rule-id references'
$defined = @{}
if ($agentsText) {
    foreach ($m in [regex]::Matches($agentsText, '\*\*(R\d+\.\d+)(?:\*\*|\s)')) { $defined[$m.Groups[1].Value] = $true }
}
$detailName = [string]([char]0x89C4) + [char]0x5219 + [char]0x7EC6 + [char]0x5219 + '.md'
$detailPath = Join-Path $memDir $detailName
$detailText = Read-Utf8 $detailPath
if ($detailText) {
    foreach ($m in [regex]::Matches($detailText, '(?m)^##\s+(R\d+\.\d+)\b')) { $defined[$m.Groups[1].Value] = $true }
}
$badRefs = @()
$refFiles = @()
if ($agentsText) { $refFiles += $agentsPath }
$refFiles += @(Get-ChildItem -LiteralPath $memDir -Filter '*.md' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^\u89C4\u5219\u4F53\u68C0-' } | ForEach-Object { $_.FullName })
$modesDir = Join-Path $Root 'modes'
$refFiles += @(Get-ChildItem -LiteralPath $modesDir -Filter '*.md' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
foreach ($f in $refFiles) {
    $t = Read-Utf8 $f
    if (-not $t) { continue }
    $lines = $t -split "`r?`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        foreach ($m in [regex]::Matches($lines[$i], 'R\d+\.\d+')) {
            if (-not $defined.ContainsKey($m.Value)) {
                $rel = $f.Replace($Root + '\', '')
                $badRefs += "$rel :$($i+1) -> $($m.Value)"
            }
        }
    }
}
if ($badRefs.Count -eq 0) { Write-Output ("  {0} ids defined, no dangling refs" -f $defined.Count) }
else {
    foreach ($b in $badRefs) { $errors += "dangling rule id: $b"; Write-Output "  DANGLING  $b" }
}


# ---- summary --------------------------------------------------------------
Write-Output ''

if ($errors.Count -eq 0 -and $warns.Count -eq 0) {
    Write-Output '[check-memory] OK - no errors, no warnings'
    exit 0
}
if ($errors.Count -eq 0) {
    Write-Output ("[check-memory] OK - {0} warning(s)" -f $warns.Count)
    if ($Strict) { exit 1 }
    exit 0
}
Write-Output ("[check-memory] FAILED - {0} error(s), {1} warning(s)" -f $errors.Count, $warns.Count)
exit 1
