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
    readonly property real raw: (device?.percentage ?? 1) * 100
    // The battery stops charging at the charge limit, so that is what full
    // means everywhere the shell shows or warns about the level.
    readonly property real level: Math.min(1, raw / Config.chargeLimit)
    readonly property int percent: Math.round(level * 100)
    readonly property bool plugged: !UPower.onBattery
    // UPower counts to a real 100%; the charge stops at the limit, which the
    // last stretch reaches at about the same rate.
    readonly property real timeToFull: device?.state === UPowerDeviceState.Charging && device.timeToFull > 0 ? device.timeToFull * Math.max(0, Config.chargeLimit - raw) / Math.max(1, 100 - raw) : 0
    property int warned: 101

    function warn(level, critical) {
        root.warned = level;
        notify.exec([Config.notifySend, "--urgency=" + (critical ? "critical" : "normal"), "--app-name=Battery", "--icon=battery-caution", critical ? "Battery very low" : "Battery low", root.percent + "% left. Plug in soon."]);
    }

    // UPower hibernates at 5% of the real charge, about 6% here, so the
    // critical warning at 10% leaves a few minutes to plug in.
    function check() {
        if (!root.discharging)
            return;
        if (root.percent <= 10 && root.warned > 10)
            root.warn(10, true);
        else if (root.percent <= 15 && root.warned > 15)
            root.warn(15, false);
    }

    onPercentChanged: check()
    onDischargingChanged: {
        if (!root.discharging) {
            root.warned = 101;
            Notifs.withdraw("Battery");
        }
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
