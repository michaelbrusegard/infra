{
  lib,
  buildGoModule,
  makeWrapper,
  bash,
  coreutils,
  git,
  nix,
  nvd,
  openssh,
}:
buildGoModule {
  pname = "fleet";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./testdata
      (lib.fileset.fileFilter (file: file.hasExt "go") ./.)
    ];
  };

  vendorHash = null;

  nativeBuildInputs = [ makeWrapper ];

  # Suffixed, so the system's own nix and ssh, and the user's ssh config, win
  # where they exist.
  postInstall = ''
    wrapProgram $out/bin/fleet \
      --set-default FLEET_REPO git@github.com:michaelbrusegard/infra.git \
      --set-default FLEET_SH ${bash}/bin/sh \
      --set-default FLEET_NIX_ENV ${nix}/bin/nix-env \
      --suffix PATH : ${
        lib.makeBinPath [
          coreutils
          git
          nix
          nvd
          openssh
        ]
      }
  '';

  meta = {
    description = "Update machines to what main of the infra flake builds";
    mainProgram = "fleet";
  };
}
