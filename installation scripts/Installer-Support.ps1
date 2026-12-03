<#
    Shared constants and helpers used by multiple installer steps.
    Step-specific code (including functions only one step needs) belongs in its Step-*.ps1 file.
#>

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

# ---------------------------------------------------------------- constants
$InstallDir  = 'C:\Sunshine'
$TempDir     = Join-Path $env:TEMP 'sunshine-display-installer'
$VddSettings = 'C:\VirtualDisplayDriver\vdd_settings.xml'
$MmtZipUrl   = 'https://www.nirsoft.net/utils/multimonitortool-x64.zip'
$MmtPageUrl  = 'https://www.nirsoft.net/utils/multi_monitor_tool.html'
$Stamp       = Get-Date -Format 'yyyyMMdd-HHmmss'
$DisplaySwitchExe = Join-Path $env:windir 'System32\DisplaySwitch.exe'

# ---------------------------------------------------------------- UI helpers
# Quiet, aligned output: a colored status mark in a narrow left gutter, text in one column, long lines
# wrapped with a hanging indent. Glyphs are built from char codes so this file stays pure ASCII.
# Windows Terminal (WT_SESSION) gets the nicer marks; the classic console falls back to ones its
# default fonts can draw.
$script:UiFancy = [bool]($env:WT_SESSION -or $env:TERM_PROGRAM)
$script:Glyph = @{
    Ok     = if ($script:UiFancy) { [string][char]0x2713 } else { [string][char]0x221A }   # check / square root
    Fail   = if ($script:UiFancy) { [string][char]0x2715 } else { 'x' }                    # multiplication x
    Warn   = '!'
    Info   = [string][char]0x203A                                                         # single right angle quote
    Ask    = '?'
    Bullet = [string][char]0x2022                                                         # bullet
    Rule   = [string][char]0x2500                                                         # box drawing horizontal
    DotOn  = [string][char]0x25CF                                                         # black circle
    DotOff = [string][char]0x25CB                                                         # white circle
}
$script:UiGutter = '     '   # 2 spaces + mark + 2 spaces: every line of text starts in this column

function Get-UiWidth {
    $w = 100
    try { $w = [Console]::WindowWidth } catch { }
    [Math]::Max(40, [Math]::Min($w - 1, 100))
}

# Writes $text starting at the current column, wrapping at word boundaries; continuation lines get $indent.
function Write-Wrapped([string]$text, [string]$indent, [ConsoleColor]$color, [int]$firstWidth) {
    $width = Get-UiWidth
    $avail = $firstWidth
    $line = ''
    foreach ($word in ($text -split ' ')) {
        $candidate = if ($line -eq '') { $word } else { "$line $word" }
        if ($candidate.Length -gt $avail -and $line -ne '') {
            Write-Host $line -ForegroundColor $color
            Write-Host $indent -NoNewline
            $avail = $width - $indent.Length
            $line = $word
        }
        else { $line = $candidate }
    }
    Write-Host $line -ForegroundColor $color
}

function Say([string]$msg, [string]$color = 'Gray') {
    $width = Get-UiWidth
    $trimmed = $msg.TrimStart()
    $lead = $msg.Length - $trimmed.Length

    # Section labels ("What to expect:") -> small grey caps, no mark.
    if ($color -eq 'Yellow' -and $lead -eq 0 -and $msg.EndsWith(':')) {
        Write-Host ''
        Write-Host ($script:UiGutter + $msg.TrimEnd(':').ToUpper()) -ForegroundColor DarkGray
        return
    }

    $marks = @{
        Green  = @($script:Glyph.Ok, 'Green', 'White')
        Red    = @($script:Glyph.Fail, 'Red', 'White')
        Yellow = @($script:Glyph.Warn, 'Yellow', 'Gray')
        Cyan   = @($script:Glyph.Info, 'Cyan', 'White')
    }
    if ($marks.ContainsKey($color) -and $lead -eq 0) {
        $m = $marks[$color]
        Write-Host '  ' -NoNewline
        Write-Host $m[0] -ForegroundColor $m[1] -NoNewline
        Write-Host '  ' -NoNewline
        Write-Wrapped $msg $script:UiGutter $m[2] ($width - $script:UiGutter.Length)
        return
    }

    # Plain and indented text. "  - item" becomes a bullet; other indents are kept relative to the column.
    $textColor = if ($color -eq 'DarkGray') { 'DarkGray' } elseif ($color -eq 'Gray') { 'Gray' } else { $color }
    if ($trimmed.StartsWith('- ')) {
        $body = $trimmed.Substring(2)
        Write-Host ($script:UiGutter + (' ' * [Math]::Max(0, $lead - 2))) -NoNewline
        Write-Host ($script:Glyph.Bullet + ' ') -ForegroundColor DarkGray -NoNewline
        $indent = $script:UiGutter + (' ' * ([Math]::Max(0, $lead - 2) + 2))
        Write-Wrapped $body $indent $textColor ($width - $indent.Length)
        return
    }
    $indent = $script:UiGutter + (' ' * [Math]::Max(0, $lead - 2))
    Write-Host $indent -NoNewline
    Write-Wrapped $trimmed $indent $textColor ($width - $indent.Length)
}

