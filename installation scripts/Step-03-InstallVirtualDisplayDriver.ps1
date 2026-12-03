# Downloads the newest GitHub release asset matching $AssetPattern and runs it, waiting until it finishes.
function Install-FromGitHubRelease([string]$Repo, [string]$AssetPattern, [string[]]$InstallerArgs = @(), [scriptblock]$IsInstalled = $null) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -UseBasicParsing -Headers @{ 'User-Agent' = 'sunshine-installer' }
        $asset = $rel.assets | Where-Object { $_.name -match $AssetPattern } | Select-Object -First 1
        if (-not $asset) { Say "No matching installer found in the latest $Repo release." 'Yellow'; return $false }
        New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
        $file = Join-Path $TempDir $asset.name
        Say "Downloading $($asset.name) ..."
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $file -UseBasicParsing
        Unblock-File -Path $file -ErrorAction SilentlyContinue
        Say 'Running the installer ...'
        if ($file -like '*.msi') { $p = Start-Process msiexec.exe -ArgumentList (@('/i', "`"$file`"") + $InstallerArgs) -PassThru }
        elseif ($InstallerArgs.Count -gt 0) { $p = Start-Process $file -ArgumentList $InstallerArgs -PassThru }
        else { $p = Start-Process $file -PassThru }
        # Some installers (Sunshine) hang in a post-install "waiting for Web UI" step, so stop waiting once the product is detected.
        $deadline = (Get-Date).AddMinutes(5); $seenAt = $null
        while (-not $p.HasExited -and (Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 2
            if ($IsInstalled -and (& $IsInstalled)) {
                if (-not $seenAt) { $seenAt = Get-Date }
                elseif (((Get-Date) - $seenAt).TotalSeconds -gt 45) { Say 'Installed files detected; not waiting for the installer to finish its post-install step.' 'Yellow'; break }
            }
        }
        if ($p.HasExited) { Say "Installer exit code: $($p.ExitCode)" }
        return $true
    }
    catch {
        Say ('Direct download/install failed: ' + $_.Exception.Message) 'Red'
        return $false
    }
}

Step 'Step 3/8: Install the Virtual Display Driver and its certificate'
if ($vddFound.Count -gt 0) {
    Say 'Already installed - skipping.' 'Green'
}
else {
    Say 'What to expect:' 'Yellow'
    Say '  - Windows may ask whether to trust the publisher / install device software. Say Install / Yes.'
    Say '  - Your screens may flicker or go black for a few seconds while the driver loads.'
    Say '  - If the driver has a Visual C++ runtime error later, install the latest Microsoft Visual C++ Redistributable.'
    Write-Host ''
    [void](Read-Host 'Press Enter to start the VDD installation (close this window to quit)')
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        & winget install --id=VirtualDrivers.Virtual-Display-Driver -e --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -ne 0) { Say "winget reported exit code $LASTEXITCODE (it may still have worked, we verify below)." 'Yellow' }
    }
    $vddFound = Get-Vdd
    if ($vddFound.Count -eq 0) {
        Say 'Not installed by winget - downloading the installer directly from GitHub.' 'Yellow'
        if (-not (Install-FromGitHubRelease 'VirtualDrivers/Virtual-Display-Driver' '(?i)setup.*\.exe$|installer.*\.exe$|\.exe$')) {
            Say 'Opening the VDD releases page. Download the latest driver installer, run it, and click Install.'
            Start-Process 'https://github.com/VirtualDrivers/Virtual-Display-Driver/releases'
            [void](Read-Host 'When the installation has finished, press Enter')
        }
        Start-Sleep -Seconds 3
    }
    $vddFound = Get-Vdd
    if ($vddFound.Count -eq 0) {
        Say 'The driver does not show up under Display adapters in Device Manager yet.' 'Red'
        if (-not (Ask-YesNo 'Continue anyway?' $false)) { throw 'VDD was not detected. Install it, then run this installer again.' }
    }
    else {
        Say 'Virtual Display Driver detected.' 'Green'
    }
}
