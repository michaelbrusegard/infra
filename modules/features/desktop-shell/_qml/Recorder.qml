pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Screen recording: pick an area or click a screen, then the island shows the
// time until it is stopped from the same key or the island.
Singleton {
    id: root

    property bool recording: false
    property string file: ""
    property real started: 0

    function start(audio) {
        if (recorder.running)
            return;
        root.file = "";
        recorder.command = [Config.capture, "record"].concat(audio ? ["audio"] : []);
        recorder.running = true;
    }

    function failed() {
        saved.exec([Config.notifySend, "-a", "Screen recording", "-u", "critical", "--hint=string:x-shell-glyph:F05D6", "--hint=string:x-shell-tone:red", "Recording failed", "Nothing was recorded"]);
    }

    function stop() {
        if (recorder.running)
            recorder.signal(2);
    }

    Process {
        id: recorder

        stdout: SplitParser {
            onRead: line => {
                if (root.file !== "")
                    return;
                root.file = line;
                root.started = Date.now();
                root.recording = true;
            }
        }

        // wf-recorder also exits cleanly when stopped before its first frame,
        // so the file has to exist and hold something.
        onExited: code => {
            if (root.recording && code === 0) {
                written.file = root.file;
                written.exec([Config.coreutils + "/test", "-s", root.file]);
            } else if (root.recording) {
                root.failed();
            }
            root.recording = false;
        }
    }

    Process {
        id: written

        property string file

        onExited: code => {
            if (code === 0)
                saved.exec([Config.notifySend, "-a", "Screen recording", "--hint=string:x-shell-glyph:F0567", "--hint=string:x-shell-tone:green", "Recording saved", written.file.split("/").pop()]);
            else
                root.failed();
        }
    }

    Process {
        id: saved
    }

    IpcHandler {
        target: "recorder"

        function toggle(): void {
            if (recorder.running)
                root.stop();
            else
                root.start(false);
        }

        function startWithAudio(): void {
            root.start(true);
        }
    }
}
