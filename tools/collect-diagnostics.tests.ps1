$ErrorActionPreference = 'Stop'

# Self-contained test. It only writes below F:AI	mpopencode and never touches a game
# install, benilla-config, SavedVariables or a running client. It does not launch anything.

$script:Passed = 0
$script:Failed = 0
$testRoot = Join-Path 'F:\AI\tmp\opencode' ('w-collector-test-' + [Guid]::NewGuid().ToString('N'))
$collectorSource = Join-Path $PSScriptRoot 'collect-diagnostics.ps1'

function Write-TestResult {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    if ($Ok) {
        $script:Passed++
        Write-Host "PASS $Name"
    } else {
        $script:Failed++
        if ($Detail) {
            Write-Host "FAIL $Name -- $Detail"
        } else {
            Write-Host "FAIL $Name"
        }
    }
}

function Assert-True {
    param([bool]$Condition, [string]$Name, [string]$Detail = '')
    Write-TestResult -Name $Name -Ok $Condition -Detail $Detail
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Name)
    $ok = [string]$Expected -eq [string]$Actual
    Write-TestResult -Name $Name -Ok $ok -Detail "expected '$Expected', got '$Actual'"
}

function Assert-Throws {
    param([scriptblock]$Action, [string]$Name)
    $threw = $false
    $message = ''
    try {
        & $Action | Out-Null
    } catch {
        $threw = $true
        $message = $_.Exception.Message
    }
    Write-TestResult -Name $Name -Ok $threw -Detail "expected a throw; message was '$message'"
    return $message
}

