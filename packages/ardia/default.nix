{
  lib,
  fetchurl,
  appimageTools,
  writeTextDir,
  # Chromium enterprise policies, applied as mandatory.
  policies ? { },
}:
let
  pname = "ardia";
  version = "0.2.51-nightly.6";
  src = fetchurl {
    url = "https://github.com/ardia-browser/ardia/releases/download/v${version}/Ardia-${version}-linux-x64.AppImage";
    hash = "sha256-tNdrZb9Jhiy4Zly17zHBdPRy1e46FV1c5495vW0SYDU=";
  };
  contents = appimageTools.extract { inherit pname version src; };
  policyDir = writeTextDir "managed/nix.json" (builtins.toJSON policies);
in
appimageTools.wrapType2 {
  inherit pname version src;

  # The sandbox gets its own /etc, so the host's /etc/chromium/policies is
  # never visible; bind the policy directory in instead.
  extraBwrapArgs = lib.optionals (policies != { }) [
    "--ro-bind ${policyDir} /etc/chromium/policies"
  ];

  extraInstallCommands = ''
    mkdir -p $out/share
    cp -r ${contents}/share/applications ${contents}/share/icons $out/share/
    # The entries start AppRun, which only exists inside the image. They get
    # the full path because Ardia installs its command-line tool as
    # ~/.local/bin/ardia, which can come first on PATH.
    chmod -R u+w $out/share/applications
    for entry in $out/share/applications/*.desktop; do
      substituteInPlace "$entry" --replace-fail 'Exec=AppRun' "Exec=$out/bin/ardia"
    done
  '';

  passthru = { inherit contents; };

  meta = {
    description = "Chromium browser with a sidebar";
    homepage = "https://github.com/ardia-browser/ardia";
    changelog = "https://github.com/ardia-browser/ardia/releases/tag/v${version}";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
    mainProgram = "ardia";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
