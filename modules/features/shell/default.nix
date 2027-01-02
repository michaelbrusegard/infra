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
      # The login shell, so agents and commands sent over ssh get bash, which
      # they write for. Zsh is for typing in: Ghostty starts it, and so does an
      # interactive ssh login below.
      programs.bash = {
        enable = true;
        # A command sent over ssh reads only this file, not the profile.
        bashrcExtra = ''
          . "${config.home.sessionVariablesPackage}/etc/profile.d/hm-session-vars.sh"
        '';
        initExtra = ''
          if shopt -q login_shell && [[ -n ''${SSH_TTY-} && -z ''${BASH_EXECUTION_STRING-} ]]; then
            exec ${lib.getExe config.programs.zsh.package} -l
          fi
        '';
      };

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

            # Oh My Posh writes the prompt out as text, so vi's command mode
            # flips the prompt character here instead.
            _prompt_vi_mode() {
              if [[ $KEYMAP == vicmd ]]; then
                PS1=''${PS1//❯/❮}
              else
                PS1=''${PS1//❮/❯}
              fi
              zle reset-prompt
            }
            zle -N zle-keymap-select _prompt_vi_mode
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

      # The same pure-style prompt Powerlevel10k drew: the directory and git
      # status, then the prompt character on its own line, collapsing to just
      # that character once a command runs.
      programs.oh-my-posh = {
        enable = true;
        enableZshIntegration = true;
        settings =
          let
            failed = [ "{{ if gt .Code 0 }}p:red{{ end }}" ];
          in
          {
            version = 3;
            final_space = true;
            palette = palette.colors;
            blocks = [
              {
                type = "prompt";
                alignment = "left";
                segments = [
                  {
                    type = "path";
                    style = "plain";
                    foreground = "p:blue";
                    template = "{{ .Path }}";
                    properties.style = "full";
                  }
                  {
                    type = "git";
                    style = "plain";
                    foreground = "p:overlay1";
                    template = " {{ .HEAD }}{{ if or .Working.Changed .Staging.Changed }}*{{ end }}<p:sky>{{ if and (gt .Behind 0) (gt .Ahead 0) }} ⇣⇡{{ else if gt .Behind 0 }} ⇣{{ else if gt .Ahead 0 }} ⇡{{ end }}</>";
                    properties = {
                      fetch_status = true;
                      branch_icon = "";
                      commit_icon = "@";
                    };
                  }
                ];
              }
              {
                type = "prompt";
                alignment = "right";
                segments = [
                  {
                    type = "executiontime";
                    style = "plain";
                    foreground = "p:yellow";
                    template = "{{ .FormattedMs }} ";
                    properties = {
                      threshold = 5000;
                      style = "round";
                    };
                  }
                  {
                    type = "python";
                    style = "plain";
                    foreground = "p:overlay1";
                    template = "{{ if .Venv }}{{ .Venv }} {{ end }}";
                    properties = {
                      display_mode = "environment";
                      fetch_version = false;
                    };
                  }
                  {
                    type = "session";
                    style = "plain";
                    foreground = "p:overlay1";
                    template = "{{ if or .SSHSession .Root }}{{ .UserName }}@{{ .HostName }}{{ end }}";
                  }
                ];
              }
              {
                type = "prompt";
                alignment = "left";
                newline = true;
                segments = [
                  {
                    type = "text";
                    style = "plain";
                    foreground = "p:mauve";
                    foreground_templates = failed;
                    template = "❯";
                  }
                ];
              }
            ];
            transient_prompt = {
              foreground = "p:mauve";
              foreground_templates = failed;
              template = "❯ ";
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
