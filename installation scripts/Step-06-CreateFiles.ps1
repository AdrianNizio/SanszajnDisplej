$SwitchScriptTemplate = @'
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Prepare', 'Start', 'Restore')]
    [string]$Mode
)

# Sunshine display switcher.
#   Prepare: snapshot current layout, refresh physical.cfg / virtual.cfg (IDs and names, matched by monitor)
#   Start:   Prepare + enable virtual display, make it primary, disable physical screens (verified, with retries)
#   Restore: wake all displays, refresh IDs/names, load physical.cfg, set the main display as primary, turn virtual off
# Everything lives in C:\Sunshine. Log: C:\Sunshine\display-switch.log

$ErrorActionPreference = 'Stop'

$dir  = 'C:\Sunshine'
$mmt  = '__MMT_PATH__'
$phys = Join-Path $dir 'physical.cfg'
$virt = Join-Path $dir 'virtual.cfg'
$tpl  = Join-Path $dir 'virtual.template.cfg'
$snap = Join-Path $dir 'snapshot.cfg'
$log  = Join-Path $dir 'display-switch.log'

# Every line goes to the log file AND to this window, so whoever is watching sees exactly what is
# happening while the screens switch.
function Log([string]$msg) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [$Mode] $msg" | Add-Content -Path $log
    $color = if ($msg -match '^(ERROR|SAFE REVERT FAILED)') { 'Red' }
             elseif ($msg -match '^WARNING|^attempt \d') { 'Yellow' }
             elseif ($msg -match '^(final state|restore finished|virtual display .* disabled|physical screens disabled)') { 'Green' }
             else { 'Gray' }
    try { Write-Host ("  {0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg) -ForegroundColor $color } catch { }
}

$what = @{
    Prepare = 'Saving the current screen layout'
    Start   = 'Switching to the virtual display for streaming'
    Restore = 'Switching back to your physical displays'
}
try { $Host.UI.RawUI.WindowTitle = "Sunshine display switch - $Mode" } catch { }
try {
    Write-Host ''
    Write-Host "  Sunshine display switch - $Mode" -ForegroundColor White
    Write-Host "  $($what[$Mode]). Your screens may flicker or go black for a moment." -ForegroundColor Gray
    Write-Host "  This window closes by itself when done. Full log: $log" -ForegroundColor DarkGray
    Write-Host ''
}
catch { }

function Run-Mmt([string[]]$MmtArgs) {
    $quoted = $MmtArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }
    Start-Process -FilePath $mmt -ArgumentList $quoted -Wait
}

function Read-Cfg([string]$path) {
    $blocks = @()
    $cur = $null
    foreach ($line in Get-Content -Path $path) {
        if ($line -match '^\[Monitor\d+\]') {
            $cur = [ordered]@{}
            $blocks += , $cur
        }
        elseif ($null -ne $cur -and $line -match '^([^=]+)=(.*)$') {
            $cur[$matches[1]] = $matches[2]
        }
    }
    , $blocks
}

function Write-Cfg([string]$path, $blocks) {
    $out = @()
    $i = 0
    foreach ($b in $blocks) {
        $out += "[Monitor$i]"
        foreach ($k in $b.Keys) { $out += "$k=$($b[$k])" }
        $i++
    }
    Set-Content -Path $path -Value $out -Encoding ASCII
}

function Save-Snapshot {
    Remove-Item -Path $snap -ErrorAction SilentlyContinue
    Run-Mmt '/SaveConfig', $snap
    $t = 0
    while (-not (Test-Path $snap) -and $t -lt 20) { Start-Sleep -Milliseconds 250; $t++ }
    if (-not (Test-Path $snap)) {
        throw "MultiMonitorTool did not write $snap (needs admin rights; folder must exist)"
    }
    Read-Cfg $snap
}

function Test-Active($b) { [int]$b.Width -gt 0 }

function Get-ActivePhysical($blocks) {
    @($blocks | Where-Object { $_.MonitorID -and $_.MonitorID -ne $script:virtualId -and (Test-Active $_) })
}

