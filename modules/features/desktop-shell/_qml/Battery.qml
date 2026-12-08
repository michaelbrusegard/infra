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

    function minutes(seconds) {
        const m = Math.round(seconds / 60);
        return m < 60 ? m + " min" : Math.floor(m / 60) + " h " + (m % 60) + " min";
    }

    function warn(level, critical) {
        root.warned = level;
        const left = root.device?.timeToEmpty > 0 ? "About " + root.minutes(root.device.timeToEmpty) + " left. " : "";
        notify.exec([Config.notifySend, "--urgency=" + (critical ? "critical" : "normal"), "--app-name=Battery", "--hint=string:x-shell-glyph:" + (critical ? "F10CD" : "F007B"), "--hint=string:x-shell-tone:" + (critical ? "red" : "yellow"), "--hint=int:value:" + root.percent, root.percent + "% battery", left + (critical ? "Plug in now, it hibernates at 5%." : "Plug in soon.")]);
    }

    // UPower hibernates at 5% of the charge limit, so the critical warning at
    // 10% leaves a few minutes to plug in.
    function check() {
        if (!root.discharging)
            return;
        if (root.percent <= 10 && root.warned > 10)
            root.warn(10, true);
        else if (root.percent <= 15 && root.warned > 15)
            root.warn(15, false);
    }

    // UPower can send a new percentage and the charger going in as one
    // update, percentage first. Checking once that update has landed keeps a
    // warning from going out after the withdraw it would have met.
    onPercentChanged: Qt.callLater(root.check)
    onDischargingChanged: {
        if (!root.discharging) {
            root.warned = 101;
            Notifs.withdraw("Battery");
        }
        Qt.callLater(root.check);
    }

    Process {
        id: notify
    }

    // On battery an idle machine sleeps after 20 minutes, as DMS did.
    IdleMonitor {
        enabled: UPower.onBattery
        timeout: 1200
        respectInhibitors: true
        onIsIdleChanged: if (isIdle)
            Session.sleep()
    }
}
