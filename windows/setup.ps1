# =============================================================================
# PARAMETERS
# =============================================================================
[CmdletBinding()]
Param(
  [string]$WslDistro = "NixOS",
  [string]$WslUser   = "michaelbrusegard",
  [string]$RepoPath  = "Projects/infra"
)

$ErrorActionPreference = "Stop"
$failures = New-Object System.Collections.Generic.List[string]

function Invoke-Section {
  Param(
    [string]$Name,
    [scriptblock]$Body
  )
  Write-Host "`n--- $Name ---"
  try {
    & $Body
  } catch {
    # Write-Error would end the script here, because errors are set to stop it.
    Write-Warning "Section '$Name' failed: $_"
    $failures.Add($Name)
  }
}

# =============================================================================
# SCRIPT INITIALIZATION AND ADMIN CHECK
# =============================================================================
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Warning "This script requires administrator privileges. Please re-run as Administrator."
  if ($Host.Name -eq "ConsoleHost") {
    Read-Host "Press Enter to exit"
  }
  Exit
}

# =============================================================================
# WSL PATHS
# =============================================================================
Write-Host "--- Initializing WSL paths for '$WslDistro' ---"
$wslRoot    = "\\wsl.localhost\$WslDistro"
$wslHome    = "$wslRoot\home\$WslUser"
$wslRepoUnc = Join-Path $wslHome ($RepoPath -replace '/', '\')

if (-not (Test-Path -LiteralPath $wslRepoUnc)) {
  Write-Warning "WSL repo path '$wslRepoUnc' is not reachable. WSL-backed sections will skip missing files. If needed, start WSL or pass -WslDistro/-WslUser/-RepoPath."
} else {
  Write-Host "Using WSL repo: $wslRepoUnc"
}

# =============================================================================
# HELPER FUNCTIONS
# =============================================================================
function Set-RegistryValue {
  Param(
    [string]$Path,
    [string]$Name,
    $Value,
    [string]$Type = "DWord"
  )
  try {
    if (-not (Test-Path $Path)) {
      New-Item -Path $Path -Force | Out-Null
    }
    switch ($Type) {
      "DWord" { Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type DWord -Force -ErrorAction Stop }
      "String" { Set-ItemProperty -Path $Path -Name $Name -Value "$Value" -Type String -Force -ErrorAction Stop }
      "Binary" { Set-ItemProperty -Path $Path -Name $Name -Value ([byte[]]$Value) -Type Binary -Force -ErrorAction Stop }
    }
    Write-Host "Set registry: $Path\$Name to $Value ($Type)"
  } catch {
    Write-Error "Failed to set registry value '$Name' at path '$Path'. Error: $_"
  }
}

function Set-Symlink {
  Param(
    [Parameter(Mandatory)][string]$LinkPath,
    [Parameter(Mandatory)][string]$TargetPath
  )
  if (-not (Test-Path $TargetPath)) {
    Write-Warning "Symlink target missing: $TargetPath. Skipping link $LinkPath."
    return
  }
  $parent = Split-Path -Parent $LinkPath
  if (-not (Test-Path $parent)) {
    New-Item -Path $parent -ItemType Directory -Force | Out-Null
  }
  $existing = Get-Item -LiteralPath $LinkPath -Force -ErrorAction SilentlyContinue
  if ($existing) {
    if ($existing.LinkType -eq "SymbolicLink" -and $existing.Target -contains $TargetPath) {
      Write-Host "Symlink already correct: $LinkPath -> $TargetPath"
      return
    }
    Write-Host "Replacing $LinkPath"
    Remove-Item -LiteralPath $LinkPath -Force -Recurse
  }
  New-Item -ItemType SymbolicLink -Path $LinkPath -Value $TargetPath -Force -ErrorAction Stop | Out-Null
  Write-Host "Linked $LinkPath -> $TargetPath"
}

function Set-Wallpaper {
  param(
    [string]$WallpaperPath,
    [ValidateSet('Fill', 'Fit', 'Stretch', 'Tile', 'Center', 'Span')]
    [string]$Style = 'Fill'
  )
  if (-not (Test-Path $WallpaperPath)) {
    Write-Error "Wallpaper file not found: $WallpaperPath"
    return
  }
  $WallpaperStyle = switch ($Style) {
    'Fill' { 10 }
    'Fit' { 6 }
    'Stretch' { 2 }
    'Tile' { 1 }
    'Center' { 0 }
    'Span' { 22 }
  }
  Set-RegistryValue -Path "HKCU:\Control Panel\Desktop" -Name "WallpaperStyle" -Value $WallpaperStyle -Type "String"
  Set-RegistryValue -Path "HKCU:\Control Panel\Desktop" -Name "TileWallpaper" -Value $(if ($Style -eq 'Tile') { 1 } else { 0 }) -Type "String"
  Set-RegistryValue -Path "HKCU:\Control Panel\Desktop" -Name "Wallpaper" -Value $WallpaperPath -Type "String"
  Add-Type -TypeDefinition @"
        using System.Runtime.InteropServices;
        public class Wallpaper {
            [DllImport("user32.dll", CharSet = CharSet.Auto)]
            public static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
        }
"@
  [Wallpaper]::SystemParametersInfo(20, 0, $WallpaperPath, 3)
  Write-Host "Desktop wallpaper set to: $WallpaperPath with style: $Style"
}

function Set-LockScreen {
  param([string]$ImagePath)

  if (-not (Test-Path $ImagePath)) {
    Write-Warning "Lock screen image not found at $ImagePath. Skipping."
    return
  }

  $cspPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP"

  Write-Host "Setting lock screen image using PersonalizationCSP..."
  Set-RegistryValue -Path $cspPath -Name "LockScreenImagePath" -Value $ImagePath -Type "String"
  Set-RegistryValue -Path $cspPath -Name "LockScreenImageUrl" -Value $ImagePath -Type "String"
  Set-RegistryValue -Path $cspPath -Name "LockScreenImageStatus" -Value 1 -Type "DWord"

  Write-Host "Resetting permissions on SystemData cache to apply lock screen..."
  try {
    Start-Process -FilePath "icacls" -ArgumentList '"C:\ProgramData\Microsoft\Windows\SystemData" /reset /t /c /l' -Verb RunAs -Wait -WindowStyle Hidden -ErrorAction Stop
    Write-Host "Successfully reset SystemData permissions."
  } catch {
    Write-Error "Failed to reset SystemData permissions. This may prevent the lock screen from updating. Error: $_"
  }
}

# =============================================================================
# WALLPAPER SETUP
# =============================================================================
Invoke-Section "Wallpaper Setup" {
  $wslWallpaperPath  = Join-Path $wslRepoUnc "wallpapers\golden-gate.png"
  $script:localWallpaperDir  = Join-Path $env:USERPROFILE "Pictures\Wallpapers"
  $script:localWallpaperPath = Join-Path $localWallpaperDir "golden-gate.png"

  if (Test-Path $wslWallpaperPath) {
    if (-not (Test-Path $localWallpaperDir)) {
      Write-Host "Creating local wallpaper directory at $localWallpaperDir..."
      New-Item -Path $localWallpaperDir -ItemType Directory -Force | Out-Null
    }
    Write-Host "Copying wallpaper from WSL to $localWallpaperPath..."
    Copy-Item -Path $wslWallpaperPath -Destination $localWallpaperPath -Force
  } else {
    Write-Warning "Wallpaper source file not found at $wslWallpaperPath. Skipping wallpaper setup."
  }
}

# =============================================================================
# SSH SERVER
# =============================================================================
Invoke-Section "Enabling SSH access" {
  & (Join-Path $PSScriptRoot "ssh.ps1")
}

# =============================================================================
# WINGET PACKAGE INSTALLATION
# =============================================================================
Invoke-Section "Installing Applications with Winget" {
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    throw "winget not found. Install App Installer from the Microsoft Store first."
  }

  $packages = @(
    "Git.Git",
    "uutils.coreutils",
    "Fastfetch-cli.Fastfetch",
    "Microsoft.PowerShell",
    "7zip.7zip",
    "Rufus.Rufus",
    "namazso.PawnIO", # the driver FanControl reads its sensors through
    "Rem0o.FanControl",
    "Notepad++.Notepad++",
    "VB-Audio.Voicemeeter.Banana",
    "FocusriteAudioEngineeringLtd.FocusriteControl",
    "Microsoft.PowerToys",
    "Microsoft.WindowsTerminal",
    "Bitwarden.Bitwarden",
    "Discord.Discord",
    "LocalSend.LocalSend",
    "jeffvli.Feishin",
    "Moonfin.Moonfin",
    "OBSProject.OBSStudio",
    "RiotGames.Valorant.EU",
    "RiotGames.LeagueOfLegends.EUW",
    "Blitz.Blitz",
    "Valve.Steam",
    "EpicGames.EpicGamesLauncher",
    "GOG.Galaxy",
    "Ubisoft.Connect"
  )

  $wingetFailures = @()
  foreach ($packageId in $packages) {
    Write-Host "Attempting to install $packageId..."
    winget install --id $packageId --silent --accept-source-agreements --accept-package-agreements
    # 0 = success, -1978335189 = already installed (no upgrade needed)
    if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq -1978335189) {
      Write-Host "OK: $packageId"
    } else {
      Write-Warning "Failed to install $packageId. Exit code: $LASTEXITCODE."
      $wingetFailures += $packageId
    }
  }

  if ($wingetFailures.Count -gt 0) {
    Write-Warning "Winget packages failed: $($wingetFailures -join ', ')"
  }
}