function Get-ActiveVirtual($blocks) {
    $blocks | Where-Object { $_.MonitorID -eq $script:virtualId -and (Test-Active $_) } | Select-Object -First 1
}

# Polls the live layout until $Condition (given the snapshot) is true, instead of sleeping a fixed time.
# Returns the last snapshot; check the condition again on it to know whether it was met.
function Wait-Layout([scriptblock]$Condition, [int]$TimeoutSec = 10) {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ($true) {
        $s = Save-Snapshot
        if (& $Condition $s) { return , $s }
        if ((Get-Date) -ge $deadline) { return , $s }
        Start-Sleep -Milliseconds 750
    }
}

function Get-NameMap($blocks) {
    $map = @{}
    foreach ($b in $blocks) { if ($b.MonitorID) { $map[$b.MonitorID] = $b.Name } }
    $map
}

# MONITOR\MSI3FA8\{guid}\0008 -> MSI3FA8. Windows renumbers the trailing instance (\0008 -> \0003) after
# cable/port swaps, driver updates or a monitor's deep sleep; the model part stays the same.
function Get-Model([string]$id) {
    $parts = $id -split '\\'
    if ($parts.Count -ge 2) { $parts[1] } else { $id }
}

# Re-points every block of a saved layout at the live monitor it belongs to: exact MonitorID first, then
# the single live monitor of the same model that no other block claims. Updates MonitorID and Name in
# place. Returns the blocks that could not be matched unambiguously.
function Resolve-Ids($blocks, $live) {
    $liveIds = @($live | ForEach-Object { $_.MonitorID } | Where-Object { $_ })
    $claimed = @{}
    foreach ($b in $blocks) { if ($b.MonitorID -in $liveIds) { $claimed[$b.MonitorID] = $true } }
    $unresolved = @()
    foreach ($b in $blocks) {
        if ($b.MonitorID -in $liveIds) { continue }
        $model = Get-Model $b.MonitorID
        $cands = @($live | Where-Object { $_.MonitorID -and -not $claimed.ContainsKey($_.MonitorID) -and (Get-Model $_.MonitorID) -eq $model })
        if ($cands.Count -eq 1) {
            Log "monitor ID changed: $($b.MonitorID) -> $($cands[0].MonitorID) (same model $model), updating"
            $b.MonitorID = $cands[0].MonitorID
            $claimed[$b.MonitorID] = $true
        }
        else {
            Log "WARNING: $($b.MonitorID) not found ($($cands.Count) candidates of model $model)"
            $unresolved += , $b
        }
    }
    $names = Get-NameMap $live
    foreach ($b in $blocks) {
        if ($names.ContainsKey($b.MonitorID) -and $b.Name -ne $names[$b.MonitorID]) {
            Log "name $($b.Name) -> $($names[$b.MonitorID]) ($($b.MonitorID))"
            $b.Name = $names[$b.MonitorID]
        }
    }
    , $unresolved
}

function Get-VddDevices {
    # Match by hardware ID (stable across VDD versions) or by any of the names the driver has used.
    $found = @()
    foreach ($d in @(Get-PnpDevice -ErrorAction SilentlyContinue)) {
        if ($d.Class -ne 'Display' -and $d.InstanceId -notmatch '^ROOT\\DISPLAY\\') { continue }
        $hw = @()
        try { $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction Stop).Data) } catch { }
        if (($hw -match 'mttvdd|iddsample') -or ($d.FriendlyName -match 'Virtual Display Driver|MttVDD|IddSample|VDD by MTT')) { $found += $d }
    }
    , @($found)
}

