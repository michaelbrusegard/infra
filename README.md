# infra

This is primarily a guide for myself on how to setup my own systems, feel free
to copy anything, but do not expect a direct copy of everything to work for you.

Note to self: follow the guide for each system step by step.

> [!NOTE]
> I also maintain a private repository with a Nix flake containing soft
> and hard secrets, so building this as is will fail when it tries to fetch
> it. The private flake uses Age keys to encrypt the most critical secrets. To
> include them in the build, add the age keys to `~/.config/sops/age/keys.txt`.

## Day to day

Rebuild the machine I am sitting at:

```sh
nh os switch       # ristretto, forte, piccolo, ristretto-wsl
nh darwin switch   # lungo
```

Deploy a server, router or the cluster from forte, piccolo or ristretto, either
from the bar's updates island or with `fleet`. It only deploys `main`, and
`apply` takes the rev and target of the plan that was reviewed:

```sh
fleet status
fleet plan macchiato
fleet status --json | jq '.hosts[] | select(.name == "macchiato") | .plan'
fleet apply macchiato REV TARGET
```

Before I commit:

```sh
nix run .#lint    # quick: formatting, lint rules, secret scan
nix run .#verify  # tests and all hosts, about a minute once things are cached
nix run .#check   # the checks that need network: kubeconform, tofu validate
```

To see what a change actually does to the machines and the cluster:

```sh
nix run .#diff-hosts -- main
nix run .#diff-manifests -- main
```

Pushing to `main` deploys `gitops/espresso` to the cluster through Flux, so I
only push when I mean it.

The flake inputs update themselves every Monday through the "Update Flake
Inputs" workflow. It only pushes when every check passes and every host still
evaluates, and it holds back an input that breaks a host instead of giving up.
The run's summary lists what was held back and why. To do the same by hand:

```sh
nix run .#update-inputs
```

After changing something in `../infra-secrets` and pushing it there:

```sh
nix flake update secrets
```

A new machine needs three things: a folder under `modules/hosts/`, a folder
with the same name in `../infra-secrets/hosts/`, and its host key in
`../infra-secrets/.sops.yaml`.

## Keyboard firmware

| Board and keymap | Build target | Hold while plugging in USB |
| --- | --- | --- |
| [Corne v4.1](keyboards/foostan-corne-v4-1/keymap.c) | `.#qmk-firmware` | Q on the left half or P on the right |
| [Lulu RP2040](keyboards/boardsource-lulu-rp2040/keymap.c) | `.#qmk-firmware` | Top outer key on the USB half (`=` left, `-` right) |
| [Wooting 60HE v2](keyboards/wooting-60he-v2/keymaps/default/keymap.c) | `.#wooting-60he-v2` | Top-right Backspace and outer bottom-right Fn together |
| [ProArt P16, built in](keyboards/asus-proart-p16/keymaps/default/keymap.c) | `.#asus-proart-p16` | Built in: Delete and Right together for 2 s |

Run `nix build` with the board's target to write the firmware to `result/`.
Run `nix build --no-link .#keyboard-tests` to test the three external keymaps,
and `nix build --no-link .#asus-proart-p16-tests` for the ProArt P16 on x86 Linux.

**Corne and Lulu.** Flash each half separately. Leave the halves linked, plug USB
into the half you're flashing, and copy its UF2 to the `RPI-RP2` drive. Wait
for the drive to disappear before moving USB. Use `foostan-corne-v4-1.uf2`
on both Corne halves. On a new Lulu or after erasing EEPROM, use
`boardsource-lulu-rp2040-left.uf2` on the left and
`boardsource-lulu-rp2040-right.uf2` on the right. For later updates use
`boardsource-lulu-rp2040.uf2` on both.

**Wooting.** The factory bootloader appears as `Wooting Restore (60HE v2)`
(`31e3:134f`). To check the scan rate, run
`nix develop -c python3 keyboards/wooting-60he-v2/host/scan-stats.py`.
If the scanner fails at startup, run the same command with `fault` before
reconnecting to capture the error. Set actuation, Rapid Trigger and A/D
behavior in the [Wooting config](keyboards/wooting-60he-v2/keymaps/default/config.h).

