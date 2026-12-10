$ErrorActionPreference = 'Stop'

# Focused test for when a normal launch turns the WM multiclass host on. It extracts
# Test-MulticlassAutoEnable from the real launch-client.ps1 (the script cannot be dot-sourced without
# running a launch) and exercises it against a temporary fake install. No client, build or game
# install is touched.

$script:Passed = 0
$script:Failed = 0
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('launch-multiclass-test-' + [Guid]::NewGuid().ToString('N'))
$launcher = Join-Path $PSScriptRoot 'launch-client.ps1'

function Write-TestResult {
    param([string]$Name, [bool]$Ok)
    if ($Ok) { $script:Passed++; Write-Host "PASS $Name" } else { $script:Failed++; Write-Host "FAIL $Name" }
}

try {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($launcher, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count -gt 0) { throw "launch-client.ps1 does not parse: $($errors[0].Message)" }
    $function = $ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
            $node.Name -eq 'Test-MulticlassAutoEnable'
    }, $true)
    if ($null -eq $function) { throw 'Test-MulticlassAutoEnable is missing from launch-client.ps1' }
    . ([scriptblock]::Create($function.Extent.Text))

    $data = Join-Path $testRoot 'game\data'
    $addon = Join-Path $testRoot 'game\Interface\AddOns\WM_Multiclass'
    $outsideGlue = Join-Path $testRoot 'wm\multiclass_glue.lua'
    [void](New-Item -ItemType Directory -Path $data, $addon, (Split-Path -Parent $outsideGlue) -Force)
    $missing = Join-Path $testRoot 'nowhere\multiclass_glue.lua'
    function Auto([string]$Glue, [bool]$No = $false, [bool]$Stock = $false, [bool]$Addons = $true) {
        Test-MulticlassAutoEnable -DataPath $data -GluePath $Glue -NoMulticlass $No -StockUi $Stock -WithAddons $Addons
    }

    Set-Content -LiteralPath $outsideGlue -Value '-- glue'
    Write-TestResult 'no addon: off' (-not (Auto $outsideGlue))

    Set-Content -LiteralPath (Join-Path $addon 'WM_Multiclass.toc') -Value '## Interface: 30300'
    Write-TestResult 'addon and configured Glue: on' (Auto $outsideGlue)
    Write-TestResult 'addon without any Glue: off' (-not (Auto $missing))
    Write-TestResult 'empty Glue path without bundled Glue: off' (-not (Auto ''))

    Set-Content -LiteralPath (Join-Path $addon 'multiclass_glue.lua') -Value '-- glue'
    Write-TestResult 'addon with bundled Glue only: on' (Auto $missing)
    Write-TestResult '-NoMulticlass: off' (-not (Auto $outsideGlue -No $true))
    Write-TestResult '-StockUi: off' (-not (Auto $outsideGlue -Stock $true))
    Write-TestResult 'addons off: off' (-not (Auto $outsideGlue -Addons $false))
} finally {
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}

Write-Host "$script:Passed passed, $script:Failed failed"
if ($script:Failed -gt 0) { exit 1 }
