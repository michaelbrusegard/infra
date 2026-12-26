//@ pragma IconTheme Papirus-Dark
//@ pragma UseQApplication

import QtQuick
import Quickshell

ShellRoot {
    // Singletons are created on first use; touching them here starts the
    // notification server and registers every IPC target at launch.
    readonly property var services: [Agenda, Audio, Battery, Brightness, Countdown, Media, Notifs, Islands, Pairing, Recorder, Session, Share, SysInfo, Weather]

    // A reload would recreate the lock unlocked; the service restarts instead.
    settings.watchFiles: false

    Variants {
        model: Quickshell.screens

        Wallpaper {}
    }

    Variants {
        model: Quickshell.screens

        Scope {
            id: screen

            required property ShellScreen modelData

            Bar {
                modelData: screen.modelData
            }

            Fullscreen {
                modelData: screen.modelData
            }
        }
    }

    Lock {}
}
