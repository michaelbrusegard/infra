"""MCP server that gives each agent session its own hidden Wayland screen.

A screen is the transient user unit agent-screen-<id>.service, which runs
session.sh: sway without a monitor, plus wayvnc for the mouse. Apps run in
units bound to it, so systemd stops them with the screen and removes its
runtime directory, and a session that comes back finds its screen again.
"""

import contextlib
import hashlib
import json
import os
import re
import secrets
import select
import shlex
import socket
import struct
import subprocess
import time
import uuid
from pathlib import Path
from typing import Literal

WIDTH, HEIGHT = 1440, 900
BUTTONS = {"left": 1, "middle": 2, "right": 4}
SCROLL = {"up": 8, "down": 16, "left": 32, "right": 64}
MODIFIERS = {
    "ctrl": "ctrl",
    "control": "ctrl",
    "shift": "shift",
    "alt": "alt",
    "altgr": "altgr",
    "super": "logo",
    "logo": "logo",
    "win": "logo",
}
SESSION_KEYS = ("threadId", "ai.opencode/sessionID")
SETTLE = 0.05
INSTRUCTIONS = f"""Use these tools to run and test a desktop app on a private, hidden
{WIDTH}x{HEIGHT} Wayland screen that only this session uses. Nothing appears on the
user's own desktop. Start the app with launch, look with screenshot, then click and
type by the pixel coordinates of that screenshot. The screen starts by itself, and
closes with its apps 30 minutes after the last of these tool calls. Use the browser
tools, not this screen, for web pages."""

Button = Literal["left", "middle", "right"]
Direction = Literal["up", "down", "left", "right"]


def run(*args, env=None, timeout=30):
    result = subprocess.run(
        args, env=env, capture_output=True, timeout=timeout, check=False
    )
    if result.returncode != 0:
        message = result.stderr.decode(errors="replace").strip()
        raise RuntimeError(message or f"{args[0]} failed")
    return result.stdout


def key_arguments(keys):
    """Translate "ctrl+l Return" into wtype's arguments."""
    arguments = []
    for combination in keys.split():
        *modifiers, name = re.split(r"\+(?=.)", combination)
        unknown = [m for m in modifiers if m.lower() not in MODIFIERS]
        if unknown:
            raise ValueError(f"Unknown modifier: {unknown[0]}")
        held = [MODIFIERS[m.lower()] for m in modifiers]
        for modifier in held:
            arguments += ["-M", modifier]
        arguments += ["-k", name]
        for modifier in reversed(held):
            arguments += ["-m", modifier]
    if not arguments:
        raise ValueError("No key given")
    return arguments


def windows_in(tree):
    """The app windows of a sway tree, as one line each."""
    lines = []
    nodes = [tree]
    while nodes:
        node = nodes.pop()
        nodes += node.get("nodes", []) + node.get("floating_nodes", [])
        if node.get("pid") and node.get("type") in ("con", "floating_con"):
            rect = node["rect"]
            x11 = node.get("window_properties") or {}
            name = node.get("app_id") or x11.get("class") or "unnamed app"
            focus = " (focused)" if node.get("focused") else ""
            lines.append(
                f"{name}: {node.get('name')!r} at {rect['x']},{rect['y']} "
                f"size {rect['width']}x{rect['height']}{focus}"
            )
    return sorted(lines)


class Mouse:
    """A VNC connection, which gives the screen a mouse and keyboard while open.

    sway takes them away from apps when the last device goes. Without one that
    stays, a click is over before the app sees it, and the first letter that
    wtype types is often lost.
    """

    def __init__(self, path):
        self.socket = socket.socket(socket.AF_UNIX)
        self.socket.settimeout(5)
        self.socket.connect(str(path))
        self._read(12)
        self.socket.sendall(b"RFB 003.008\n")
        self._read(self._read(1)[0])
        self.socket.sendall(b"\x01")
        if self._read(4) != bytes(4):
            raise ConnectionError("The screen refused the mouse")
        self.socket.sendall(b"\x01")
        self._read(20)
        self._read(struct.unpack(">I", self._read(4))[0])
        time.sleep(4 * SETTLE)

    def _read(self, length):
        data = b""
        while len(data) < length:
            part = self.socket.recv(length - len(data))
            if not part:
                raise ConnectionError("The screen closed the mouse connection")
            data += part
        return data

    def close(self):
        self.socket.close()

    def is_open(self):
        try:
            while select.select([self.socket], [], [], 0)[0]:
                if not self.socket.recv(4096):
                    return False
        except OSError:
            return False
        return True

    def point(self, x, y, buttons=0):
        if not (0 <= x < WIDTH and 0 <= y < HEIGHT):
            raise ValueError(f"{x},{y} is outside the {WIDTH}x{HEIGHT} screen")
        self.socket.sendall(struct.pack(">BBHH", 5, buttons, x, y))
        time.sleep(SETTLE)