**ProArt P16.** Forte's built-in keyboard runs QMK from slot B of its ITE
IT8252 controller, with ASUS's firmware left in slot A. Run
`nix run .#flash-forte-keyboard` and hold Delete + Right for 2 s when asked.
The keyboard drops into its factory recovery (`048d:89db`), and the tool
writes slot B, verifies it, restarts the controller and reports what
enumerates. It keeps the ASUS bytes it needs in
`/var/lib/flash-forte-keyboard` so an interrupted write can be finished.

After every reset the keyboard waits 1 s for Delete + Right before starting
QMK. If QMK is broken, tap Delete + Right together about twice a second for
10 s: a hung QMK is reset within 4 s, and the chord lands in the next window.
To go back to stock, run `nix run .#flash-forte-keyboard -- rollback`. It
asks for recovery the same way, then switches only the selector back to slot
A. Stock firmware has no chord into recovery, so when the keyboard runs stock
the tool asks it for recovery itself, as ASUS's updater does. `status` shows
what the keyboard port is, and `reset` restarts the controller from recovery.

In Hyprland, Ctrl+Super+G toggles gaming mode. On the Corne, hold Fn+Tab
for Ctrl, hold the outer left thumb for Super in gaming mode, then press G
to leave it. All three use the same [lighting effect](keyboards/common/lighting.c).
LED output is capped at 220/255 on the Wooting and 110/255 on the splits and
the ProArt P16's backlight.

**Music lighting.** Run `nix run .#music-lighting` while using a player that
supports MPRIS on Linux, or shows in Now Playing on macOS. Each connected
keyboard with music firmware displays the same spectrum in the album's colors.
Flash both halves of a split so the spectrum spans the whole board. Plug the
Corne in by its left half: both halves then show every frame at full precision
(237 of 237 in testing), while with USB on the right the left half lit for only
3 of 238. Bass lifts the left side, treble lifts the right, and silence lets the
lights fade to black.
Pause playback or stop the helper with Ctrl+C to return to the normal effect.
Run `nix run .#music-lighting -- --dry-run` to see the spectrum in the terminal.
On Lungo it runs at login as a launchd agent and logs to
`~/Library/Logs/music-lighting.log`, and on Forte as the `music-lighting`
systemd user service; there `nix run` isn't needed.

On macOS, audio comes from a capture helper inside the package's **Music
Lighting.app**, which needs System Audio Recording permission. macOS should ask
the first time it listens. The prompt names Music Lighting where macOS lets the
helper ask for itself, and otherwise the terminal or app that started it.
Allow it under System Settings > Privacy & Security > Screen & System Audio
Recording > System Audio Recording Only. If no prompt appears and the keys
light without a spectrum, check that list for whichever of the two is there.
macOS doesn't always say when it denies the permission: if it does, the helper
reports it and checks again every 10 seconds; otherwise denied audio is just
silence. A rebuild that changes the helper may ask again. It hears only
playback: the Now Playing app's processes while one of them plays audio, or
all output until then. An output device that also records, like a headset,
plays as usual, but the helper never opens its microphone. Now Playing comes
from the private MediaRemote framework through
[mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), which a
macOS update can break. The helper then reports that the adapter exited,
switches the lights back to their normal effect and keeps retrying. An app
that doesn't publish its playback state to Now Playing lights nothing. Feishin
publishes it only with Settings > Hotkeys > Enable media session turned on, and
its MPV backend publishes only part of it. If macOS refuses to open a
keyboard, the helper points at Input Monitoring.

## Installing a NixOS machine

Ristretto, Forte, Macchiato, Cortado and the Espresso nodes all install the
same way, and Piccolo almost does. The per-machine sections below only list
what is different.

