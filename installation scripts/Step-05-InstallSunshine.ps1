function Test-SunshineInstalled {
    if (Find-SunshineDir) { return $true }
    if (Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue) { return $true }
    return $false
}

Step 'Step 5/8: Sunshine'
if (Test-SunshineInstalled) {
    $sd = Find-SunshineDir
    if ($sd) { Say "Sunshine is already installed in: $sd - skipping the install." 'Green' }
    else { Say 'Sunshine is already installed - skipping the install.' 'Green' }
}
else {
    Say 'Sunshine is not installed. It is the streaming host that Moonlight connects to.'
    if (Ask-YesNo 'Download and launch the newest Sunshine installer now?') {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/LizardByte/Sunshine/releases/latest' -UseBasicParsing -Headers @{ 'User-Agent' = 'sunshine-installer' }
            $asset = $rel.assets | Where-Object { $_.name -match '(?i)^Sunshine-Windows-AMD64-installer\.msi$' } | Select-Object -First 1
            if (-not $asset) { throw 'The .msi was not found in the latest Sunshine release.' }
            New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
            $msi = Join-Path $TempDir $asset.name
            Say "Downloading $($asset.name) ..."
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $msi -UseBasicParsing
            Unblock-File -Path $msi -ErrorAction SilentlyContinue
            Say 'Downloaded. Launching the Sunshine installer now.' 'Green'
            Say 'Finish the installation in the installer window, then come back here.' 'Yellow'
            Start-Process -FilePath $msi
        }
        catch {
            Say ('Download failed: ' + $_.Exception.Message) 'Red'
            Say 'Opening the Sunshine releases page; download and run the Windows .msi from there.' 'Yellow'
            Start-Process 'https://github.com/LizardByte/Sunshine/releases/latest'
        }
        [void](Read-Host 'When the Sunshine installer has finished, press Enter here to continue')
        if (Test-SunshineInstalled) { Say 'Sunshine detected.' 'Green' }
        else { Say 'Could not confirm the Sunshine install. You can install it later; the display scripts do not depend on it.' 'Yellow' }
    }
    else {
        Say 'Skipped. Install Sunshine whenever you like; the display scripts work independently.' 'Yellow'
    }
}
