//@ pragma IconTheme Papirus-Dark

import QtQuick
import Quickshell

ShellRoot {
    // Singletons are created on first use; touching them here starts the
    // notification server and registers every IPC target at launch.
    readonly property var services: [Audio, Battery, Brightness, Media, Notifs, Session, SysInfo, Weather]

    // A reload would recreate the lock unlocked; the service restarts instead.
    settings.watchFiles: false

    Variants {
        model: Quickshell.screens

        Wallpaper {}
    }

    Variants {
        model: Quickshell.screens

        Bar {}
    }

    Lock {}
}
