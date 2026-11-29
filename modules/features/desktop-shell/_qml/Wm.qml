pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland

// What the bar reads from the compositor.
Singleton {
    readonly property string focusedScreen: Hyprland.focusedMonitor?.name ?? ""

    function workspaces(screen) {
        const monitor = Hyprland.monitorFor(screen);
        return Hyprland.workspaces.values.filter(w => w.id > 0 && w.monitor === monitor).sort((a, b) => a.id - b.id);
    }

    function activeWorkspace(screen) {
        return Hyprland.monitorFor(screen)?.activeWorkspace?.id ?? -1;
    }

    function activeWindow(screen) {
        const window = Hyprland.activeToplevel;
        return window?.monitor === Hyprland.monitorFor(screen) ? window : null;
    }

    function windows(workspace) {
        return workspace.toplevels.values;
    }

    function appId(window) {
        return window?.wayland?.appId || window?.lastIpcObject?.class || "";
    }

    function iconFor(appId) {
        DesktopEntries.applications.values;
        const entry = appId !== "" ? DesktopEntries.heuristicLookup(appId) : null;
        return entry ? Quickshell.iconPath(entry.icon, true) : "";
    }

    function entryFor(appId) {
        DesktopEntries.applications.values;
        return appId !== "" ? DesktopEntries.heuristicLookup(appId) : null;
    }
}