function Step([string]$title) {
    Write-Host ''
    Write-Host ''
    if ($title -match '^Step (\d+)/(\d+):\s*(.+)$') {
        $n = [int]$matches[1]; $total = [int]$matches[2]; $name = $matches[3]
        Write-Host '  ' -NoNewline
        Write-Host ($script:Glyph.DotOn * $n) -ForegroundColor Cyan -NoNewline
        Write-Host ($script:Glyph.DotOff * ($total - $n)) -ForegroundColor DarkGray -NoNewline
        Write-Host ("   Step $n of $total") -ForegroundColor DarkGray
    }
    else { $name = $title }
    Write-Host ('  ' + $name) -ForegroundColor White
    Write-Host ('  ' + ($script:Glyph.Rule * [Math]::Min($name.Length, (Get-UiWidth) - 2))) -ForegroundColor DarkGray
    Write-Host ''
}

# Styled replacement for Read-Host: "  ?  question  hint  > answer"
function Ask([string]$question, [string]$hint = '') {
    Write-Host ''
    Write-Host '  ' -NoNewline
    Write-Host $script:Glyph.Ask -ForegroundColor Cyan -NoNewline
    Write-Host ('  ' + $question) -ForegroundColor White -NoNewline
    if ($hint) { Write-Host ('  ' + $hint) -ForegroundColor DarkGray -NoNewline }
    Write-Host ('  ' + $script:Glyph.Info + ' ') -ForegroundColor Cyan -NoNewline
    $a = Read-Host
    if ($null -eq $a) { '' } else { $a }
}

function Ask-YesNo([string]$question, [bool]$default = $true) {
    $hint = if ($default) { 'Y/n' } else { 'y/N' }
    while ($true) {
        $a = (Ask $question $hint).Trim().ToLower()
        if ($a -eq '') { return $default }
        if ($a -eq 'y' -or $a -eq 'yes') { return $true }
        if ($a -eq 'n' -or $a -eq 'no') { return $false }
        Say 'Please answer y or n.' 'Yellow'
    }
}

function Show-Banner {
    try { $Host.UI.RawUI.WindowTitle = 'Sunshine Display Switch - Setup' } catch { }
    Write-Host ''
    Write-Host ''
    Write-Host ($script:UiGutter + 'Sunshine Display Switch') -ForegroundColor White
    Write-Host ($script:UiGutter + 'A virtual screen for streaming. Your real screens step aside, then come back.') -ForegroundColor DarkGray
    Write-Host ''
    Say 'Installs what is missing, sets up the scripts, and tests them with a black-screen failsafe. Nothing is installed without asking first.'
}

# ---------------------------------------------------------------- config helpers
function Run-Mmt([string[]]$MmtArgs) {
    $quoted = $MmtArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }
    Start-Process -FilePath $script:mmt -ArgumentList $quoted -Wait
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

function Save-Snapshot([string]$path) {
    Remove-Item -Path $path -ErrorAction SilentlyContinue
    Run-Mmt '/SaveConfig', $path
    $t = 0
    while (-not (Test-Path $path) -and $t -lt 20) { Start-Sleep -Milliseconds 250; $t++ }
    if (-not (Test-Path $path)) {
        throw "MultiMonitorTool did not write $path (admin rights? does the folder exist?)"
    }
    Read-Cfg $path
}

# Writes text as ASCII with CRLF line endings; backs up an existing, different file first.
function Write-FileSafe([string]$path, [string]$content) {
    $text = ($content -replace "`r?`n", "`r`n")
    if (Test-Path $path) {
        $old = [IO.File]::ReadAllText($path)
        if ($old -ne $text) { Copy-Item -Path $path -Destination "$path.bak-$Stamp" -Force }
    }
    [IO.File]::WriteAllText($path, $text, [Text.Encoding]::ASCII)
}

# ---------------------------------------------------------------- detection helpers
function Get-Vdd {
    # Match by hardware ID (stable across VDD versions) or by any of the names the driver has used.
    $found = @()
    foreach ($d in @(Get-PnpDevice -ErrorAction SilentlyContinue)) {
        if ($d.Class -ne 'Display' -and $d.InstanceId -notmatch '^ROOT\\DISPLAY\\') { continue }
        $hw = @()
        try { $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction Stop).Data) } catch { }
        if (($hw -match 'mttvdd|iddsample') -or ($d.FriendlyName -match 'Virtual Display Driver|MttVDD|IddSample|VDD by MTT')) { $found += $d }
    }
    return , @($found)
}

