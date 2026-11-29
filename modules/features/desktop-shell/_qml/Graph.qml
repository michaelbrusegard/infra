import QtQuick

// A minute of samples as a soft area graph. Each new sample slides in from
// the right over the two seconds until the next, so the graph moves steadily
// instead of jumping. `top` is the scale; zero scales to the largest sample.
Item {
    id: root

    property var values: []
    property real ceiling: 1
    property color tint: Theme.text

    readonly property real step: width / (SysInfo.span - 2)
    readonly property real range: ceiling > 0 ? ceiling : Math.max(1, ...values) * 1.2

    clip: true

    onValuesChanged: {
        canvas.requestPaint();
        slide.restart();
    }
    onWidthChanged: canvas.requestPaint()
    onHeightChanged: canvas.requestPaint()

    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Theme.line
    }

    Canvas {
        id: canvas

        width: root.width + root.step
        height: root.height

        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            const v = root.values;
            if (v.length < 2)
                return;
            const x = i => width - (v.length - 1 - i) * root.step;
            const y = i => height - 1 - Math.max(0, Math.min(1, v[i] / root.range)) * (height - 3);
            ctx.beginPath();
            ctx.moveTo(x(0), height);
            for (let i = 0; i < v.length; i++)
                ctx.lineTo(x(i), y(i));
            ctx.lineTo(x(v.length - 1), height);
            ctx.closePath();
            const fill = ctx.createLinearGradient(0, 0, 0, height);
            fill.addColorStop(0, Qt.alpha(root.tint, 0.32));
            fill.addColorStop(1, Qt.alpha(root.tint, 0.02));
            ctx.fillStyle = fill;
            ctx.fill();
            ctx.beginPath();
            for (let i = 0; i < v.length; i++)
                i === 0 ? ctx.moveTo(x(i), y(i)) : ctx.lineTo(x(i), y(i));
            ctx.lineWidth = 1.5;
            ctx.strokeStyle = root.tint;
            ctx.stroke();
        }
    }

    NumberAnimation {
        id: slide

        target: canvas
        property: "x"
        from: 0
        to: -root.step
        duration: 2000
    }
}
