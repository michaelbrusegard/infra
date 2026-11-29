import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import qs

// Any app's tray icon, one item each. Hovering shows the app's menu drawn like
// the rest of the bar; a left click activates the app unless all it has is
// the menu, and a right click pins the menu open.
BarItem {
    id: root

    required property SystemTrayItem entry
    property var stack: []

    readonly property string title: entry.tooltipTitle || entry.title || entry.id

    function clean(text) {
        return text.replace(/_(_?)/g, (m, kept) => kept);
    }

    function dismiss() {
        root.stack = [];
        island.dismiss();
    }

    name: "tray:" + entry.id
    pinOnClick: false
    viewWidth: 250

    onCurrentChanged: if (!current)
        root.stack = []
    onTapped: button => {
        if (button === Qt.LeftButton && !entry.onlyMenu)
            entry.activate();
        else if (button === Qt.MiddleButton)
            entry.secondaryActivate();
        else if (entry.hasMenu)
            island.toggle(root);
    }
    onScrolled: steps => entry.scroll(Math.round(steps * 120), false)

    IconImage {
        anchors.verticalCenter: parent.verticalCenter
        implicitSize: 15
        source: root.entry.icon
    }

    peek: Column {
        spacing: 2

        // Each open level keeps its own opener, so the entries of the menus
        // above stay alive while a submenu shows.
        QsMenuOpener {
            id: top

            menu: root.entry.menu
        }

        Instantiator {
            id: levels

            model: ScriptModel {
                values: root.stack
            }

            QsMenuOpener {
                required property var modelData

                menu: modelData
            }
        }

        Row {
            width: parent.width
            leftPadding: 4
            bottomPadding: 4
            spacing: 10

            IconImage {
                anchors.verticalCenter: parent.verticalCenter
                implicitSize: 20
                source: root.entry.icon
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 34

                Label {
                    width: parent.width
                    font.weight: Font.DemiBold
                    text: root.title
                }

                Label {
                    width: parent.width
                    visible: text !== ""
                    color: Theme.subtext
                    font.pixelSize: 11
                    textFormat: Text.StyledText
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    text: root.entry.tooltipDescription
                }
            }
        }

        ListRow {
            width: parent.width
            visible: root.stack.length > 0
            glyph: 0xF0141
            text: root.clean(root.stack[root.stack.length - 1]?.text ?? "")
            onClicked: root.stack = root.stack.slice(0, -1)
        }

        Repeater {
            model: !root.entry.hasMenu ? [] : root.stack.length > 0 && levels.count === root.stack.length ? levels.objectAt(levels.count - 1).children : root.stack.length > 0 ? [] : top.children

            Item {
                id: line

                required property QsMenuEntry modelData
                readonly property bool toggle: modelData.buttonType !== QsMenuButtonType.None

                function trigger() {
                    if (!modelData.enabled)
                        return;
                    if (modelData.hasChildren) {
                        root.stack = root.stack.concat([modelData]);
                        return;
                    }
                    modelData.triggered();
                    root.dismiss();
                }

                width: parent.width
                height: modelData.isSeparator ? 9 : 32

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    x: 10
                    width: parent.width - 20
                    height: 1
                    visible: line.modelData.isSeparator
                    color: Theme.line
                }

                Rectangle {
                    anchors.fill: parent
                    visible: !line.modelData.isSeparator
                    radius: 10
                    color: (rowHover.hovered || activeFocus) && line.modelData.enabled ? Theme.hover : "transparent"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.focusRing
                    activeFocusOnTab: visible && line.modelData.enabled
                    Keys.onSpacePressed: line.trigger()
                    Keys.onReturnPressed: line.trigger()
                    Keys.onEnterPressed: line.trigger()

                    HoverHandler {
                        id: rowHover

                        cursorShape: line.modelData.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    }

                    TapHandler {
                        onTapped: line.trigger()
                    }

                    Item {
                        id: lead

                        x: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 18
                        height: 18

                        Image {
                            anchors.fill: parent
                            visible: !line.toggle && line.modelData.icon !== ""
                            sourceSize.width: 36
                            sourceSize.height: 36
                            source: line.modelData.icon
                        }

                        Glyph {
                            anchors.centerIn: parent
                            visible: line.toggle
                            color: line.modelData.checkState === Qt.Checked ? Theme.accent : Theme.muted
                            font.pixelSize: 15
                            code: {
                                const on = line.modelData.checkState === Qt.Checked;
                                if (line.modelData.buttonType === QsMenuButtonType.RadioButton)
                                    return on ? 0xF043E : 0xF043D;
                                return on ? 0xF0132 : 0xF0131;
                            }
                        }
                    }

                    Label {
                        anchors.left: lead.right
                        anchors.leftMargin: 8
                        anchors.right: chevron.left
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        color: line.modelData.enabled ? Theme.text : Theme.muted
                        text: root.clean(line.modelData.text)
                    }

                    Glyph {
                        id: chevron

                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        visible: line.modelData.hasChildren
                        color: Theme.muted
                        code: 0xF0142
                    }
                }
            }
        }
    }
}
