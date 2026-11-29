pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland

// What the bar reads from the compositor, and the few things it asks of it.
Singleton {
    id: root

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

    // Whether a fullscreen window hides the bar on this screen. A maximised
    // one leaves the bar showing.
    function coversBar(screen) {
        const workspace = Hyprland.monitorFor(screen)?.activeWorkspace;
        if (!workspace?.hasFullscreen)
            return false;
        const mode = activeWindow(screen)?.lastIpcObject?.fullscreen;
        return mode === undefined || (mode & 2) !== 0;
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

    function windowsOf(appId) {
        return Hyprland.toplevels.values.filter(w => root.appId(w) === appId);
    }

    // Hyprland fills in a window's pid, floating and fullscreen state when
    // asked for its clients.
    function refresh() {
        Hyprland.refreshToplevels();
    }

    function focus(window) {
        Hyprland.dispatch(`hl.dsp.focus({ window = "address:0x${window.address}" })`);
    }

    function toggleFloating() {
        Hyprland.dispatch(`hl.dsp.window.float({ action = "toggle" })`);
    }

    function toggleFullscreen() {
        Hyprland.dispatch(`hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })`);
    }

    function moveTo(workspace) {
        Hyprland.dispatch(`hl.dsp.window.move({ workspace = ${workspace}, follow = false })`);
    }

    function close() {
        Hyprland.dispatch("hl.dsp.window.close()");
    }
}
