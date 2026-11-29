pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property bool ready: false
    property int temperature: 0
    property int feels: 0
    property int humidity: 0
    property int wind: 0
    property int windDirection: 0
    property int high: 0
    property int low: 0
    property int rain: 0
    property int code: 0
    property bool day: true
    property date sunrise
    property date sunset
    property var hours: []
    property var days: []

    readonly property int glyph: glyphFor(code, day)
    readonly property color tint: tintFor(code, day)
    readonly property string description: describe(code)

    // WMO weather codes, as Open-Meteo reports them.
    function glyphFor(code, day) {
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

    function tintFor(code, day) {
        if (code <= 2)
            return day ? Config.yellow : Config.lavender;
        if (code === 3)
            return Config.overlay2;
        if (code <= 48)
            return Config.overlay1;
        if (code <= 57 || (code >= 61 && code <= 63))
            return Config.sky;
        if (code <= 67 || (code >= 80 && code <= 82))
            return Config.sapphire;
        if (code <= 77 || code === 85 || code === 86)
            return Config.text;
        return Config.mauve;
    }

    function warmth(celsius) {
        if (celsius < -5)
            return Config.blue;
        if (celsius <= 0)
            return Config.sky;
        if (celsius < 10)
            return Config.teal;
        if (celsius < 20)
            return Config.text;
        if (celsius < 28)
            return Config.peach;
        return Config.red;
    }

    function describe(code) {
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

    function compass(degrees) {
        return ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Math.round(degrees / 45) % 8];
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
                    root.feels = Math.round(w.feels);
                    root.humidity = Math.round(w.humidity);
                    root.wind = Math.round(w.wind);
                    root.windDirection = w.windDirection;
                    root.high = Math.round(w.high);
                    root.low = Math.round(w.low);
                    root.rain = w.rain ?? 0;
                    root.code = w.code;
                    root.day = w.day === 1;
                    root.sunrise = new Date(w.sunrise);
                    root.sunset = new Date(w.sunset);
                    root.hours = w.hours;
                    root.days = w.days;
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
