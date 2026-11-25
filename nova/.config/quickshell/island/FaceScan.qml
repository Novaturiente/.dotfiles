// Face ID style glyph for a Howdy face scan: corner brackets around a simple
// face. phase "scan" breathes with a sweeping scan line, "ok" turns green and
// swaps the face for a check, "fail" turns red and shakes. Label to the right.
import QtQuick
import QtQuick.Shapes
import common

Row {
    id: fs

    property string phase: "scan" // scan | ok | fail
    readonly property color tint: phase === "ok" ? Colors.green : phase === "fail" ? Colors.red : Colors.accent

    spacing: Tokens.spacing.medium

    onPhaseChanged: if (phase === "fail") shake.restart()

    Item {
        id: glyph
        width: 40
        height: 40
        anchors.verticalCenter: parent.verticalCenter

        transform: Translate {
            id: nudge
        }
        SequentialAnimation {
            id: shake
            NumberAnimation { target: nudge; property: "x"; to: -6; duration: 50 }
            NumberAnimation { target: nudge; property: "x"; to: 6; duration: 80 }
            NumberAnimation { target: nudge; property: "x"; to: -4; duration: 70 }
            NumberAnimation { target: nudge; property: "x"; to: 3; duration: 60 }
            NumberAnimation { target: nudge; property: "x"; to: 0; duration: 50 }
        }

        // Breathe while scanning, settle to full size on a result.
        scale: 1
        SequentialAnimation on scale {
            running: fs.phase === "scan"
            loops: Animation.Infinite
            onRunningChanged: if (!running) glyph.scale = 1
            NumberAnimation { to: 0.9; duration: 600; easing.type: Easing.InOutSine }
            NumberAnimation { to: 1; duration: 600; easing.type: Easing.InOutSine }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: fs.tint
                strokeWidth: 3
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                PathSvg { path: "M2,12 V8 A6,6 0 0 1 8,2 H12 M28,2 H32 A6,6 0 0 1 38,8 V12 M38,28 V32 A6,6 0 0 1 32,38 H28 M12,38 H8 A6,6 0 0 1 2,32 V28" }
                Behavior on strokeColor { ColorAnimation { duration: 200 } }
            }
        }

        // Face: eyes, nose, smile. Hidden behind the check on success.
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            opacity: fs.phase === "ok" ? 0 : 1
            Behavior on opacity { Anim { type: Anim.FastEffects } }
            ShapePath {
                strokeColor: fs.tint
                strokeWidth: 2.5
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: "M14,14 V17 M26,14 V17 M20,14 V22 H18 M14,27 Q20,32 26,27" }
            }
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            opacity: fs.phase === "ok" ? 1 : 0
            scale: fs.phase === "ok" ? 1 : 0.5
            Behavior on opacity { Anim { type: Anim.FastEffects } }
            Behavior on scale { Anim { type: Anim.FastSpatial } }
            ShapePath {
                strokeColor: Colors.green
                strokeWidth: 3.5
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: "M12,21 L18,27 L29,14" }
            }
        }

        // Scan line sweeping down inside the brackets.
        Rectangle {
            visible: fs.phase === "scan"
            x: 5
            width: 30
            height: 2
            radius: 1
            color: fs.tint
            opacity: 0.8
            NumberAnimation on y {
                running: fs.phase === "scan"
                loops: Animation.Infinite
                from: 5
                to: 33
                duration: 900
                easing.type: Easing.InOutSine
            }
        }
    }

    T {
        text: fs.phase === "ok" ? "Face recognised" : fs.phase === "fail" ? "Face not recognised" : "Looking for your face…"
        color: fs.phase === "scan" ? Colors.fg : fs.tint
        font.weight: Font.Medium
    }
}
