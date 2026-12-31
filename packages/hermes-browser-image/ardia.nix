# The Ardia that Hermes drives, apart from the one on the desktops: a new
# version can need changes to this image, so raise it together with a build of
# the image. The agent's ardia command comes from the same release.
{ fetchurl }:
rec {
  pname = "ardia";
  version = "0.2.53";
  src = fetchurl {
    url = "https://github.com/ardia-browser/ardia/releases/download/v${version}/Ardia-${version}-linux-x64.AppImage";
    hash = "sha256-T2Es2dC10pKRKSpzma/gT0YNnaSuyxguOb3vap9m590=";
  };
}
