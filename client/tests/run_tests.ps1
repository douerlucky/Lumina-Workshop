#requires -Version 5.1
<#
.SYNOPSIS
  Lumina's Workshop - offline headless QA entry point (strict-capable).

.DESCRIPTION
  Runs the full offline verification chain and returns a non-zero exit code on
  any failure:

    1. Six stage scenes, each in a fresh headless Godot process, scanning the
       engine log for SCRIPT ERROR / ERROR / Parse Error.
    2. `res://tests/run_all.gd` - in-process functional + E2E suite
       (scene nodes, StageFlow/registry, InputMap, LampPanel Enter/IME, stage
       3/4 E2E, stage 5/6 rules & branches, TaskBook integration, scene chain).
       The suite swaps ApiClient onto an offline stub: no Flask, no LLM,
       no network. Timers/tweens run in simulated time via `--fixed-fps 60`.
    3. `res://tests/test_task_book.gd` (standalone TaskBook self-test) when
       present - run as an independent process.

  Strict semantics (`-Strict`, used for final acceptance):
    * Every part is required. `-SkipSceneSmoke` or `-SkipTaskBookScript` with
      `-Strict` is a FAIL; a missing `client/tests/test_task_book.gd` is a FAIL.
    * run_all must report PASS>0, FAIL=0, PENDING=0, SKIP=0 and a valid JSON
      report; `--fixed-fps 60` is verified by run_all (simulated-time probe).
      (P1-7 retired the stale PENDING scaffolding: former PENDING checks are
      hard assertions and the harness no longer offers a `pending()` helper;
      the counter stays in the summary as 0 for schema compatibility.)
    * test_task_book.gd output must parse as `PASS n / FAIL m`, with FAIL=0 and
      PASS >= -MinTaskBookPass (default 180).
    * Any JSON read / parse / write-back / run_id mismatch is a FAIL.
    * `OVERALL: PASS` is printed only for a complete, all-green run.
      A full run with a skipped/missing part prints `OVERALL: PARTIAL`
      (exit 0 in baseline mode; FAIL under -Strict).
      `-Only <substr>` is an explicit partial run: scene smoke and the TaskBook
      script are not selected; it prints `OVERALL: PARTIAL` and exits 0 when the
      selected run_all modules pass. It is never reported as `OVERALL: PASS`.

  Unified report (`-JsonOut`, default builds/tests/qa_client_tests.json):
    Top-level keys `godot`, `fixed_fps`, `timestamp`, `summary`, `results` keep
    the previous run_all schema. P1-7 adds `schema_version`, `generated_at`,
    `mode`, `strict`, `only`, `run_id`, `modules`, `run_all`, `scene_smoke`,
    `task_book` and `overall` (status = pass|partial|fail, full, accepted,
    exit_code, parts, missing_parts, strict_failures).

  Logs and a JSON report are written under `builds/tests/`.

  Godot resolution order: `-Godot <path>` > `$env:GODOT_BIN` > PATH
  (`godot` / `godot4` / `godot-console`) > common install locations
  (`~/Downloads`, `~/Desktop`, `Program Files`, scoop). If no executable can be
  resolved, the script exits with code 2 and explains how to set `GODOT_BIN`.

.PARAMETER Godot
  Godot console executable. Optional: when omitted, `$env:GODOT_BIN`, PATH and
  common install locations are tried in that order.

.PARAMETER Strict
  Acceptance mode: all parts required, no SKIP tolerance, TaskBook output
  validated, fixed-fps verified. See the description above.

.PARAMETER Only
  Run only run_all modules whose path contains this substring (partial run:
  scene smoke and the TaskBook script are not selected). Zero matches is a FAIL.

.PARAMETER JsonOut
  Unified JSON report path. Default builds/tests/qa_client_tests.json.
  Relative paths resolve against the repository root.

.PARAMETER SkipSceneSmoke
  Skip step 1 (baseline: partial run; -Strict: FAIL).

.PARAMETER SkipTaskBookScript
  Skip step 3 (baseline: partial run; -Strict: FAIL).

.PARAMETER TimeoutSeconds
  Timeout for the run_all.gd process (default 300).

.PARAMETER MinTaskBookPass
  Minimum PASS count required from test_task_book.gd under -Strict (default 180).
  Non-strict runs only require PASS > 0 and FAIL = 0.

.PARAMETER LogDir
  Optional log directory override (default builds/tests/qa_logs); useful
  for negative/partial runs that should not overwrite acceptance logs.

.PARAMETER TaskBookScript
  Optional path override for the standalone TaskBook self-test (default
  client/tests/test_task_book.gd); mainly for negative/acceptance checks.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File client/tests/run_tests.ps1

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File client/tests/run_tests.ps1 -Strict

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File client/tests/run_tests.ps1 -Only stage5

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File client/tests/run_tests.ps1 -Only stage3 -SkipSceneSmoke

.NOTES
  Exit codes: 0 = complete PASS or partial PASS (non-strict),
              1 = FAIL, 2 = setup error (Godot/project not found).

  The script is intentionally ASCII-only so Windows PowerShell 5.1 (which
  decodes BOM-less scripts as ANSI) prints the log correctly.
