<#
  Sunshine virtual display switcher - master installer

  Loads the shared installer support and runs Steps 1-8 in one elevated PowerShell process.
  This file is launched by ..\install.bat.

  What it does (asks before each install):
    1. Finds or downloads NirSoft MultiMonitorTool
    2. Asks how the virtual screen should look (resolution, HDR, refresh rate) - or offers to keep
       the existing Virtual Display Driver (VDD) settings if it is already installed and configured
    3. Installs Virtual Display Driver (VDD) via winget, falling back to a direct GitHub release
       download if winget does not create the device (skips if present)
    4. Writes C:\VirtualDisplayDriver\vdd_settings.xml and restarts the driver
    5. Downloads the Sunshine .msi from GitHub and launches it (skips if present)
    6. Creates C:\Sunshine and writes display-switch.ps1, do.bat, undo.bat
    7. Detects your screens, lets you pick the virtual one, writes physical.cfg and virtual.template.cfg
    8. Runs a safe test with an automatic black-screen failsafe, and only keeps the setup if you confirm;
       adds do.bat/undo.bat to sunshine.conf (global_prep_cmd) once confirmed, and registers
       a task that runs undo.bat at logon so a crash or power loss cannot leave the PC stuck with only
       the virtual display active

  Safe to run again: existing files are backed up (name.bak-TIMESTAMP) before being replaced.
  This file is pure ASCII on purpose (Windows PowerShell 5.1 misreads UTF-8 without BOM).
#>

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

# ---------------------------------------------------------------- self-elevate
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'Administrator rights are needed (driver install, display changes, Program Files).' -ForegroundColor Yellow
    Write-Host 'Asking Windows for elevation - please accept the prompt...' -ForegroundColor Yellow
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -WorkingDirectory $PSScriptRoot -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath)) -ErrorAction Stop
        exit 0
    }
    catch {
        Write-Host ''
        Write-Host 'Could not get administrator rights - the UAC prompt was declined or elevation failed.' -ForegroundColor Red
        Write-Host ('Details: ' + $_.Exception.Message) -ForegroundColor Red
        Write-Host 'Run this script again and click "Yes" on the prompt (or right-click it and choose "Run as administrator").' -ForegroundColor Yellow
        Read-Host 'Press Enter to close'
        exit 1
    }
}

$stepDirectory = $PSScriptRoot
$supportPath = Join-Path $stepDirectory 'Installer-Support.ps1'
if (-not (Test-Path $supportPath)) { throw "Installer support file is missing: $supportPath" }

. $supportPath

$script:mmt = $null
$script:VirtualId = $null
$script:PhysicalIds = @()
$exitCode = 0
$transcriptOn = $false
$testKept = $false
$topologyTouched = $false
$flagPath = Join-Path $InstallDir 'test-in-progress.flag'

$stepFiles = @(
    'Step-01-MultiMonitorTool.ps1'
    'Step-02-VirtualDisplaySettings.ps1'
    'Step-03-InstallVirtualDisplayDriver.ps1'
    'Step-04-ApplyVirtualDisplaySettings.ps1'
    'Step-05-InstallSunshine.ps1'
    'Step-06-CreateFiles.ps1'
    'Step-07-CreateLayouts.ps1'
    'Step-08-TestAndFinish.ps1'
)

try {
    Clear-Host
    Say 'Sunshine virtual display switcher - master installer' 'Cyan'
    Say 'It installs what is missing, sets up the scripts, and tests them with a black-screen failsafe.'
    Say 'Nothing is installed without asking first.'

    foreach ($stepFile in $stepFiles) {
        $stepPath = Join-Path $stepDirectory $stepFile
        if (-not (Test-Path $stepPath)) { throw "Installer step is missing: $stepPath" }
        . $stepPath
    }
}
catch {
    $failureMessage = $_.Exception.Message
    Write-Host ''
    if ($topologyTouched) {
        try { Restore-PhysicalDisplays }
        catch { Say ('Automatic display recovery failed: ' + $_.Exception.Message) 'Red' }
    }
    Say ('Stopped: ' + $failureMessage) 'Red'
    $exitCode = 1
}
finally {
    if (Test-Path $flagPath) { Remove-Item -Path $flagPath -Force -ErrorAction SilentlyContinue }
    if ($transcriptOn) { try { Stop-Transcript | Out-Null } catch { } }
}

Write-Host ''
[void](Read-Host 'Press Enter to close this window')
exit $exitCode
