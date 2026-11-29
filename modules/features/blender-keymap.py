import json
import os
import sys

import bpy

KEYS = {
    "ZERO": "0",
    "ONE": "1",
    "TWO": "2",
    "THREE": "3",
    "FOUR": "4",
    "FIVE": "5",
    "SIX": "6",
    "SEVEN": "7",
    "EIGHT": "8",
    "NINE": "9",
    "ESC": "Esc",
    "RET": "Return",
    "SPACE": "Space",
    "TAB": "Tab",
    "DEL": "Delete",
    "BACK_SPACE": "Backspace",
    "ACCENT_GRAVE": "`",
    "MINUS": "-",
    "EQUAL": "=",
    "COMMA": ",",
    "PERIOD": ".",
    "SLASH": "/",
    "BACK_SLASH": "\\",
    "SEMI_COLON": ";",
    "QUOTE": "'",
    "LEFT_BRACKET": "[",
    "RIGHT_BRACKET": "]",
    "LEFT_ARROW": "Left",
    "RIGHT_ARROW": "Right",
    "UP_ARROW": "Up",
    "DOWN_ARROW": "Down",
    "PAGE_UP": "Page Up",
    "PAGE_DOWN": "Page Down",
    "NUMPAD_PERIOD": "Numpad .",
    "NUMPAD_SLASH": "Numpad /",
    "NUMPAD_ASTERIX": "Numpad *",
    "NUMPAD_MINUS": "Numpad -",
    "NUMPAD_PLUS": "Numpad +",
    "NUMPAD_ENTER": "Numpad Enter",
}
MENUS = {"wm.call_menu", "wm.call_menu_pie", "wm.call_panel"}


def key_name(kind):
    if kind in KEYS:
        return KEYS[kind]
    if kind.startswith("NUMPAD_"):
        return "Numpad " + kind[len("NUMPAD_") :]
    return kind.replace("_", " ").title() if len(kind) > 1 else kind


def label(idname, props):
    if idname in MENUS and "name" in props:
        menu = getattr(bpy.types, props["name"], None)
        plain = props["name"].split("_MT_")[-1].split("_PT_")[-1]
        title = getattr(menu, "bl_label", plain.replace("_", " ").capitalize())
        return f"{title} {'panel' if idname == 'wm.call_panel' else 'menu'}"
    try:
        group, name = idname.split(".", 1)
        text = getattr(getattr(bpy.ops, group), name).get_rna_type().name
    except (AttributeError, KeyError, ValueError):
        text = idname
    extra = ", ".join(
        key.replace("_", " ") if value is True else f"{key.replace('_', ' ')} {value}"
        for key, value in props.items()
        if not isinstance(value, (list, tuple, dict)) and value is not False
    )
    return f"{text} ({extra})" if extra else text


def main():
    out = sys.argv[sys.argv.index("--") + 1]
    base = next(
        path
        for path in bpy.utils.script_paths()
        if os.path.isdir(os.path.join(path, "presets", "keyconfig", "keymap_data"))
    )
    sys.path.append(os.path.join(base, "presets", "keyconfig", "keymap_data"))
    import blender_default

    found = []
    for section, _, data in blender_default.generate_keymaps(blender_default.Params()):
        for item in data.get("items", []):
            if not item or len(item) < 2 or not isinstance(item[1], dict):
                continue
            idname, event = item[0], item[1]
            kind = event.get("type", "")
            if (
                not kind
                or "MOUSE" in kind
                or kind.startswith(("TIMER", "NDOF", "EVT_", "WHEEL", "TRACKPAD"))
                or event.get("value") not in (None, "PRESS", "CLICK")
            ):
                continue
            props = dict((item[2] or {}).get("properties", [])) if len(item) > 2 else {}
            mods = [
                name
                for flag, name in (
                    ("ctrl", "Ctrl"),
                    ("oskey", "Super"),
                    ("alt", "Alt"),
                    ("shift", "Shift"),
                )
                if event.get(flag) in (True, 1)
            ]
            if event.get("any"):
                mods = ["Any"]
            found.append(
                {
                    "keys": "+".join([*mods, key_name(kind)]),
                    "action": label(idname, props),
                    "section": section,
                }
            )
    with open(out, "w") as handle:
        json.dump(found, handle)


main()
