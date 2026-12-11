# Local server and client launch

This is the workstation-specific procedure for the owner's RustWrath client and
BridgeLab AzerothCore server. Starting the server, building, and launching the
client require authorization in the current task. Check live processes and
coordinate with the current owner before using a shared Cargo or client slot.
The owner enters credentials, chooses a character, and drives gameplay.

## Check existing services

In PowerShell, inspect both processes and listening ports before starting anything.

```powershell
Get-Process mysqld, authserver, worldserver, benilla, cargo, rustc -ErrorAction SilentlyContinue |
    Select-Object Id, ProcessName, Path
Get-NetTCPConnection -State Listen -LocalPort 33307, 3724, 8095 -ErrorAction SilentlyContinue |
    Format-Table LocalAddress, LocalPort, OwningProcess
```

BridgeLab MySQL uses loopback port 33307. The authentication and world servers
use ports 3724 and 8095. If a required port is occupied by an unexpected process,
identify its owner before acting. Do not terminate another session to free a slot.

## Start the server

The live deployment is `D:\Projects\wow\server\WM_BridgeLab\run\bin`. The similarly named
`run\worldserver.exe` is a stale duplicate. Start only the missing services,
in database, authentication, then world order.

Start every service detached, through `Win32_Process.Create`. A `Start-Process` child of an
agent's or a Claude terminal's shell joins the Claude desktop app's job object. When the app
restarts or updates, it kills the database and both servers at once. They leave no shutdown
line and no crash dump, and the client then cannot reach the logon server. A process WMI
creates is parented by `WmiPrvSE.exe`, outside that job, and outlives the app. Define the
helper once per shell:

```powershell
function Start-Detached([string]$CommandLine, [string]$Directory) {
    $si = New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly `
        -Property @{ ShowWindow = [uint16]0 }
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
        CommandLine = $CommandLine; CurrentDirectory = $Directory
        ProcessStartupInformation = $si
    }
    if ($r.ReturnValue -ne 0) { throw "Win32_Process.Create failed: $($r.ReturnValue)" }
    $r.ProcessId
}
```

If port 33307 is not listening and no BridgeLab MySQL process is running, run
the existing helper, detached, with binlog maintenance disabled. The helper itself starts
`mysqld` with `Start-Process`, which inherits the detached shell's freedom from the job.

```powershell
$mysqlHelper = 'D:\Projects\wow\server\wm-project\scripts\bridge_lab\Start-BridgeLabMySql.ps1'
Start-Detached "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$mysqlHelper`" -SkipBinlogMaintenance" `
    'D:\Projects\wow\server\WM_BridgeLab'
```

The helper's console output is not visible when it runs detached. Wait for port 33307 to
listen. If it does not, inspect
`D:\Projects\wow\server\WM_BridgeLab\logs\mysql-lab.err` before retrying.

After the database is ready, start each missing server using its existing config.
The working directory is the run directory, so the relative config paths resolve.

```powershell
$run = 'D:\Projects\wow\server\WM_BridgeLab\run'
Start-Detached "`"$run\bin\authserver.exe`" -c configs\authserver.conf" $run
Start-Detached "`"$run\bin\worldserver.exe`" -c configs\worldserver.conf" $run
```

Run only the command for a service that is missing. World startup can take
longer than authentication. Wait for both ports and confirm the owning PIDs
match the launched processes. If a process exits, inspect
`D:\Projects\wow\server\WM_BridgeLab\run\Server.log` and the server's configured logs.
Do not run SQL migrations, change configuration, restart a running server, or
delete database logs as part of a normal launch.

## Build and launch the client

The normal player launcher and data-profile options are documented in
[the client launch guide](../launching.md). From the primary checkout, after
confirming the shared Cargo slot is free, build when the user has requested a
build and the executable needs updating.

```powershell
Set-Location 'D:\Projects\wow\client'
cargo build -p benilla --features hotpatch
```

The checkout's `.cargo/config.toml` routes Cargo through sccache
(`build.rustc-wrapper = "sccache"`). If the build shell cannot find the wrapper, install sccache
or set `RUSTC_WRAPPER` to its full path; do not bypass it. Check `sccache --show-stats` before
claiming a cache hit. Use `CARGO_INCREMENTAL=0` when a clean build should populate the cache.

The launcher uses `D:\Projects\wow\client\target\debug\benilla.exe`.
The normal `Launch RustWrath.cmd` passes `-BuildLatest` to the PowerShell launcher,
which runs Cargo through sccache for the current local source before starting the developer executable.
Build failure stops launch. Packaged releases keep their validated executable selection.
For a build from a separate worktree, set `CARGO_TARGET_DIR` to
`D:\Projects\wow\client\target` in that build shell to update that
executable. Inspect Git status and do not pull or switch the primary checkout
under its uncommitted work.

With no client, Cargo, or rustc process occupying the slot, launch the player
client using the workstation's normal launcher:

```powershell
& 'D:\Projects\wow\client\Launch RustWrath.cmd'
```

The launcher uses the Wrath login UI, local authentication at
`127.0.0.1:3724`, world endpoint `127.0.0.1:8095`, and the `wm-hd`
profile. See the launch guide for data-path and addon options. It retains only
three launcher-log generations, so preserve evidence from an older run before
launching if it is needed. The client launcher does not start the server.

Confirm the client process stays alive and report the PID and launcher log
directory. A listening port or a live process does not establish successful
login or gameplay. Leave login and gameplay to the owner.

## Live code (patch the running client)

`-LiveCode` builds and starts the developer client under `dx serve --hot-patch`. Saved source
edits in any workspace crate the client links then patch into the running process without a
restart ([ADR-0002, "Live code"](../architecture/adr-0002-live-client-modules.md#live-code)).
It is for the owner's own session; an agent does not start it.

Once, with dx stopped, install the patched `dx` 0.7.10. Stock dx patches only `benilla` and
`benilla-app`; the launcher warns when the patched one is missing:

```powershell
.\tools\install-live-dx.ps1
```

The launcher reads the `subsecond` version from `Cargo.lock` and refuses a `dx` that differs.
For a version other than 0.7.10 there is no patch yet; it prints the stock install command.

Then launch from the checkout whose source you will edit:

```powershell
Set-Location 'D:\Projects\wow\client'
.\tools\launch-client.ps1 -LiveCode
```

The `dx` window stays open: it shows each patch build and its errors. The client log reports
`live code: patch N landed` and then the template stores it re-decoded. Patches apply only on
the `dev` profile, so `-LiveCode` refuses a release and skips `-BuildLatest` (dx builds).
Layout changes of held types, new `add_systems` or plugin lines, new dependencies and static
initializers still need a restart; [live code](live-code.md) has the forms that patch instead. The first
`-LiveCode` build adds `subsecond` to `Cargo.lock`; commit that lock change on a task branch.
