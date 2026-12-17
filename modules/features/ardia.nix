let
  palette = import ./theme/_palette.nix;
in
{
  flake.modules.nixos.ardia =
    { pkgs, ... }:
    {
      # Ardia asks polkit for this action before it copies the sync recovery
      # words or shows a saved password. Its .deb registers the action; the
      # AppImage does not, and without it those buttons do nothing.
      environment.systemPackages = [
        (pkgs.writeTextDir "share/polkit-1/actions/dev.ardia.linux.policy" (
          builtins.readFile ../../packages/ardia/reauth.policy
        ))
      ];
    };

  flake.modules.homeManager.ardia =
    {
      pkgs,
      lib,
      homePersistenceRoot ? null,
      ...
    }:
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin;

      # Chrome Web Store IDs.
      extensions = {
        # Stands in for Ardia's built-in uBlock Origin, which 0.2.51-nightly.4
        # no longer loads on Linux. The store stopped serving the full uBlock.
        # TODO: https://github.com/ardia-browser/ardia/issues/8024
        ublock-origin-lite = "ddkjiahejlhfcafbddmgiahcphecmpfh";
        bitwarden = "nngceckbapebfimnlniiiahkandclblb";
        vimium = "dbepggeogbaibhgnhhndojpepiihcmeb";
        sponsorblock = "mnjggcdmjocbbbhaepdhchncahnbgone";
        dearrow = "enamippconapkdmgfgjchkhakpfinmaj";
        return-youtube-dislike = "gebbhagfogifgggkldgodflihgfeippi";
        youtube-shorts-block = "jiaopdjbehhjgokpphdfgmapkobbnmjp";
        refined-github = "hlepfoohegkhhmjieoechaddaejaokhf";
        material-icons-for-github = "bggfcpfjbdkhfhfmkjpbhnkhnpjjeomc";
        enhanced-github = "anlikcnbgdeidpacdbdljnabclhahhmd";
        proton-vpn = "jplgfhpmjnbigmhklmmbgecoobifkmpa";
        fonts-ninja = "eljapbgkmlngdpckoiiibecpemleclhh";
        wappalyzer = "gppongmhjkpfnbhagpmjfkannfbllamg";
      };

      settings = {
        DefaultSearchProviderEnabled = true;
        DefaultSearchProviderName = "DuckDuckGo";
        DefaultSearchProviderKeyword = "ddg";
        DefaultSearchProviderSearchURL = "https://duckduckgo.com/?q={searchTerms}";
        SearchSuggestEnabled = false;
        PasswordManagerEnabled = false;
        AutofillSettings = [
          {
            url_pattern = "*";
            blocked_types = [ "all" ];
          }
        ];
        NetworkPredictionOptions = 2;
        HttpsOnlyMode = "force_balanced_enabled";
        BlockThirdPartyCookies = true;
        DefaultBrowserSettingEnabled = false;
        PromptForDownloadLocation = false;
        RestoreOnStartup = 1;
      };

      # Unmanaged Macs only take recommended policies, and RestoreOnStartup is
      # filtered there as sensitive, so set it by hand on macOS.
      darwinSettings = removeAttrs settings [ "RestoreOnStartup" ];

      policies = settings // {
        ExtensionInstallForcelist = lib.attrValues extensions;
      };
      ardia = pkgs.ardia.override { inherit policies; };

      # Ardia reads ⌘ as Ctrl and ⌃ as Super on Linux, which is where kanata puts
      # Cmd and Control, so one file gives the same keys on both machines. These
      # are its Linux defaults that differ from the Mac ones; the glyphs are its
      # own Mac notation. Clear Browsing Data is unbound because kanata sends its
      # Ctrl+Shift+Backspace for Cmd+Backspace, delete to line start.
      shortcuts = {
        "tabSwitcher:forward" = "⌃⇥";
        "tabSwitcher:backward" = "⌃⇧⇥";
        openSplitPane = "⌃⇧=";
        openSplitPaneBelow = "⌃⇧-";
        moveSplitPaneLeft = "⌃⌥←";
        moveSplitPaneRight = "⌃⌥→";
        moveSplitPaneUp = "⌃⌥↑";
        moveSplitPaneDown = "⌃⌥↓";
        downloads = "⇧⌘J";
        javaScriptConsole = "⌥⌘J";
        devTools = "⌥⌘I";
        emailPageLocation = "⇧⌘I";
        jumpToSelection = "⌘J";
        clearBrowsingData = "";
      }
      // lib.listToAttrs (
        lib.imap1 (n: id: lib.nameValuePair "switchProfile:${id}" "⌃${toString n}") spaces
      );

      # Linux switches spaces with Alt+1–9, which Hyprland takes for workspaces,
      # so they get the Mac's ⌃1–9. Ardia keys them by a space ID each machine
      # generates and skips IDs it doesn't have; these are forte's, in sidebar
      # order. The Mac needs none, ⌃1–9 is already its default.
      spaces = [
        "default"
        "p-mwyxr8pih9lu-1"
      ];

      # The Keyboard Shortcuts command: the changed keys above, written out,
      # and the Chromium ones Ardia keeps.
      shortcutNames = {
        "tabSwitcher:forward" = "Switch tabs";
        "tabSwitcher:backward" = "Switch tabs backwards";
        openSplitPane = "Split the page right";
        openSplitPaneBelow = "Split the page below";
        moveSplitPaneLeft = "Move the split left";
        moveSplitPaneRight = "Move the split right";
        moveSplitPaneUp = "Move the split up";
        moveSplitPaneDown = "Move the split down";
        downloads = "Downloads";
        javaScriptConsole = "JavaScript console";
        devTools = "Developer tools";
        emailPageLocation = "Email the page link";
        jumpToSelection = "Jump to the selection";
      };
      glyphs = {
        "⌘" = "Cmd";
        "⌃" = "Ctrl";
        "⌥" = "Option";
        "⇧" = "Shift";
      };
      spell =
        combo:
        let
          key =
            lib.replaceStrings
              (
                lib.attrNames glyphs
                ++ [
                  "⇥"
                  "-"
                ]
              )
              (
                map (_: "") (lib.attrNames glyphs)
                ++ [
                  "Tab"
                  "−"
                ]
              )
              combo;
          mods = lib.filter (g: lib.hasInfix g combo) [
            "⌘"
            "⌃"
            "⌥"
            "⇧"
          ];
        in
        lib.concatStringsSep "+" (map (g: glyphs.${g}) mods ++ [ key ]);
      shortcutList =
        lib.mapAttrs' (action: combo: lib.nameValuePair (spell combo) shortcutNames.${action}) (
          lib.filterAttrs (action: combo: combo != "" && shortcutNames ? ${action}) shortcuts
        )
        // {
          "Cmd+T" = "New tab";
          "Cmd+W" = "Close the tab";
          "Cmd+Shift+T" = "Reopen the closed tab";
          "Cmd+N" = "New window";
          "Cmd+Shift+N" = "New private window";
          "Cmd+L" = "Address bar";
          "Cmd+R" = "Reload";
          "Cmd+F" = "Find on the page";
          "Cmd+[" = "Back";
          "Cmd+]" = "Forward";
          "Cmd+1–8" = "Go to tab 1 to 8";
          "Cmd+9" = "Last tab";
          "Ctrl+1–9" = "Go to space 1 to 9";
          "Cmd+=" = "Zoom in";
          "Cmd+−" = "Zoom out";
          "Cmd+0" = "Actual size";
        };

      # Only the solid roles: the white overlays Ardia draws hovers and plates
      # with sit as well on Catppuccin as on its own greys. Both machines run
      # dark, so the light appearance stays Ardia's.
      themeName = "catppuccin-${palette.flavor}";
      theme = with palette.colors; {
        dark = {
          card = "${base}80";
          cardEdge = "${crust}59";
          textPrimary = text;
          textTab = "${text}C7";
          textSecondary = subtext0;
          textTertiary = overlay1;
          icon = subtext1;
          iconDisabled = overlay0;
          mark = text;
          tabSelected = "${surface0}80";
          tabSelectedText = text;
          panel = base;
          panelBorder = surface0;
          selection = "${surface2}B3";
          placeholder = overlay1;
          goButton = accent;
          goButtonHover = lavender;
          goButtonPressed = sapphire;
          onPrimary = crust;
          ntpBarSolid = surface0;
          ntpBarBorder = surface1;
          inherit accent;
          popoverFill = "${mantle}F0";
          popoverTint = "${mantle}B8";
          popoverBorder = surface0;
          tooltipFill = crust;
          tooltipText = text;
          ringRadioOn = accent;
          field = "${crust}40";
          formAccent = accent;
          formAccentPressed = sapphire;
          onAccent = base;
          destructive = red;
          warning = peach;
          success = green;
          searchFlash = "${accent}38";
          progressTrack = overlay0;
          toastFill = "${mantle}E6";
        };
      };
      accent = palette.colors.${palette.accent};
      configDir = if isDarwin then "ardia" else "ardia/config";
      # Ardia ships no ARM Linux build.
      available = isDarwin || lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.ardia;
    in
    {
      # home.persistence only exists on hosts with impermanence, so it is left out
      # rather than mkIf'd; both conditions are module arguments, not config.
      config = lib.mkIf available (
        lib.mkMerge (
          [
            {
              local.shortcuts.ardia = {
                name = "Ardia";
                class = "^ardia$";
                keys = shortcutList;
              };

              # The Mac gets Ardia from its Homebrew cask.
              home.packages = lib.optional (!isDarwin) ardia;

              xdg.configFile = {
                "${configDir}/config.json".text = builtins.toJSON {
                  settings = { inherit shortcuts; };
                  theme = themeName;
                };
                "${configDir}/themes/${themeName}.json".text = builtins.toJSON theme;
              };
            }

            (lib.mkIf (!isDarwin) {
              xdg.mimeApps.defaultApplications = lib.genAttrs [
                "text/html"
                "application/xhtml+xml"
                "application/x-extension-htm"
                "application/x-extension-html"
                "application/x-extension-shtml"
                "application/x-extension-xht"
                "application/x-extension-xhtml"
                "x-scheme-handler/http"
                "x-scheme-handler/https"
                "x-scheme-handler/about"
                "x-scheme-handler/unknown"
              ] (_: [ "ardia.desktop" ]);

              # A link starts the newly installed Ardia, which does not hand it to
              # an older one still running: it opens a second browser on the same
              # profile, which crashes and breaks the handoff until Ardia restarts.
              home.activation.ardiaRestartNotice = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                browser=${ardia.contents}/lib/ardia/chrome
                stale=
                for exe in /proc/[0-9]*/exe; do
                  running=$(readlink "$exe" 2>/dev/null) || continue
                  case $running in
                    */lib/ardia/chrome | */lib/ardia/chrome" (deleted)") [ "$running" = "$browser" ] || stale=1 ;;
                  esac
                done
                if [ -n "$stale" ]; then
                  run env DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus" \
                    ${lib.getExe pkgs.libnotify} --app-name=Ardia --urgency=critical \
                    --hint=string:x-shell-glyph:F0453 --hint=string:x-shell-tone:yellow \
                    "Ardia was updated" "Restart it so links open as tabs again." || true
                fi
              '';
            })

            # macOS only forces policies from MDM profiles; preferences in Ardia's
            # domain apply as recommended defaults the user can still change, and
            # extensions are offered through the External Extensions directory.
            (lib.mkIf isDarwin {
              targets.darwin.defaults."com.ardia.browser" = darwinSettings;
              home.file = lib.mapAttrs' (
                _: id:
                lib.nameValuePair
                  "Library/Application Support/com.ardia.browser/Chromium/External Extensions/${id}.json"
                  {
                    text = builtins.toJSON {
                      external_update_url = "https://clients2.google.com/service/update2/crx";
                    };
                  }
              ) extensions;
            })
          ]
          ++ lib.optional (homePersistenceRoot != null) {
            home.persistence.${homePersistenceRoot}.directories = [
              ".config/ardia"
              # Ardia unpacks its command-line tool here on first start.
              ".local/share/ardia"
            ];
          }
        )
      );
    };
}