# Returns the folder that contains sunshine.exe (and the config folder), or $null.
function Find-SunshineDir {
    $cands = @()
    $cands += (Join-Path $env:ProgramFiles 'Sunshine')
    if (${env:ProgramFiles(x86)}) { $cands += (Join-Path ${env:ProgramFiles(x86)} 'Sunshine') }

    # the Windows service points at ...\Sunshine\tools\sunshinesvc.exe, so also try the parent folder
    try {
        $svc = Get-CimInstance -ClassName Win32_Service -Filter "Name='SunshineService'" -ErrorAction Stop
        if ($svc -and $svc.PathName -match '^\s*"?([^"]+?\.exe)') {
            $svcDir = Split-Path -Parent $matches[1]
            $cands += $svcDir
            $cands += (Split-Path -Parent $svcDir)
        }
    }
    catch { }

    # the uninstall entry usually records the install location
    foreach ($root in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        try {
            Get-ItemProperty -Path $root -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -like 'Sunshine*' -and $_.InstallLocation } |
                ForEach-Object { $cands += $_.InstallLocation.TrimEnd('\') }
        }
        catch { }
    }

    foreach ($d in ($cands | Select-Object -Unique)) {
        if ($d -and (Test-Path (Join-Path $d 'sunshine.exe'))) { return $d }
    }
    return $null
}

# ---------------------------------------------------------------- failsafe + recovery helpers

# Best-effort recovery when a later step throws after the screen topology has already been touched
# (from Step 7 onward): wake every connected screen and try to leave a verified physical display as
# primary with the virtual one off, instead of leaving the user stuck on a black screen.
function Restore-PhysicalDisplays {
    if (-not $script:mmt -or -not (Test-Path $script:mmt)) { throw 'MultiMonitorTool is unavailable.' }

    Say 'Recovery: restoring a verified physical display...' 'Yellow'
    Start-Process -FilePath $DisplaySwitchExe -ArgumentList '/extend' -Wait
    Start-Sleep -Seconds 5
    $recoveryPath = Join-Path $env:TEMP 'sunshine-display-recovery.cfg'
    $blocks = Save-Snapshot $recoveryPath
    $physical = @($blocks | Where-Object {
        $_.MonitorID -and $_.MonitorID -notmatch 'MTT1337' -and [int]$_.Width -gt 0
    })
    if ($physical.Count -eq 0) {
        throw 'Windows did not expose an active physical monitor; the virtual display was left unchanged.'
    }

    # Prefer the screen that sits at 0,0 in the saved physical layout (matched by model, since Windows can
    # renumber the instance part of a MonitorID), then whatever is at 0,0 now, then the first active one.
    $primary = @()
    $physCfgPath = Join-Path $InstallDir 'physical.cfg'
    if (Test-Path $physCfgPath) {
        $savedMain = Read-Cfg $physCfgPath | Where-Object {
            [int]$_.Width -gt 0 -and [int]$_.PositionX -eq 0 -and [int]$_.PositionY -eq 0
        } | Select-Object -First 1
        if ($savedMain) {
            $model = ($savedMain.MonitorID -split '\\')[1]
            $primary = @($physical | Where-Object { $_.MonitorID -eq $savedMain.MonitorID } | Select-Object -First 1)
            if ($primary.Count -eq 0) { $primary = @($physical | Where-Object { ($_.MonitorID -split '\\')[1] -eq $model } | Select-Object -First 1) }
        }
    }
    if ($primary.Count -eq 0) { $primary = @($physical | Where-Object { [int]$_.PositionX -eq 0 -and [int]$_.PositionY -eq 0 } | Select-Object -First 1) }
    if ($primary.Count -eq 0) { $primary = @($physical | Select-Object -First 1) }
    Run-Mmt '/SetPrimary', $primary[0].Name

    $virtual = @($blocks | Where-Object { $_.MonitorID -match 'MTT1337' -and [int]$_.Width -gt 0 })
    foreach ($monitor in $virtual) { Run-Mmt '/disable', $monitor.Name }
    Start-Sleep -Seconds 3

    $verified = Save-Snapshot $recoveryPath
    $physicalOn = @($verified | Where-Object {
        $_.MonitorID -and $_.MonitorID -notmatch 'MTT1337' -and [int]$_.Width -gt 0
    })
    $virtualOn = @($verified | Where-Object { $_.MonitorID -match 'MTT1337' -and [int]$_.Width -gt 0 })
    if ($physicalOn.Count -eq 0 -or $virtualOn.Count -gt 0) {
        throw "Recovery verification failed (physical active: $($physicalOn.Count), virtual active: $($virtualOn.Count))."
    }
    Say "Recovery complete: $($primary[0].Name) is primary and the virtual display is off." 'Green'
}
