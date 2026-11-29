$ErrorActionPreference = 'Stop'

# Self-contained test. It only writes below F:AI	mpopencode and never touches a game
# install, benilla-config, SavedVariables or a running client. It does not build or launch.

$script:Passed = 0
$script:Failed = 0
$testRoot = Join-Path 'F:\AI\tmp\opencode' ('w-assemble-test-' + [Guid]::NewGuid().ToString('N'))
$sourceScript = Join-Path $PSScriptRoot 'assemble-windows-release.ps1'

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

function Assert-True {
    param([bool]$Condition, [string]$Name, [string]$Detail = '')
    Write-TestResult -Name $Name -Ok $Condition -Detail $Detail
}

function Assert-Throws {
    param([scriptblock]$Action, [string]$Name)
    $threw = $false
    $message = ''
    try { & $Action | Out-Null } catch { $threw = $true; $message = $_.Exception.Message }
    Write-TestResult -Name $Name -Ok $threw -Detail "expected a throw; message was '$message'"
    return $message
}

function New-TestTextFile {
    param([string]$Path, [string]$Text = 'test')
    $parent = Split-Path -Parent $Path
    if ($parent) { [void](New-Item -ItemType Directory -Path $parent -Force) }
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

try {
    [void](New-Item -ItemType Directory -Path $testRoot -Force)
    $repo = Join-Path $testRoot 'repo'
    $tools = Join-Path $repo 'tools'
    [void](New-Item -ItemType Directory -Path $tools -Force)
    Copy-Item -LiteralPath $sourceScript -Destination (Join-Path $tools 'assemble-windows-release.ps1')
    New-TestTextFile -Path (Join-Path $tools 'launch-client.ps1') -Text '# launcher'
    New-TestTextFile -Path (Join-Path $tools 'collect-diagnostics.ps1') -Text '# collector'
    New-TestTextFile -Path (Join-Path $repo 'docs\profiles\base.mpqlist') -Text 'base'
    New-TestTextFile -Path (Join-Path $repo 'docs\profiles\wm-hd.mpqlist') -Text 'wm-hd'
    New-TestTextFile -Path (Join-Path $repo 'Launch RustWrath.cmd') -Text '@echo off'
    $binary = Join-Path $testRoot 'benilla.exe'
    [IO.File]::WriteAllBytes($binary, [byte[]](0..63))
    $versions = Join-Path $testRoot 'versions'
    [void](New-Item -ItemType Directory -Path $versions -Force)
    $receiptDir = Join-Path $testRoot 'receipts'
    [void](New-Item -ItemType Directory -Path $receiptDir -Force)
    $assembly = Join-Path $tools 'assemble-windows-release.ps1'
    $destination = Join-Path $versions 'alpha-1'
    $receipt = Join-Path $receiptDir 'alpha-1.txt'

    & $assembly -Binary $binary -Destination $destination -Version 'alpha-1' -ReceiptPath $receipt | Out-Null

    Assert-True (Test-Path -LiteralPath $destination) 'assembly creates the candidate'
    Assert-True (Test-Path -LiteralPath $receipt) 'assembly writes the requested receipt'
    $manifestPath = Join-Path $destination 'release-manifest.json'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    Assert-True ($manifest.files.Count -eq 6) 'the manifest still enumerates exactly six files'
    $manifestHash = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash
    $text = Get-Content -LiteralPath $receipt -Raw
    Assert-True ($text.Contains('RustWrath candidate receipt')) 'the receipt names itself'
    Assert-True ($text.Contains('version=alpha-1')) 'the receipt carries the version'
    Assert-True ($text.Contains($manifestHash)) 'the receipt carries the manifest hash'
    Assert-True ($text.Contains('bin/benilla.exe')) 'the receipt lists the binary'
    Assert-True ($text.Contains('-DataPath')) 'the receipt carries the tester command'
    Assert-True ($text.Contains('launch-client.ps1')) 'the tester command names the launcher'
    Assert-True ($text.Contains('collect-diagnostics.ps1')) 'the receipt names the collector'
    Assert-True ($text.Contains('dev feature')) 'the receipt states the snapshot build requirement'

    $message = Assert-Throws { & $assembly -Binary $binary -Destination $destination -Version 'alpha-1' } 'an existing destination is refused'
    Assert-True ($message.Contains('Destination already exists')) 'the destination refusal is explicit'

    $inside = Join-Path $versions 'alpha-2'
    $message = Assert-Throws { & $assembly -Binary $binary -Destination $inside -Version 'alpha-2' -ReceiptPath (Join-Path $inside 'receipt.txt') } 'a receipt inside the candidate is refused'
    Assert-True ($message.Contains('outside the candidate')) 'the inside-candidate refusal is explicit'
    Assert-True (-not (Test-Path -LiteralPath $inside)) 'the inside-candidate refusal happens before creating the destination'

    $second = Join-Path $versions 'alpha-3'
    $message = Assert-Throws { & $assembly -Binary $binary -Destination $second -Version 'alpha-3' -ReceiptPath $receipt } 'an existing receipt is refused'
    Assert-True ($message.Contains('Receipt already exists')) 'the receipt refusal is explicit'
    Assert-True (-not (Test-Path -LiteralPath $second)) 'the existing-receipt refusal happens before creating the destination'

    $message = Assert-Throws { & $assembly -Binary $binary -Destination (Join-Path $versions 'alpha-4') -Version 'alpha-4' -ReceiptPath 'relative\receipt.txt' } 'a relative receipt path is refused'
    Assert-True ($message.Contains('absolute path')) 'the relative-path refusal is explicit'

    $message = Assert-Throws { & $assembly -Binary (Join-Path $testRoot 'missing.exe') -Destination (Join-Path $versions 'alpha-5') -Version 'alpha-5' } 'a missing binary is refused'
    Assert-True ($message.Contains('Binary missing')) 'the missing-binary refusal is explicit'
} finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host ''
    Write-Host ("assemble-windows-release tests: {0} passed, {1} failed" -f $script:Passed, $script:Failed)
    if ($script:Failed -gt 0) { exit 1 }
}
