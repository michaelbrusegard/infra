inputs: _: prev:
let
  inherit (prev.stdenv.hostPlatform) system;
  pkgs-unstable = import inputs.nixpkgs-unstable {
    inherit system;
    config.allowUnfree = true;
  };
in
{
  inherit (pkgs-unstable)
    aerospace
    amd-debug-tools
    # Stable marks 53.1 insecure, which stops every nixpkgs update.
    # TODO: back to stable after https://github.com/NixOS/nixpkgs/pull/605351
    cloud-hypervisor
    jankyborders
    postgresql
    fluffychat
    fluxcd
    kubectl
    kubernetes-helm
    llama-cpp
    etcd
    opencloud-desktop
    signal-desktop
    netbird-ui
    netbird
    quickshell
    rapidraw
    vicinae
    whisper-cpp
    ;

  # The wrapper script this patches only exists in the Linux build.
  feishin = prev.feishin.overrideAttrs (
    old:
    prev.lib.optionalAttrs prev.stdenv.hostPlatform.isLinux {
      postFixup = (old.postFixup or "") + ''
        substituteInPlace $out/bin/feishin \
          --replace-fail 'exec -a "$0" ' 'unset ELECTRON_RUN_AS_NODE
        exec -a "$0" '
      '';
    }
  );
}
