{
  perSystem =
    {
      pkgs,
      system,
      ...
    }:
    {
      packages.verify = pkgs.writeShellApplication {
        name = "verify";
        runtimeInputs = [
          pkgs.git
          pkgs.jq
          pkgs.findutils
        ];
        text = ''
          cd "$(git rev-parse --show-toplevel)"
          logs=$(mktemp -d)
          trap 'rm -rf "$logs"' EXIT
          export logs
          nix_arguments=("$@")

          evaluate_host() {
            local name=''${*: -2:1} attribute=''${*: -1}
            set -- "''${@:1:$#-2}"
            if nix eval "$@" --raw ".#$attribute.drvPath" >/dev/null 2>"$logs/$name"; then
              printf 'PASS  host %s\n' "$name"
            else
              printf 'FAIL  host %s\n' "$name"
              sed 's/^/      /' "$logs/$name"
              return 1
            fi
          }
          export -f evaluate_host

          # The VM tests boot about a dozen VMs between them, which together
          # starve the machine until the router tests' boots time out. Their
          # VMs are built with the other checks, and the tests then run one at
          # a time.
          build_checks() {
            local checks test
            checks=$(nix eval "''${nix_arguments[@]}" --json ".#checks.${system}" --apply 'cs: builtins.mapAttrs (_: c: c ? driver) cs')
            if [[ $checks == '{}' ]]; then
              echo "No flake checks are defined for ${system}." >"$logs/checks"
              return 1
            fi
            jq -r 'to_entries[] | ".#checks.${system}.\(.key)\(if .value then ".driver" else "" end)"' <<<"$checks" |
              xargs nix build "''${nix_arguments[@]}" --no-link --print-build-logs >"$logs/checks" 2>&1 || return 1
            for test in $(jq -r 'to_entries[] | select(.value) | ".#checks.${system}.\(.key)"' <<<"$checks"); do
              nix build "''${nix_arguments[@]}" --no-link --print-build-logs "$test" >>"$logs/checks" 2>&1 || return 1
            done
          }

          build_checks &
          checks=$!

          failed=0
          nix eval "''${nix_arguments[@]}" --json .#ci.hosts |
            jq -r '.[] | "\(.name) \(.attribute)"' |
            xargs -P "''${VERIFY_JOBS:-8}" -L 1 bash -c 'evaluate_host "$@"' evaluate_host "''${nix_arguments[@]}" || failed=1

          if wait "$checks"; then
            echo "PASS  flake checks"
          else
            echo "FAIL  flake checks"
            {
              grep -v -E '^\S+> ' "$logs/checks" | grep -m 20 -E 'ERROR|error: (Cannot build|builder)' || true
              echo "..."
              tail -n 40 "$logs/checks"
            } | sed 's/^/      /'
            failed=1
          fi

          if ((failed)); then
            echo "FAIL  verify"
            exit 1
          fi
          echo "PASS  verify"
        '';
      };
    };
}
