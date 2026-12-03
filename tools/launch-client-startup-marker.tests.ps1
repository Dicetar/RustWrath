$ErrorActionPreference = 'Stop'

# Focused test for the packaged startup-marker predicate. It extracts the function from the real
# launch-client.ps1 (the script cannot be dot-sourced without running a launch), then exercises it
# against temporary run logs. No client, build or game install is touched.

$script:Passed = 0
$script:Failed = 0
$testRoot = Join-Path 'F:\AI\tmp\opencode' ('launch-marker-test-' + [Guid]::NewGuid().ToString('N'))
$launcher = Join-Path $PSScriptRoot 'launch-client.ps1'

function Write-TestResult {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    if ($Ok) {
        $script:Passed++
        Write-Host "PASS $Name"
    } else {
        $script:Failed++
        if ($Detail) { Write-Host "FAIL $Name -- $Detail" } else { Write-Host "FAIL $Name" }
    }
}

try {
    [void](New-Item -ItemType Directory -Path $testRoot -Force)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($launcher, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count -gt 0) {
        throw "launch-client.ps1 does not parse: $($errors[0].Message)"
    }
    Write-TestResult 'launch-client.ps1 parses' $true

    $function = $ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
            $node.Name -eq 'Test-ClientStartupMarker'
    }, $true)
    if ($null -eq $function) { throw 'Test-ClientStartupMarker is missing from launch-client.ps1' }
    . ([scriptblock]::Create($function.Extent.Text))

    $stdoutRun = Join-Path $testRoot 'stdout-run'
    [void](New-Item -ItemType Directory -Path $stdoutRun -Force)
    $stockGlue = 'boot' + [Environment]::NewLine + 'ui_script: stock glue up' + [Environment]::NewLine
    [IO.File]::WriteAllText((Join-Path $stdoutRun 'stdout.log'), $stockGlue, (New-Object System.Text.UTF8Encoding($false)))
    Write-TestResult 'a stock-glue marker in stdout is healthy' (Test-ClientStartupMarker -RunDir $stdoutRun)

    $stderrRun = Join-Path $testRoot 'stderr-run'
    [void](New-Item -ItemType Directory -Path $stderrRun -Force)
    $inGame = 'ui_script: in-game UI up' + [Environment]::NewLine
    [IO.File]::WriteAllText((Join-Path $stderrRun 'stderr.log'), $inGame, (New-Object System.Text.UTF8Encoding($false)))
    Write-TestResult 'an in-game-UI marker in stderr is healthy' (Test-ClientStartupMarker -RunDir $stderrRun)

    $emptyRun = Join-Path $testRoot 'empty-run'
    [void](New-Item -ItemType Directory -Path $emptyRun -Force)
    [IO.File]::WriteAllText((Join-Path $emptyRun 'stdout.log'), 'boot only', (New-Object System.Text.UTF8Encoding($false)))
    Write-TestResult 'a run without the marker is not healthy' (-not (Test-ClientStartupMarker -RunDir $emptyRun))

    Write-TestResult 'a missing run directory is not healthy' (-not (Test-ClientStartupMarker -RunDir (Join-Path $testRoot 'missing')))

    $customRun = Join-Path $testRoot 'custom-run'
    [void](New-Item -ItemType Directory -Path $customRun -Force)
    [IO.File]::WriteAllText((Join-Path $customRun 'stdout.log'), 'ready: custom marker', (New-Object System.Text.UTF8Encoding($false)))
    Write-TestResult 'a caller marker is honoured' (Test-ClientStartupMarker -RunDir $customRun -Marker @('ready: custom marker'))
} finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host ''
    Write-Host ("launch-client startup-marker tests: {0} passed, {1} failed" -f $script:Passed, $script:Failed)
    if ($script:Failed -gt 0) { exit 1 }
}
