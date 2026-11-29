{
  flake.modules.homeManager.desktop-apps =
    {
      pkgs,
      lib,
      osConfig,
      homePersistenceRoot ? null,
      ...
    }:
    let
      nvidia = osConfig.hardware.nvidia;
      opencloudClient = pkgs.symlinkJoin {
        name = "${pkgs.opencloud-desktop.pname}-portal-dialogs";
        paths = [ pkgs.opencloud-desktop ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          target=$(readlink -f "$out/bin/opencloud")
          rm "$out/bin/opencloud"
          makeWrapper "$target" "$out/bin/opencloud" \
            --set QT_QPA_PLATFORMTHEME xdgdesktopportal
        '';
      };
      # The client's own "Start on login" entry points at an unwrapped store
      # path and lives in ~/.config/autostart, which impermanence wipes.
      opencloudAutostart = pkgs.makeDesktopItem {
        name = "opencloud-autostart";
        desktopName = "OpenCloud";
        exec = "${opencloudClient}/bin/opencloud";
        icon = "opencloud";
        noDisplay = true;
      };
      blenderDarwin = pkgs.brewCasks.blender.overrideAttrs (old: {
        # download.blender.org challenges non-browser fetchers with Cloudflare.
        # Keep the cask-provided hash while fetching the same artifact from a mirror.
        src = pkgs.fetchurl {
          url = "https://mirrors.ocf.berkeley.edu/blender/release/Blender${lib.versions.majorMinor old.version}/${old.src.name}";
          sha256 = old.src.outputHash;
        };
      });
      # Cycles needs CUDA kernels built in to see an NVIDIA GPU. No cache has
      # this build, so compile kernels only for the host's cudaCapabilities.
      # With PRIME offload, the viewport and EEVEE go to the NVIDIA GPU too.
      blenderLinux =
        if nvidia.enabled then
          (pkgs.blender.override { cudaSupport = true; }).overrideAttrs (old: {
            cmakeFlags = old.cmakeFlags ++ [
              (lib.cmakeFeature "CYCLES_CUDA_BINARIES_ARCH" (
                lib.concatStringsSep ";" pkgs.cudaPackages.flags.realArches
              ))
            ];
            postFixup =
              old.postFixup
              + lib.optionalString nvidia.prime.offload.enable ''
                wrapProgram $out/bin/blender \
                  --set __NV_PRIME_RENDER_OFFLOAD 1 \
                  --set __NV_PRIME_RENDER_OFFLOAD_PROVIDER NVIDIA-G0 \
                  --set __GLX_VENDOR_LIBRARY_NAME nvidia \
                  --set __VK_LAYER_NV_optimus NVIDIA_only
              '';
          })
        else
          # The other Linux desktops have AMD GPUs. The HIP build is in the cache.
          pkgs.blender.override { rocmSupport = true; };

      # Blender's whole default key map, read from the data it ships, so the
      # Keyboard Shortcuts command lists it exactly.
      blenderKeymap = pkgs.writeShellScript "blender-keymap" ''
        out=$(${pkgs.coreutils}/bin/mktemp)
        trap '${pkgs.coreutils}/bin/rm -f "$out"' EXIT
        ${blenderLinux}/bin/blender --background --factory-startup \
          --python ${./blender-keymap.py} -- "$out" >/dev/null 2>&1
        ${pkgs.coreutils}/bin/cat "$out"
      '';
    in
    {
      local.shortcuts.blender = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        name = "Blender";
        class = "^[Bb]lender$";
        command = "${blenderKeymap}";
      };

      home = {
        packages =
          with pkgs;
          [
            signal-desktop
            # Keep the desktop files while allowing slack-cli to own bin/slack.
            (lib.lowPrio slack)
            bulwark-desktop
            bitwarden-cli
            rapidraw
          ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
            mattermost-desktop
            discord
            fluffychat
            rustdesk-flutter
            imv
            feishin

            transmission_4-gtk
            bitwarden-desktop
            blenderLinux
            betaflight-configurator
            opencloudClient
          ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
            brewCasks.rustdesk
            brewCasks.mattermost

            brewCasks.linearmouse
            brewCasks.stats
            brewCasks.discord

            brewCasks.transmission
            brewCasks.bitwarden
            blenderDarwin
            brewCasks.betaflight-configurator
            feishin
            brewCasks.opencloud
          ];
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence = {
          ${homePersistenceRoot}.directories = [
            ".config/Signal"
            ".config/Mattermost"
            ".config/Slack"
            ".config/Bulwark"
            ".config/Bitwarden"
            ".config/Bitwarden CLI"
            ".config/OpenCloud"
            ".config/discord"
            ".config/blender"
            ".config/transmission"
            ".config/feishin"
            ".config/rustdesk"
            ".config/io.github.CyberTimon.RapidRAW"
            ".local/share/io.github.CyberTimon.RapidRAW"
            "Manafish"
          ];
        };
      };

      xdg.autostart = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        enable = true;
        entries = [ "${opencloudAutostart}/share/applications/opencloud-autostart.desktop" ];
      };

      xdg.mimeApps.defaultApplications = {
        "image/png" = [ "imv.desktop" ];
        "image/jpeg" = [ "imv.desktop" ];
      };
    };
}
