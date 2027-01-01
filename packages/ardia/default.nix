{
  lib,
  stdenvNoCC,
  fetchurl,
  appimageTools,
  writeTextDir,
  # Chromium enterprise policies, applied as mandatory.
  policies ? { },
}:
let
  pname = "ardia";
  version = "0.2.54-nightly.2";

  artifact =
    {
      x86_64-linux = {
        arch = "x64";
        hash = "sha256-ZmbHkXCgaBH03o7dSlt9E5yBLz2nrvN2MQokKef+mmw=";
      };
      aarch64-linux = {
        arch = "arm64";
        hash = "sha256-EEkSfJG8GjemLWe//Spao04eVFtebrRUUgKr1j1wEBw=";
      };
    }
    .${stdenvNoCC.hostPlatform.system};
  src = fetchurl {
    url = "https://github.com/ardia-browser/ardia/releases/download/v${version}/Ardia-${version}-linux-${artifact.arch}.AppImage";
    inherit (artifact) hash;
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
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "ardia";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
