{
  lib,
  stdenv,
  cmake,
  fetchFromGitHub,
}:
# Since macOS 15.4 only Apple-entitled processes may read Now Playing through
# the private MediaRemote framework. The adapter's script runs under Apple's
# /usr/bin/perl, which is, and loads this framework into it. A macOS update can
# break it; v0.7.1 predates the --bundle-id option, so this pins a tested commit.
stdenv.mkDerivation {
  pname = "mediaremote-adapter";
  version = "0.7.1-unstable-2026-11-27";

  src = fetchFromGitHub {
    owner = "ungive";
    repo = "mediaremote-adapter";
    rev = "9e9dcbe4f05e322a35e818c256b3e960c3a74f28";
    hash = "sha256-L//vaRIQUJbbQVw0KoR0gVuYzzyR+YRiHx1xjc4qP2U=";
  };

  # The linker signs the framework; the codesign step would need Xcode.
  postPatch = ''
    substituteInPlace CMakeLists.txt \
      --replace-fail 'set(CMAKE_OSX_ARCHITECTURES "x86_64;arm64")' "" \
      --replace-fail "COMMAND codesign --force --deep --sign -" "COMMAND true"
  '';

  nativeBuildInputs = [ cmake ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/mediaremote-adapter
    cp -R MediaRemoteAdapter.framework $out/share/mediaremote-adapter/
    install -Dm644 ../bin/mediaremote-adapter.pl $out/share/mediaremote-adapter/mediaremote-adapter.pl
    runHook postInstall
  '';

  meta = {
    description = "Reads macOS Now Playing through /usr/bin/perl, which may use MediaRemote";
    homepage = "https://github.com/ungive/mediaremote-adapter";
    license = lib.licenses.bsd3;
    platforms = lib.platforms.darwin;
  };
}