function New-TestTextFile {
    param([string]$Path, [string]$Text = 'test')
    $parent = Split-Path -Parent $Path
    if ($parent) { [void](New-Item -ItemType Directory -Path $parent -Force) }
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function New-Package {
    param([string]$Root, [string]$Version = 'test')
    $tools = Join-Path $Root 'tools'
    [void](New-Item -ItemType Directory -Path $tools -Force)
    Copy-Item -LiteralPath $collectorSource -Destination (Join-Path $tools 'collect-diagnostics.ps1')
    New-TestTextFile -Path (Join-Path $Root 'release-manifest.json') -Text ('{"format":1,"version":"' + $Version + '","files":[]}')
}

function New-Run {
    param([string]$StateRoot, [string]$Stamp, [string]$Line)
    $run = Join-Path $StateRoot ('Logs\Launcher\' + $Stamp)
    New-TestTextFile -Path (Join-Path $run 'stderr.log') -Text $Line
    New-TestTextFile -Path (Join-Path $run 'launch.txt') -Text 'package_version=test'
    return $run
}

try {
    [void](New-Item -ItemType Directory -Path $testRoot -Force)
    $parseTokens = $null
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($collectorSource, [ref]$parseTokens, [ref]$parseErrors)
    Assert-True ($parseErrors.Count -eq 0) 'collect-diagnostics.ps1 parses' (($parseErrors | ForEach-Object { $_.Message }) -join '; ')

    $oldLocal = $env:LOCALAPPDATA
    $oldHome = $env:BENILLA_HOME
    try {
        # A packaged candidate defaults to the launcher's LocalAppData state root.
        $package = Join-Path $testRoot 'candidate'
        New-Package -Root $package
        $local = Join-Path $testRoot 'localappdata'
        $state = Join-Path $local 'RustWrath\benilla-config'
        $null = New-Run -StateRoot $state -Stamp '20260101-000000-000' -Line 'WARN packaged collector line'
        $env:LOCALAPPDATA = $local
        Remove-Item Env:BENILLA_HOME -ErrorAction SilentlyContinue
        $outDir = Join-Path $testRoot 'report dir'
        [void](New-Item -ItemType Directory -Path $outDir -Force)
        $report = Join-Path $outDir 'packaged.md'
        & (Join-Path $package 'tools\collect-diagnostics.ps1') -OutFile $report | Out-Null
        Assert-True (Test-Path -LiteralPath $report) 'packaged collector writes the report'
        $text = Get-Content -LiteralPath $report -Raw
        Assert-True ($text.Contains($state)) 'packaged report names the LocalAppData state root'
        Assert-True ($text.Contains('- **Total Log Lines Scanned:** 1')) 'packaged report scans the run log'
        $json = [IO.Path]::ChangeExtension($report, '.json')
        $data = Get-Content -LiteralPath $json -Raw | ConvertFrom-Json
        Assert-Equal $state $data.stateRoot 'packaged JSON carries the resolved state root'
        Assert-True (-not $data.flightRecorderSnapshotPredatesRun) 'a snapshot written after the run is not marked stale'

        # The launcher's exit watcher passes -RunDir and no -OutFile. The default report must land
        # beside that run in the resolved state root, not inside the immutable candidate.
        $autoReport = Join-Path $state 'Logs\Launcher\latest-diagnostics.md'
        if (Test-Path -LiteralPath $autoReport) { Remove-Item -LiteralPath $autoReport -Force }
        & (Join-Path $package 'tools\collect-diagnostics.ps1') -RunDir (Join-Path $state 'Logs\Launcher\20260101-000000-000') | Out-Null
        Assert-True (Test-Path -LiteralPath $autoReport) 'a -RunDir invocation without -OutFile writes beside the run'

        # A fallback snapshot from an earlier launch is named as stale, not silently attributed.
        $snapDir = Join-Path $state 'Logs\InteractionDiagnostics'
        $oldSnapshot = Join-Path $snapDir 'interaction-old.jsonl'
        New-TestTextFile -Path $oldSnapshot -Text '{"schema":"rustwrath.interaction-diagnostics.v1","version":1,"run_id":"old","protocol_mode":"wrath_12340","build_git_sha":"test","received":1,"evicted":0,"dropped":0,"upstream_gap_events":0}'
        (Get-Item -LiteralPath $oldSnapshot).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddHours(-2)
        $report = Join-Path $outDir 'packaged-stale.md'
        & (Join-Path $package 'tools\collect-diagnostics.ps1') -OutFile $report | Out-Null
        $text = Get-Content -LiteralPath $report -Raw
        Assert-True ($text.Contains('predates this run')) 'a stale fallback snapshot is called out in the report'
        $data = Get-Content -LiteralPath ([IO.Path]::ChangeExtension($report, '.json')) -Raw | ConvertFrom-Json
        Assert-True ($data.flightRecorderSnapshotPredatesRun) 'the JSON marks the stale fallback snapshot'

        # Relog continuity reads the retained rows: the last end and the post-end journal/item rows.
        $freshSnapshot = Join-Path $snapDir 'interaction-fresh.jsonl'
        $header = '{"schema":"rustwrath.interaction-diagnostics.v1","version":1,"run_id":"fresh","protocol_mode":"wrath_12340","build_git_sha":"test","received":5,"evicted":0,"dropped":0,"upstream_gap_events":0,"session_transition_summaries":["#1 session InWorld"],"frame_stalls":["#2 frame stall: max 150 ms"],"session_reply_health":["#3 session reply queue: depth=0/4096 peak=10 coalesced=0 dropped=0 overflowed=1 closed_pushes=0 delivered=5"]}'
        $rows = @(
            '[1,{"version":1,"elapsed_ms":100,"stage":{"SessionPhase":{"phase":"InWorld","attempt":null,"map_id":0}}}]',
            '[2,{"version":1,"elapsed_ms":200,"stage":{"SessionEnded":{"kind":"Lost"}}}]',
            '[3,{"version":1,"elapsed_ms":300,"stage":{"LoginMilestone":{"attempt":null,"milestone":"WorldAuthenticated"}}}]',
            '[4,{"version":1,"elapsed_ms":400,"stage":"JournalProjection"}]',
            '[5,{"version":1,"elapsed_ms":500,"stage":{"ItemPushResult":{"item_id":123,"count":1}}}]'
        )
        New-TestTextFile -Path $freshSnapshot -Text (($header + [Environment]::NewLine) + ($rows -join [Environment]::NewLine) + [Environment]::NewLine)
        $report = Join-Path $outDir 'packaged-relog.md'
        & (Join-Path $package 'tools\collect-diagnostics.ps1') -OutFile $report | Out-Null
        $text = Get-Content -LiteralPath $report -Raw
        Assert-True ($text.Contains('Relog / Reconnect Evidence')) 'the report has a relog evidence section'
        Assert-True ($text.Contains('last session end: seq=2')) 'the relog section names the last end'
        Assert-True ($text.Contains('kind=Lost')) 'the relog section names the end kind'
        Assert-True ($text.Contains('journal projections=1')) 'the relog section counts journal projections'
        Assert-True ($text.Contains('item pushes=1')) 'the relog section counts item pushes'
        Assert-True ($text.Contains('recorded rows only')) 'the relog section states the evidence limit'
        Assert-True ($text.Contains('## Private-alpha route evidence')) 'the report has the route evidence index'
        Assert-True ($text.Contains('| Candidate identity | no |')) 'the route index names a missing candidate identity'
        Assert-True ($text.Contains('| Login / roster / world | 1 |')) 'the route index counts session transitions'
        Assert-True ($text.Contains('| Reconnect | yes |')) 'the route index names the retained relog end'
        Assert-True ($text.Contains('| Frame stalls | 1 |')) 'the route index counts frame stalls'
        Assert-True ($text.Contains('| Reply-queue overflow | yes |')) 'the route index reads the reply overflow'
        Assert-True ($text.Contains('not a passed route')) 'the route index states the evidence limit'
        $data = Get-Content -LiteralPath ([IO.Path]::ChangeExtension($report, '.json')) -Raw | ConvertFrom-Json
        Assert-True (@($data.relogEvidence).Count -gt 0) 'the JSON carries the relog evidence'

        # -StateHome wins over BENILLA_HOME (the same precedence launch-client.ps1 documents).
        $override = Join-Path $testRoot 'custom-state'
        $null = New-Run -StateRoot $override -Stamp '20260102-000000-000' -Line 'WARN custom state line'
        $env:BENILLA_HOME = $state
        $report = Join-Path $outDir 'custom.md'
        & (Join-Path $package 'tools\collect-diagnostics.ps1') -OutFile $report -StateHome $override | Out-Null
        $data = Get-Content -LiteralPath ([IO.Path]::ChangeExtension($report, '.json')) -Raw | ConvertFrom-Json
        Assert-Equal $override $data.stateRoot '-StateHome overrides BENILLA_HOME'

        # A source checkout still defaults to its own benilla-config.
        $checkout = Join-Path $testRoot 'checkout'
        $null = New-Item -ItemType Directory -Path (Join-Path $checkout 'tools') -Force
        Copy-Item -LiteralPath $collectorSource -Destination (Join-Path $checkout 'tools\collect-diagnostics.ps1')
        New-TestTextFile -Path (Join-Path $checkout 'Cargo.toml') -Text '[workspace]'
        $checkoutState = Join-Path $checkout 'benilla-config'
        $null = New-Run -StateRoot $checkoutState -Stamp '20260103-000000-000' -Line 'WARN checkout line'
        $env:LOCALAPPDATA = Join-Path $testRoot 'unused-localappdata'
        Remove-Item Env:BENILLA_HOME -ErrorAction SilentlyContinue
        $report = Join-Path $outDir 'checkout.md'
        & (Join-Path $checkout 'tools\collect-diagnostics.ps1') -OutFile $report | Out-Null
        $data = Get-Content -LiteralPath ([IO.Path]::ChangeExtension($report, '.json')) -Raw | ConvertFrom-Json
        Assert-Equal $checkoutState $data.stateRoot 'checkout defaults to its own benilla-config'

        # A packaged candidate cannot silently read the wrong root when LOCALAPPDATA is absent.
        Remove-Item Env:LOCALAPPDATA -ErrorAction SilentlyContinue
        Remove-Item Env:BENILLA_HOME -ErrorAction SilentlyContinue
        $message = Assert-Throws { & (Join-Path $package 'tools\collect-diagnostics.ps1') -OutFile (Join-Path $outDir 'missing.md') } 'packaged collector refuses a missing LOCALAPPDATA'
        Assert-True ($message.Contains('pass -StateHome explicitly')) 'the refusal names the explicit override'

        # A relative -StateHome is refused rather than resolved against the current directory.
        $message = Assert-Throws { & (Join-Path $checkout 'tools\collect-diagnostics.ps1') -OutFile (Join-Path $outDir 'relative.md') -StateHome 'relative\state' } 'relative -StateHome is refused'
        Assert-True ($message.Contains('absolute path')) 'the relative-path refusal is explicit'
    } finally {
        if ($null -eq $oldLocal) { Remove-Item Env:LOCALAPPDATA -ErrorAction SilentlyContinue } else { $env:LOCALAPPDATA = $oldLocal }
        if ($null -eq $oldHome) { Remove-Item Env:BENILLA_HOME -ErrorAction SilentlyContinue } else { $env:BENILLA_HOME = $oldHome }
    }
} finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host ''
    Write-Host ("collect-diagnostics tests: {0} passed, {1} failed" -f $script:Passed, $script:Failed)
    if ($script:Failed -gt 0) { exit 1 }
}