#>
[CmdletBinding()]
param(
    [string]$Godot = '',
    [switch]$Strict,
    [string]$Only = '',
    [string]$JsonOut = '',
    [switch]$SkipSceneSmoke,
    [switch]$SkipTaskBookScript,
    [int]$TimeoutSeconds = 300,
    [int]$MinTaskBookPass = 180,
    [string]$LogDir = '',
    [string]$TaskBookScript = ''
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = (Resolve-Path (Join-Path $scriptDir '..\..')).Path
$clientDir = Join-Path $repoRoot 'client'
$resultsDir = Join-Path $repoRoot 'builds\tests'
if ([string]::IsNullOrWhiteSpace($LogDir)) {
    $logDir = Join-Path $resultsDir 'qa_logs'
} elseif ([System.IO.Path]::IsPathRooted($LogDir)) {
    $logDir = $LogDir
} else {
    $logDir = Join-Path $repoRoot $LogDir
}
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
if ([string]::IsNullOrWhiteSpace($JsonOut)) {
    $JsonOut = Join-Path $resultsDir 'qa_client_tests.json'
} elseif (-not [System.IO.Path]::IsPathRooted($JsonOut)) {
    $JsonOut = Join-Path $repoRoot $JsonOut
}
$JsonOut = [System.IO.Path]::GetFullPath($JsonOut)
$utf8 = New-Object System.Text.UTF8Encoding($false)
$isWindows = ($env:OS -eq 'Windows_NT')
$onlyMode = -not [string]::IsNullOrWhiteSpace($Only)
$strictMode = [bool]$Strict
$runId = [guid]::NewGuid().ToString('N')
$startedUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')

function Write-LogFile {
    param([string]$Path, [string[]]$Lines)
    [System.IO.File]::WriteAllLines($Path, $Lines, $utf8)
}

function Get-GodotSearchRoots {
    $roots = New-Object System.Collections.Generic.List[string]
    $homeDir = $env:USERPROFILE
    if ([string]::IsNullOrWhiteSpace($homeDir)) { $homeDir = $HOME }
    if (-not [string]::IsNullOrWhiteSpace($homeDir)) {
        foreach ($sub in @('Downloads', 'Desktop', 'Documents')) {
            $roots.Add((Join-Path $homeDir $sub))
        }
        if ($isWindows) {
            $roots.Add((Join-Path $homeDir 'scoop\apps\godot\current'))
        } else {
            $roots.Add((Join-Path $homeDir 'Applications'))
        }
    }
    if ($isWindows) {
        foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
            if (-not [string]::IsNullOrWhiteSpace($pf)) { $roots.Add($pf) }
        }
    } else {
        foreach ($dir in @('/Applications', '/opt', '/usr/local/bin')) { $roots.Add($dir) }
    }
    return $roots
}

function Get-GodotCandidateRank {
    param([string]$Path)
    $name = [System.IO.Path]::GetFileName($Path).ToLowerInvariant()
    $text = $Path.ToLowerInvariant()
    $isConsole = $name -like '*console*'
    $is48 = $text -like '*4.8*'
    if ($isWindows) {
        # Prefer Godot 4.8 console builds, then 4.8, then other console builds.
        if ($is48 -and $isConsole) { return 0 }
        if ($is48) { return 1 }
        if ($isConsole) { return 2 }
        return 3
    }
    if ($is48) { return 0 }
    return 1
}

function Get-GodotCandidatesFromRoot {
    param([string]$Root)
    $found = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return $found }
    $entries = @(Get-ChildItem -LiteralPath $Root -Filter 'Godot*' -ErrorAction SilentlyContinue)
    if (-not $isWindows) {
        $entries += @(Get-ChildItem -LiteralPath $Root -Filter 'godot*' -ErrorAction SilentlyContinue)
    }
    foreach ($entry in $entries) {
        if ($entry.PSIsContainer) {
            if ($isWindows) {
                foreach ($pattern in @('*_console.exe', 'Godot*.exe')) {
                    foreach ($file in @(Get-ChildItem -LiteralPath $entry.FullName -Recurse -File -Filter $pattern -Depth 4 -ErrorAction SilentlyContinue)) {
                        $found.Add($file.FullName)
                    }
                }
            } else {
                foreach ($file in @(Get-ChildItem -LiteralPath $entry.FullName -Recurse -File -Filter 'Godot*' -Depth 4 -ErrorAction SilentlyContinue)) {
                    $found.Add($file.FullName)
                }
            }
        } elseif ($isWindows) {
            $name = $entry.Name.ToLowerInvariant()
            if ($name.EndsWith('_console.exe') -or $name.EndsWith('.exe')) {
                $found.Add($entry.FullName)
            }
        } else {
            $name = $entry.Name.ToLowerInvariant()
            if (-not ($name.EndsWith('.zip') -or $name.EndsWith('.tar.gz') -or $name.EndsWith('.xz') -or $name.EndsWith('.7z'))) {
                $found.Add($entry.FullName)
            }
        }
    }
    return $found
}

