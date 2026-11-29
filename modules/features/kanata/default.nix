{
  flake.modules.nixos.kanata =
    { pkgs, ... }:
    {
      services.kanata = {
        enable = true;
        # Without jtroo/kanata#2129 kanata misses a keyboard plugged in a second
        # time and never grabs it. No release has the fix yet, 1.12.0 included.
        package = pkgs.kanata.overrideAttrs (old: {
          patches = old.patches or [ ] ++ [
            (pkgs.fetchpatch {
              url = "https://github.com/jtroo/kanata/commit/d627fe68d5059d86971c775365f2bdf0c98b46a7.patch";
              hash = "sha256-9MZKSfUtfYni0q+m/mQnMIxi+8QZtv+XMjAlaIhVRUg=";
            })
          ];
        });
        keyboards.default = {
          configFile = ./linux.kbd;
          # TCP server (localhost) so the game-mode watcher can switch to the
          # nomods layer while gaming. Harmless when unused.
          port = 5829;
        };
      };
    };

  flake.modules.darwin.kanata =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (config.system) primaryUser;
      karabinerVhidManager = "/Applications/.Karabiner-VirtualHIDDevice-Manager.app/Contents/MacOS/Karabiner-VirtualHIDDevice-Manager";
      kanataApp = "/Applications/Kanata.app";
      stableKanata = "${kanataApp}/Contents/MacOS/kanata";
      stableKeyboardWatcherDir = "/Library/Application Support/Kanata";
      stableKeyboardWatcher = "${stableKeyboardWatcherDir}/keyboard-watcher";
      kanataConfig = ./darwin.kbd;
      openssl = lib.getExe pkgs.openssl;
      # An ad-hoc signature pins the Input Monitoring grant to the binary's
      # cdhash, so every kanata rebuild silently revoked it. Sign with a
      # machine-local self-signed certificate instead: the designated requirement
      # becomes identifier + certificate, which survives rebuilds. The key is
      # generated on first activation and only lives in the System keychain.
      signingKeychain = "/Library/Keychains/System.keychain";
      signingIdentity = "Kanata Local Code Signing";
      ensureSigningIdentity = ''
        if ! security find-identity -p codesigning ${signingKeychain} \
          | grep -F '"${signingIdentity}"' >/dev/null; then
          echo "creating kanata code signing identity..." >&2
          (
            umask 077
            tmp=$(mktemp -d)
            pass=$(${openssl} rand -hex 16)
            ${openssl} req -x509 -newkey rsa:2048 -nodes -days 36500 \
              -subj ${lib.escapeShellArg "/CN=${signingIdentity}"} \
              -addext "basicConstraints=critical,CA:false" \
              -addext "keyUsage=critical,digitalSignature" \
              -addext "extendedKeyUsage=critical,codeSigning" \
              -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
            ${openssl} pkcs12 -export -legacy -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
              -out "$tmp/identity.p12" -passout "pass:$pass"
            security import "$tmp/identity.p12" -k ${signingKeychain} \
              -P "$pass" -T /usr/bin/codesign
            rm -rf "$tmp"
          )
        fi
      '';
      forceActivateKarabiner = ''
        primary_uid=$(/usr/bin/id -u ${primaryUser})
        launchctl asuser "$primary_uid" sudo -u ${primaryUser} \
          ${lib.escapeShellArg karabinerVhidManager} forceActivate || true
      '';
      ensureLaunchDaemon = label: ''
        if ! launchctl print system/org.nixos.${label} >/dev/null 2>&1; then
          echo "loading ${label} launch daemon..." >&2
          launchctl bootout system /Library/LaunchDaemons/org.nixos.${label}.plist >/dev/null 2>&1 || true
          launchctl bootstrap system /Library/LaunchDaemons/org.nixos.${label}.plist
          launchctl enable system/org.nixos.${label}
        fi
      '';
      reloadLaunchDaemon = label: ''
        launchctl bootout system/org.nixos.${label} >/dev/null 2>&1 || true
        launchctl bootstrap system /Library/LaunchDaemons/org.nixos.${label}.plist
        launchctl enable system/org.nixos.${label}
      '';
      # Kanata only grabs keyboards that are connected when it starts; a keyboard
      # plugged in later is never seized. Poll the set of external keyboards and
      # restart kanata when it changes so it re-grabs everything currently
      # connected. A launchd IOKit LaunchEvent was unreliable after reboot and left
      # this job in EX_CONFIG without running.
      #
      # Restarting kanata recreates its Karabiner virtual keyboard and the seized
      # devices' event services, so the state file must only change when a device
      # genuinely comes or goes:
      # fingerprint by vendor/product/location only — hidutil row order, registry
      # IDs, and event-service rows all flap with kanata's seize/release cycle.
      # The kanata pid is tracked alongside so a keyboard replugged after kanata
      # itself crashed and respawned still triggers a re-grab.
      # Keep the launchd executable outside both the Nix store and Kanata.app. At
      # early boot the store may not be mounted yet, which leaves the interval job
      # stuck in EX_CONFIG. Adding it to the app bundle would change Kanata's ad-hoc
      # code signature and invalidate its Input Monitoring permission.
      kanataKeyboardWatcher = pkgs.writeTextFile {
        name = "kanata-keyboard-watcher";
        executable = true;
        text = ''
          #!/bin/bash
          sleep 1
          state=/var/run/org.nixos.kanata.keyboards
          kanata_pid() {
            /bin/launchctl print system/org.nixos.kanata 2>/dev/null \
              | /usr/bin/grep -m1 '[[:space:]]pid = ' | /usr/bin/awk '{print $3}'
          }
          current=$(/usr/bin/hidutil list --matching '{"DeviceUsagePage":1,"DeviceUsage":6}' \
            | /usr/bin/grep '^0x' \
            | /usr/bin/grep -v 'Apple Internal Keyboard' \
            | /usr/bin/grep -v 'Karabiner' \
            | /usr/bin/awk '{print $1, $2, $3}' | /usr/bin/sort -u || true)
          hash=$(printf '%s' "$current" | /sbin/md5 -q)
          new="$hash $(kanata_pid)"
          old=$(/bin/cat "$state" 2>/dev/null || true)
          if [ "$new" != "$old" ]; then
            echo "$(date '+%F %T') keyboard set or kanata pid changed, restarting kanata"
            /bin/launchctl kickstart -k system/org.nixos.kanata
            pid=""
            for _ in 1 2 3 4 5 6 7 8 9 10; do
              sleep 1
              pid=$(kanata_pid)
              [ -n "$pid" ] && break
            done
            printf '%s %s' "$hash" "$pid" > "$state"
          fi
        '';
      };
    in
    {
      environment.systemPackages = [ pkgs.kanata-with-cmd ];
      system.activationScripts.postActivation.text = ''
        install -d -m 755 ${lib.escapeShellArg "${kanataApp}/Contents/MacOS"}
        install -d -m 755 ${lib.escapeShellArg "${kanataApp}/Contents/Resources"}
        install -d -m 755 ${lib.escapeShellArg stableKeyboardWatcherDir}
        install -m 755 ${pkgs.kanata-with-cmd}/bin/kanata ${stableKanata}
        install -m 755 ${kanataKeyboardWatcher} ${lib.escapeShellArg stableKeyboardWatcher}
        rm -f ${lib.escapeShellArg "${kanataApp}/Contents/MacOS/keyboard-watcher"}
        cat > ${lib.escapeShellArg "${kanataApp}/Contents/Info.plist"} <<'EOF'
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
          "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>CFBundleExecutable</key>
          <string>kanata</string>
          <key>CFBundleIdentifier</key>
          <string>org.nixos.kanata</string>
          <key>CFBundleName</key>
          <string>Kanata</string>
          <key>CFBundlePackageType</key>
          <string>APPL</string>
          <key>CFBundleShortVersionString</key>
          <string>1.11.0</string>
          <key>CFBundleVersion</key>
          <string>1.11.0</string>
        </dict>
        </plist>
        EOF
        ${ensureSigningIdentity}
        codesign --force --deep --keychain ${signingKeychain} \
          --sign ${lib.escapeShellArg signingIdentity} ${lib.escapeShellArg kanataApp} >/dev/null

        chmod 755 /Library/Logs/Kanata

        ${ensureLaunchDaemon "karabiner-vhiddaemon"}
        ${ensureLaunchDaemon "karabiner-vhidmanager"}
        ${forceActivateKarabiner}
        ${ensureLaunchDaemon "kanata"}
        ${reloadLaunchDaemon "kanata-keyboard-watcher"}
      '';

      launchd.daemons = {
        kanata = {
          serviceConfig = {
            ProgramArguments = [
              stableKanata
              "--no-wait"
              "-c"
              "${kanataConfig}"
            ];
            RunAtLoad = true;
            KeepAlive = true;
            StandardErrorPath = "/Library/Logs/Kanata/kanata.err.log";
            StandardOutPath = "/Library/Logs/Kanata/kanata.out.log";
          };
        };
        karabiner-vhiddaemon = {
          serviceConfig = {
            ProgramArguments = [
              "/Library/Application Support/org.pqrs/Karabiner-DriverKit-VirtualHIDDevice/Applications/Karabiner-VirtualHIDDevice-Daemon.app/Contents/MacOS/Karabiner-VirtualHIDDevice-Daemon"
            ];
            RunAtLoad = true;
            KeepAlive = true;
          };
        };
        karabiner-vhidmanager = {
          serviceConfig = {
            ProgramArguments = [
              "/Applications/.Karabiner-VirtualHIDDevice-Manager.app/Contents/MacOS/Karabiner-VirtualHIDDevice-Manager"
              "activate"
            ];
            RunAtLoad = true;
          };
        };
        kanata-keyboard-watcher = {
          serviceConfig = {
            ProgramArguments = [ stableKeyboardWatcher ];
            RunAtLoad = true;
            StartInterval = 5;
            StandardErrorPath = "/Library/Logs/Kanata/keyboard-watcher.err.log";
            StandardOutPath = "/Library/Logs/Kanata/keyboard-watcher.out.log";
          };
        };
      };
    };
}
