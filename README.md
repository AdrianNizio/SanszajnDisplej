# Sunshine Virtual Display Switcher

Windows installer and display-switching scripts for using [Sunshine](https://github.com/LizardByte/Sunshine) with a virtual monitor. When a Moonlight session starts, the physical displays can be disabled and the virtual display made primary. When the session ends, the physical layout is restored.

The installer configures:

- [NirSoft MultiMonitorTool](https://www.nirsoft.net/utils/multi_monitor_tool.html)
- [Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver)
- Sunshine command preparations
- Virtual and physical monitor layouts
- Automatic recovery and a guarded display-switching test
- A scheduled task that restores the physical screens at logon if the PC goes down mid-session

## Requirements

- Windows 10 or Windows 11
- Administrator access
- Internet access during installation
- A physical display connected during setup
- Sunshine and a Moonlight client
- Microsoft Visual C++ Redistributable if required by Virtual Display Driver

## Installation

1. Download or clone the complete repository.
2. Keep `install.bat` and the `installation scripts` folder together.
3. Double-click **`install.bat`**.
4. Accept the administrator prompt.
5. Follow the questions shown by the installer.

Do not launch individual PowerShell files directly. They share state and are run in order by the master script.

## Installer Steps

1. Find or download MultiMonitorTool.
2. Choose the virtual resolution, refresh rate, and HDR support - or keep the existing Virtual Display Driver settings if it is already installed and configured.
3. Detect or install Virtual Display Driver (winget first, falling back to a direct GitHub release download if winget does not create the device).
4. Write the VDD settings and restart the driver (skipped if you chose to keep the existing settings).
5. Detect or download/install Sunshine (direct `.msi` download from the latest GitHub release).
6. Create the runtime files in `C:\Sunshine`.
7. Detect physical and virtual monitors and build both layouts.
8. Test switching to the virtual display and restoring the physical displays, wire the scripts into Sunshine, and register the logon recovery task.

## Generated Files

The runtime installation is stored in `C:\Sunshine`:

| File | Purpose |
| --- | --- |
| `display-switch.ps1` | Prepares, activates, and restores monitor layouts |
| `do.bat` | Runs when a Sunshine session starts |
| `undo.bat` | Runs when a Sunshine session ends |
| `physical.cfg` | Normal physical-monitor layout |
| `virtual.template.cfg` | Virtual-only layout template |
| `virtual.cfg` | Runtime virtual layout with refreshed display names |
| `MultiMonitorTool.exe` | Controls and snapshots monitor layouts |
| `display-switch.log` | Runtime switching log |
| `install.log` | Installer transcript |

Existing configuration files are backed up before replacement.

## Sunshine Configuration

After a successful test, the installer can add the following command preparation to `sunshine.conf`:

```json
[{"do":"C:\\Sunshine\\do.bat","elevated":true,"undo":"C:\\Sunshine\\undo.bat"}]
```

Sunshine's own **Display Device** option should remain disabled so it does not compete with these scripts.

## Safety

Display switching can temporarily make physical screens go black. The installer includes:

- Verification before disabling the virtual or physical display
- A background watchdog during the test
- Physical-display recovery if an installer step fails after the screen topology has been touched
- A scheduled task (`Sunshine Display Restore (Logon)`) that runs `undo.bat` at every logon, so a crash or power loss while in virtual-only mode does not leave the PC stuck
- Monitor matching by MonitorID, falling back to the monitor model when Windows renumbers an ID (saved layouts update themselves)
- One switch at a time (a lock), and every enable/disable is checked and retried instead of relying on fixed waits
- Confirmation before retaining a tested layout

Before major GPU or chipset driver updates, uninstall Virtual Display Driver. Virtual display drivers can affect display priority while Windows re-enumerates hardware.

## Recovery

If the physical display does not return:

1. Run `C:\Sunshine\undo.bat` as administrator.
2. Press **Win+P** and select a physical-display mode.
3. Press **Win+Ctrl+Shift+B** to reset the graphics driver.
4. Connect another physical display if Windows has assigned the virtual monitor as the only active output.
5. Check `C:\Sunshine\display-switch.log` and `C:\Sunshine\install.log`.

The installer also attempts to restore a verified non-virtual monitor whenever a failure occurs after display topology has been changed.

## Repository Layout

```text
install.bat                         User-facing launcher
installation scripts/
  install-sunshine-display-switch.ps1  Master orchestrator
  Installer-Support.ps1                Shared helpers and constants
  Step-01-MultiMonitorTool.ps1
  Step-02-VirtualDisplaySettings.ps1
  Step-03-InstallVirtualDisplayDriver.ps1
  Step-04-ApplyVirtualDisplaySettings.ps1
  Step-05-InstallSunshine.ps1
  Step-06-CreateFiles.ps1
  Step-07-CreateLayouts.ps1
  Step-08-TestAndFinish.ps1
```

The master dot-sources every step in one elevated PowerShell process so settings and detected monitor IDs remain available throughout installation. Shared helpers used by more than one step live in `Installer-Support.ps1`; helpers used by only one step are defined locally in that step's file.

## Third-Party Software

MultiMonitorTool, Virtual Display Driver, Sunshine, and Moonlight are separate third-party projects. Refer to their repositories or websites for their respective licenses and support policies.
