import QtQuick

// One thing in the bar. Its children are the compact view in the island's
// strip. Hovering grows the island into `view`, controls and all, for as long
// as the pointer stays over it; a key can hold it open with the keyboard
// until Escape. `demanding` holds the island on this item, `poke()` shows it
// for a moment, `showFlash(kind)` slides the one-line `flash` view out beside
// the item's icon, and an item that is not `shown` folds out of the strip.
Item {
    id: root

    required property Item island
    property string name
    property bool shown: true
    property bool demanding: false
    property int viewWidth: 280
    property Component view
    property Component flash
    property int flashWidth: 120
    property string flashKind: ""
    default property alias content: compact.data

    readonly property bool current: island.current === root
    readonly property bool held: current && island.held
    readonly property real center: island.stripLeft + (parent ? parent.x : 0) + width / 2
    readonly property alias stage: stage
    // The tallest the view can be before the island runs out of room.
    readonly property real viewRoom: island.room - viewLoader.y - Theme.pad
    property bool born: false

    signal tapped(int button)
    signal scrolled(real steps)

    function poke() {
        island.poke(root);
    }

    function showFlash(kind) {
        root.flashKind = kind;
        island.flash(root);
    }

    readonly property bool flashing: island.flashing === root

    width: born && shown ? compact.implicitWidth + Theme.itemPad * 2 + (flashing ? flashWidth + 8 : 0) : 0
    height: Theme.pill
    visible: width > 0.5
    clip: true

    // Views are made the first time they are needed and kept, so showing
    // them again costs nothing.
    onCurrentChanged: if (current)
        viewLoader.made = true

    Component.onCompleted: {
        born = true;
        island.register(root);
    }
    Component.onDestruction: island.unregister(root)

    Behavior on width {
        Spring {
            calm: true
        }
    }

    HoverHandler {
        onHoveredChanged: root.island.hover(root, hovered)
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: mouse => root.tapped(mouse.button)
        onWheel: wheel => root.scrolled(wheel.angleDelta.y / 120)
    }

    Item {
        anchors.fill: parent
        opacity: root.shown ? 1 : 0

        Behavior on opacity {
            Fade {}
        }

        // Pinned to the left, so content that grows is revealed by the item
        // widening instead of being cut on both sides while it springs.
        Row {
            id: compact

            x: Theme.itemPad
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            opacity: root.island.current && !root.current ? 0.45 : 1

            Behavior on opacity {
                Fade {}
            }
        }

        Item {
            id: inline

            x: compact.x + compact.implicitWidth + 8
            width: root.flashWidth
            height: parent.height
            opacity: 0
            visible: opacity > 0

            Appear {
                target: inline
                shown: root.flashing
            }

            Loader {
                anchors.fill: parent
                active: root.flash !== null && (root.flashing || inline.visible)
                sourceComponent: root.flash
            }
        }
    }

    // The expansion lives in the island's canvas, which the island's shape
    // clips. It lays out at its final width, so the shape reveals it as it
    // grows instead of the text reflowing every frame.
    FocusScope {
        id: stage

        readonly property real targetHeight: 8 + viewLoader.height + Theme.pad
        readonly property bool wanted: root.current && root.island.target === root

        // Up and down walk the controls like Tab and Shift+Tab.
        function walk(forward) {
            const from = stage.Window.window?.activeFocusItem ?? stage;
            const next = from.nextItemInFocusChain(forward);
            if (next)
                next.forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
        }

        parent: root.island.canvas
        x: root.island.stageX(root)
        y: Theme.barBottom
        width: root.island.stageWidth(root)
        height: targetHeight
        opacity: 0
        visible: opacity > 0
        transform: Translate {
            y: stage.wanted ? 0 : -6

            Behavior on y {
                Spring {}
            }
        }

        Appear {
            target: stage
            shown: stage.wanted
        }

        Keys.onEscapePressed: root.island.close()
        Keys.onLeftPressed: root.island.bar.step(root, -1)
        Keys.onRightPressed: root.island.bar.step(root, 1)
        Keys.onUpPressed: stage.walk(false)
        Keys.onDownPressed: stage.walk(true)

        Loader {
            id: viewLoader

            property bool made: false

            x: Theme.pad
            y: 8
            width: stage.width - Theme.pad * 2
            focus: true
            active: made
            sourceComponent: root.view
        }
    }
}
