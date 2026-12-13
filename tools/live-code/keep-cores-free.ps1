# Keeps the live patches' compilers on a third of the processor while a client runs.
#
# dx replays rustc itself for a patch, outside Cargo, so no job limit reaches it, and its code
# generation fans out over every core. On 2026-12-13 one such rustc took 7.6 of 12 threads and the
# owner's frames went from 17 to 195 ms. tools/launch-client.ps1 -LiveCode starts this beside dx.
#
# It looks at processes named rustc only, and changes those that descend from the given process.
# dx itself is left alone: a client it starts would inherit the limit. With no client running a
# build keeps every core. Ends with the given process.
param([Parameter(Mandatory)][int]$Root, [double]$PollSeconds = 1)
$ErrorActionPreference = 'SilentlyContinue'
$count = [Environment]::ProcessorCount
if ($count -lt 6 -or $count -gt 62) { return }
$keep = [int][Math]::Floor($count / 3)
$mask = (([long]1 -shl $keep) - 1) -shl ($count - $keep)
$owner = Get-Process -Id $Root
$started = $owner.StartTime
$done = @{}
while ($true) {
    $now = Get-Process -Id $Root
    if (!$now -or $now.StartTime -ne $started) { return }
    if (Get-Process -Name 'benilla*') {
        foreach ($rustc in @(Get-Process -Name rustc)) {
            if ($done[$rustc.Id] -eq $rustc.StartTime) { continue }
            $up = $rustc.Parent
            for ($i = 0; $up -and $up.Id -ne $Root -and $i -lt 8; $i++) { $up = $up.Parent }
            if ($up -and $up.Id -eq $Root) {
                $rustc.ProcessorAffinity = [IntPtr]$mask
                Write-Output ("{0:HH:mm:ss} rustc {1} on {2} of {3} threads" -f (Get-Date), $rustc.Id, $keep, $count)
            }
            $done[$rustc.Id] = $rustc.StartTime
        }
    }
    Start-Sleep -Seconds $PollSeconds
}
