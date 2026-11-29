import json
import os
import re
import subprocess
import sys
from pathlib import Path

DECLARED = json.loads(Path(sys.argv[1]).read_text())
BAR = json.loads(Path(sys.argv[2]).read_text())
CLAUDE = sys.argv[3]
CACHE = (
    Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    / "keyboard-shortcuts"
)
PHYSICAL = {
    "ctrl": "Cmd",
    "control": "Cmd",
    "super": "Ctrl",
    "meta": "Ctrl",
    "win": "Ctrl",
    "alt": "Option",
}
KEY_NAMES = {
    "slash": "/",
    "grave": "`",
    "minus": "-",
    "equal": "=",
    "return": "Return",
    "space": "Space",
    "escape": "Esc",
    "tab": "Tab",
    "mouse:272": "Left drag",
    "mouse:273": "Right drag",
}
SCHEMA = {
    "type": "object",
    "properties": {
        "shortcuts": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "keys": {"type": "string"},
                    "action": {"type": "string"},
                    "section": {"type": "string"},
                },
                "required": ["keys", "action", "section"],
            },
        }
    },
    "required": ["shortcuts"],
}


def hyprctl(*args):
    result = subprocess.run(
        ["hyprctl", "-j", *args], capture_output=True, text=True, check=False
    )
    try:
        return json.loads(result.stdout)
    except ValueError:
        return {}


def notify(summary, body=""):
    subprocess.run(
        ["notify-send", "-a", "Keyboard Shortcuts", summary, body], check=False
    )


def physical(keys):
    return re.sub(
        r"\b(ctrl|control|super|meta|win|alt)\b",
        lambda m: PHYSICAL[m.group(1).lower()],
        keys,
        flags=re.IGNORECASE,
    )


def line(action, keys, where):
    return f"{action}  ·  {keys}  ·  {where}"


def desktop():
    lines = []
    for bind in hyprctl("binds") or []:
        if not bind.get("description"):
            continue
        mask = bind.get("modmask", 0)
        mods = [
            name
            for bit, name in ((4, "Cmd"), (64, "Ctrl"), (8, "Option"), (1, "Shift"))
            if mask & bit
        ]
        key = bind.get("key", "")
        if key.startswith("XF86"):
            key = "Media key"
        elif key.startswith("switch:"):
            key = "Lid"
        else:
            key = KEY_NAMES.get(key.lower(), key)
        lines.append(line(bind["description"], "+".join([*mods, key]), "Desktop"))
    return lines


def app_name(window_class):
    homes = [os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")]
    homes += (os.environ.get("XDG_DATA_DIRS") or "").split(":")
    wanted = window_class.lower()
    for home in filter(None, homes):
        for entry in sorted(Path(home, "applications").glob("*.desktop")):
            stem = entry.stem.lower()
            try:
                text = entry.read_text(errors="replace")
            except OSError:
                continue
            section = text.split("\n[", 1)[0]
            name = re.search(r"^Name=(.+)$", section, re.MULTILINE)
            startup = re.search(r"^StartupWMClass=(.+)$", section, re.MULTILINE)
            if name and (
                (startup and startup.group(1).strip().lower() == wanted)
                or stem == wanted
                or stem.endswith("." + wanted)
            ):
                return name.group(1).strip()
    return window_class


def version_of(pid):
    try:
        exe = os.readlink(f"/proc/{pid}/exe")
    except OSError:
        return "unknown"
    store = re.match(r"/nix/store/([^/]+)", exe)
    return store.group(1) if store else exe


def cached(key, produce):
    path = CACHE / (re.sub(r"[^A-Za-z0-9._-]", "_", key) + ".json")
    if path.exists():
        return json.loads(path.read_text())
    found = produce()
    if found:
        CACHE.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(found))
    return found


def run_command(command):
    result = subprocess.run(
        [command], capture_output=True, text=True, timeout=300, check=False
    )
    try:
        return json.loads(result.stdout)
    except ValueError:
        return []


def ask_claude(name, window_class, version):
    notify(f"Looking up {name} shortcuts", "The first time takes about 20 seconds.")
    prompt = (
        f"List the keyboard shortcuts of the app {name} (window class {window_class}, "
        f"package {version}) on Linux. Include every shortcut you are confident exists "
        "in this app, grouped by section, and leave out any you are unsure of. Write "
        "keys with Linux modifier names: Ctrl, Shift, Alt, Super, joined with +."
    )
    try:
        result = subprocess.run(
            [
                CLAUDE,
                "-p",
                "--bare",
                "--strict-mcp-config",
                "--tools",
                "",
                "--no-session-persistence",
                "--model",
                "sonnet",
                "--output-format",
                "json",
                "--json-schema",
                json.dumps(SCHEMA),
                prompt,
            ],
            capture_output=True,
            text=True,
            timeout=240,
            cwd=Path.home(),
            check=False,
        )
        reply = json.loads(result.stdout)
        answer = reply.get("structured_output") or json.loads(reply.get("result", "{}"))
        return answer["shortcuts"]
    except (ValueError, KeyError, TypeError, subprocess.TimeoutExpired):
        notify(f"Could not look up {name} shortcuts")
        return []


def focused_app(window):
    window_class = window.get("class") or ""
    if not window_class:
        return [], set()
    declared = [
        app for app in DECLARED.values() if re.search(app["class"], window_class)
    ]
    name = declared[0]["name"] if declared else app_name(window_class)
    version = version_of(window.get("pid", 0))
    lines = [
        line(action, keys, name)
        for app in declared
        for keys, action in app["keys"].items()
    ]
    commands = [app["command"] for app in declared if app.get("command")]
    if commands:
        found = [
            item
            for command in commands
            for item in cached(f"{command}-{version}", lambda c=command: run_command(c))
        ]
        label = name
    else:
        found = cached(
            f"ai-{window_class}-{version}",
            lambda: ask_claude(name, window_class, version),
        )
        label = f"{name} (AI)"
    taken = {keys for app in declared for keys in app["keys"]}
    for item in found:
        keys = physical(item.get("keys", ""))
        if not keys or keys in taken:
            continue
        section = item.get("section", "")
        where = f"{label}, {section}" if section else label
        lines.append(line(item.get("action", ""), keys, where))
    return lines, {id(app) for app in declared}


def main():
    window = hyprctl("activewindow") or {}
    focused, shown = focused_app(window)
    bar = [line(action, keys, "Bar") for keys, action in BAR]
    others = [
        line(action, keys, app["name"])
        for app in DECLARED.values()
        if id(app) not in shown
        for keys, action in app["keys"].items()
    ]
    lines = focused + desktop() + bar + others
    subprocess.run(
        [
            "vicinae",
            "dmenu",
            "--navigation-title",
            "Keyboard shortcuts",
            "--placeholder",
            "Search shortcuts",
            "--section-title",
            "{count} shortcuts",
            "--no-quick-look",
        ],
        input="\n".join(lines) + "\n",
        text=True,
        stdout=subprocess.DEVNULL,
        check=False,
    )


main()
