{ pkgs }:
let
  inherit (pkgs) lib stdenv;

  version = "1.11.0";

  sources = {
    aarch64-darwin = {
      platform = "darwin-arm64";
      hash = "sha256-NYEnppDf1ojuKNGEEej4s2IwMEQwYT/IqShNKzNXJCA=";
    };
    x86_64-linux = {
      platform = "linux-x64-gnu";
      hash = "sha256-U3XxL7WL7j3SvDDp4up8Fmk7ypyRIbbq0O1C0gmyUhY=";
    };
    aarch64-linux = {
      platform = "linux-arm64-gnu";
      hash = "sha256-5EOjHs7FfvTc6DF4sAlEavv3+crhSKVB1AslfjqdxyA=";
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
