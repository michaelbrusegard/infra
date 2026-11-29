let
  palette = import ./_palette.nix;
  inherit (palette) colors flavor accent;
  themeName = "Catppuccin Mocha";
in
{
  flake.modules.nixos.theme =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      # The boot splash stays out of the palette: true black for OLED panels.
      boot.plymouth = lib.mkIf config.boot.plymouth.enable {
        theme = "nixos-connect";
        themePackages = [ pkgs.plymouth-nixos-connect ];
      };
    };

  flake.modules.homeManager.theme =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # Catppuccin's ports for the tools that ship no Catppuccin theme of their
      # own. bat, Ghostty, Helix and opencode do, so they only name it.
      port =
        repo: rev: hash:
        pkgs.fetchFromGitHub {
          owner = "catppuccin";
          inherit repo rev hash;
        };
      btop =
        port "btop" "f437574b600f1c6d932627050b15ff5153b58fa3"
          "sha256-mEGZwScVPWGu+Vbtddc/sJ+mNdD2kKienGZVUcTSl+c=";
      eza =
        port "eza" "70f805f6cc27fa5b91750b75afb4296a0ec7fec9"
          "sha256-Q+C07IReQQBO5xYuFiFbS1wjmO4gdt/wIJWHNwIizSc=";
      k9s =
        port "k9s" "fdbec82284744a1fc2eb3e2d24cb92ef87ffb8b4"
          "sha256-9h+jyEO4w0OnzeEKQXJbg9dvvWGZYQAO4MbgDn6QRzM=";
      delta =
        port "delta" "74b47a345638a2f19b3e5bdb9d7e4984066f9ac7"
          "sha256-NjqqB/BHqduiNWKeksiRZUMfjRUodJlsVu1yaEIZRsM=";
      zshHighlighting =
        port "zsh-syntax-highlighting" "7926c3d3e17d26b3779851a2255b95ee650bd928"
          "sha256-l6tztApzYpQ2/CiKuLBf8vI2imM6vPJuFdNDSEi7T/o=";
      glamour =
        port "glamour" "00c97fa3823d272d9d041d5d872ae6335555a776"
          "sha256-SI/COnVFdKltMRqeqLTbR/Rh0xUJcWSqiX/YlR221eo=";
      k9sSkin = "catppuccin-${flavor}";
      k9sSkinPath = "k9s/skins/${k9sSkin}.yaml";
      # k9s reads ~/Library/Application Support on macOS unless XDG paths are on.
      k9sUsesXdg = !pkgs.stdenv.hostPlatform.isDarwin || config.xdg.enable;
    in
    {
      programs = {
        bat.config.theme = themeName;
        ghostty.settings.theme = themeName;
        helix.settings = {
          theme = "catppuccin_${flavor}";
          editor.color-modes = lib.mkDefault true;
        };
        opencode.tui.theme = "catppuccin";
        btop.settings.color_theme = "catppuccin_${flavor}.theme";
        k9s.settings.k9s.ui.skin = k9sSkin;
        delta.options.features = "catppuccin-${flavor}";
        # Before zsh-syntax-highlighting loads at 1000, which reads these styles.
        zsh.initContent = lib.mkIf config.programs.zsh.syntaxHighlighting.enable (
          lib.mkOrder 950 ''
            source '${zshHighlighting}/themes/catppuccin_${flavor}-zsh-syntax-highlighting.zsh'
          ''
        );
        git.includes =
          lib.mkIf (config.programs.delta.enable && config.programs.delta.enableGitIntegration)
            [
              { path = "${delta}/catppuccin.gitconfig"; }
            ];
      };

      xdg.configFile = {
        "btop/themes/catppuccin_${flavor}.theme" = lib.mkIf config.programs.btop.enable {
          source = "${btop}/themes/catppuccin_${flavor}.theme";
        };
        "eza/theme.yml" = lib.mkIf config.programs.eza.enable {
          source = "${eza}/themes/${flavor}/catppuccin-${flavor}-${accent}.yml";
        };
        ${k9sSkinPath} = lib.mkIf (config.programs.k9s.enable && k9sUsesXdg) {
          source = "${k9s}/dist/${k9sSkin}.yaml";
        };
      };

      # Markdown styling for glow, gh and other tools built on glamour.
      home.sessionVariables.GLAMOUR_STYLE = "${glamour}/themes/catppuccin-${flavor}.json";

      home.file."Library/Application Support/${k9sSkinPath}" =
        lib.mkIf (config.programs.k9s.enable && !k9sUsesXdg)
          {
            source = "${k9s}/dist/${k9sSkin}.yaml";
          };
    };

  flake.modules.homeManager.desktop-theme =
    { lib, pkgs, ... }:
    let
      font = {
        name = "Geist";
        size = 11;
        package = pkgs.geist-font;
      };
      iconTheme = {
        name = "Papirus-Dark";
        package = pkgs.catppuccin-papirus-folders.override { inherit flavor accent; };
      };
      kdeColors = pkgs.catppuccin-kde.override {
        flavour = [ flavor ];
        accents = [ accent ];
      };
      colorSchemeName = "Catppuccin${lib.toSentenceCase flavor}${lib.toSentenceCase accent}";

      # libadwaita takes its colours from these named colours, and adw-gtk3
      # gives GTK 3 apps the same look and the same names, so one stylesheet
      # themes both toolkits without a GTK theme of its own.
      adwaitaColors = with colors; ''
        @define-color accent_color ${accent'};
        @define-color accent_bg_color ${accent'};
        @define-color accent_fg_color ${base};
        @define-color destructive_color ${red};
        @define-color destructive_bg_color ${red};
        @define-color destructive_fg_color ${base};
        @define-color success_color ${green};
        @define-color success_bg_color ${green};
        @define-color success_fg_color ${base};
        @define-color warning_color ${yellow};
        @define-color warning_bg_color ${yellow};
        @define-color warning_fg_color ${base};
        @define-color error_color ${red};
        @define-color error_bg_color ${red};
        @define-color error_fg_color ${base};
        @define-color window_bg_color ${base};
        @define-color window_fg_color ${text};
        @define-color view_bg_color ${mantle};
        @define-color view_fg_color ${text};
        @define-color headerbar_bg_color ${mantle};
        @define-color headerbar_fg_color ${text};
        @define-color headerbar_border_color ${surface0};
        @define-color headerbar_backdrop_color ${base};
        @define-color headerbar_shade_color rgba(0, 0, 0, 0.36);
        @define-color sidebar_bg_color ${mantle};
        @define-color sidebar_fg_color ${text};
        @define-color sidebar_backdrop_color ${base};
        @define-color sidebar_shade_color rgba(0, 0, 0, 0.36);
        @define-color secondary_sidebar_bg_color ${base};
        @define-color secondary_sidebar_fg_color ${text};
        @define-color card_bg_color ${surface0};
        @define-color card_fg_color ${text};
        @define-color card_shade_color rgba(0, 0, 0, 0.36);
        @define-color dialog_bg_color ${base};
        @define-color dialog_fg_color ${text};
        @define-color popover_bg_color ${surface0};
        @define-color popover_fg_color ${text};
        @define-color popover_shade_color rgba(0, 0, 0, 0.36);
        @define-color thumbnail_bg_color ${surface0};
        @define-color thumbnail_fg_color ${text};
        @define-color shade_color rgba(0, 0, 0, 0.36);
        @define-color scrollbar_outline_color ${crust};
      '';
      accent' = colors.${accent};
    in
    {
      home.pointerCursor = {
        package = pkgs.bibata-cursors;
        name = "Bibata-Modern-Classic";
        size = 24;
        gtk.enable = true;
        x11.enable = true;
        hyprcursor.enable = true;
      };

      gtk = {
        enable = true;
        colorScheme = "dark";
        inherit font iconTheme;
        theme = {
          name = "adw-gtk3-dark";
          package = pkgs.adw-gtk3;
        };
        gtk3.extraCss = adwaitaColors;
        gtk4 = {
          theme = null;
          extraCss = adwaitaColors;
        };
      };

      dconf.settings."org/gnome/desktop/interface" = {
        color-scheme = "prefer-dark";
        gtk-theme = "adw-gtk3-dark";
        icon-theme = iconTheme.name;
        accent-color = accent;
      };

      qt = {
        enable = true;
        platformTheme = {
          name = "qtengine";
          package = pkgs.qtengine;
        };
      };

      home.packages = [ iconTheme.package ];

      # Hyprland's own dialogs (app not responding, permissions) draw with
      # hyprtoolkit, which has nothing but this palette to theme them.
      xdg.configFile."hypr/hyprtoolkit.conf".text =
        let
          rgb = name: "rgb(${lib.removePrefix "#" colors.${name}})";
        in
        ''
          background = ${rgb "base"}
          base = ${rgb "surface0"}
          alternate_base = ${rgb "surface1"}
          text = ${rgb "text"}
          bright_text = ${rgb "rosewater"}
          link_text = ${rgb "blue"}
          accent = ${rgb accent}
          accent_secondary = ${rgb "mauve"}
          rounding_large = 12
          rounding_small = 8
          font_family = ${font.name}
          font_family_monospace = GeistMono Nerd Font
          font_size = ${toString font.size}
          icon_theme = ${iconTheme.name}
        '';

      xdg.configFile."qtengine/config.json".text = builtins.toJSON {
        theme = {
          colorScheme = "${kdeColors}/share/color-schemes/${colorSchemeName}.colors";
          iconTheme = iconTheme.name;
          style = "Fusion";
          quickStyle = "Fusion";
          font = {
            family = font.name;
            inherit (font) size;
          };
          fontFixed = {
            family = "GeistMono Nerd Font";
            inherit (font) size;
          };
        };
        misc = {
          singleClickActivate = false;
          dialogTheme = "xdgdesktopportal";
        };
      };
    };
}