function Restart-Vdd {
    # /enable and DisplaySwitch /extend can both be completely ineffective if the VDD driver itself has
    # gotten stuck; a PnP disable/enable cycle reliably revives it (the display comes back active on its
    # own, but its Name (\\.\DISPLAYn) can change, so callers must re-read the layout afterwards).
    $devs = Get-VddDevices
    if ($devs.Count -eq 0) { Log 'WARNING: no VDD device found to restart'; return $false }
    try {
        foreach ($d in $devs) { Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop }
        Start-Sleep -Seconds 2
        foreach ($d in $devs) { Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop }
        return $true
    }
    catch {
        Log "WARNING: could not restart the VDD device: $($_.Exception.Message)"
        return $false
    }
}

function Enable-VddIfDisabled {
    # Restore's last resort disables the VDD device at the PnP level. Re-enable it up front instead of
    # wasting four /enable attempts on a device Windows has switched off.
    $off = @((Get-VddDevices) | Where-Object { $_.Status -eq 'Error' })   # 'Error' = disabled/problem; 'Unknown' = old phantom instance, leave alone
    if ($off.Count -eq 0) { return $false }
    try {
        foreach ($d in $off) { Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop }
        Log "VDD device was disabled (status $($off[0].Status)), re-enabled it"
        return $true
    }
    catch {
        Log "WARNING: could not re-enable the VDD device: $($_.Exception.Message)"
        return $false
    }
}

function Disable-VddHard {
    # Last resort for Restore: if MultiMonitorTool's /disable won't stick, disable the VDD device at the
    # PnP level so it is unquestionably off. The next Start re-enables it via Enable-VddIfDisabled.
    $devs = Get-VddDevices
    if ($devs.Count -eq 0) { Log 'WARNING: no VDD device found to disable'; return $false }
    try {
        foreach ($d in $devs) { Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop }
        return $true
    }
    catch {
        Log "WARNING: could not force-disable the VDD device: $($_.Exception.Message)"
        return $false
    }
}

# Session 0 (the boot-time SYSTEM task, services) has no interactive desktop: display changes made from
# there do nothing useful and snapshots come back wrong. Leave it to the logon task.
if ((Get-Process -Id $PID).SessionId -eq 0) {
    Log 'running in session 0 (no user desktop), nothing to do'
    exit 0
}

