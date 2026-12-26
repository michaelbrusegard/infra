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
        else if pkgs.stdenv.hostPlatform.isx86_64 then
          # The other x86 desktops have AMD GPUs. The HIP build is in the cache.
          pkgs.blender.override { rocmSupport = true; }
        else
          pkgs.blender;
      # Slack, Discord and Betaflight's nwjs ship no ARM Linux build.
      armLinux = pkgs.stdenv.hostPlatform.isLinux && pkgs.stdenv.hostPlatform.isAarch64;
    in
    {
      home = {
        packages =
          with pkgs;
          [
            signal-desktop
            bulwark-desktop
            tasks-org
            bitwarden-cli
            rapidraw
          ]
          ++ lib.optionals (!armLinux) [
            # Keep the desktop files while allowing slack-cli to own bin/slack.
            (lib.lowPrio slack)
          ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
            fluffychat
            rustdesk-flutter
            imv
            feishin
            moonfin

            transmission_4-gtk
            bitwarden-desktop
            blenderLinux
            opencloudClient
          ]
          ++ lib.optionals (pkgs.stdenv.hostPlatform.isLinux && !armLinux) [
            discord
            betaflight-configurator
          ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
            brewCasks.rustdesk

            brewCasks.linearmouse
            brewCasks.stats
            brewCasks.discord

            brewCasks.transmission
            brewCasks.bitwarden
            blenderDarwin
            brewCasks.betaflight-configurator
            feishin
            brewCasks.moonfin
            brewCasks.opencloud
          ];

        # Bitwarden's default store for its key makes the kernel refuse to
        # hibernate while the app runs. Swap, where the image goes, is encrypted.
        sessionVariables = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          SECURE_KEY_CONTAINER_BACKEND = "mlock";
        };

        # The CLI talks to bitwarden.com until it is pointed at the vault, and
        # refuses to switch servers while logged in.
        activation.bitwardenServer =
          let
            bw = lib.getExe' pkgs.bitwarden-cli "bw";
            server = "https://vault.asgard.michaelbrusegard.com";
          in
          lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            if [ "$(${bw} config server 2>/dev/null)" != ${server} ]; then
              run ${bw} config server ${server} \
                || echo "bw is logged in to another server; log out to switch it to ${server}" >&2
            fi
          '';
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence = {
          ${homePersistenceRoot}.directories = [
            ".config/Signal"
            ".config/Slack"
            ".config/Bulwark"
            ".local/share/tasks.org"
            ".config/Bitwarden"
            ".config/Bitwarden CLI"
            ".config/OpenCloud"
            ".config/discord"
            ".config/blender"
            ".config/transmission"
            ".config/feishin"
            ".local/share/org.moonfin.linux"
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