function Resolve-GodotExecutable {
    param([string]$Explicit = '')
    $hint = "Set `$env:GODOT_BIN = 'C:\path\to\Godot_v4.8-stable_win64_console.exe' (or pass -Godot <path>)."
    if (-not [string]::IsNullOrWhiteSpace($Explicit)) {
        $candidate = $Explicit.Trim().Trim('"')
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
        if ($candidate -notmatch '[\\/]') {
            $cmd = @(Get-Command -Name $candidate -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
            if ($cmd) { return $cmd.Source }
        }
        throw "Godot executable not found: $candidate (from -Godot). $hint"
    }
    $envBin = $env:GODOT_BIN
    if (-not [string]::IsNullOrWhiteSpace($envBin)) {
        $candidate = $envBin.Trim().Trim('"')
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
        if ($candidate -notmatch '[\\/]') {
            $cmd = @(Get-Command -Name $candidate -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
            if ($cmd) { return $cmd.Source }
        }
        throw "Godot executable not found: $candidate (from GODOT_BIN). $hint"
    }
    foreach ($name in @('godot', 'godot4', 'godot-console')) {
        $cmd = @(Get-Command -Name $name -CommandType Application -ErrorAction SilentlyContinue) | Select-Object -First 1
        if ($cmd) { return $cmd.Source }
    }
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($root in (Get-GodotSearchRoots)) {
        foreach ($candidate in (Get-GodotCandidatesFromRoot -Root $root)) {
            if (-not $candidates.Contains($candidate)) { $candidates.Add($candidate) }
        }
    }
    if ($candidates.Count -gt 0) {
        $ranked = @($candidates | Sort-Object -Property @{ Expression = { Get-GodotCandidateRank -Path $_ } }, @{ Expression = { $_ } })
        return $ranked[0]
    }
    throw "No Godot executable found. Install Godot 4.8 (console build on Windows), add it to PATH, or pass -Godot <path>. $hint"
}

function Invoke-GodotCapture {
    param(
        [string[]]$Arguments,
        [string]$LogPath,
        [int]$Timeout = 300
    )
    $argLine = ($Arguments | ForEach-Object {
        if ($_ -match '\s') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' '
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Godot
    $psi.Arguments = $argLine
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $finished = $proc.WaitForExit($Timeout * 1000)
    if (-not $finished) {
        try { $proc.Kill() } catch {}
        $stdout = ''
        $stderr = ''
        try { $stdout = $stdoutTask.GetAwaiter().GetResult() } catch {}
        try { $stderr = $stderrTask.GetAwaiter().GetResult() } catch {}
        $combined = @($stdout, $stderr) -join "`n"
        Write-LogFile -Path $LogPath -Lines ($combined -split "`r?`n")
        return [pscustomobject]@{ ExitCode = 124; Output = $combined; TimedOut = $true }
    }
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $combined = $stdout
    if (-not [string]::IsNullOrWhiteSpace($stderr)) {
        $combined = $combined + "`n" + $stderr
    }
    Write-LogFile -Path $LogPath -Lines ($combined -split "`r?`n")
    return [pscustomobject]@{ ExitCode = $proc.ExitCode; Output = $combined; TimedOut = $false }
}

function Get-EngineIssues {
    param([string]$Text)
    $issues = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match '^\s*(SCRIPT ERROR|USER SCRIPT ERROR|ERROR|USER ERROR|Parse Error|Failed to load script|Cannot open file|Failed loading resource)') {
            $issues.Add($line.Trim())
        } elseif ($line -match '^\s*WARNING\s*:') {
            $warnings.Add($line.Trim())
        }
    }
    return [pscustomobject]@{ Issues = $issues; Warnings = $warnings }
}

function Get-MatchInt {
    param([string]$Text, [string]$Pattern, [int]$Group = 1, [int]$Default = -1)
    $match = [regex]::Match($Text, $Pattern)
    if (-not $match.Success) { return $Default }
    try { return [int]$match.Groups[$Group].Value } catch { return $Default }
}

function Get-MatchText {
    param([string]$Text, [string]$Pattern, [int]$Group = 1, [string]$Default = '')
    $match = [regex]::Match($Text, $Pattern)
    if (-not $match.Success) { return $Default }
    return $match.Groups[$Group].Value
}

# ============================================================
#  Global run state
# ============================================================
$strictFailures = New-Object System.Collections.Generic.List[string]
$reportLines = New-Object System.Collections.Generic.List[string]
$scenePart = [ordered]@{
    selected = $false; ran = $false; skipped = $false; skip_reason = ''
    total = 6; pass = 0; fail = 0; ok = $false; scenes = @()
}
$taskbookPart = [ordered]@{
    selected = $false; ran = $false; skipped = $false; skip_reason = ''
    present = $false; pass = 0; fail = 0; parsed = $false; ok = $false
    min_pass_required = $MinTaskBookPass; exit_code = -1; timed_out = $false
    engine_issues = @(); error = ''
}
$runAllPart = [ordered]@{
    ok = $false; exit_code = -1; timed_out = $false; json_ok = $false; json_error = ''
    summary_consistent = $false; summary = $null; only = $Only
    modules_total = 0; modules_selected = 0; modules_executed = 0
    engine_issues = @(); engine_warnings = @(); run_id = ''; fixed_fps = $false
}
$runAllJson = $null
$jsonReadOk = $false
$jsonError = ''
$runAllOutput = ''
$runAllExit = -1
$runAllTimedOut = $false
$runAllEngineIssues = New-Object System.Collections.Generic.List[string]
$runAllEngineWarnings = New-Object System.Collections.Generic.List[string]

try {
    $Godot = Resolve-GodotExecutable -Explicit $Godot
} catch {
    Write-Host "FAIL: $($_.Exception.Message)"
    exit 2
}

Write-Host "============================================================"
Write-Host " Lumina's Workshop - offline QA (headless)"
Write-Host "============================================================"
Write-Host "Godot     : $Godot"
Write-Host "Repo      : $repoRoot"
Write-Host "Mode      : $(if ($strictMode) { 'STRICT (all parts required; SKIP => FAIL)' } else { 'baseline (skips => PARTIAL; full green => PASS)' })"
if ($onlyMode) { Write-Host "Only      : $Only (partial run: scene smoke + TaskBook script not selected)" }
Write-Host "Run id    : $runId"
Write-Host "JSON out  : $JsonOut"
Write-Host "Logs      : $logDir"
if (-not (Test-Path -LiteralPath $Godot)) {
    Write-Host "FAIL: Godot executable not found: $Godot"
    exit 2
}
if (-not (Test-Path -LiteralPath (Join-Path $clientDir 'project.godot'))) {
    Write-Host "FAIL: client/project.godot not found under $repoRoot"
    exit 2
}
$listener = Get-NetTCPConnection -LocalPort 5000 -State Listen -ErrorAction SilentlyContinue
if ($listener) {
    Write-Host "NOTE: port 5000 is currently in use; offline tests are unaffected (ApiClient is stubbed)."
}

# ---------- strict preconditions for explicit skip flags ----------
if ($strictMode -and $SkipSceneSmoke) {
    $strictFailures.Add("-SkipSceneSmoke is not allowed with -Strict (scene smoke is required for acceptance)")
}
if ($strictMode -and $SkipTaskBookScript) {
    $strictFailures.Add("-SkipTaskBookScript is not allowed with -Strict (test_task_book.gd is required for acceptance)")
}

# ---------- 1. six scene smoke runs (fresh process each) ----------
$scenes = @(
    @{ Id = 'swan_lake';        Path = 'res://scenes/stages/swan_lake/swan_lake.tscn' },
    @{ Id = 'alchemy_table';    Path = 'res://scenes/stages/alchemy_table/alchemy_table.tscn' },
    @{ Id = 'ruin_shrine';      Path = 'res://scenes/stages/ruin_shrine/ruin_stage.tscn' },
    @{ Id = 'flower_garden';     Path = 'res://scenes/stages/flower_garden/flower_garden.tscn' },
    @{ Id = 'context_archive';  Path = 'res://scenes/stages/context_archive/context_archive.tscn' },
    @{ Id = 'starlight_festival'; Path = 'res://scenes/stages/starlight_festival/starlight_festival.tscn' }
)
$sceneSelected = (-not $SkipSceneSmoke) -and (-not $onlyMode)
$scenePart.selected = $sceneSelected
$scenePart.total = $scenes.Count
$sceneEntries = New-Object System.Collections.Generic.List[object]
Write-Host ""
Write-Host "---- 1/3 Scene smoke (fresh headless process per scene) ----"
if ($onlyMode) {
    $scenePart.skipped = $true
    $scenePart.skip_reason = 'only'
    Write-Host "SKIP  scene smoke (-Only partial run: scene smoke not selected)"
    $reportLines.Add("scene_smoke: SKIPPED (-Only partial run)")
} elseif ($SkipSceneSmoke) {
    $scenePart.skipped = $true
    $scenePart.skip_reason = 'skip-flag'
    Write-Host "SKIP  scene smoke (-SkipSceneSmoke)"
    $reportLines.Add("scene_smoke: SKIPPED (-SkipSceneSmoke)")
} else {
    $scenePart.ran = $true
    $scenePass = 0
    $sceneFail = 0
    foreach ($scene in $scenes) {
        $logPath = Join-Path $logDir ("scene_{0}.log" -f $scene.Id)
        $res = Invoke-GodotCapture -Arguments @(
            '--headless', '--fixed-fps', '60', '--path', $clientDir,
            '--quit-after', '30', $scene.Path
        ) -LogPath $logPath -Timeout 90
        $scan = Get-EngineIssues -Text $res.Output
        $ok = ($res.ExitCode -eq 0) -and ($scan.Issues.Count -eq 0) -and (-not $res.TimedOut)
        if ($ok) {
            $scenePass++
            $suffix = if ($scan.Warnings.Count -gt 0) { " ($($scan.Warnings.Count) warning(s))" } else { '' }
            Write-Host ("PASS  scene {0}{1}" -f $scene.Id, $suffix)
        } else {
            $sceneFail++
            Write-Host ("FAIL  scene {0}  exit={1} timedOut={2}" -f $scene.Id, $res.ExitCode, $res.TimedOut)
            if ($scan.Issues.Count -gt 0) {
                Write-Host ("      issues: " + ($scan.Issues | Select-Object -First 5 | Out-String).Trim())
            }
            if ($res.TimedOut) { Write-Host "      timed out" }
        }
        if ($scan.Warnings.Count -gt 0) {
            Write-Host ("      warnings (" + $scan.Warnings.Count + "): " + (($scan.Warnings | Select-Object -First 3) -join ' | '))
        }
        $sceneEntries.Add([ordered]@{
            id = $scene.Id
            path = $scene.Path
            ok = $ok
            exit_code = $res.ExitCode
            timed_out = [bool]$res.TimedOut
            issues = @($scan.Issues)
            warnings = @($scan.Warnings)
        })
    }
    $scenePart.pass = $scenePass
    $scenePart.fail = $sceneFail
    $scenePart.ok = ($sceneFail -eq 0)
    $scenePart.scenes = $sceneEntries.ToArray()
    $reportLines.Add("scene_smoke: PASS=$scenePass FAIL=$sceneFail")
}
if (-not $scenePart.ran) {
    $scenePart.ok = $false
    $scenePart.scenes = @()
}

# ---------- 2. main in-process suite ----------
Write-Host ""
Write-Host "---- 2/3 Functional + E2E suite (run_all.gd) ----"
$suiteArgs = @(
    '--headless', '--fixed-fps', '60', '--path', $clientDir,
    '--script', 'res://tests/run_all.gd', '--'
)
if ($strictMode) { $suiteArgs += '--strict' }
if ($onlyMode) { $suiteArgs += "--only=$Only" }
$suiteArgs += "--json=$JsonOut"
$suiteArgs += "--run-id=$runId"
$suiteLog = Join-Path $logDir 'run_all.log'
$suite = Invoke-GodotCapture -Arguments $suiteArgs -LogPath $suiteLog -Timeout $TimeoutSeconds
$runAllOutput = [string]$suite.Output
$runAllExit = [int]$suite.ExitCode
$runAllTimedOut = [bool]$suite.TimedOut
Write-Host $suite.Output
$suiteScan = Get-EngineIssues -Text $suite.Output
foreach ($issue in $suiteScan.Issues) { $runAllEngineIssues.Add($issue) }
foreach ($warning in $suiteScan.Warnings) { $runAllEngineWarnings.Add($warning) }

# --- read + validate run_all JSON report ---
$jsonValidateErrors = New-Object System.Collections.Generic.List[string]
if (-not (Test-Path -LiteralPath $JsonOut -PathType Leaf)) {
    $jsonError = "run_all JSON report not found at $JsonOut"
    $jsonValidateErrors.Add($jsonError)
} else {
    try {
        $rawJson = Get-Content -LiteralPath $JsonOut -Raw -Encoding UTF8
        $runAllJson = $rawJson | ConvertFrom-Json
        $jsonReadOk = $true
    } catch {
        $jsonError = "could not read/parse run_all JSON report: $($_.Exception.Message)"
        $jsonValidateErrors.Add($jsonError)
        $runAllJson = $null
    }
}
if ($jsonReadOk -and $null -eq $runAllJson) {
    $jsonError = "run_all JSON report parsed to null"
    $jsonValidateErrors.Add($jsonError)
    $jsonReadOk = $false
}
if ($jsonReadOk) {
    $topNames = @($runAllJson.PSObject.Properties | ForEach-Object { $_.Name })
    foreach ($requiredName in @('godot', 'fixed_fps', 'timestamp', 'summary', 'results', 'modules', 'run_id', 'only', 'strict', 'modules_total', 'modules_selected', 'modules_executed')) {
        if ($topNames -notcontains $requiredName) {
            $jsonValidateErrors.Add("run_all JSON missing top-level field '$requiredName'")
        }
    }
    if ($jsonValidateErrors.Count -eq 0) {
        if ([string]$runAllJson.run_id -ne $runId) {
            $jsonValidateErrors.Add("run_id mismatch (expected $runId, got '$($runAllJson.run_id)') - stale or foreign JSON report")
        }
        if ([bool]$runAllJson.strict -ne $strictMode) {
            $jsonValidateErrors.Add("strict flag mismatch (expected $strictMode, got $($runAllJson.strict))")
        }
        if ([string]$runAllJson.only -ne $Only) {
            $jsonValidateErrors.Add("only value mismatch (expected '$Only', got '$($runAllJson.only)')")
        }
        if (-not [bool]$runAllJson.fixed_fps) {
            $jsonValidateErrors.Add("run_all reports fixed_fps=false (accelerated simulated time was not active)")
        }
        $sum = $runAllJson.summary
        if ($null -eq $sum) {
            $jsonValidateErrors.Add("run_all JSON summary is null")
        } else {
            $sumNames = @($sum.PSObject.Properties | ForEach-Object { $_.Name })
            foreach ($requiredName in @('strict', 'pass', 'fail', 'pending', 'skip', 'effective_failures')) {
                if ($sumNames -notcontains $requiredName) {
                    $jsonValidateErrors.Add("run_all summary missing field '$requiredName'")
                }
            }
            if ($sumNames -contains 'pass' -and $sumNames -contains 'fail' -and $sumNames -contains 'pending' -and $sumNames -contains 'skip') {
                $resultsArray = @($runAllJson.results)
                $expectedTotal = [int]$sum.pass + [int]$sum.fail + [int]$sum.pending + [int]$sum.skip
                if ($resultsArray.Count -ne $expectedTotal) {
                    $jsonValidateErrors.Add("results count ($($resultsArray.Count)) != pass+fail+pending+skip ($expectedTotal)")
                }
            }
        }
        $modulesArray = @($runAllJson.modules)
        $selectedCount = 0
        $executedCount = 0
        $modulePass = 0
        $moduleFail = 0
        $modulePending = 0
        $moduleSkip = 0
        foreach ($module in $modulesArray) {
            if ([bool]$module.selected) { $selectedCount++ }
            if ([bool]$module.executed) {
                $executedCount++
                $modulePass += [int]$module.pass
                $moduleFail += [int]$module.fail
                $modulePending += [int]$module.pending
                $moduleSkip += [int]$module.skip
            }
            if ($onlyMode -and [bool]$module.selected -and ([string]$module.path -notlike "*$Only*")) {
                $jsonValidateErrors.Add("selected module '$($module.path)' does not match --only=$Only")
            }
        }
        if ($selectedCount -ne [int]$runAllJson.modules_selected) {
            $jsonValidateErrors.Add("modules_selected ($($runAllJson.modules_selected)) != selected entries ($selectedCount)")
        }
        if ($executedCount -ne [int]$runAllJson.modules_executed) {
            $jsonValidateErrors.Add("modules_executed ($($runAllJson.modules_executed)) != executed entries ($executedCount)")
        }
        if ($executedCount -ne $selectedCount) {
            $jsonValidateErrors.Add("executed modules ($executedCount) != selected modules ($selectedCount)")
        }
        if ($selectedCount -lt 1) {
            $jsonValidateErrors.Add("no module was selected/executed")
        }
        if ([int]$runAllJson.modules_total -ne $modulesArray.Count) {
            $jsonValidateErrors.Add("modules_total ($($runAllJson.modules_total)) != modules array count ($($modulesArray.Count))")
        }
        if ($null -ne $runAllJson.summary -and $executedCount -gt 0) {
            if ($modulePass -ne [int]$runAllJson.summary.pass -or $moduleFail -ne [int]$runAllJson.summary.fail -or $modulePending -ne [int]$runAllJson.summary.pending -or $moduleSkip -ne [int]$runAllJson.summary.skip) {
                $jsonValidateErrors.Add("per-module counts (P=$modulePass F=$moduleFail PEND=$modulePending S=$moduleSkip) != summary counts")
            }
        }
    }
}

# --- parse machine-readable lines from run_all stdout and cross-check JSON ---
$qaSummaryLine = Get-MatchText -Text $runAllOutput -Pattern '(?m)^QA_SUMMARY:\s*(.+)$' -Group 1 -Default ''
$qaResultLine = Get-MatchText -Text $runAllOutput -Pattern '(?m)^QA_RESULT:\s*(PASS|FAIL)\s+exit=(\d+)' -Group 0 -Default ''
$qaResultStatus = Get-MatchText -Text $runAllOutput -Pattern '(?m)^QA_RESULT:\s*(PASS|FAIL)\s+exit=(\d+)' -Group 1 -Default ''
$qaResultExit = Get-MatchInt -Text $runAllOutput -Pattern '(?m)^QA_RESULT:\s*(PASS|FAIL)\s+exit=(\d+)' -Group 2 -Default -1
$summaryConsistent = $false
if ([string]::IsNullOrWhiteSpace($qaSummaryLine)) {
    $jsonValidateErrors.Add("run_all stdout is missing the QA_SUMMARY line")
} elseif ($jsonReadOk -and $null -ne $runAllJson) {
    $linePass = Get-MatchInt -Text $qaSummaryLine -Pattern 'pass=(\d+)' -Default -1
    $lineFail = Get-MatchInt -Text $qaSummaryLine -Pattern 'fail=(\d+)' -Default -1
    $linePending = Get-MatchInt -Text $qaSummaryLine -Pattern 'pending=(\d+)' -Default -1
    $lineSkip = Get-MatchInt -Text $qaSummaryLine -Pattern 'skip=(\d+)' -Default -1
    $lineEffective = Get-MatchInt -Text $qaSummaryLine -Pattern 'effective_failures=(\d+)' -Default -1
    $lineSelected = Get-MatchInt -Text $qaSummaryLine -Pattern 'modules_selected=(\d+)' -Default -1
    $lineExecuted = Get-MatchInt -Text $qaSummaryLine -Pattern 'modules_executed=(\d+)' -Default -1
    $lineStrict = Get-MatchText -Text $qaSummaryLine -Pattern 'strict=(\w+)' -Default ''
    $lineJsonOk = Get-MatchText -Text $qaSummaryLine -Pattern 'json_ok=(\w+)' -Default ''
    $lineRunId = Get-MatchText -Text $qaSummaryLine -Pattern 'run_id=(\S*)' -Default ''
    $sum = $runAllJson.summary
    if ($null -eq $sum) {
        $jsonValidateErrors.Add("cannot cross-check QA_SUMMARY without summary")
    } else {
        if ($linePass -ne [int]$sum.pass -or $lineFail -ne [int]$sum.fail -or $linePending -ne [int]$sum.pending -or $lineSkip -ne [int]$sum.skip -or $lineEffective -ne [int]$sum.effective_failures) {
            $jsonValidateErrors.Add("QA_SUMMARY counts (P=$linePass F=$lineFail PEND=$linePending S=$lineSkip EFF=$lineEffective) != JSON summary")
        }
        if ($lineSelected -ne [int]$runAllJson.modules_selected -or $lineExecuted -ne [int]$runAllJson.modules_executed) {
            $jsonValidateErrors.Add("QA_SUMMARY module counts (sel=$lineSelected exec=$lineExecuted) != JSON")
        }
        if ($lineStrict -ne ([string]$strictMode).ToLowerInvariant()) {
            $jsonValidateErrors.Add("QA_SUMMARY strict='$lineStrict' != '$strictMode'")
        }
        if ($lineRunId -ne $runId) {
            $jsonValidateErrors.Add("QA_SUMMARY run_id='$lineRunId' != '$runId'")
        }
        if ($lineJsonOk -ne 'true') {
            $jsonValidateErrors.Add("run_all reported json_ok=$lineJsonOk (its own JSON write/verify failed)")
        }
        $summaryConsistent = ($jsonValidateErrors.Count -eq 0)
    }
    # per-module QA_MODULE lines
    $moduleLineMatches = [regex]::Matches($runAllOutput, '(?m)^QA_MODULE:\s+name=(\S+)\s+pass=(\d+)\s+fail=(\d+)\s+pending=(\d+)\s+skip=(\d+)\s+effective_failures=(\d+)')
    $executedModules = @($runAllJson.modules | Where-Object { $_.executed })
    if ($moduleLineMatches.Count -ne $executedModules.Count) {
        $jsonValidateErrors.Add("QA_MODULE lines ($($moduleLineMatches.Count)) != executed modules ($($executedModules.Count))")
    }
}
if ([string]::IsNullOrWhiteSpace($qaResultLine)) {
    $jsonValidateErrors.Add("run_all stdout is missing the QA_RESULT line")
} else {
    if ($qaResultExit -ne $runAllExit) {
        $jsonValidateErrors.Add("QA_RESULT exit=$qaResultExit != process exit=$runAllExit")
    }
    $expectedQaResult = if ($runAllExit -eq 0) { 'PASS' } else { 'FAIL' }
    if ($qaResultStatus -ne $expectedQaResult) {
        $jsonValidateErrors.Add("QA_RESULT status '$qaResultStatus' inconsistent with exit=$runAllExit")
    }
}

$runAllJsonOk = ($jsonValidateErrors.Count -eq 0)
if ($jsonValidateErrors.Count -gt 0) {
    foreach ($message in $jsonValidateErrors) { Write-Host "FAIL  run_all JSON/machine-summary: $message" }
}
$summaryPass = 0
$summaryFail = 0
$summaryPending = 0
$summarySkip = 0
$summaryEffective = 0
$suiteSummary = 'unavailable'
if ($jsonReadOk -and $null -ne $runAllJson -and $null -ne $runAllJson.summary) {
    $summaryPass = [int]$runAllJson.summary.pass
    $summaryFail = [int]$runAllJson.summary.fail
    $summaryPending = [int]$runAllJson.summary.pending
    $summarySkip = [int]$runAllJson.summary.skip
    $summaryEffective = [int]$runAllJson.summary.effective_failures
    $suiteSummary = "PASS=$summaryPass FAIL=$summaryFail PENDING=$summaryPending SKIP=$summarySkip effectiveFailures=$summaryEffective"
}
$suiteOk = ($runAllExit -eq 0) -and (-not $runAllTimedOut) -and ($suiteScan.Issues.Count -eq 0) -and $runAllJsonOk -and ($summaryFail -eq 0) -and ($summaryEffective -eq 0)
if ($jsonReadOk -and $null -ne $runAllJson -and $null -ne $runAllJson.summary) {
    if ($strictMode) {
        if ($summaryPending -ne 0) {
            Write-Host "FAIL  run_all: PENDING=$summaryPending is not allowed under -Strict"
            $suiteOk = $false
        }
        if ($summarySkip -ne 0) {
            Write-Host "FAIL  run_all: SKIP=$summarySkip is not allowed in the offline strict suite"
            $suiteOk = $false
        }
    }
}
if ($suiteScan.Issues.Count -gt 0) {
    Write-Host ("      engine issues: " + (($suiteScan.Issues | Select-Object -First 5) -join ' | '))
}
if ($suiteScan.Warnings.Count -gt 0) {
    Write-Host ("      engine warnings (" + $suiteScan.Warnings.Count + "): " + (($suiteScan.Warnings | Select-Object -First 3) -join ' | '))
}
if ($suiteOk) {
    Write-Host "PASS  run_all.gd  ($suiteSummary)"
} else {
    Write-Host ("FAIL  run_all.gd  exit={0} timedOut={1} jsonOk={2}  ({3})" -f $runAllExit, $runAllTimedOut, $runAllJsonOk, $suiteSummary)
}
$reportLines.Add("run_all: $suiteSummary exit=$runAllExit jsonOk=$runAllJsonOk")

$runAllPart.ok = $suiteOk
$runAllPart.exit_code = $runAllExit
$runAllPart.timed_out = $runAllTimedOut
$runAllPart.json_ok = $runAllJsonOk
$runAllPart.json_error = ($jsonValidateErrors -join '; ')
$runAllPart.summary_consistent = $summaryConsistent
$runAllPart.summary = if ($null -ne $runAllJson -and $null -ne $runAllJson.summary) { $runAllJson.summary } else { $null }
$runAllPart.engine_issues = @($suiteScan.Issues)
$runAllPart.engine_warnings = @($suiteScan.Warnings)
if ($jsonReadOk -and $null -ne $runAllJson) {
    $runAllPart.modules_total = [int]$runAllJson.modules_total
    $runAllPart.modules_selected = [int]$runAllJson.modules_selected
    $runAllPart.modules_executed = [int]$runAllJson.modules_executed
    $runAllPart.run_id = [string]$runAllJson.run_id
    $runAllPart.fixed_fps = [bool]$runAllJson.fixed_fps
}

# ---------- 3. TaskBook standalone script ----------
Write-Host ""
Write-Host "---- 3/3 TaskBook standalone test (client/tests/test_task_book.gd) ----"
if ([string]::IsNullOrWhiteSpace($TaskBookScript)) {
    $taskbookTest = Join-Path $scriptDir 'test_task_book.gd'
} elseif ([System.IO.Path]::IsPathRooted($TaskBookScript)) {
    $taskbookTest = $TaskBookScript
} else {
    $taskbookTest = Join-Path $repoRoot $TaskBookScript
}
$taskbookPresent = Test-Path -LiteralPath $taskbookTest -PathType Leaf
$taskbookPart.present = $taskbookPresent
$taskbookPart.selected = (-not $onlyMode) -and (-not $SkipTaskBookScript)
$tbOutput = ''
$tbExit = -1
$tbTimedOut = $false
$tbScan = $null
$tbPass = -1
$tbFail = -1
$tbParsed = $false
$tbParseError = ''
if ($SkipTaskBookScript) {
    $taskbookPart.skipped = $true
    $taskbookPart.skip_reason = 'skip-flag'
    if ($strictMode) {
        $taskbookPart.ok = $false
        Write-Host "FAIL  test_task_book.gd: -SkipTaskBookScript is not allowed under -Strict"
    } else {
        $taskbookPart.ok = $true
        Write-Host "SKIP  test_task_book.gd (-SkipTaskBookScript)"
    }
    $reportLines.Add("task_book_script: SKIPPED (-SkipTaskBookScript)")
} elseif ($onlyMode) {
    $taskbookPart.skipped = $true
    $taskbookPart.skip_reason = 'only'
    $taskbookPart.ok = $true
    Write-Host "SKIP  test_task_book.gd (-Only partial run: TaskBook script not selected)"
    $reportLines.Add("task_book_script: SKIPPED (-Only partial run)")
} elseif (-not $taskbookPresent) {
    $taskbookPart.skipped = $true
    $taskbookPart.skip_reason = 'missing'
    if ($strictMode) {
        $taskbookPart.ok = $false
        $strictFailures.Add("client/tests/test_task_book.gd is missing (required for full acceptance under -Strict)")
        Write-Host "FAIL  client/tests/test_task_book.gd not found (required under -Strict)"
    } else {
        $taskbookPart.ok = $true
        Write-Host "SKIP  client/tests/test_task_book.gd not found (required for full acceptance)"
    }
    $reportLines.Add("task_book_script: SKIP (not present)")
} else {
    $taskbookPart.ran = $true
    $tbLog = Join-Path $logDir 'test_task_book.log'
    $tb = Invoke-GodotCapture -Arguments @(
        '--headless', '--fixed-fps', '60', '--path', $clientDir,
        '--script', 'res://tests/test_task_book.gd'
    ) -LogPath $tbLog -Timeout 120
    $tbOutput = [string]$tb.Output
    $tbExit = [int]$tb.ExitCode
    $tbTimedOut = [bool]$tb.TimedOut
    Write-Host $tb.Output
    $tbScan = Get-EngineIssues -Text $tb.Output

    # Parse counts: prefer the stable ASCII line, accept the human "PASS n / FAIL m" line,
    # and reject conflicting counts.
    $asciiMatch = [regex]::Match($tbOutput, 'TASKBOOK_SUMMARY:\s*PASS=(\d+)\s+FAIL=(\d+)')
    $humanMatch = [regex]::Match($tbOutput, 'PASS\s+(\d+)\s*/\s*FAIL\s+(\d+)')
    $tbAsciiPass = -1
    $tbAsciiFail = -1
    $tbHumanPass = -1
    $tbHumanFail = -1
    if ($asciiMatch.Success) {
        $tbAsciiPass = [int]$asciiMatch.Groups[1].Value
        $tbAsciiFail = [int]$asciiMatch.Groups[2].Value
    }
    if ($humanMatch.Success) {
        $tbHumanPass = [int]$humanMatch.Groups[1].Value
        $tbHumanFail = [int]$humanMatch.Groups[2].Value
    }
    if ($tbAsciiPass -ge 0) {
        $tbPass = $tbAsciiPass
        $tbFail = $tbAsciiFail
        $tbParsed = $true
    } elseif ($tbHumanPass -ge 0) {
        $tbPass = $tbHumanPass
        $tbFail = $tbHumanFail
        $tbParsed = $true
    } else {
        $tbParseError = "could not parse 'PASS n / FAIL m' (or TASKBOOK_SUMMARY) from test_task_book output"
    }
    if ($tbParsed -and $tbAsciiPass -ge 0 -and $tbHumanPass -ge 0) {
        if ($tbAsciiPass -ne $tbHumanPass -or $tbAsciiFail -ne $tbHumanFail) {
            $tbParseError = "conflicting counts: ASCII line PASS=$tbAsciiPass FAIL=$tbAsciiFail vs human line PASS=$tbHumanPass FAIL=$tbHumanFail"
            $tbParsed = $false
        }
    }

    $tbRunOk = ($tbExit -eq 0) -and (-not $tbTimedOut) -and ($tbScan.Issues.Count -eq 0)
    $tbCountsOk = $tbParsed -and ($tbFail -eq 0) -and ($tbPass -gt 0) -and ([string]::IsNullOrEmpty($tbParseError))
    if ($tbParsed -and $strictMode -and $MinTaskBookPass -gt 0 -and $tbPass -lt $MinTaskBookPass) {
        $tbCountsOk = $false
        $tbParseError = "PASS=$tbPass is below the strict minimum $MinTaskBookPass"
    }
    $tbOk = $tbRunOk -and $tbCountsOk
    $taskbookPart.pass = $tbPass
    $taskbookPart.fail = $tbFail
    $taskbookPart.parsed = $tbParsed
    $taskbookPart.ok = $tbOk
    $taskbookPart.exit_code = $tbExit
    $taskbookPart.timed_out = $tbTimedOut
    $taskbookPart.engine_issues = @($tbScan.Issues)
    $taskbookPart.error = $tbParseError

    if ($tbOk) {
        Write-Host "PASS  test_task_book.gd  (PASS=$tbPass FAIL=$tbFail)"
    } else {
        Write-Host ("FAIL  test_task_book.gd  exit={0} timedOut={1} PASS={2} FAIL={3} parsed={4}" -f $tbExit, $tbTimedOut, $tbPass, $tbFail, $tbParsed)
        if (-not [string]::IsNullOrEmpty($tbParseError)) { Write-Host "      $tbParseError" }
        if ($tbScan.Issues.Count -gt 0) {
            Write-Host ("      engine issues: " + (($tbScan.Issues | Select-Object -First 5) -join ' | '))
        }
    }
    if ($tbScan.Warnings.Count -gt 0) {
        Write-Host ("      engine warnings (" + $tbScan.Warnings.Count + "): " + (($tbScan.Warnings | Select-Object -First 3) -join ' | '))
    }
    $reportLines.Add("task_book_script: PASS=$tbPass FAIL=$tbFail exit=$tbExit ok=$tbOk")
}

# ---------- overall decision ----------
$missingParts = New-Object System.Collections.Generic.List[string]
if (-not [bool]$scenePart.ran) { $missingParts.Add('scene_smoke') }
if (-not [bool]$taskbookPart.ran) { $missingParts.Add('task_book') }
$fullRun = (-not $onlyMode) -and (-not $missingParts.Contains('scene_smoke')) -and (-not $missingParts.Contains('task_book')) -and $runAllJsonOk -and ([int]$runAllPart.modules_selected -eq [int]$runAllPart.modules_total) -and ([int]$runAllPart.modules_executed -eq [int]$runAllPart.modules_total) -and ([int]$runAllPart.modules_total -gt 0)
$sceneOk = (-not [bool]$scenePart.ran) -or [bool]$scenePart.ok
$taskbookOk = (-not [bool]$taskbookPart.ran) -or [bool]$taskbookPart.ok
$overallFailed = (-not $runAllPart.ok) -or (-not $sceneOk) -or (-not $taskbookOk) -or ($strictFailures.Count -gt 0)
$overallStatus = if ($overallFailed) { 'fail' } elseif ($fullRun) { 'pass' } else { 'partial' }
$overallExit = if ($overallFailed) { 1 } else { 0 }

# ---------- unified JSON report (read/write-back failures are FAILs) ----------
$jsonWriteOk = $false
$jsonWriteError = ''
$tmpJson = "$JsonOut.tmp"
$unified = [ordered]@{}
if ($jsonReadOk -and $null -ne $runAllJson) {
    foreach ($prop in $runAllJson.PSObject.Properties) {
        $unified[$prop.Name] = $prop.Value
    }
}
$nowLocal = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
$unified['schema_version'] = 2
$unified['generated_at'] = $nowLocal
$unified['mode'] = if ($strictMode) { 'strict' } else { 'baseline' }
$unified['strict'] = $strictMode
$unified['only'] = $Only
$unified['run_id'] = $runId
if (-not $unified.Contains('godot')) { $unified['godot'] = '' }
if (-not $unified.Contains('fixed_fps')) { $unified['fixed_fps'] = $true }
if (-not $unified.Contains('timestamp')) { $unified['timestamp'] = $nowLocal }
if (-not $unified.Contains('summary')) {
    $unified['summary'] = [ordered]@{ strict = $strictMode; pass = 0; fail = 0; pending = 0; skip = 0; effective_failures = 0 }
}
if (-not $unified.Contains('results')) { $unified['results'] = @() }
$unified['scene_smoke'] = $scenePart
$unified['task_book'] = $taskbookPart
$unified['run_all'] = $runAllPart
$unified['overall'] = [ordered]@{
    status = $overallStatus
    accepted = (-not $overallFailed)
    full = $fullRun
    exit_code = $overallExit
    strict = $strictMode
    partial_reason = if ($fullRun -or $overallFailed) { '' } else { 'missing or not-selected parts: ' + ($missingParts -join ', ') }
    missing_parts = @($missingParts.ToArray())
    strict_failures = @($strictFailures.ToArray())
    parts = [ordered]@{
        scene_smoke = if ([bool]$scenePart.ran) { if ([bool]$scenePart.ok) { 'pass' } else { 'fail' } } else { 'skipped' }
        run_all = if ([bool]$runAllPart.ok) { 'pass' } else { 'fail' }
        task_book = if ([bool]$taskbookPart.ran) { if ([bool]$taskbookPart.ok) { 'pass' } else { 'fail' } } else { 'skipped' }
    }
}
try {
    $jsonText = ($unified | ConvertTo-Json -Depth 12) + "`n"
    [System.IO.File]::WriteAllText($tmpJson, $jsonText, $utf8)
    if (Test-Path -LiteralPath $JsonOut -PathType Leaf) {
        Remove-Item -LiteralPath $JsonOut -Force -ErrorAction Stop
    }
    Move-Item -LiteralPath $tmpJson -Destination $JsonOut -Force -ErrorAction Stop
    $written = Get-Content -LiteralPath $JsonOut -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$written.run_id -ne $runId) { throw "read-back run_id mismatch" }
    if ([string]$written.overall.status -ne $overallStatus) { throw "read-back overall.status mismatch" }
    $jsonWriteOk = $true
} catch {
    $jsonWriteError = $_.Exception.Message
    $jsonWriteOk = $false
    try { if (Test-Path -LiteralPath $tmpJson) { Remove-Item -LiteralPath $tmpJson -Force -ErrorAction SilentlyContinue } } catch {}
    $overallFailed = $true
    $overallStatus = 'fail'
    $overallExit = 1
}

# ---------- summary output ----------
Write-Host ""
Write-Host "======================= RUN SUMMARY ======================="
foreach ($line in $reportLines) { Write-Host $line }
foreach ($failure in $strictFailures) { Write-Host "FAIL  strict: $failure" }
if ($missingParts.Count -gt 0) { Write-Host ("NOT SELECTED / MISSING: " + ($missingParts -join ', ')) }
if (-not $jsonWriteOk) {
    Write-Host "FAIL  unified JSON report could not be written/verified: $jsonWriteError"
} else {
    Write-Host "JSON report : $JsonOut"
}
Write-Host "Logs        : $logDir"
Write-Host "Run id      : $runId"
if ($overallFailed) {
    Write-Host "OVERALL: FAIL"
    exit 1
}
if ($fullRun) {
    Write-Host "OVERALL: PASS"
    exit 0
}
Write-Host ("OVERALL: PARTIAL (not a full acceptance run; missing/not selected: {0})" -f ($missingParts -join ', '))
exit 0
