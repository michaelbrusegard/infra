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
  novnc,
  runCommand,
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
  # Without the rest of the package, which depends on Node.
  viewer = runCommand "novnc-web" { } "cp -r ${novnc}/share/webapps/novnc $out";
  view = writeShellApplication {
    name = "agent-screen-view";
    text = ''exec ${lib.getExe python3.pkgs.websockify} --web=${viewer} "$@"'';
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
      --set AGENT_SCREEN_VIEW ${lib.getExe view} \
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
