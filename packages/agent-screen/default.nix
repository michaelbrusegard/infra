{
  lib,
  stdenvNoCC,
  makeWrapper,
  writeShellApplication,
  python3,
  coreutils,
  dbus,
  findutils,
  grim,
  sway,
  swaybg,
  systemd,
  wayvnc,
  wtype,
  xwayland,
}:
let
  python = python3.withPackages (ps: [ ps.mcp ]);
  session = writeShellApplication {
    name = "agent-screen-session";
    runtimeInputs = [
      coreutils
      dbus
      findutils
      sway
      swaybg
      wayvnc
      xwayland
    ];
    runtimeEnv = {
      DBUS_CONFIG = "${./dbus.conf}";
      SWAY_CONFIG = "${./sway.conf}";
    };
    text = builtins.readFile ./session.sh;
  };
in
stdenvNoCC.mkDerivation {
  pname = "agent-screen";
  version = "1.0.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.fileFilter (file: file.hasExt "py") ./.;
  };
  nativeBuildInputs = [ makeWrapper ];
  dontConfigure = true;
  dontBuild = true;
  doCheck = true;
  checkPhase = ''
    ${python.interpreter} -m unittest discover -v
  '';
  # The tools go last on PATH: launch passes PATH on to the app it starts.
  installPhase = ''
    install -Dm644 agent_screen.py $out/libexec/agent-screen/agent_screen.py
    makeWrapper ${python.interpreter} $out/bin/agent-screen \
      --add-flags "$out/libexec/agent-screen/agent_screen.py" \
      --set AGENT_SCREEN_SESSION ${lib.getExe session} \
      --suffix PATH : ${
        lib.makeBinPath [
          grim
          sway
          systemd
          wtype
        ]
      }
  '';
  meta = {
    description = "Private hidden Wayland screens for agents, as an MCP server";
    mainProgram = "agent-screen";
    platforms = lib.platforms.linux;
  };
}
