& {
  $ErrorActionPreference = "Stop"

  # Public half of the key the ristretto hosts trust in the secrets flake. It is
  # repeated here so a fresh Windows can be reached before WSL is set up.
  $key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGqd1oBBvurNzdAkW9nyRLiYxtOq5aT48xHPt5HoaFHg"

  $capability = Get-WindowsCapability -Online -Name "OpenSSH.Server*"
  if ($capability.State -ne "Installed") {
    Write-Host "Installing $($capability.Name)..."
    Add-WindowsCapability -Online -Name $capability.Name | Out-Null
  }

  $sshDir       = Join-Path $env:ProgramData "ssh"
  $sshdConfig   = Join-Path $sshDir "sshd_config"
  $adminKeys    = Join-Path $sshDir "administrators_authorized_keys"
  $firewallRule = "OpenSSH-Server-In-TCP"

  # The first start creates the folder with the permissions sshd insists on,
  # but with password login enabled, so the port stays closed until the config
  # below is in place.
  if (-not (Test-Path $sshdConfig)) {
    Disable-NetFirewallRule -Name $firewallRule -ErrorAction SilentlyContinue
    Start-Service sshd
  }

  Set-Content -Path $sshdConfig -Encoding ascii -Value @"
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
AuthorizedKeysFile .ssh/authorized_keys
Subsystem sftp sftp-server.exe

Match Group administrators
  AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys
"@

  # sshd ignores this file unless only Administrators and SYSTEM can access it.
  # SIDs work whatever language Windows is in.
  Set-Content -Path $adminKeys -Encoding ascii -Value $key
  icacls $adminKeys /inheritance:r /grant "*S-1-5-32-544:F" /grant "*S-1-5-18:F" | Out-Null
  if ($LASTEXITCODE -ne 0) {
    throw "Could not restrict access to $adminKeys (exit $LASTEXITCODE)."
  }

  & (Join-Path $env:WINDIR "System32\OpenSSH\sshd.exe") -t
  if ($LASTEXITCODE -ne 0) {
    throw "sshd rejected $sshdConfig (exit $LASTEXITCODE)."
  }
  Set-Service sshd -StartupType Automatic
  Restart-Service sshd

  # Logins jump through the router, which is on the same subnet.
  if (-not (Get-NetFirewallRule -Name $firewallRule -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name $firewallRule -DisplayName "OpenSSH SSH Server (sshd)" -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -Enabled False | Out-Null
  }
  Set-NetFirewallRule -Name $firewallRule -Profile Any -RemoteAddress LocalSubnet -Enabled True

  Write-Host "SSH is on for Windows user '$env:USERNAME', keys only, from the local subnet."
}
