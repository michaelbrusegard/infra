import QtQuick
import Quickshell
import Quickshell.Services.SystemTray

// One region of the bar: a black pill holding its items. The pill itself
// morphs into the card of the item that is hovered, held from a key,
// demanding or poked, and follows the strip as an item makes room to show a
// level beside its icon. The card
// is never narrower than the pill: the left island grows rightwards, the right
// one leftwards and the middle one from its centre.
Item {
    id: root

    required property var bar
    required property string side
    required property var names

    property var items: []
    property Item active: null
    property Item alerting: null
    property Item flashing: null
    property Item target: null

    readonly property bool held: bar.openItem !== null && bar.openItem.island === root
    readonly property Item demanding: items.find(i => i.demanding) ?? null
    readonly property Item current: held ? bar.openItem : demanding ?? alerting ?? active
    readonly property bool inside: hover.hovered || stripHover.hovered
    readonly property alias strip: strip
    readonly property alias canvas: canvas
    readonly property alias shape: shape
    // How far below the bar a card can reach: the window's end, or the screen's
    // on one shorter than that.
    readonly property real room: Math.min(Theme.islandRoom, (bar.screen?.height ?? Infinity) - Theme.barBottom - Theme.gap)

    readonly property real stripLeft: side === "left" ? Theme.gap : side === "right" ? width - Theme.gap - strip.width : Math.round((width - strip.width) / 2)
    readonly property real stripRight: stripLeft + strip.width

    // Where the shape is headed: the strip at rest, the card around the
    // current item, or the strip and the inline level.
    // These follow `target`, which changes only once the shape is set to
    // spring, so no change of item ever lands as a jump.
    readonly property real targetLeft: target ? stageX(target) : stripLeft
    readonly property real targetRight: target ? stageX(target) + stageWidth(target) : stripRight

    function register(item) {
        root.items = root.items.concat([item]);
    }

    function unregister(item) {
        root.items = root.items.filter(i => i !== item);
        if (root.active === item)
            root.active = null;
        if (root.alerting === item)
            root.alerting = null;
        if (root.flashing === item)
            root.flashing = null;
        if (root.target === item)
            root.target = null;
        if (root.bar.openItem === item)
            root.bar.openItem = null;
    }

    function stageWidth(item) {
        return Math.max(item.viewWidth + Theme.pad * 2, strip.width);
    }

    function stageX(item) {
        const w = stageWidth(item);
        if (side === "left")
            return stripLeft;
        if (side === "right")
            return stripRight - w;
        return Math.round(Math.max(Theme.gap, Math.min(width - Theme.gap - w, stripLeft + strip.width / 2 - w / 2)));
    }

    // Moving onto an item waits a beat, so the pointer passing over the bar
    // does not open it, and sliding across neighbours does not flicker.
    function hover(item, on) {
        if (!on) {
            if (intent.item === item)
                intent.stop();
            return;
        }
        intent.item = item;
        intent.interval = root.current ? Theme.peekDelay / 2 : Theme.peekDelay;
        intent.restart();
    }

    function pin(item) {
        root.active = item;
        root.alerting = null;
        root.bar.openItem = item;
    }

    function toggle(item) {
        if (root.bar.openItem === item)
            root.bar.openItem = null;
        else
            root.pin(item);
    }

    function close() {
        if (root.held)
            root.bar.openItem = null;
        if (!root.inside)
            root.active = null;
    }

    // After a menu entry runs: collapse even with the pointer still inside.
    function dismiss() {
        if (root.held)
            root.bar.openItem = null;
        root.alerting = null;
        root.active = null;
    }

    function poke(item) {
        if (root.held || !root.bar.focused)
            return;
        root.alerting = item;
        alert.restart();
    }

    // A level that changed from a key or a scroll, shown beside the item's
    // icon. An item that is already showing its card shows the change there.
    function flash(item) {
        if (!root.bar.focused || root.current)
            return;
        root.flashing = item;
        flashTimer.restart();
    }

    anchors.fill: parent

    onInsideChanged: {
        if (inside) {
            leave.stop();
            if (root.alerting && !root.active)
                root.active = root.alerting;
        } else if (!root.held) {
            intent.stop();
            leave.restart();
        }
    }
    onHeldChanged: if (!held && !inside)
        leave.restart()
    onCurrentChanged: {
        box.morphing = true;
        settle.restart();
        if (current)
            root.flashing = null;
        root.target = current;
    }

    Timer {
        id: intent

        property Item item: null

        onTriggered: {
            root.alerting = null;
            root.active = item;
            if (root.held && root.bar.openItem !== item && !root.bar.openItem.demanding)
                root.bar.openItem = item;
        }
    }

    Timer {
        id: leave

        interval: Theme.leaveDelay
        onTriggered: if (!root.inside && !root.held)
            root.active = null
    }

    Timer {
        id: alert

        interval: Theme.alertTime
        onTriggered: {
            if (root.inside && !root.active)
                root.active = root.alerting;
            root.alerting = null;
        }
    }

    Timer {
        id: flashTimer

        interval: Theme.flashTime
        onTriggered: root.flashing = null
    }

    // Once a morph has settled back to the strip, the shape follows the
    // strip exactly instead of springing after every change in its width.
    Timer {
        id: settle

        interval: Theme.settleTime
        onTriggered: box.morphing = root.current !== null
    }

    QtObject {
        id: box

        property bool morphing: false
        property real left: root.targetLeft
        property real right: root.targetRight
        property real bottom: root.target ? root.target.stage.y + root.target.stage.targetHeight : Theme.barBottom

        Behavior on left {
            enabled: box.morphing

            Spring {}
        }

        Behavior on right {
            enabled: box.morphing

            Spring {}
        }

        Behavior on bottom {
            enabled: box.morphing

            Spring {}
        }
    }

    // Everything sits inside the shape so its hover covers the whole island.
    // The strip and the canvas keep bar coordinates while the shape moves.
    Rectangle {
        id: shape

        x: box.left
        y: Theme.edge
        width: Math.max(Theme.pill, box.right - box.left)
        // A spring overshoots, so a card that fills the room would spill past it.
        height: Math.max(Theme.pill, Math.min(box.bottom, Theme.barBottom + root.room) - y)
        radius: Math.min(height / 2, Theme.radius)
        visible: strip.width > strip.leftPadding + strip.rightPadding + 0.5 || root.current !== null
        color: Theme.black
        border.width: 1
        border.color: Theme.line

        HoverHandler {
            id: hover
        }

        Item {
            id: clip

            x: 1
            y: 1
            width: shape.width - 2
            height: shape.height - 2
            clip: true

            Item {
                id: canvas

                x: -shape.x - 1
                y: -shape.y - 1
                width: root.width
                height: root.height
            }
        }

        Row {
            id: strip

            x: root.stripLeft - shape.x
            leftPadding: 4
            rightPadding: 4

            HoverHandler {
                id: stripHover
            }

            Repeater {
                model: ScriptModel {
                    values: Array.from(root.names).reduce((all, n) => all.concat(n === "tray" ? SystemTray.items.values : [n]), [])
                }

                Loader {
                    required property var modelData

                    Component.onCompleted: {
                        const tray = typeof modelData !== "string";
                        const props = {
                            island: root
                        };
                        if (tray)
                            props.entry = modelData;
                        setSource("items/" + (tray ? "tray" : modelData) + ".qml", props);
                    }
                }
            }
        }
    }
}
