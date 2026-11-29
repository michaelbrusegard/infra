import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// The bar on one screen: three islands, which items fill as Config.bar lists
// them. At most one item is held open from a key per screen.
PanelWindow {
    id: bar

    required property ShellScreen modelData

    property Item openItem: null
    readonly property bool focused: Wm.focusedScreen === modelData.name
    readonly property var islands: [left, middle, right]
    readonly property Item flashing: left.flashing ?? middle.flashing ?? right.flashing
    readonly property bool covered: Wm.coversBar(modelData)
    // A toast, a prompt or a level being changed, which a fullscreen window
    // must not hide.
    readonly property bool calling: flashing !== null || islands.some(i => i.demanding !== null)

    function find(name) {
        for (const island of bar.islands)
            for (const item of island.items)
                if (item.name === name)
                    return item;
        return null;
    }

    function open(name, toggle) {
        const item = bar.find(name);
        if (!item)
            return;
        if (toggle)
            item.island.toggle(item);
        else
            item.island.pin(item);
    }

    // Left and right, when the focused control does not take them, move the
    // open expansion to the neighbouring item.
    function step(from, delta) {
        const shown = left.items.concat(middle.items, right.items).filter(i => i.shown).sort((a, b) => a.center - b.center);
        const next = shown[shown.indexOf(from) + delta];
        if (next)
            next.island.pin(next);
    }

    screen: modelData
    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: Theme.barBottom + 720
    exclusiveZone: Theme.reserve
    color: "transparent"

    // The keyboard while something is open, so an expansion opened from a key
    // can be driven from the keys. Only a prompt that demands an answer, or
    // whatever calls over a fullscreen window, moves to the overlay, where the
    // window cannot hide it. It stays there until its island has faded, and
    // the layer stays put for everything else, so opening never remaps the
    // surface.
    WlrLayershell.layer: openItem?.demanding || covered && (calling || linger.running) ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.namespace: "desktop-shell-bar"
    WlrLayershell.keyboardFocus: openItem ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onCallingChanged: {
        if (calling)
            Wm.refresh();
        else if (covered)
            linger.restart();
    }

    onOpenItemChanged: {
        if (!openItem) {
            grab.active = false;
            return;
        }
        Qt.callLater(() => bar.openItem?.stage.forceActiveFocus());
        if (!grab.active)
            arm.restart();
    }

    // A faded island takes no pointer, so it cannot catch a click meant for
    // the fullscreen window under it.
    mask: Region {
        Region {
            item: left.opacity > 0 ? left.shape : null
        }

        Region {
            item: middle.opacity > 0 ? middle.shape : null
        }

        Region {
            item: right.opacity > 0 ? right.shape : null
        }
    }

    // A click outside the bar closes what is open. The grab starts once the
    // click that opened it and the focus change it brings have settled, and a
    // clear that still lands in that window arms it again instead of closing.
    HyprlandFocusGrab {
        id: grab

        property real since: 0

        windows: [bar]
        onActiveChanged: if (active)
            since = Date.now()
        onCleared: {
            if (!bar.openItem)
                return;
            if (Date.now() - since < 300)
                arm.restart();
            else
                bar.openItem = null;
        }
    }

    Timer {
        id: linger

        interval: Theme.fadeIn
    }

    Timer {
        id: arm

        interval: 120
        onTriggered: if (bar.openItem)
            grab.active = true
    }

    IdleInhibitor {
        window: bar
        enabled: Session.keepAwake
    }

    Connections {
        target: Islands

        function onRequested(name, toggle) {
            if (bar.focused)
                bar.open(name, toggle);
        }

        function onCloseRequested() {
            bar.openItem = null;
        }

        function onPoked(name) {
            bar.find(name)?.poke();
        }

        function onFlashed(name, kind) {
            bar.find(name)?.showFlash(kind);
        }
    }

    Island {
        id: left

        bar: bar
        side: "left"
        names: Config.bar.left
    }

    Island {
        id: middle

        bar: bar
        side: "middle"
        names: Config.bar.middle.concat(["polkit"])
    }

    Island {
        id: right

        bar: bar
        side: "right"
        names: Config.bar.right
    }
}
