let
  palette = import ../theme/_palette.nix;
in
{
  flake.modules.homeManager.shell =
    {
      pkgs,
      lib,
      config,
      isWsl,
      homePersistenceRoot ? null,
      ...
    }:
    {
      programs.zsh = {
        enable = true;
        dotDir = "${config.xdg.configHome}/zsh";
        enableVteIntegration = true;
        autocd = true;
        enableCompletion = false;
        autosuggestion = {
          enable = true;
          highlight = "fg=#6c7086";
        };
        syntaxHighlighting.enable = true;
        history = {
          append = true;
          expireDuplicatesFirst = true;
          ignoreAllDups = true;
          saveNoDups = true;
          ignoreDups = true;
          findNoDups = true;
          ignoreSpace = true;
          extended = true;
          share = true;
          path = "${config.xdg.configHome}/zsh/.zsh_history";
        };
        historySubstringSearch = {
          enable = true;
          searchUpKey = "^P";
          searchDownKey = "^N";
        };
        initContent = lib.mkMerge [
          (lib.mkOrder 1000 ''
            bindkey -v
            export KEYTIMEOUT=1
            bindkey '^Y' autosuggest-accept
            bindkey '^E' autosuggest-clear

            typeset -gA __direnv_zsh_completions

            _direnv_load_zsh_completions() {
              emulate -L zsh

              (( $+functions[compdef] )) || return 0

              local -A desired_completions
              local spec command completion_file loaded_command

              for spec in ''${(z)DIRENV_ZSH_COMPLETIONS}; do
                command="''${spec%%=*}"
                completion_file="''${spec#*=}"

                if [[ -z "$command" || "$command" == "$spec" || -z "$completion_file" || ! -r "$completion_file" ]]; then
                  continue
                fi

                desired_completions[$command]="$completion_file"

                if [[ "''${__direnv_zsh_completions[$command]-}" != "$completion_file" ]]; then
                  compdef -d "$command" 2>/dev/null || true
                  source "$completion_file"
                  __direnv_zsh_completions[$command]="$completion_file"
                fi
              done

              for loaded_command in ''${(k)__direnv_zsh_completions}; do
                if [[ -z "''${desired_completions[$loaded_command]-}" ]]; then
                  compdef -d "$loaded_command" 2>/dev/null || true
                  unset "__direnv_zsh_completions[$loaded_command]"
                fi
              done
            }

            autoload -Uz add-zsh-hook
            add-zsh-hook precmd _direnv_load_zsh_completions
            _direnv_load_zsh_completions
          '')
        ];
        antidote = {
          enable = true;
          useFriendlyNames = true;
          plugins = [
            "getantidote/use-omz"
            "ohmyzsh/ohmyzsh path:plugins/git"
            "ohmyzsh/ohmyzsh path:plugins/docker"
            "ohmyzsh/ohmyzsh path:plugins/docker-compose"
            "ohmyzsh/ohmyzsh path:plugins/gradle"
          ];
        };
      };

      programs.starship = {
        enable = true;
        enableZshIntegration = true;
        settings = {
          add_newline = false;
          format = "$directory$git_branch$git_state$git_status$fill$cmd_duration$python$username$hostname$line_break$character";
          palette = "catppuccin";
          palettes.catppuccin = palette.colors;
          fill.symbol = " ";
          directory = {
            style = "blue";
            truncation_length = 0;
            truncate_to_repo = false;
          };
          git_branch = {
            format = "[$branch]($style)";
            style = "overlay1";
          };
          git_state.style = "overlay1";
          git_status = {
            format = "[$all_status]($style)[$ahead_behind]($ahead_behind_style) ";
            style = "overlay1";
            ahead_behind_style = "sky";
            modified = "*";
            staged = "*";
            untracked = "*";
            deleted = "*";
            renamed = "*";
            conflicted = "*";
            stashed = "";
            ahead = " ⇡";
            behind = " ⇣";
            diverged = " ⇣⇡";
          };
          cmd_duration = {
            format = "[$duration]($style) ";
            style = "yellow";
            min_time = 5000;
          };
          python = {
            format = "[$virtualenv]($style) ";
            style = "overlay1";
          };
          username = {
            format = "[$user]($style)";
            style_user = "overlay1";
            style_root = "text";
          };
          hostname = {
            format = "[@$hostname]($style)";
            style = "overlay1";
          };
          character = {
            success_symbol = "[❯](mauve)";
            error_symbol = "[❯](red)";
            vimcmd_symbol = "[❮](mauve)";
            vimcmd_visual_symbol = "[❮](mauve)";
          };
        };
      };

      programs.tealdeer = {
        enable = true;
        settings.updates.auto_update = true;
      };

      home = {
        file.".hushlogin" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
          text = "";
        };

        # Preserve terminal capabilities when connecting from Ghostty over SSH.
        packages = [
          (if pkgs.stdenv.hostPlatform.isDarwin then pkgs.ghostty-bin else pkgs.ghostty).terminfo
        ];

        shellAliases = {
          dl = "cd $HOME/Downloads";
          dt = "cd $HOME/Desktop";
          dc = "cd $HOME/Documents";
          dp = "cd $HOME/Projects";

          ".." = "cd ..";
          "..." = "cd ../..";
          "...." = "cd ../../..";
          "....." = "cd ../../../..";
          "......" = "cd ../../../../..";
          "-" = "cd -";

          vim = "hx";
          vi = "hx";
        }
        // lib.optionalAttrs (pkgs.stdenv.hostPlatform.isLinux && !isWsl) {
          pbcopy = "wl-copy";
          pbpaste = "wl-paste";
          open = "xdg-open";
        };

        sessionVariables = {
          SOPS_AGE_KEY_FILE = config.sops.age.keyFile;
        };

        sessionPath = [
          "$HOME/.local/bin"
          "$HOME/bin"
          "$HOME/.cargo/bin"
          "$HOME/.local/state/pnpm"
        ]
        ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
          "/opt/homebrew/bin"
        ];
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence.${homePersistenceRoot} = {
          directories = [
            ".cache/antidote"
            ".local/state/pnpm"
            ".cache/tealdeer"
            ".config/zsh"
          ];
        };
      };
    };
}