# Only one switch at a time: the logon task, do.bat and undo.bat can fire together and would fight over
# the topology and over snapshot.cfg.
$mutex = New-Object System.Threading.Mutex($false, 'Global\SunshineDisplaySwitch')
$haveLock = $false
try {
    try {
        $haveLock = $mutex.WaitOne(0)
        if (-not $haveLock) {
            Log 'another display switch is still running, waiting for it to finish (up to 120 s)'
            $haveLock = $mutex.WaitOne([TimeSpan]::FromSeconds(120))
        }
    }
    catch [System.Threading.AbandonedMutexException] { $haveLock = $true }
    if (-not $haveLock) { throw 'another display switch is still running after 120 s, giving up' }

    if (-not (Test-Path $tpl)) { throw "Template missing: $tpl" }
    $tplBlocks = Read-Cfg $tpl
    $tplVirtual = $tplBlocks | Where-Object { Test-Active $_ } | Select-Object -First 1
    if (-not $tplVirtual) { throw 'Template has no active monitor (the virtual one needs Width > 0)' }

    # A PnP-disabled VDD (Restore's last resort) is missing from the layout entirely, so bring it back
    # before reading the layout.
    $vddWasOff = $false
    if ($Mode -ne 'Restore' -and (Enable-VddIfDisabled)) {
        $vddWasOff = $true
        Start-Sleep -Seconds 3
    }

    Log 'reading the current screen layout'
    $snapBlocks = Save-Snapshot

    # Re-point the template at the live monitors (IDs can be renumbered) and save it if anything changed.
    $tplBefore = ($tplBlocks | ForEach-Object { $_.MonitorID }) -join '|'
    $tplUnresolved = Resolve-Ids $tplBlocks $snapBlocks
    $tplAfter = ($tplBlocks | ForEach-Object { $_.MonitorID }) -join '|'
    if ($tplAfter -ne $tplBefore) { Write-Cfg $tpl $tplBlocks }
    $script:virtualId = $tplVirtual.MonitorID
    $virtualKnown = -not ($tplUnresolved | Where-Object { $_.MonitorID -eq $script:virtualId })

    if ($Mode -eq 'Prepare' -or $Mode -eq 'Start') {
        if (-not $virtualKnown) {
            throw "The virtual display ($script:virtualId) is not in the live layout - refusing to switch. Is the Virtual Display Driver installed?"
        }

        # Only trust the snapshot as the "physical" layout if every physical screen is on and the virtual one is off.
        $physOk = $true
        foreach ($b in $snapBlocks) {
            if (-not $b.MonitorID) { continue }
            if ($b.MonitorID -eq $script:virtualId) { if (Test-Active $b) { $physOk = $false } }
            elseif (-not (Test-Active $b)) { $physOk = $false }
        }

        if ($physOk) {
            $layout = $snapBlocks
            Log 'snapshot looks like a valid physical layout, using it as physical.cfg'
        }
        elseif (Test-Path $phys) {
            $layout = Read-Cfg $phys
            $physUnresolved = Resolve-Ids $layout $snapBlocks
            if ($physUnresolved.Count -gt 0 -and $Mode -eq 'Start') {
                # The current layout is not clean AND physical.cfg no longer matches what's connected:
                # we could not bring the right screens back afterwards. Nothing has been touched yet.
                throw "physical.cfg does not match the connected screens ($(@($physUnresolved | ForEach-Object { $_.MonitorID }) -join ', ')) and the current layout is not a clean physical one - refusing to switch. Turn all real screens on and run: display-switch.ps1 -Mode Prepare"
            }
            Log 'WARNING: snapshot is not a clean physical layout, keeping the previous physical.cfg (IDs/names refreshed)'
        }
        else {
            throw 'Snapshot is not a clean physical layout and there is no earlier physical.cfg'
        }

        Write-Cfg $phys $layout
        Write-Cfg $virt $tplBlocks
        Log 'physical.cfg and virtual.cfg written'

        if ($Mode -eq 'Start') {
            # 1) Turn the virtual display on FIRST, so Windows never ends up with zero active screens.
            Log 'turning the virtual display on'
            $isVirtualOn = { param($s) [bool](Get-ActiveVirtual $s) }
            $awake = if ($vddWasOff) { Wait-Layout $isVirtualOn 15 } else { Save-Snapshot }

            # One quick /enable. When it is ignored (typical right after a Restore) more /enable or /extend
            # attempts never helped in practice - only restarting the VDD device did - so go to that at once
            # instead of burning ~30 s first. /enable again and Windows' own /extend stay as late fallbacks.
            for ($attempt = 1; $attempt -le 4 -and -not (& $isVirtualOn $awake); $attempt++) {
                $vName = (Get-NameMap $awake)[$script:virtualId]
                $timeout = 5
                switch ($attempt) {
                    1 { Run-Mmt '/enable', $vName; $timeout = 4 }
                    2 {
                        Log 'virtual still off after /enable, restarting the VDD device'
                        if (Restart-Vdd) { Log 'VDD device restarted' } else { Log 'WARNING: VDD restart did not happen' }
                        $timeout = 12
                    }
                    3 { Run-Mmt '/enable', $vName }
                    4 {
                        Log 'virtual still off after the VDD restart, trying DisplaySwitch /extend'
                        Start-Process -FilePath "$env:windir\System32\DisplaySwitch.exe" -ArgumentList '/extend' -Wait
                        $timeout = 6
                    }
                }
                $awake = Wait-Layout $isVirtualOn $timeout
                if (-not (& $isVirtualOn $awake)) { Log "attempt ${attempt}: virtual display not active yet" }
            }
            if (-not (& $isVirtualOn $awake)) {
                throw 'Virtual display did not turn on, leaving the physical screens alone'
            }

            # 2) Make it primary (names may have changed now that it is on).
            Log 'virtual display is on, making it the main display'
            Run-Mmt '/SetPrimary', (Get-NameMap $awake)[$script:virtualId]

            # 3) Turn the physical screens off - verified and retried, because /disable is sometimes ignored.
            $noPhysical = { param($s) @(Get-ActivePhysical $s).Count -eq 0 }
            Log 'turning the physical screens off'
            $now = Save-Snapshot
            for ($attempt = 1; $attempt -le 3 -and -not (& $noPhysical $now); $attempt++) {
                $physNames = @(Get-ActivePhysical $now | ForEach-Object { $_.Name })
                Run-Mmt (@('/disable') + $physNames)
                $now = Wait-Layout $noPhysical 8
                if (& $noPhysical $now) { Log "physical screens disabled: $($physNames -join ', ')" }
                else { Log "attempt ${attempt}: still on after /disable: $(@(Get-ActivePhysical $now | ForEach-Object { $_.Name }) -join ', ')" }
            }

            # 4) Apply resolution/position from the template now that the virtual display is the only one on.
            Resolve-Ids $tplBlocks $now | Out-Null
            Write-Cfg $virt $tplBlocks
            Log 'applying the virtual display resolution and refresh rate'
            Run-Mmt '/LoadConfig', $virt
            $final = Wait-Layout { param($s) (Get-ActiveVirtual $s) -and @(Get-ActivePhysical $s).Count -eq 0 } 6

            # /LoadConfig can wake a physical screen again; one more verified /disable if it did.
            $left = @(Get-ActivePhysical $final)
            if ($left.Count -gt 0 -and (Get-ActiveVirtual $final)) {
                Log "a physical screen came back on ($(@($left | ForEach-Object { $_.Name }) -join ', ')), turning it off again"
                Run-Mmt (@('/disable') + @($left | ForEach-Object { $_.Name }))
                $final = Wait-Layout $noPhysical 8
            }

            $left = @(Get-ActivePhysical $final | ForEach-Object { $_.Name })
            if (-not (Get-ActiveVirtual $final)) { Log 'ERROR: virtual display is NOT active at the end' }
            elseif ($left.Count -gt 0) { Log "ERROR: physical screens still on at the end: [$($left -join ', ')]" }
            else { Log 'final state: virtual active, all physical screens off' }
        }
    }
    else {
        # Restore: wake everything, reload the saved physical layout + primary, then explicitly force the
        # virtual display back off. This must be the LAST step - /extend and /LoadConfig both turn it back on.
        if (-not (Test-Path $phys)) { throw "No saved physical layout: $phys" }
        $layout = Read-Cfg $phys
        $wanted = @($layout | Where-Object { Test-Active $_ })

        $anyPhysical = { param($s) @(Get-ActivePhysical $s).Count -gt 0 }
        if (-not (& $anyPhysical $snapBlocks)) {
            Log 'no physical screen is on, waking all screens (DisplaySwitch /extend)'
            Start-Process -FilePath "$env:windir\System32\DisplaySwitch.exe" -ArgumentList '/extend' -Wait
            $snapBlocks = Wait-Layout $anyPhysical 10
        }

        Resolve-Ids $layout $snapBlocks | Out-Null
        Write-Cfg $phys $layout

        Log 'loading your saved physical layout'
        Run-Mmt '/LoadConfig', $phys
        $wantedIds = @($wanted | ForEach-Object { $_.MonitorID })
        $after = Wait-Layout { param($s) @($s | Where-Object { $_.MonitorID -in $wantedIds -and (Test-Active $_) }).Count -ge $wantedIds.Count } 10

        if (-not (& $anyPhysical $after)) {
            Log 'WARNING: no physical screen active after /LoadConfig, trying DisplaySwitch /extend again'
            Start-Process -FilePath "$env:windir\System32\DisplaySwitch.exe" -ArgumentList '/extend' -Wait
            $after = Wait-Layout $anyPhysical 10
        }

        $main = $layout | Where-Object {
            (Test-Active $_) -and [int]$_.PositionX -eq 0 -and [int]$_.PositionY -eq 0
        } | Select-Object -First 1
        $setMain = {
            param($s)
            if (-not $main) { return }
            $m = $s | Where-Object { $_.MonitorID -eq $main.MonitorID -and (Test-Active $_) } | Select-Object -First 1
            if ($m) { Run-Mmt '/SetPrimary', $m.Name; Log "primary set to $($m.Name) ($($m.MonitorID))" }
            else { Log "WARNING: main display $($main.MonitorID) is not active, primary not set" }
        }
        if ($main) { & $setMain $after } else { Log 'WARNING: no active monitor at 0,0 in physical.cfg, primary not set' }

        $after = Save-Snapshot
        $vNow = Get-ActiveVirtual $after
        if (-not $vNow) {
            Log 'virtual display already off'
        }
        elseif (-not (& $anyPhysical $after)) {
            Log 'ERROR: virtual display is still on and no physical screen is active - refusing to disable it (would cause a blackout)'
        }
        else {
            # /disable can be ignored just like /enable sometimes is, so retry before giving up.
            $isVirtualOff = { param($s) -not (Get-ActiveVirtual $s) }
            Log "turning the virtual display off ($($vNow.Name))"
            $check = $after
            for ($attempt = 1; $attempt -le 3 -and -not (& $isVirtualOff $check); $attempt++) {
                Run-Mmt '/disable', (Get-ActiveVirtual $check).Name
                $check = Wait-Layout $isVirtualOff 6
                if (-not (& $isVirtualOff $check)) { Log "attempt ${attempt}: virtual display still on after /disable" }
            }
            if (& $isVirtualOff $check) {
                Log "virtual display $($vNow.Name) disabled"
                & $setMain $check
            }
            else {
                Log 'ERROR: virtual display did not turn off after 3 attempts via MultiMonitorTool - disabling the VDD device directly as a last resort'
                if (Disable-VddHard) { Log 'VDD device disabled directly' }
                else { Log 'WARNING: could not disable the VDD device directly either - leaving it on so the physical screens stay visible' }
            }
        }
        Log 'restore finished'
    }
}
catch {
    Log "ERROR: $($_.Exception.Message)"
    # Leave the message on screen long enough to read before the window closes.
    try {
        Write-Host ''
        Write-Host "  Something went wrong - details above and in $log. This window closes in 15 s." -ForegroundColor Red
        Start-Sleep -Seconds 15
    }
    catch { }
    exit 1
}
finally {
    if ($haveLock) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
'@

$DoBat = @'
@echo off
rem Stream start: refresh names, turn the virtual display on, then turn the physical ones off.
rem If anything fails the script leaves the physical screens alone (see C:\Sunshine\display-switch.log).
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Sunshine\display-switch.ps1" -Mode Start
exit /b 0
'@

$UndoBat = @'
@echo off
rem Stream stop: wake everything, refresh names, restore the physical layout.
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Sunshine\display-switch.ps1" -Mode Restore
'@

Step 'Step 6/8: Create the C:\Sunshine folder and the script files'
Say "Folder: $InstallDir"
Say 'Why this folder:' 'Yellow'
Say '  - Outside Program Files, so writing configs and logs never needs special permissions.'
Say '  - Readable by the Sunshine service (it runs as SYSTEM and cannot see your user profile).'
Say '  - Everything (scripts, saved layouts, log) stays in one place and is easy to delete.'
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
try { Start-Transcript -Path (Join-Path $InstallDir 'install.log') -Append | Out-Null; $transcriptOn = $true } catch { }

$switchScript = $SwitchScriptTemplate.Replace('__MMT_PATH__', $script:mmt)
Write-FileSafe (Join-Path $InstallDir 'display-switch.ps1') $switchScript
Write-FileSafe (Join-Path $InstallDir 'do.bat') $DoBat
Write-FileSafe (Join-Path $InstallDir 'undo.bat') $UndoBat
Say 'Wrote display-switch.ps1, do.bat and undo.bat (existing files were backed up as .bak-timestamp).' 'Green'