# =============================================================================
# ARDIA BROWSER INSTALLATION
# =============================================================================
Invoke-Section "Installing Ardia" {
  # Ardia is not in winget; its installer comes from the GitHub release and
  # the app updates itself afterwards.
  $uninstallKeys = @(
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*"
  )
  $installed = Get-ItemProperty -Path $uninstallKeys -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -like "Ardia*" }
  if ($installed) {
    Write-Host "Ardia already installed. Skipping."
    return
  }

  $release = Invoke-RestMethod -Uri "https://api.github.com/repos/ardia-browser/ardia/releases/latest" -UseBasicParsing
  $asset = $release.assets | Where-Object { $_.name -like "*-windows-x64-setup.exe" } | Select-Object -First 1
  if (-not $asset) {
    throw "No Windows installer in Ardia release $($release.tag_name)."
  }

  $setupPath = Join-Path $env:TEMP $asset.name
  Write-Host "Downloading $($asset.name)..."
  Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $setupPath -UseBasicParsing
  Start-Process -FilePath $setupPath -Wait -ErrorAction Stop
  Remove-Item $setupPath -Force -ErrorAction SilentlyContinue
}

# =============================================================================
# POWERSHELL 7 MODULE INSTALLATION
# =============================================================================
Invoke-Section "Installing PowerShell 7 Modules" {
  # pwsh was just installed by winget in this same run, so it may not be on the
  # current process PATH yet and its location varies (per-machine ProgramFiles,
  # per-user, or the MSIX WindowsApps alias). Resolve it from several known
  # locations instead of assuming a single hardcoded path.
  $pwshExePath = $null

  $candidates = @(
    (Get-Command pwsh.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1),
    (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
    (Join-Path ${env:ProgramFiles(x86)} "PowerShell\7\pwsh.exe"),
    (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\pwsh.exe")
  )
  foreach ($candidate in $candidates) {
    if ($candidate -and (Test-Path $candidate)) {
      $pwshExePath = $candidate
      break
    }
  }

  # Last resort: glob versioned install dirs (e.g. PowerShell\7-preview).
  if (-not $pwshExePath) {
    $pwshExePath = Get-ChildItem -Path (Join-Path $env:ProgramFiles "PowerShell") -Filter "pwsh.exe" -Recurse -ErrorAction SilentlyContinue |
      Select-Object -ExpandProperty FullName -First 1
  }

  if ($pwshExePath -and (Test-Path $pwshExePath)) {
    Write-Host "PowerShell 7 found at '$pwshExePath'. Installing 'pure-pwsh' module for it..."
    $command = "Install-Module -Name pure-pwsh -Scope AllUsers -Force -ErrorAction Stop"
    Start-Process -FilePath $pwshExePath -ArgumentList "-Command", $command -Wait -NoNewWindow -ErrorAction Stop
    Write-Host "Successfully installed 'pure-pwsh' module for PowerShell 7."
    # sshd refuses logins when this shell is missing, so ssh.ps1 cannot set it.
    Set-RegistryValue -Path "HKLM:\SOFTWARE\OpenSSH" -Name "DefaultShell" -Value $pwshExePath -Type "String"
  } else {
    Write-Warning "PowerShell 7 executable not found in any known location. It may have been installed in this same run but is not yet visible; re-run setup.ps1 (or open a new shell first) to install the 'pure-pwsh' module."
  }
}

# =============================================================================
# NERD FONT INSTALLATION
# =============================================================================
Invoke-Section "Installing GeistMono Nerd Font" {
  # Windows Terminal renders with GDI and needs the font installed on the
  # Windows side (the WSL-side nerd-fonts.geist-mono package is invisible to
  # it). Pin v3.4.0 to match nerdFontsVersion = "3" used in the flake.
  $fontVersion = "v3.4.0"
  $fontUrl     = "https://github.com/ryanoasis/nerd-fonts/releases/download/$fontVersion/GeistMono.zip"
  $fontFamily  = "GeistMono Nerd Font"
  $fontsRegPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"

  # Skip if any GeistMono Nerd Font face is already registered.
  try {
    $existing = Get-ItemProperty -Path $fontsRegPath -ErrorAction Stop
    if (($existing.PSObject.Properties.Name | Where-Object { $_ -like "GeistMono*Nerd Font*" })) {
      Write-Host "$fontFamily already installed. Skipping."
      return
    }
  } catch {}

  $zipPath    = Join-Path $env:TEMP "GeistMono-NerdFont.zip"
  $extractDir = Join-Path $env:TEMP "GeistMono-NerdFont"

  Write-Host "Downloading $fontFamily $fontVersion..."
  Invoke-WebRequest -Uri $fontUrl -OutFile $zipPath -UseBasicParsing

  if (Test-Path $extractDir) { Remove-Item $extractDir -Recurse -Force }
  Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force

  # GeistMono ships OpenType (.otf), not .ttf. Use the standard-width faces
  # (family "GeistMono Nerd Font"), skipping the "Propo" (proportional) and
  # "Mono" (single-width) variants which register under different family names
  # we don't reference.
  $fontFiles = Get-ChildItem -Path $extractDir -Recurse -Filter "*.otf" |
    Where-Object { $_.Name -notmatch "Propo" -and $_.Name -notmatch "NerdFontMono" }

  if (-not $fontFiles) {
    Write-Warning "No matching .otf files found in $extractDir. Skipping."
    return
  }

  # GDI font install: AddFontResource activates the font for the current
  # session; the registry entry persists it across reboots; WM_FONTCHANGE
  # tells running apps to refresh their font list.
  Add-Type -Namespace Win32 -Name Gdi -MemberDefinition @"
    [System.Runtime.InteropServices.DllImport("gdi32.dll")]
    public static extern int AddFontResource(string lpFileName);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern int SendMessage(int hWnd, int Msg, int wParam, int lParam);
"@
  $HWND_BROADCAST = 0xffff
  $WM_FONTCHANGE  = 0x001D

  $systemFontsDir = Join-Path $env:WINDIR "Fonts"
  $installed = 0
  foreach ($file in $fontFiles) {
    $dest = Join-Path $systemFontsDir $file.Name
    Copy-Item -Path $file.FullName -Destination $dest -Force

    [void][Win32.Gdi]::AddFontResource($dest)
    $registryName = "$($file.BaseName) (OpenType)"
    Set-RegistryValue -Path $fontsRegPath -Name $registryName -Value $file.Name -Type "String"
    $installed++
  }

  [void][Win32.Gdi]::SendMessage($HWND_BROADCAST, $WM_FONTCHANGE, 0, 0)

  Write-Host "Installed $installed $fontFamily face(s)."
  Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
}

# =============================================================================
# CONFIG FILES (PowerShell profile, Windows Terminal)
# =============================================================================
Invoke-Section "Installing config files from WSL" {
  $documentsFolder = [Environment]::GetFolderPath('MyDocuments')

  # PowerShell 7 profile. A copy, because SSH sessions cannot read files in WSL.
  $profileSource = Join-Path $wslRepoUnc "windows\programs\powershell\profile.ps1"
  $profilePath   = Join-Path $documentsFolder "PowerShell\profile.ps1"
  if (Test-Path $profileSource) {
    New-Item -Path (Split-Path -Parent $profilePath) -ItemType Directory -Force | Out-Null
    # Copying onto an old link would write into WSL instead of replacing it.
    Remove-Item -LiteralPath $profilePath -Force -ErrorAction SilentlyContinue
    Copy-Item -Path $profileSource -Destination $profilePath -Force
    Write-Host "Copied the PowerShell profile to $profilePath"
  } else {
    Write-Warning "PowerShell profile missing at $profileSource. Skipping."
  }

  # Windows Terminal settings
  $wtLocalState = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState"
  if (Test-Path $wtLocalState) {
    Set-Symlink `
      -LinkPath   (Join-Path $wtLocalState "settings.json") `
      -TargetPath (Join-Path $wslRepoUnc "windows\programs\windows-terminal\settings.json")
  } else {
    Write-Warning "Windows Terminal LocalState not found at $wtLocalState. Launch Windows Terminal once, then re-run to link settings."
  }
}

# =============================================================================
# FANCONTROL CONFIG
# =============================================================================
Invoke-Section "Installing FanControl config" {
  $source = Join-Path $wslRepoUnc "windows\programs\fancontrol\userConfig.json"
  $fanDir = Join-Path ${env:ProgramFiles(x86)} "FanControl"
  $fanExe = Join-Path $fanDir "FanControl.exe"
  if (-not (Test-Path $source) -or -not (Test-Path $fanExe)) {
    Write-Warning "FanControl or its config at $source is missing. Skipping."
    return
  }

  # A copy, because a link would leave the fans waiting for WSL at every boot.
  # FanControl saves its settings when it closes, so close it first.
  Get-Process FanControl -ErrorAction SilentlyContinue | Stop-Process -Force -PassThru | Wait-Process
  $configDir = Join-Path $fanDir "Configurations"
  New-Item -Path $configDir -ItemType Directory -Force | Out-Null
  Copy-Item -Path $source -Destination $configDir -Force
  Start-Process -FilePath $fanExe -WorkingDirectory $fanDir
  Write-Host "Installed the FanControl config and restarted FanControl."
}

# =============================================================================
# CUSTOM KEYBOARD LAYOUT INSTALL
# =============================================================================
Invoke-Section "Installing custom keyboard layout" {
  $keyboardZip = Join-Path $wslRepoUnc "windows\keyboard.zip"
  if (-not (Test-Path $keyboardZip)) {
    Write-Warning "Keyboard zip not found at $keyboardZip. Skipping."
    return
  }

  # Skip if the layout is already registered. The MSKLC installer (setup.exe)
  # errors out (access denied on the locked layout DLL) when run against an
  # existing install, so guard on the layout's "Layout Text" (KBD name
  # "US - MacAlt") under the keyboard layouts key.
  $layoutText  = "US - MacAlt"
  $layoutsKey  = "HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts"
  $alreadyInstalled = $false
  foreach ($sub in (Get-ChildItem -Path $layoutsKey -ErrorAction SilentlyContinue)) {
    $text = (Get-ItemProperty -Path $sub.PSPath -ErrorAction SilentlyContinue).'Layout Text'
    if ($text -eq $layoutText) {
      $alreadyInstalled = $true
      break
    }
  }
  if ($alreadyInstalled) {
    Write-Host "Keyboard layout '$layoutText' already installed. Skipping."
    return
  }

  $extractDir = Join-Path $env:TEMP "infra-keyboard"
  if (Test-Path $extractDir) { Remove-Item $extractDir -Recurse -Force }
  Expand-Archive -Path $keyboardZip -DestinationPath $extractDir -Force

  $setupExe = Get-ChildItem -Path $extractDir -Recurse -Filter "setup.exe" | Select-Object -First 1
  if (-not $setupExe) {
    Write-Warning "setup.exe not found inside $keyboardZip. Skipping."
    return
  }

  Write-Host "Launching $($setupExe.FullName) (UAC prompt will appear)..."
  try {
    Start-Process -FilePath $setupExe.FullName -Verb RunAs -Wait -ErrorAction Stop
    Write-Host "Keyboard layout installer finished. Add it via Settings -> Time & Language -> Language."
  } catch {
    Write-Warning "Keyboard installer failed ($_). If 'US - MacAlt' is already present in Settings -> Time & Language, this is safe to ignore; otherwise remove the existing layout and re-run."
  }
}

# =============================================================================
# APPLYING REGISTRY MODIFICATIONS
# =============================================================================
Invoke-Section "Configuring System Theme" {
  Write-Host "Setting Apps & System theme to Dark Mode."
  Set-RegistryValue -Path "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "AppsUseLightTheme" -Value 0
  Set-RegistryValue -Path "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "SystemUsesLightTheme" -Value 0
}

Invoke-Section "Configuring Start Menu & Search" {
  Write-Host "Disabling Bing Search in Start Menu."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search" -Name "BingSearchEnabled" -Value 0
  Write-Host "Hiding 'Recommended' section in Start Menu."
  Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start" -Name "HideRecommendedSection" -Value 1
}

Invoke-Section "Configuring Taskbar" {
  Write-Host "Hiding search box from taskbar."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search" -Name "SearchboxTaskbarMode" -Value 0
  Write-Host "Hiding Task View (Timeline) button."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "ShowTaskViewButton" -Value 0
  Write-Host "Aligning taskbar to the left."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "TaskbarAl" -Value 0
  Write-Host "Disabling News and Interests widget."
  Set-RegistryValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Dsh" -Name "AllowNewsAndInterests" -Value 0
  Write-Host "Disabling taskbar icon badges."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "TaskbarBadges" -Value 0
  Write-Host "Disabling taskbar icon flashing."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "TaskbarFlashing" -Value 0
  Write-Host "Hiding 'Show Desktop' button."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "ShowPeekButton" -Value 0
}

Invoke-Section "Configuring File Explorer" {
  Write-Host "Showing hidden files, folders, and drives."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Hidden" -Value 1
  Write-Host "Showing file extensions."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "HideFileExt" -Value 0
}

Invoke-Section "Configuring Input Devices (Keyboard & Mouse)" {
  Write-Host "Disabling NumLock on startup for current user."
  Set-RegistryValue -Path "HKCU:\Control Panel\Keyboard" -Name "InitialKeyboardIndicators" -Value "0" -Type "String"

  Write-Host "Disabling NumLock on startup for the login screen (.DEFAULT user)."
  $hiveLoaded = $false
  try {
    reg load HKU\TempDefault "C:\Users\Default\NTUSER.DAT" | Out-Null
    if ($LASTEXITCODE -eq 0) {
      $hiveLoaded = $true
      reg add "HKU\TempDefault\Control Panel\Keyboard" /v InitialKeyboardIndicators /t REG_SZ /d 0 /f | Out-Null
      Write-Host "Successfully set InitialKeyboardIndicators for .DEFAULT user."
    } else {
      Write-Warning "Could not load Default user hive (exit $LASTEXITCODE). Skipping."
    }
  } catch {
    Write-Error "Failed to modify .DEFAULT user hive. Error: $_"
  } finally {
    if ($hiveLoaded) {
      [gc]::Collect()
      reg unload HKU\TempDefault | Out-Null
      Write-Host "Unloaded .DEFAULT user hive."
    }
  }

  Write-Host "Setting keyboard repeat rate to fastest."
  Set-RegistryValue -Path "HKCU:\Control Panel\Keyboard" -Name "KeyboardDelay" -Value "0" -Type "String"
  Set-RegistryValue -Path "HKCU:\Control Panel\Keyboard" -Name "KeyboardSpeed" -Value "31" -Type "String"
  Write-Host "Disabling mouse acceleration."
  Set-RegistryValue -Path "HKCU:\Control Panel\Mouse" -Name "MouseSpeed" -Value "0" -Type "String"
  Set-RegistryValue -Path "HKCU:\Control Panel\Mouse" -Name "MouseThreshold1" -Value "0" -Type "String"
  Set-RegistryValue -Path "HKCU:\Control Panel\Mouse" -Name "MouseThreshold2" -Value "0" -Type "String"
  Write-Host "Disabling Sticky Keys prompt."
  Set-RegistryValue -Path "HKCU:\Control Panel\Accessibility\StickyKeys" -Name "Flags" -Value "58" -Type "String"
}

Invoke-Section "Configuring System & UI Behavior" {
  # NixOS on the same machine keeps the hardware clock in UTC. Windows would
  # read it as local time and start with the wrong hour.
  Write-Host "Reading the hardware clock as UTC."
  Set-RegistryValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" -Name "RealTimeIsUniversal" -Value 1
  Write-Host "Using the Balanced power plan."
  powercfg /setactive SCHEME_BALANCED
  Write-Host "Disabling verbose status messages during startup/shutdown."
  Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -Name "VerboseStatus" -Value 0
  Write-Host "Disabling parameter display on blue screen."
  Set-RegistryValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl" -Name "DisplayParameters" -Value 0
  Write-Host "Configuring UAC to not dim the screen."
  Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -Name "ConsentPromptBehaviorAdmin" -Value 0
  Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -Name "EnableLUA" -Value 1
  Write-Host "Setting environment to 'Education' to reduce ads/suggestions."
  Set-RegistryValue -Path "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Education" -Name "IsEducationEnvironment" -Value 1
}

Invoke-Section "Configuring Miscellaneous Settings" {
  Write-Host "Disabling Ambient/Dynamic Lighting feature."
  Set-RegistryValue -Path "HKCU:\Software\Microsoft\Lighting" -Name "AmbientLightingEnabled" -Value 0
}

# =============================================================================
# DEFAULT TERMINAL
# =============================================================================
Invoke-Section "Setting Windows Terminal as default" {
  # Make Windows Terminal the default terminal so console apps (and WSL) launch
  # inside it. The two keys take DIFFERENT CLSIDs from the stable
  # Microsoft.WindowsTerminal package manifest: DelegationConsole = OpenConsole
  # host, DelegationTerminal = WindowsTerminal host.
  $consoleClsid  = "{2EACA947-7F5F-4CFA-BA87-8F7FBEEFBE69}"
  $terminalClsid = "{E12CFF52-A866-4C77-9A90-F570A7AA2C6B}"
  Set-RegistryValue -Path "HKCU:\Console\%%Startup" -Name "DelegationConsole" -Value $consoleClsid -Type "String"
  Set-RegistryValue -Path "HKCU:\Console\%%Startup" -Name "DelegationTerminal" -Value $terminalClsid -Type "String"
  Write-Host "Set Windows Terminal as the default terminal application."
}

# =============================================================================
# APPLYING VISUAL CHANGES
# =============================================================================
Invoke-Section "Applying Wallpaper and Lock Screen" {
  if (Test-Path $localWallpaperPath) {
    Set-Wallpaper -WallpaperPath $localWallpaperPath -Style "Fill"
    Set-LockScreen -ImagePath $localWallpaperPath
  } else {
    Write-Warning "Local wallpaper not present at $localWallpaperPath. Skipping."
  }
}

# =============================================================================
# FINALIZE
# =============================================================================
Invoke-Section "Finalizing Changes" {
  Write-Host "Applying UI changes by restarting explorer.exe..."
  Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
  if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) {
    Start-Process explorer
  }
}

# =============================================================================
# SUMMARY
# =============================================================================
Write-Host ""
if ($failures.Count -eq 0) {
  Write-Host "Script finished successfully. A reboot is recommended for all changes to take full effect."
} else {
  Write-Warning "Script finished with $($failures.Count) failed section(s):"
  $failures | ForEach-Object { Write-Warning "  - $_" }
  Write-Warning "Review the errors above and re-run after addressing them."
}
