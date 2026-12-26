{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "omarchy-nearby-helper";
  version = "1.2.10";

  # Bumped by hand: it listens on the network, and the shell speaks its
  # protocol, so read what changed first.
  src = fetchFromGitHub {
    owner = "jfg96";
    repo = "omarchy-nearby";
    tag = "helper-v${finalAttrs.version}";
    hash = "sha256-01SPsnUcXAeLg0aREH4YAv+FtkFqffcdtf/FsXTaAjQ=";
  };
  sourceRoot = "${finalAttrs.src.name}/backend";
  cargoHash = "sha256-cyEb8LPmqecX4TQral/c58M+mamymnwD3g11+HcFF0A=";

  # It refuses to keep its key below a folder another user owns, and the build
  # sandbox's root is one, so the tests that need a key fail there.
  doCheck = false;

  meta = {
    description = "Sends and receives files over the LocalSend protocol, driven by JSON lines";
    homepage = "https://github.com/jfg96/omarchy-nearby";
    changelog = "https://github.com/jfg96/omarchy-nearby/blob/main/CHANGELOG.md";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "omarchy-nearby-helper";
  };
})