class Screen:
    def __init__(self, session):
        self.id = hashlib.sha256(session.encode()).hexdigest()[:12]
        self.unit = f"agent-screen-{self.id}.service"
        runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
        self.manager = {**os.environ, "XDG_RUNTIME_DIR": runtime}
        self.directory = Path(runtime) / f"agent-screen-{self.id}"
        self.slice = f"app-agentscreen-{self.id}.slice"
        self.mouse = None
        self.started = None

    def invocation(self):
        """The ID of the running screen, or None."""
        shown = run(
            "systemctl",
            "--user",
            "show",
            self.unit,
            "--property=ActiveState,InvocationID",
            env=self.manager,
        ).decode()
        values = dict(line.split("=", 1) for line in shown.splitlines())
        return values["InvocationID"] if values["ActiveState"] == "active" else None

    def ensure(self):
        """Start the screen if there is none. Returns a notice for the agent."""
        current = self.invocation()
        notice = ""
        if current is None:
            if self.started:
                notice = "The earlier screen closed. This is a new, empty one."
            self._start()
            current = self.invocation()
        if current != self.started:
            self._drop_mouse()
        self.started = current
        if self.mouse is None or not self.mouse.is_open():
            self._drop_mouse()
            self.mouse = Mouse(self.directory / "vnc")
        (self.directory / "used").touch()
        return notice

    def _clear(self):
        """Wait until an earlier screen and its apps are gone."""
        pattern = f"agent-screen-{self.id}*"
        run("systemctl", "--user", "stop", pattern, env=self.manager)

    def _start(self):
        self._clear()
        run(
            "systemd-run",
            "--user",
            "--quiet",
            "--collect",
            f"--unit={self.unit}",
            f"--slice={self.slice}",
            f"--property=RuntimeDirectory=agent-screen-{self.id}",
            "--property=RuntimeDirectoryMode=0700",
            "--property=TimeoutStopSec=5",
            "--property=UnsetEnvironment=WAYLAND_DISPLAY DISPLAY SWAYSOCK "
            "HYPRLAND_INSTANCE_SIGNATURE",
            os.environ["AGENT_SCREEN_SESSION"],
            env=self.manager,
        )
        deadline = time.monotonic() + 15
        while not (self.directory / "ready").exists():
            if time.monotonic() > deadline or self.invocation() is None:
                log = self.log(self.unit)
                self._clear()
                raise RuntimeError("The screen did not start:\n" + log)
            time.sleep(0.1)

    def log(self, unit):
        return run(
            "journalctl",
            "--user",
            f"--unit={unit}",
            "--lines=30",
            "--output=cat",
            "--no-pager",
            env=self.manager,
        ).decode(errors="replace")

    def _drop_mouse(self):
        if self.mouse:
            self.mouse.close()
        self.mouse = None

    def variables(self):
        """What makes an app use this screen instead of the user's desktop."""
        return {
            "WAYLAND_DISPLAY": str(self.directory / "wayland-1"),
            "DISPLAY": (self.directory / "x11").read_text().strip(),
            "SWAYSOCK": str(self.directory / "sway"),
            "DBUS_SESSION_BUS_ADDRESS": f"unix:path={self.directory}/bus",
            "XDG_CURRENT_DESKTOP": "sway",
            "XDG_SESSION_TYPE": "wayland",
            "PIPEWIRE_REMOTE": "none",
            "PULSE_SERVER": "none",
        }

    def tool(self, *args):
        return run(*args, env={**self.manager, **self.variables()})

    def launch(self, command, directory):
        inherited = {
            name: value
            for name, value in self.manager.items()
            if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name)
            and name != "HYPRLAND_INSTANCE_SIGNATURE"
        }
        environment = {**inherited, **self.variables()}
        unit = f"agent-screen-{self.id}-{uuid.uuid4().hex[:8]}.service"
        run(
            "systemd-run",
            "--user",
            "--quiet",
            "--collect",
            "--expand-environment=no",
            f"--unit={unit}",
            f"--slice={self.slice}",
            f"--working-directory={directory}",
            f"--property=BindsTo={self.unit}",
            f"--property=After={self.unit}",
            "--property=TimeoutStopSec=5",
            "--property=UnsetEnvironment=HYPRLAND_INSTANCE_SIGNATURE",
            *(f"--setenv={name}" for name in environment),
            "bash",
            "-c",
            command,
            env={**environment, "DBUS_SESSION_BUS_ADDRESS": self._manager_bus()},
        )
        return unit

    def _manager_bus(self):
        return os.environ.get(
            "DBUS_SESSION_BUS_ADDRESS", f"unix:path={self.directory.parent}/bus"
        )

    def view(self):
        """Serve the screen as a web page. Returns its address.

        Any website can try to connect to a local port, and a viewer can type in
        the apps, so the socket is only reachable by a random name.
        """
        directory = self.directory / "view"
        address = directory / "address"
        if address.exists():
            return address.read_text()
        directory.mkdir(exist_ok=True)
        name = secrets.token_urlsafe(16)
        (directory / name).symlink_to(self.directory / "vnc")
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        run(
            "systemd-run",
            "--user",
            "--quiet",
            "--collect",
            f"--unit=agent-screen-{self.id}-view.service",
            f"--slice={self.slice}",
            f"--property=BindsTo={self.unit}",
            f"--property=After={self.unit}",
            os.environ["AGENT_SCREEN_VIEW"],
            "--token-plugin=UnixDomainSocketDirectory",
            f"--token-source={directory}",
            f"127.0.0.1:{port}",
            env=self.manager,
        )
        address.write_text(
            f"http://127.0.0.1:{port}/vnc.html#autoconnect=1&reconnect=1"
            f"&resize=scale&view_only=1&path=websockify%3Ftoken%3D{name}"
        )
        return address.read_text()

    def is_running(self, unit):
        state = run(
            "systemctl",
            "--user",
            "show",
            unit,
            "--property=ActiveState",
            "--value",
            env=self.manager,
        )
        return state.decode().strip() == "active"


