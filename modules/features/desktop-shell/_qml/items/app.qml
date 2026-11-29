import QtQuick
import Quickshell
import Quickshell.Widgets
import qs

BarItem {
    id: root

    readonly property var window: Wm.activeWindow(island.bar.modelData)
    readonly property string appId: Wm.appId(window)
    readonly property var entry: Wm.entryFor(appId)
    readonly property string appName: {
        if (entry)
            return entry.name;
        const last = appId.split(".").pop();
        return last.charAt(0).toUpperCase() + last.slice(1);
    }
    readonly property string title: window?.title ?? ""

    name: "app"
    shown: window !== null && appId !== ""
    viewWidth: 320

    Label {
        anchors.verticalCenter: parent.verticalCenter
        font.weight: Font.DemiBold
        text: root.appName
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, 300)
        color: Theme.subtext
        font.pixelSize: 12
        text: root.title === root.appName ? "" : root.title
        visible: text !== ""
    }

    peek: Row {
        spacing: 12

        IconImage {
            implicitSize: 36
            source: Wm.iconFor(root.appId)
        }

        Column {
            width: parent.width - 48
            spacing: 2

            Label {
                width: parent.width
                font.weight: Font.DemiBold
                text: root.appName
            }

            Label {
                width: parent.width
                color: Theme.subtext
                font.pixelSize: 12
                wrapMode: Text.Wrap
                maximumLineCount: 3
                text: root.title
            }

            Label {
                width: parent.width
                color: Theme.muted
                font.family: Theme.mono
                font.pixelSize: 10
                topPadding: 2
                text: root.appId + (root.window?.workspace ? "  ·  workspace " + root.window.workspace.id : "")
            }
        }
    }
}
