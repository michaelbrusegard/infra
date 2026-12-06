# The T3 Code flake's Linux package (github:omarcresp/t3code-flake), for the
# systems that flake leaves out. Upstream ships the same AppImage for ARM.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  wrapGAppsHook3,
  alsa-lib,
  at-spi2-atk,
  cairo,
  cups,
  dbus,
  expat,
  gdk-pixbuf,
  glib,
  gtk3,
  libGL,
  libdrm,
  libgbm,
  libnotify,
  libpulseaudio,
  libsecret,
  libxkbcommon,
  libxshmfence,
  nspr,
  nss,
  pango,
  pciutils,
  systemdLibs,
  vulkan-loader,
  libX11,
  libXcomposite,
  libXdamage,
  libXext,
  libXfixes,
  libXrandr,
  libxcb,
  libxkbfile,
}:
let
  sources = lib.importJSON ./sources.json;
  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "packages/t3code/sources.json has no ${stdenv.hostPlatform.system} build");
in
stdenv.mkDerivation (finalAttrs: {
  pname = "t3-code";
  inherit (sources) version;

  src = appimageTools.extract {
    inherit (finalAttrs) pname version;
    src = fetchurl {
      url = "https://github.com/pingdotgg/t3code/releases/download/v${finalAttrs.version}/${source.file}";
      inherit (source) hash;
    };
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    wrapGAppsHook3
  ];

  buildInputs = [
    alsa-lib
    at-spi2-atk
    cairo
    cups
    dbus
    expat
    gdk-pixbuf
    glib
    gtk3
    libGL
    libdrm
    libgbm
    libsecret
    libxkbcommon
    libxshmfence
    nspr
    nss
    pango
    stdenv.cc.cc
    systemdLibs
    vulkan-loader
    libX11
    libXcomposite
    libXdamage
    libXext
    libXfixes
    libXrandr
    libxcb
    libxkbfile
  ];

  # Chromium and its ANGLE open these with dlopen.
  appendRunpaths = map (pkg: "${lib.getLib pkg}/lib") [
    libGL
    libnotify
    libpulseaudio
    libsecret
    pciutils
    vulkan-loader
  ];

  # koffi also ships a musl build next to the glibc one.
  autoPatchelfIgnoreMissingDeps = [ "libc.musl-${stdenv.hostPlatform.uname.processor}.so.1" ];

  dontWrapGApps = true;
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/libexec/t3-code
    cp -R . $out/libexec/t3-code
    chmod -R u+w $out/libexec/t3-code
    rm -rf $out/libexec/t3-code/{AppRun,t3code.desktop,t3code.png,.DirIcon,usr}

    install -Dm444 t3code.desktop $out/share/applications/t3-code.desktop
    mkdir -p $out/share/icons
    cp -R usr/share/icons/hicolor $out/share/icons/hicolor
    sed -i 's/^Exec=.*/Exec=t3code %U/' $out/share/applications/t3-code.desktop

    rm $out/libexec/t3-code/libvulkan.so.1
    ln -s ${lib.getLib vulkan-loader}/lib/libvulkan.so.1 $out/libexec/t3-code/

    runHook postInstall
  '';

  postFixup = ''
    makeWrapper $out/libexec/t3-code/t3code $out/bin/t3code \
      "''${gappsWrapperArgs[@]}" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath finalAttrs.buildInputs}" \
      --set T3CODE_DISABLE_AUTO_UPDATE 1

    makeWrapper $out/libexec/t3-code/t3code $out/bin/t3 \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath finalAttrs.buildInputs}" \
      --set ELECTRON_RUN_AS_NODE 1 \
      --add-flag $out/libexec/t3-code/resources/app.asar/apps/server/dist/bin.mjs
  '';

  meta = {
    description = "T3 Code desktop app packaged from upstream release binaries";
    homepage = "https://github.com/pingdotgg/t3code";
    license = lib.licenses.mit;
    mainProgram = "t3code";
    platforms = lib.attrNames (removeAttrs sources [ "version" ]);
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
