{
  lib,
  stdenvNoCC,
  fetchurl,
  appimageTools,
}:
let
  pname = "moonfin";
  version = "3.2.0";

  artifact =
    {
      x86_64-linux = {
        arch = "Linux";
        hash = "sha256-1JbG/Xu4RjJTN90dOdg3c2hpZDQXedXtfNghnQj+fMk=";
      };
      aarch64-linux = {
        arch = "LinuxARM64";
        hash = "sha256-eZ/lAHQG8POnck2SELod06LZGXPq4yAG+KaipM2/nP4=";
      };
    }
    .${stdenvNoCC.hostPlatform.system};
  src = fetchurl {
    url = "https://github.com/Moonfin-Client/Moonfin-Core/releases/download/${version}/Moonfin_${artifact.arch}_v${version}.AppImage";
    inherit (artifact) hash;
  };
  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # The AppImage expects these from the system, and refuses to start without.
  extraPkgs = pkgs: [
    pkgs.libepoxy
    pkgs.libxv
  ];

  extraInstallCommands = ''
    mkdir -p $out/share
    cp -r ${contents}/usr/share/applications ${contents}/usr/share/icons $out/share/
  '';

  meta = {
    description = "Jellyfin client for desktop, mobile and TV";
    homepage = "https://github.com/Moonfin-Client/Moonfin-Core";
    changelog = "https://github.com/Moonfin-Client/Moonfin-Core/releases/tag/${version}";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "moonfin";
  };
}
