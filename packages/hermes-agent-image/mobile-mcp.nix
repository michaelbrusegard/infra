{
  android-tools,
  buildNpmPackage,
  importNpmLock,
  lib,
  makeWrapper,
  nodejs-slim,
}:
buildNpmPackage {
  pname = "hermes-agent-mobile-mcp";
  version = "1.0.0";
  src = ./mobile-mcp;
  # Renovate maintains the lockfile, so derive the deps from it instead of
  # pinning an npmDepsHash that each lockfile update would break.
  npmDeps = importNpmLock { npmRoot = ./mobile-mcp; };
  inherit (importNpmLock) npmConfigHook;
  dontNpmBuild = true;
  nativeBuildInputs = [ makeWrapper ];
  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib" "$out/bin"
    cp -R node_modules "$out/lib/node_modules"
    # mobilecli is a static Go binary that carries its on-device agent
    # (dex and native libraries) embedded, so nothing is fetched at runtime.
    # The adb server only learns of a TCP device once something connects
    # to it, and the phone's serial is a TCP endpoint.
    makeWrapper ${lib.getExe nodejs-slim} "$out/bin/mobile-mcp" \
      --add-flags "$out/lib/node_modules/@mobilenext/mobile-mcp/lib/index.js" \
      --set MOBILECLI_PATH "$out/lib/node_modules/@mobilenext/mobilecli-linux-amd64/mobilecli-linux-amd64" \
      --set MOBILEMCP_DISABLE_TELEMETRY 1 \
      --prefix PATH : ${lib.makeBinPath [ android-tools ]} \
      --run '[ -z "''${ANDROID_SERIAL:-}" ] || adb connect "$ANDROID_SERIAL" >/dev/null 2>&1 || true'
    runHook postInstall
  '';
  meta = {
    mainProgram = "mobile-mcp";
    platforms = [ "x86_64-linux" ];
  };
}
