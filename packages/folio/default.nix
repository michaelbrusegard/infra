{
  lib,
  stdenv,
  fetchurl,
  cmake,
  pkg-config,
  qt6,
  glib,
  fontconfig,
  wayland,
  zlib,
  libarchive,
  poppler-utils,
  ffmpegthumbnailer,
  jq,
  xdg-utils,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "folio";
  version = "0.7.5";

  # The release tarball rather than fetchFromGitHub, so update-release.sh can
  # pin it with a plain file hash.
  src = fetchurl {
    url = "https://github.com/omacom/folio/archive/refs/tags/v${finalAttrs.version}.tar.gz";
    hash = "sha256-J7T5Y4UVLwIVdopGennJXKY5HzPMrwUOkdcG1rt33zc=";
  };

  # Folio moves only with the arrows; this adds Vim's keys outside text
  # fields (hjkl, gg, G, v, and dd, y, x, p, u for its own shortcuts), and
  # Home and End in its views.
  patches = [ ./vim-keys.patch ];

  nativeBuildInputs = [
    cmake
    pkg-config
    qt6.wrapQtAppsHook
  ];

  buildInputs = [
    qt6.qtbase
    qt6.qtdeclarative
    qt6.qtimageformats
    qt6.qtmultimedia
    qt6.qtsvg
    qt6.qtwayland
    # QtQuick.Pdf, for PDF previews.
    qt6.qtwebengine
    glib
    fontconfig
    wayland
    zlib
  ];

  # The tests construct a QDragEnterEvent from a QPointF, which Qt 6.11 has no
  # constructor for, so they do not compile.
  cmakeFlags = [ (lib.cmakeBool "BUILD_TESTING" false) ];

  # Archives, thumbnails, the bundled plugins and Open With run these by name.
  qtWrapperArgs = [
    "--suffix PATH : ${
      lib.makeBinPath [
        libarchive
        poppler-utils
        ffmpegthumbnailer
        jq
        xdg-utils
      ]
    }"
  ];

  meta = {
    description = "Omarchy's keyboard-first file manager";
    homepage = "https://github.com/omacom/folio";
    changelog = "https://github.com/omacom/folio/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "folio";
  };
})
