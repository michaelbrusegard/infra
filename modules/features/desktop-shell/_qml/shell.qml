import QtQuick
import Quickshell

ShellRoot {
    // Singletons are created on first use; touching them here starts the
    // notification server and registers every IPC target at launch.
    readonly property var services: [Audio, Brightness, Media, Notifs, Session]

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
