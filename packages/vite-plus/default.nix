{ pkgs }:
let
  inherit (pkgs) lib stdenv;

  version = "1.10.0";

  sources = {
    aarch64-darwin = {
      platform = "darwin-arm64";
      hash = "sha256-BQoIT4EwyTgL2Y3PQZ1yPYVpSd32Urpl9chkIJOATAo=";
    };
    x86_64-linux = {
      platform = "linux-x64-gnu";
      hash = "sha256-rCl6ayhfkY1bnSRYCduYCMfK7LNyUrYIVRlOekN6pkI=";
    };
    aarch64-linux = {
      platform = "linux-arm64-gnu";
      hash = "sha256-lFrYUdyieahFE5knZ/Gp3UdPV+Nn1YDQu4FMKG3eR18=";
    };
  };

  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "vite-plus: unsupported system ${stdenv.hostPlatform.system}");

  cliTarball = pkgs.fetchurl {
    url = "https://registry.npmjs.org/@voidzero-dev/vite-plus-cli-${source.platform}/-/vite-plus-cli-${source.platform}-${version}.tgz";
    inherit (source) hash;
  };
in
stdenv.mkDerivation {
  pname = "vite-plus";
  inherit version;

  src = cliTarball;

  sourceRoot = ".";

  nativeBuildInputs = lib.optionals stdenv.hostPlatform.isLinux [
    pkgs.autoPatchelfHook
  ];

  buildInputs = lib.optionals stdenv.hostPlatform.isLinux [
    pkgs.stdenv.cc.cc.lib
  ];

  installPhase = ''
    runHook preInstall

    install -Dm755 package/vp "$out/bin/vp"

    runHook postInstall
  '';

  meta = {
    license = lib.licenses.mit;
    mainProgram = "vp";
    platforms = lib.attrNames sources;
  };
}
