pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property bool ready: false
    property int temperature: 0
    property int high: 0
    property int low: 0
    property int code: 0
    property bool day: true

    // WMO weather codes, as Open-Meteo reports them.
    readonly property int glyph: {
        if (code === 0)
            return day ? 0xF0599 : 0xF0594;
        if (code <= 2)
            return day ? 0xF0595 : 0xF0F31;
        if (code === 3)
            return 0xF0590;
        if (code <= 48)
            return 0xF0591;
        if (code <= 57 || (code >= 61 && code <= 63))
            return 0xF0597;
        if (code <= 67 || (code >= 80 && code <= 82))
            return 0xF0596;
        if (code <= 77 || code === 85 || code === 86)
            return 0xF0598;
        return 0xF0593;
    }
    readonly property string description: {
        if (code === 0)
            return "Clear";
        if (code <= 2)
            return "Partly cloudy";
        if (code === 3)
            return "Overcast";
        if (code <= 48)
            return "Fog";
        if (code <= 57)
            return "Drizzle";
        if (code <= 67)
            return "Rain";
        if (code <= 77)
            return "Snow";
        if (code <= 82)
            return "Showers";
        if (code <= 86)
            return "Snow showers";
        return "Thunderstorm";
    }

    Process {
        id: fetch

        running: true
        command: [Config.weather]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const w = JSON.parse(text);
                    root.temperature = Math.round(w.temperature);
                    root.high = Math.round(w.high);
                    root.low = Math.round(w.low);
                    root.code = w.code;
                    root.day = w.day === 1;
                    root.ready = true;
                } catch (e) {}
            }
        }
    }

    Timer {
        interval: root.ready ? 15 * 60 * 1000 : 60 * 1000
        repeat: true
        running: true
        onTriggered: fetch.running = true
    }
}
