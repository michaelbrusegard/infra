{ pkgs }:
let
  inherit (pkgs) lib stdenv;

  version = "1.12.0";

  sources = {
    aarch64-darwin = {
      platform = "darwin-arm64";
      hash = "sha256-LA6p9njO2TzH+CgulFHnFikRn440E1DZ4sZu9Kz27rs=";
    };
    x86_64-linux = {
      platform = "linux-x64-gnu";
      hash = "sha256-8VpFTDXT9gKfkIN0JLfrusD36qD/DVNun7xXh4ctoh4=";
    };
    aarch64-linux = {
      platform = "linux-arm64-gnu";
      hash = "sha256-/F+j2W5nBDzOHmLkRZO2H1WhCuxLlg3Y+0iN22kZsBE=";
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
