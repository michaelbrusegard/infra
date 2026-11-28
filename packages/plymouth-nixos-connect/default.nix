{
  lib,
  stdenvNoCC,
  python3,
  nixos-icons,
  # Side length of the logo in pixels on a normal screen; screens taller than
  # 1600 pixels get a set at twice this.
  logoSize ? 260,
}:
stdenvNoCC.mkDerivation {
  pname = "plymouth-nixos-connect";
  version = "1.0";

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
      frames ${toString logoSize}
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    theme=$out/share/plymouth/themes/nixos-connect
    mkdir -p $theme
    cp -r frames/1x frames/2x $theme/
    substitute nixos-connect.script $theme/nixos-connect.script \
      --replace-fail @frames@ "$(cat frames/frames)"
    cat > $theme/nixos-connect.plymouth <<EOF
    [Plymouth Theme]
    Name=NixOS Connect
    Description=The NixOS snowflake drawn in and out lambda by lambda on true black
    ModuleName=script

    [script]
    ImageDir=$theme
    ScriptFile=$theme/nixos-connect.script
    EOF
    runHook postInstall
  '';

  meta = {
    description = "Plymouth theme drawing the NixOS snowflake in and out on true black";
    platforms = lib.platforms.linux;
  };
}
