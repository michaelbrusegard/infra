{ pkgs }:
let
  qmk-firmware = import ./qmk-firmware { inherit pkgs; };
  wooting-60he-v2 = import ../keyboards/wooting-60he-v2 { inherit pkgs qmk-firmware; };
  asus-proart-p16 = import ../keyboards/asus-proart-p16 { inherit pkgs qmk-firmware; };
in
pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
  ardia = pkgs.callPackage ./ardia { };
  chromium-seccomp-profile = pkgs.callPackage ./chromium-seccomp-profile { };
  folio = pkgs.callPackage ./folio { };
  geist-mono-console = pkgs.callPackage ./geist-mono-console { };
  moonfin = pkgs.callPackage ./moonfin { };
  omarchy-nearby-helper = pkgs.callPackage ./omarchy-nearby-helper { };
  plymouth-nixos-connect = pkgs.callPackage ./plymouth-nixos-connect { };
  rustdesk-flutter = pkgs.callPackage ./rustdesk { };
  stalwart-native-scim = pkgs.callPackage ./stalwart-oss { };
}
// {
  images = pkgs.callPackage ./images { };
  blender-mcp = pkgs.callPackage ./blender-mcp { };
  bulwark-desktop = pkgs.callPackage ./bulwark-desktop { };
  fleet = pkgs.callPackage ./fleet { };
  inherit qmk-firmware wooting-60he-v2;
  keyboard-tests = import ./keyboard-tests { inherit pkgs qmk-firmware wooting-60he-v2; };
  tasks-org = pkgs.callPackage ./tasks-org { };
  vite-plus = import ./vite-plus { inherit pkgs; };
  music-lighting = pkgs.callPackage ./music-lighting { };
}
// pkgs.lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
  # The Andes toolchain that builds it is x86 Linux only.
  inherit asus-proart-p16;
  asus-proart-p16-tests = import ./keyboard-tests/asus-proart-p16.nix {
    inherit pkgs asus-proart-p16;
  };
  flash-forte-keyboard = import ./flash-forte-keyboard { inherit pkgs asus-proart-p16; };
}
// import ./craft-apps { inherit pkgs; }