class Screens:
    """The screens of the sessions this server answers.

    Codex and OpenCode name the session in each call, because one server can
    answer several. Claude Code starts a server per session and names it in the
    environment.
    """

    def __init__(self):
        self.fallback = os.environ.get("CLAUDE_CODE_SESSION_ID") or str(uuid.uuid4())
        self.screens = {}

    def of(self, context):
        meta = context.request_context.meta
        given = (meta.model_extra or {}) if meta else {}
        named = (given[key] for key in SESSION_KEYS if given.get(key))
        session = str(next(named, self.fallback))
        return self.screens.setdefault(session, Screen(session))


def serve():
    from mcp.server.fastmcp import Context, FastMCP, Image

    server = FastMCP("desktop", instructions=INSTRUCTIONS)
    screens = Screens()

    def reply(notice, text="ok"):
        return f"{notice}\n{text}" if notice else text

    @server.tool()
    def launch(command: str, ctx: Context, directory: str = "") -> str:
        """Start a desktop app on the hidden screen and return without waiting for it.

        command is a bash command, run in directory, or in the project by default.
        It does not have your shell's dev shell unless it starts one, for example
        with `nix develop -c`. Sound is off, and the app gets an empty D-Bus
        session of its own.
        """
        screen = screens.of(ctx)
        notice = screen.ensure()
        unit = screen.launch(command, directory or str(Path.cwd()))
        time.sleep(1)
        if not screen.is_running(unit):
            raise RuntimeError("The command already ended:\n" + screen.log(unit))
        return reply(notice, f"Started. Its output: journalctl --user -u {unit}")

    @server.tool()
    def screenshot(ctx: Context) -> Image:
        """Take a picture of the hidden screen. Other tools use its pixel coordinates."""
        screen = screens.of(ctx)
        screen.ensure()
        return Image(data=screen.tool("grim", "-c", "-l", "1", "-"), format="png")

    @server.tool()
    def windows(ctx: Context) -> str:
        """List the windows on the hidden screen with their position and size."""
        screen = screens.of(ctx)
        notice = screen.ensure()
        tree = json.loads(screen.tool("swaymsg", "--raw", "--type", "get_tree"))
        return reply(notice, "\n".join(windows_in(tree)) or "No windows are open.")

    @server.tool()
    def click(
        x: int, y: int, ctx: Context, button: Button = "left", count: int = 1
    ) -> str:
        """Click at x, y. Set count to 2 for a double click."""
        screen = screens.of(ctx)
        notice = screen.ensure()
        mouse = screen.mouse
        mouse.point(x, y)
        for _ in range(count):
            mouse.point(x, y, BUTTONS[button])
            mouse.point(x, y)
        return reply(notice)

    @server.tool()
    def move(x: int, y: int, ctx: Context) -> str:
        """Move the mouse to x, y without a click, for example to hover."""
        screen = screens.of(ctx)
        notice = screen.ensure()
        screen.mouse.point(x, y)
        return reply(notice)

    @server.tool()
    def drag(x1: int, y1: int, x2: int, y2: int, ctx: Context) -> str:
        """Drag with the left button from x1, y1 to x2, y2."""
        screen = screens.of(ctx)
        notice = screen.ensure()
        mouse = screen.mouse
        mouse.point(x1, y1)
        steps = 10
        for step in range(steps + 1):
            x = x1 + (x2 - x1) * step // steps
            y = y1 + (y2 - y1) * step // steps
            mouse.point(x, y, BUTTONS["left"])
        mouse.point(x2, y2)
        return reply(notice)

    @server.tool()
    def scroll(
        x: int, y: int, ctx: Context, direction: Direction = "down", amount: int = 3
    ) -> str:
        """Scroll at x, y by a number of wheel steps."""
        screen = screens.of(ctx)
        notice = screen.ensure()
        mouse = screen.mouse
        mouse.point(x, y)
        for _ in range(amount):
            mouse.point(x, y, SCROLL[direction])
            mouse.point(x, y)
        return reply(notice)

    @server.tool()
    def type_text(text: str, ctx: Context) -> str:
        """Type text into the focused window. A line break presses Return."""
        screen = screens.of(ctx)
        notice = screen.ensure()
        screen.tool("wtype", "-d", "8", "--", text)
        return reply(notice)

    @server.tool()
    def key(keys: str, ctx: Context) -> str:
        """Press keys, such as "Return", "ctrl+l" or "ctrl+a BackSpace" in order."""
        arguments = key_arguments(keys)
        screen = screens.of(ctx)
        notice = screen.ensure()
        screen.tool("wtype", *arguments)
        return reply(notice)

    @server.tool()
    def watch(ctx: Context) -> str:
        """Get a web page that shows this screen live. Use it when the user asks to watch.

        Open it in their browser panel, or give them the address. It works only on
        this computer, and closes with the screen.
        """
        screen = screens.of(ctx)
        notice = screen.ensure()
        return reply(notice, screen.view())

    @server.tool()
    def screen_info(ctx: Context) -> str:
        """Show how to start an app from your own shell on the hidden screen.

        Needed only for an app that must run in your shell, such as one under a
        debugger. launch is simpler.
        """
        screen = screens.of(ctx)
        notice = screen.ensure()
        prefix = " ".join(
            f"{name}={shlex.quote(value)}" for name, value in screen.variables().items()
        )
        return reply(
            notice,
            f"env -u HYPRLAND_INSTANCE_SIGNATURE {prefix} <command>\n"
            f"Stop the screen: systemctl --user stop {screen.unit}",
        )

    with contextlib.suppress(KeyboardInterrupt):
        server.run(transport="stdio")


if __name__ == "__main__":
    serve()
