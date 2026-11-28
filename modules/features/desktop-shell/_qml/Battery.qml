pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import Quickshell.Wayland

Singleton {
    id: root

    readonly property var device: UPower.displayDevice
    readonly property bool discharging: device?.isLaptopBattery && device.state === UPowerDeviceState.Discharging
    readonly property int percent: Math.round((device?.percentage ?? 1) * 100)
    property int warned: 101

    function warn(level) {
        root.warned = level;
        notify.exec([Config.notifySend, "--urgency=critical", "--app-name=Battery", "--icon=battery-caution", level <= 5 ? "Battery almost empty" : "Battery low", root.percent + "% left. Plug in soon."]);
    }

    function check() {
        if (!root.discharging)
            return;
        if (root.percent <= 5 && root.warned > 5)
            root.warn(5);
        else if (root.percent <= 10 && root.warned > 10)
            root.warn(10);
    }

    onPercentChanged: check()
    onDischargingChanged: {
        if (!root.discharging)
            root.warned = 101;
        check();
    }

    Process {
        id: notify
    }

    // On battery an idle machine suspends after 20 minutes, as DMS did.
    IdleMonitor {
        enabled: UPower.onBattery
        timeout: 1200
        respectInhibitors: true
        onIsIdleChanged: if (isIdle)
            suspend.exec([Config.systemctl, "suspend"])
    }

    Process {
        id: suspend
    }
}
