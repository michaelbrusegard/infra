{ pkgs }:
let
  qmk-firmware = import ./qmk-firmware { inherit pkgs; };
  wooting-60he-v2 = import ../keyboards/wooting-60he-v2 { inherit pkgs qmk-firmware; };
in
pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
  ardia = pkgs.callPackage ./ardia { };
  chromium-seccomp-profile = pkgs.callPackage ./chromium-seccomp-profile { };
  folio = pkgs.callPackage ./folio { };
  geist-mono-console = pkgs.callPackage ./geist-mono-console { };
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
  slack-cli = pkgs.callPackage ./slack-cli { };
  vite-plus = import ./vite-plus { inherit pkgs; };
  music-lighting = pkgs.callPackage ./music-lighting { };
}
// import ./craft-apps { inherit pkgs; }
