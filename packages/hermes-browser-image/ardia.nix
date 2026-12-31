# The Ardia that Hermes drives, apart from the one on the desktops. The Linux
# app in 0.2.53 keeps its state elsewhere and doesn't open its control socket
# without a person at the screen, so try a new version in this image before
# raising it. The agent's ardia command comes from the same release.
{ fetchurl }:
rec {
  pname = "ardia";
  version = "0.2.50-nightly.1";
  src = fetchurl {
    url = "https://github.com/ardia-browser/ardia/releases/download/v${version}/Ardia-${version}-linux-x64.AppImage";
    hash = "sha256-Cp4qUxmBXxJGY6sA2MwjE7B1i4H4YWpr5DjFsIbKURs=";
  };
}