Create an installer by downloading the minimal ISO image from the
[NixOS download page](https://nixos.org/download/#nixos-iso) and flashing it to
an USB drive:

```sh
sudo dd if=~/Downloads/YYY.iso of=/dev/XXX bs=4M status=progress oflag=sync
```

Plug in the USB and boot to it, make sure secure boot keys are cleared or set
to setup mode. Set a temporary password using the `passwd` command for SSH
access. Run `ip a` to find the IP address. Alternatively connect the machine
directly to a Mac with "Internet Sharing" enabled.

Prepare these files in the repo folder (they are gitignored):

- The LUKS passphrase in `./secret.key`.
- The host SSH key in `./keys/persistent/etc/ssh/ssh_host_ed25519_key` and
  `./keys/persistent/etc/ssh/ssh_host_ed25519_key.pub`. `--extra-files` copies
  the folders' modes, so `keys`, `persistent`, `etc` and `ssh` must be `0755`.
  A `0700` `/persistent` keeps D-Bus from reading the machine ID, and the
  machine boots without a network or a login screen.

Then install. If prompted for a password, it is the temporary one from above:

```sh
nixos-anywhere --extra-files ./keys --flake .#HOST --disk-encryption-keys /tmp/secret.key ./secret.key --build-on remote nixos@IP_ADDRESS
```

After the first boot, add the Age key to `~/.config/sops/age/keys.txt` (my user
key on the desktops, the admin key on the servers).

On the desktops, clone and rebuild with the GitHub SSH private key:

```sh
GIT_SSH_COMMAND='ssh -i /path/to/private-key -o IdentitiesOnly=yes -F /dev/null' \
  git clone git@github.com:michaelbrusegard/infra.git ~/Projects/infra
GIT_SSH_COMMAND='ssh -i /path/to/private-key -o IdentitiesOnly=yes -F /dev/null' \
  nh os switch
```

On the servers, deploy with `fleet plan HOST` and `fleet apply` instead.

Last, enroll every LUKS volume for TPM auto unlock. The disks for each machine
are listed in its section. Until that is done the machine asks for the
passphrase on boot.

## Lungo (Nix-darwin Laptop)

First install macOS normally by following the default installation on the mac.
To access the installer hold the power button during boot to access recovery
options.

Install Xcode command line tools and Rosetta:

```sh
xcode-select --install
softwareupdate --install-rosetta --agree-to-license
```

Install Nix:

```sh
curl -sSf -L https://install.lix.systems/lix | sh -s -- install
```

Then move away the conflicting nix configuration left by the installer, and
clean up the standalone lix launch daemon to prevent boot conflicts:

```sh
sudo mv /etc/nix/nix.custom.conf{,.before-nix-darwin}
sudo mv /etc/nix/nix.conf /etc/nix/nix.conf.before-nix-darwin
sudo launchctl bootout system /Library/LaunchDaemons/systems.lix.nix-installer.nix-hook.plist || true
sudo rm -f /Library/LaunchDaemons/systems.lix.nix-installer.nix-hook.plist
```

Add the GitHub SSH private key and clone:

```sh
ssh-add ./private-key
git clone git@github.com:michaelbrusegard/infra.git ~/Projects/infra
```

Put the user secrets Age key in `~/.config/sops/age/keys.txt` and build the
system the first time:

```sh
sudo nix --extra-experimental-features "nix-command flakes" run nix-darwin -- switch --flake $HOME/Projects/infra#lungo
```

### Keyboard daemon for kanata

Download the
[Karabiner-DriverKit-VirtualHIDDevice 6.2.0 package](https://github.com/pqrs-org/Karabiner-DriverKit-VirtualHIDDevice/releases/tag/v6.2.0)
manually and install it. Kanata's macOS driver integration is built against
that version's IPC; newer Karabiner DriverKit releases are not guaranteed to
work. Afterwards make sure it is enabled in System Settings, General -> Login
Items & Extensions -> Driver Extensions (at the bottom).

The Darwin module copies Kanata into `/Applications/Kanata.app` so macOS Privacy
grants are attached to a stable app bundle instead of a changing Nix Store path.
It is signed with a machine-local certificate (`Kanata Local Code Signing` in
the System keychain, created on first activation) so the grants survive kanata
rebuilds. Add that app as an allowed application under Privacy & Security ->
Input Monitoring. If Kanata logs
`IOHIDDeviceOpen error: (iokit/common) not permitted`, remove any existing
Kanata entries, re-add `/Applications/Kanata.app` with Cmd+Shift+G in the file
picker, and also allow it under Privacy & Security -> Accessibility. Kanata only
opens keyboards at startup, so restart it after granting:
`sudo launchctl kickstart -k system/org.nixos.kanata`.

After Kanata is running, go to Keyboard -> Keyboard Shortcuts... -> Modifier
Keys. If the Karabiner DriverKit VirtualHIDDevice appears there, select it as
the keyboard. It may not appear immediately after driver activation alone; the
virtual device is created when a root client such as Kanata requests it.

## Ristretto (NixOS/Windows Desktop)

Install NixOS first with `--flake .#ristretto`, then Windows next to it. TPM
auto unlock comes last, see [Setup TPM auto unlock](#setup-tpm-auto-unlock).

### Create Windows installer

To create the installation ISO for Windows, I use Chris Titus Tech's Windows
Utility to create a clean telemetry-free ISO that does not require a Microsoft
account (this has to be run on a Windows machine or in a VM). The commands
require administrator privileges, so run PowerShell as administrator.

First, enable execution of scripts in PowerShell, then load the tool:

```sh
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
irm "https://christitus.com/win" | iex
```

In the tool download the newest Windows ISO image from Microsoft. It then
applies the modifications and flashes a USB drive.

Go through the regular windows installation. When the installer asks for a
name, enter `michaelbrusegard` (lowercase, no space), since Windows derives the
`C:\Users\<name>` folder from this field.

After installation has finished go to Windows Update and run it to make sure the
system is updated. Also install updated drivers:

- [Chipset and Motherboard](https://rog.asus.com/motherboards/rog-crosshair/rog-crosshair-viii-impact-model/helpdesk_download/)
- [Processor and Graphics](https://www.amd.com/en/support/download/drivers.html)

Lastly enable bitlocker for additional security.

### NixOS WSL

Build the NixOS WSL tarball on a nix machine:

```sh
sudo nix run .#nixosConfigurations.ristretto-wsl.config.system.build.tarballBuilder
```

This produces `nixos.wsl` in the current directory. Put it on a flash drive and
copy it to the Windows machine.

Then install Windows Subsystem for Linux (WSL) on Windows:

```sh
wsl --install --no-distribution
```

Reboot the computer, move the `nixos.wsl` file over and install the distro:

```sh
wsl --install --from-file nixos.wsl
```

Enter it with `wsl`, add the user Age key to `~/.config/sops/age/keys.txt`,
then clone and rebuild the same way as on the desktops.

### Applying system preferences and installing packages

First run the WinUtil tool for runtime tweaks not handled by `setup.ps1`:

```sh
irm "https://christitus.com/win" | iex
```

Leave its "Ultimate Performance Profile" off: it keeps every core awake, which
costs about 100 W at idle and lowers the boost clock.

In the Updates tab select "Security Settings" to prevent Windows Updates
from automatically installing updates at the worst times.

Turn off Smart App Control under Windows Security > App & browser control. It
blocks Ardia and Feishin, which are not signed, and has no exceptions for
single apps.

Then run the `setup.ps1` script from an **elevated PowerShell** (the script
checks for admin itself and exits otherwise). It requires the NixOS WSL
distro to be running so it can reach files via `\\wsl.localhost\NixOS\...`:

```sh
powershell -ExecutionPolicy Bypass -File \
  \\wsl.localhost\NixOS\home\michaelbrusegard\Projects\infra\windows\setup.ps1
```

The script:

- Turns on the Windows SSH server, keys only and from the local subnet, with
  the same key as NixOS. `ssh ristretto-windows` opens PowerShell and
  `ssh ristretto-wsl` opens the WSL host. To do only this, before WSL is set
  up, run
  `irm https://github.com/michaelbrusegard/infra/raw/main/windows/ssh.ps1 | iex`.
- Installs winget packages (browsers, terminals, dev tools, games launchers).
- Symlinks the Windows Terminal settings from WSL.
- Copies in the PowerShell 7 profile.
- Copies in the FanControl config. After changing the fans in FanControl, copy
  `C:\Program Files (x86)\FanControl\Configurations\userConfig.json` back to
  `windows/programs/fancontrol/`, or the next run undoes it.
- Extracts `windows/keyboard.zip` and runs the MSKLC `setup.exe` to install
  the custom AltGr-on-US keyboard layout (edit `keyboard.klc` in MSKLC to
  modify).
- Copies the wallpaper, applies it as desktop + lock screen.
- Applies registry tweaks (dark mode, taskbar, NumLock off,
  fast key repeat, no mouse acceleration, etc.).

After running, make Ardia the default browser in Settings, which Windows does
not let a script do, and load Voicemeeter Banana's saved layout manually. The
`desktop.xml` lives at
`\\wsl.localhost\NixOS\home\michaelbrusegard\Projects\infra\windows\programs\voicemeeter\desktop.xml`.
In Voicemeeter use **Menu → Load Settings** and point at that file.

### Setup TPM auto unlock

Do this **after** Windows is installed and fully updated. Windows mutates
Secure Boot state, shifting PCR 7 and breaking earlier enrollments. Run
`lsblk` to map containers. `disk1` (24072T) holds three partitions:
`part1` ESP, `part2` LUKS `crypted-swap`, `part3` LUKS `crypted1` (root).
`disk2` (24057W) holds `part1` LUKS `crypted2`. All three LUKS volumes must
be enrolled. Missing `crypted1` (root) is what leaves me typing the
passphrase even after enrolling the others.

```sh
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0NC24072T-part2
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0NC24072T-part3
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5GXNF0NC24057W-part1
```

## Forte (NixOS Laptop)

ASUS ProArt P16 (H7606WW): AMD Ryzen AI iGPU + NVIDIA RTX 5080 mobile
dGPU. Single LUKS NVMe. Install with `--flake .#forte`, then enroll TPM auto
unlock:

```sh
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-id/nvme-MTFDKBA2T0QGN-1BN1AABGA_25194FF55405-part2
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-id/nvme-MTFDKBA2T0QGN-1BN1AABGA_25194FF55405-part3
```

## Piccolo (NixOS Laptop)

Lenovo Yoga Slim 7x (14Q8X9, 83ED0028MX): Snapdragon X Elite X1E-78-100,
32 GB, single 1 TB NVMe. It runs Omarchy's kernel, built from the pinned
`omarchy-pkgs` input (`modules/hosts/piccolo/kernel.nix`). No cache has that
build; `lungo`'s Linux builder or the laptop itself compiles it after every
bump of that input. Slack, Discord, Betaflight, Google's Android SDK and Ardia
ship no ARM Linux build and are left out.

Update the BIOS and firmware from Lenovo Vantage while Windows is still there,
since Lenovo may not ship them to Linux. The firmware Linux needs is in
`linux-firmware`, so nothing has to be copied off Windows. Turn off Secure Boot.

The NixOS ISO carries no device tree for this laptop and does not boot on it.
Boot Omarchy's Snapdragon ISO instead (F12 picks the stick) and press Space for
its live session. Join Wi-Fi, then as root set a password, set
`PermitRootLogin yes` in `/etc/ssh/sshd_config`, run
`systemctl enable --now sshd` and `ufw allow 22/tcp`. Over SSH, install Nix and
the NixOS install tools, and link them where non-interactive SSH finds them:

```sh
sh <(curl -L https://nixos.org/nix/install) --daemon --yes
nix --extra-experimental-features "nix-command flakes" profile add nixpkgs#nixos-install-tools
ln -sf /nix/var/nix/profiles/default/bin/* /root/.nix-profile/bin/* /usr/local/bin/
```

Build `.#nixosConfigurations.piccolo.config.system.build.toplevel` on `lungo`
first, then install without the kexec phase and copy the built system over:

```sh
nixos-anywhere --phases disko,install --extra-files ./keys --flake .#piccolo --disk-encryption-keys /tmp/secret.key ./secret.key --build-on local root@IP_ADDRESS
```

Run `sshd -T | grep -i permitrootlogin` first: the live image's own config
can say `prohibit-password`, which a file in `/etc/ssh/sshd_config.d/` named
`00-…` overrides. To install over an existing system without formatting, add
`--disko-mode mount` and open `disk1-root` with `cryptsetup` first: disko's
mount mode opens only the swap.

Power off, unplug the stick and boot. The boot loader is a signed systemd-boot,
and every generation boots from a signed UKI carrying the device tree
(`modules/hosts/piccolo/secure-boot.nix`); lanzaboote cannot load a device
tree yet. The firmware's console modes all render at the panel's resolution,
so the boot menu stays small. Then create the keys, rebuild so the boot files
are signed, and enroll the keys with Microsoft's (the firmware has no built-in
keys for `--firmware-builtin`):

```sh
sudo sbctl create-keys
sudo nixos-rebuild boot --flake ~/Projects/infra#piccolo
sudo sbctl verify
sudo sbctl enroll-keys --microsoft
```

Enable Secure Boot in the BIOS (F2, Security), boot, and enroll the TPM, which
Omarchy's kernel reaches through the SPSS:

```sh
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/disk-disk1-root
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/disk-disk1-swap
```

## Macchiato (NixOS Router)

Install with `--flake .#macchiato`. **Important:** setup TPM auto unlock before
leaving it headless:

```sh
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/ata-INTEL_SSDSCKKW120H6_CVLY630102UX120H-part2
```

## Cortado (NixOS Router)

Install with `--flake .#cortado`, then:

```sh
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-TWSC_TSC3AN128-H2T70S_TTSFA258HX00212-part2
```

Port 6 is WAN. Ports 1–5 are the `10.0.15.0/24` LAN, with Cortado at
`10.0.15.1`.

## Espresso (NixOS K3S Cluster)

The Espresso setup consists of the nodes espresso-0, espresso-1 and espresso-2
in a k3s cluster, so the install has to be done for each of the nodes with
`--flake .#espresso-NODE`. It is important to do espresso-0 first so the
cluster is bootstrapped.

Then TPM auto unlock for all the disks.

espresso-0:

```sh
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_970_EVO_Plus_500GB_S64BNF0RB59074B-part2
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_970_EVO_Plus_500GB_S64BNF0RB59074B-part3
```

espresso-1:

```sh
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_970_EVO_Plus_500GB_S64BNF0RB58943B-part2
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_970_EVO_Plus_500GB_S64BNF0RB58943B-part3
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/ata-MZ7LM3T8HMLP0D3_S37MNX0J600459-part1
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/ata-MZ7LM3T8HMLP0D3_S37MNX0J900816-part1
```

espresso-2:

```sh
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_970_EVO_Plus_500GB_S64BNF0RB59076B-part2
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/nvme-Samsung_SSD_970_EVO_Plus_500GB_S64BNF0RB59076B-part3
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/ata-MZ7LM3T8HMLP0D3_S37MNX0J600452-part1
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  /dev/disk/by-id/ata-MZ7LM3T8HMLP0D3_S37MNX0J600844-part1
```

## Freddo and Manata (NixOS Backup Servers)

`freddo` (one 2TB drive, HP ProBook 430 G2) and `manata` (two 1TB drives,
Raspberry Pi 4) run a restic `rest-server` as LAN backup targets. Both pool
their drives with mergerfs under `/srv/backup`, with numbered LUKS labels
(`dN`), so adding a drive later is mechanical. Neither has a TPM 2.0 chip, so
the system disk is unencrypted and the external drives unlock from a LUKS
keyfile stored as a sops secret. That works headless, but offers no protection
if the whole machine is stolen.

### Install Freddo

Follow [Installing a NixOS machine](#installing-a-nixos-machine) with
`--flake .#freddo`, but leave out `--disk-encryption-keys` and the TPM
enrollment. Keep the backup drives unplugged until it has booted. Press F9 for
the boot menu and F10 for the BIOS.

### Format the external drives

Extract the LUKS key from `secrets.yaml` into `./secret.key` **byte-identically**.
It must match what the host mounts with at `/run/secrets/luks/key`. Use
`sops --extract` without adding a trailing newline (a stray `\n` makes the key
48 bytes here but 47 at runtime, so the drive won't unlock):

```sh
sops --decrypt --extract '["luks"]["key"]' \
  ~/Projects/infra-secrets/hosts/freddo/secrets.yaml \
  | tr -d '\n' > ./secret.key
# sanity-check: this must equal the on-host keyfile length
wc -c ./secret.key
```

Then LUKS-format each drive with the label its crypttab entry expects,
addressing the drive by its stable `/dev/disk/by-id/` path.

Freddo (single 2TB drive):

```sh
sudo cryptsetup luksFormat --label freddo-d1-crypt \
  --pbkdf argon2id --pbkdf-memory 256000 --iter-time 2000 \
  /dev/disk/by-id/usb-Seagate_Ultra_Slim_PL_NA7V527Y-0:0 ./secret.key
sudo cryptsetup open --key-file ./secret.key /dev/disk/by-id/usb-Seagate_Ultra_Slim_PL_NA7V527Y-0:0 freddo-d1
sudo mkfs.ext4 /dev/mapper/freddo-d1
```

Manata (two 1TB drives):

```sh
sudo cryptsetup luksFormat --label manata-d1-crypt \
  --pbkdf argon2id --pbkdf-memory 256000 --iter-time 2000 \
  /dev/disk/by-id/usb-WD_Elements_25A2_5758353141353841454B5956-0:0 ./secret.key
sudo cryptsetup open --key-file ./secret.key /dev/disk/by-id/usb-WD_Elements_25A2_5758353141353841454B5956-0:0 manata-d1
sudo mkfs.ext4 /dev/mapper/manata-d1

sudo cryptsetup luksFormat --label manata-d2-crypt \
  --pbkdf argon2id --pbkdf-memory 256000 --iter-time 2000 \
  /dev/disk/by-id/usb-WD_Elements_25A2_575836314135383250313754-0:0 ./secret.key
sudo cryptsetup open --key-file ./secret.key /dev/disk/by-id/usb-WD_Elements_25A2_575836314135383250313754-0:0 manata-d2
sudo mkfs.ext4 /dev/mapper/manata-d2
```

To add a drive to a host later, format it with the next number (e.g.
`freddo-d2-crypt` → `freddo-d2`, same `--pbkdf` flags), then in the host's
`hardware.nix` add its `crypttab` line, a `/mnt/diskN` mount, and append
`/mnt/diskN` to the `/srv/backup` mergerfs device string and its
`requires-mounts-for`.

### Build, inject the host key, and flash Manata

Build on `ristretto`/`forte` (aarch64 binfmt), not `lungo`. The image is
keyless; the host key is injected afterwards via a loopback mount so it never
touches the nix store.

1. **Prepare the host key**: place it at the same path nixos-anywhere uses,
   `./keys/persistent/etc/ssh/ssh_host_ed25519_key` and
   `./keys/persistent/etc/ssh/ssh_host_ed25519_key.pub`. Ensure the private key
   is `0600`, or `ssh-keygen`/sshd reject it:

   ```sh
   chmod 600 ./keys/persistent/etc/ssh/ssh_host_ed25519_key
   ```

2. **Build the image**. Decompress to a temp file
   so it is kept out of the repo and easy to clean up:

   ```sh
   nix build .#nixosConfigurations.manata.config.system.build.sdImage
   img="$(mktemp --suffix=.img)"
   zstd -dc result/sd-image/*.img.zst > "$img"
   ```

3. **Mount the root partition** of the built image:

   ```sh
   loop="$(sudo losetup --find --partscan --show "$img")"
   mnt="$(mktemp -d)"
   sudo mount "${loop}p2" "$mnt"
   ```

4. **Inject the host key.** The NIXOS_SD partition (`p2`) mounts directly as
   `/persistent` at runtime, so a file at `$mnt/etc/ssh/...` becomes
   `/persistent/etc/ssh/...` on the booted system. Do **not** add a
   `persistent/` level (that would land at `/persistent/persistent/...` and the
   key would never be found). The private key **must** be `0600 root:root`, or
   sshd rejects it and generates a different key, breaking sops decryption. Use
   `install` (a plain `cp` preserves the source's `0644`), then `sync`:

   ```sh
   sudo install -d -m 755 "$mnt/etc/ssh"
   sudo install -m 600 ./keys/persistent/etc/ssh/ssh_host_ed25519_key "$mnt/etc/ssh/ssh_host_ed25519_key"
   sudo install -m 644 ./keys/persistent/etc/ssh/ssh_host_ed25519_key.pub "$mnt/etc/ssh/ssh_host_ed25519_key.pub"
   sudo sync
   ```

   Verify the injected key parses and its key material matches the `.pub` (a
   truncated key is silently rejected and regenerated at boot). Compare only the
   key field (field 2) since `ssh-keygen -y` and the `.pub` differ in trailing
   comment:

   ```sh
   [ "$(sudo ssh-keygen -y -f "$mnt/etc/ssh/ssh_host_ed25519_key" | cut -d' ' -f2)" \
     = "$(cut -d' ' -f2 "$mnt/etc/ssh/ssh_host_ed25519_key.pub")" ] \
     && echo "host key OK" || echo "HOST KEY MISMATCH - do not flash"
   ```

5. **Unmount, flash, and clean up** (`/dev/XXX` is the card):

   ```sh
   sudo umount "$mnt" && rmdir "$mnt" && sudo losetup -d "$loop"
   sudo dd if="$img" of=/dev/XXX bs=4M status=progress conv=fsync
   rm "$img"
   ```
