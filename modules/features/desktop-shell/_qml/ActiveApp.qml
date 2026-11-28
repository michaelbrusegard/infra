import QtQuick
import Quickshell
import Quickshell.Hyprland

Row {
    id: root

    required property ShellScreen screen

    readonly property HyprlandToplevel window: Hyprland.activeToplevel?.monitor === Hyprland.monitorFor(screen) ? Hyprland.activeToplevel : null
    readonly property string appId: window?.wayland?.appId || window?.lastIpcObject?.class || ""
    readonly property DesktopEntry entry: {
        DesktopEntries.applications.values;
        return appId !== "" ? DesktopEntries.heuristicLookup(appId) : null;
    }
    readonly property string name: {
        if (entry)
            return entry.name;
        const last = appId.split(".").pop();
        return last.charAt(0).toUpperCase() + last.slice(1);
    }
    readonly property string title: (window?.title ?? "") === name ? "" : window?.title ?? ""

    anchors.verticalCenter: parent?.verticalCenter
    spacing: 7
    visible: window !== null && appId !== ""

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: 1
        height: 12
        color: Theme.line
    }

    Text {
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 13
        font.weight: Font.DemiBold
        text: root.name
    }

    Text {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, 300)
        elide: Text.ElideRight
        color: Theme.subtext
        font.family: Theme.font
        font.pixelSize: 12
        text: root.title
        visible: text !== ""
    }
}
