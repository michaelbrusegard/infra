{
  lib,
  stdenvNoCC,
  python3,
  nixos-icons,
}:
stdenvNoCC.mkDerivation {
  pname = "plymouth-nixos-connect";
  version = "2.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./generate.py
      ./nixos-connect.script
    ];
  };

  nativeBuildInputs = [
    (python3.withPackages (ps: [
      ps.pillow
      ps.svgelements
    ]))
  ];

  buildPhase = ''
    runHook preBuild
    python3 -I generate.py \
      ${nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake-white.svg \
      assets
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    theme=$out/share/plymouth/themes/nixos-connect
    # The frames load on first use, also after plymouthd has moved into the
    # real root. NixOS points the initrd copy of a theme at that copy, which
    # only exists in the initrd, unless the path is outside share/plymouth/themes.
    images=$out/share/nixos-connect
    mkdir -p $theme $images
    cp -r assets/1x assets/2x $images/
    substitute nixos-connect.script $theme/nixos-connect.script \
      --replace-fail @introFrames@ "$(cat assets/intro-frames)" \
      --replace-fail @loopFrames@ "$(cat assets/loop-frames)"
    cat > $theme/nixos-connect.plymouth <<EOF
    [Plymouth Theme]
    Name=NixOS Connect
    Description=The NixOS snowflake sketched in on true black
    ModuleName=script

    [script]
    ImageDir=$images
    ScriptFile=$theme/nixos-connect.script
    EOF
    runHook postInstall
  '';

  meta = {
    description = "Plymouth theme showing the NixOS snowflake on true black";
    platforms = lib.platforms.linux;
  };
}
