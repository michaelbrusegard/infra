pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Polkit
import Quickshell.Services.UPower

Singleton {
    id: root

    property bool keepAwake: false
    property bool gaming: false

    readonly property alias polkit: agent

    PolkitAgent {
        id: agent
    }

    IpcHandler {
        target: "session"

        function toggleKeepAwake(): void {
            root.keepAwake = !root.keepAwake;
            Islands.flash("power", "keepAwake");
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
