pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Polkit
import Quickshell.Services.UPower

Singleton {
    id: root

    property bool keepAwake: false
    property bool gaming: false
    property bool lidShut: false

    // A closed lid only sleeps on battery with no other screen to work on.
    readonly property bool lidMaySleep: UPower.onBattery && !Hyprland.monitors.values.some(m => m.name !== Config.lidOutput)

    readonly property alias polkit: agent

    signal lockRequested
    signal sleepRequested(bool fromLid)

    function lock() {
        root.lockRequested();
    }

    // The lock screen sleeps once it is up. Any block inhibitor, such as a
    // fleet update, makes logind refuse; the screen then stays locked.
    function sleep(fromLid) {
        if (root.keepAwake) {
            root.lock();
            return;
        }
        root.sleepRequested(fromLid === true);
    }

    function restart() {
        power.exec([Config.systemctl, "reboot"]);
    }

    function shutDown() {
        power.exec([Config.systemctl, "poweroff"]);
    }

    // Through the session units, as uwsm asks: exiting Hyprland itself pulls
    // the compositor out from under the apps before they are stopped.
    function logOut() {
        power.exec([Config.systemctl, "--user", "stop", "--no-block", "wayland-wm@*.service"]);
    }

    function lidClosed() {
        root.lidShut = true;
        if (root.lidMaySleep)
            root.sleep(true);
        else
            root.lock();
    }

    Process {
        id: power
    }

    // The charger or the last other screen can go after the lid has closed.
    onLidMaySleepChanged: if (root.lidShut && root.lidMaySleep)
        root.sleep(true)

    onKeepAwakeChanged: inhibitor.running = root.keepAwake

    // Logind itself refuses to sleep while keep awake is on, so every path
    // to sleep respects it, not just the idle timers.
    Process {
        id: inhibitor

        command: [Config.systemdInhibit, "--what=sleep:idle", "--mode=block", "--who=desktop-shell", "--why=Keep awake is on", Config.coreutils + "/sleep", "infinity"]
        onExited: if (root.keepAwake)
            respawn.restart()
    }

    Timer {
        id: respawn

        interval: 1000
        onTriggered: inhibitor.running = root.keepAwake
    }

    PolkitAgent {
        id: agent
    }

    IpcHandler {
        target: "session"

        function toggleKeepAwake(): void {
            root.keepAwake = !root.keepAwake;
            Islands.flash("power", "keepAwake");
        }

        function sleep(): void {
            root.sleep();
        }

        function lidClosed(): void {
            root.lidClosed();
        }

        function lidOpened(): void {
            root.lidShut = false;
        }

        function setGaming(on: bool): void {
            root.gaming = on;
            Islands.flash("power", "gaming");
        }

        function setPowerProfile(name: string): void {
            const profile = ({
                    saver: PowerProfile.PowerSaver,
                    balanced: PowerProfile.Balanced,
                    performance: PowerProfile.Performance
                })[name];
            if (profile !== undefined)
                PowerProfiles.profile = profile;
        }
    }

    IpcHandler {
        target: "network"

        function toggleWifi(): void {
            Networking.wifiEnabled = !Networking.wifiEnabled;
        }

        function toggleBluetooth(): void {
            const adapter = Bluetooth.defaultAdapter;
            if (adapter)
                adapter.enabled = !adapter.enabled;
        }
    }
}
