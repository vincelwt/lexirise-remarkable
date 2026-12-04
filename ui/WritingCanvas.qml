import QtQuick 2.5

Rectangle {
    id: pad
    color: "#FFFFFF"
    border.color: activeBorder ? "#1D7BE0" : "#C5CEDB"
    border.width: activeBorder ? 3 : 2
    radius: 10
    clip: true

    // "tianzi" | "lined" | "blank"
    property string guideType: "tianzi"
    property string ghostText: ""
    property bool showGhost: false
    property real penWidth: 5
    property color inkColor: "#16181D"
    property bool activeBorder: false

    // Stroke history: array of arrays of {x, y}
    property var strokes: []
    property var currentStroke: null
    property int strokeCount: 0
    readonly property bool hasInk: strokeCount > 0

    function clear() {
        strokes = []
        currentStroke = null
        strokeCount = 0
        inkCanvas.requestPaint()
    }

    function undo() {
        if (!strokes || strokes.length === 0) return
        var copy = strokes.slice(0, strokes.length - 1)
        strokes = copy
        strokeCount = copy.length
        inkCanvas.requestPaint()
    }

    onGuideTypeChanged: guideCanvas.requestPaint()
    onWidthChanged: {
        guideCanvas.requestPaint()
        inkCanvas.requestPaint()
    }
    onHeightChanged: {
        guideCanvas.requestPaint()
        inkCanvas.requestPaint()
    }

    // Background guide canvas (rarely repaints: only on resize or guideType change)
    Canvas {
        id: guideCanvas
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative

        onPaint: {
            var ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            if (width <= 8 || height <= 8) return

            if (pad.guideType === "tianzi") {
                ctx.save()
                ctx.strokeStyle = "#CBD4E1"
                ctx.lineWidth = 1.5

                // Dashed vertical and horizontal centerlines
                var dash = 8
                var gap = 7
                var cx = width / 2
                var cy = height / 2

                ctx.beginPath()
                for (var y = 6; y < height - 6; y += dash + gap) {
                    ctx.moveTo(cx, y)
                    ctx.lineTo(cx, Math.min(height - 6, y + dash))
                }
                for (var x = 6; x < width - 6; x += dash + gap) {
                    ctx.moveTo(x, cy)
                    ctx.lineTo(Math.min(width - 6, x + dash), cy)
                }
                ctx.stroke()

                // Very subtle diagonal Mi-zi-ge helpers
                ctx.strokeStyle = "#E4EAF2"
                ctx.lineWidth = 1
                ctx.beginPath()
                ctx.moveTo(8, 8)
                ctx.lineTo(width - 8, height - 8)
                ctx.moveTo(width - 8, 8)
                ctx.lineTo(8, height - 8)
                ctx.stroke()
                ctx.restore()
            } else if (pad.guideType === "lined") {
                ctx.save()
                var left = 24
                var right = width - 24
                var topLine = Math.round(height * 0.24)
                var midLine = Math.round(height * 0.52)
                var baseLine = Math.round(height * 0.78)

                ctx.strokeStyle = "#E5EAF1"
                ctx.lineWidth = 1.5
                ctx.beginPath()
                ctx.moveTo(left, topLine)
                ctx.lineTo(right, topLine)
                ctx.stroke()

                ctx.strokeStyle = "#CBD4E1"
                ctx.lineWidth = 1.5
                ctx.beginPath()
                for (var lx = left; lx < right; lx += 16) {
                    ctx.moveTo(lx, midLine)
                    ctx.lineTo(Math.min(right, lx + 8), midLine)
                }
                ctx.stroke()

                ctx.strokeStyle = "#9AA7BA"
                ctx.lineWidth = 2
                ctx.beginPath()
                ctx.moveTo(left, baseLine)
                ctx.lineTo(right, baseLine)
                ctx.stroke()
                ctx.restore()
            }
        }
    }

    // Optional faint ghost character for tracing
    Text {
        anchors.centerIn: parent
        visible: pad.showGhost && pad.ghostText.length > 0
        text: pad.ghostText
        font.family: "Noto Sans SC"
        font.pixelSize: Math.round(Math.min(pad.width, pad.height) * 0.68)
        color: "#DCE3EE"
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }

    // Ink canvas
    Canvas {
        id: inkCanvas
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative

        onPaint: {
            var ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            ctx.strokeStyle = pad.inkColor
            ctx.fillStyle = pad.inkColor
            ctx.lineCap = "round"
            ctx.lineJoin = "round"

            var list = pad.strokes || []
            for (var s = 0; s < list.length; s++) {
                drawStroke(ctx, list[s])
            }
            if (pad.currentStroke && pad.currentStroke.pts.length > 0) {
                drawStroke(ctx, pad.currentStroke)
            }
        }

        function drawStroke(ctx, stroke) {
            var pts = stroke.pts
            if (!pts || pts.length === 0) return
            var w = stroke.w || pad.penWidth
            ctx.lineWidth = w
            if (pts.length === 1) {
                ctx.beginPath()
                ctx.arc(pts[0].x, pts[0].y, w / 2, 0, Math.PI * 2)
                ctx.fill()
                return
            }
            ctx.beginPath()
            ctx.moveTo(pts[0].x, pts[0].y)
            for (var i = 1; i < pts.length; i++) {
                ctx.lineTo(pts[i].x, pts[i].y)
            }
            ctx.stroke()
        }
    }

    MouseArea {
        anchors.fill: parent
        preventStealing: true

        onPressed: {
            pad.currentStroke = {
                w: pad.penWidth,
                pts: [{ x: mouse.x, y: mouse.y }]
            }
            inkCanvas.requestPaint()
        }

        onPositionChanged: {
            if (!pad.currentStroke) return
            var pts = pad.currentStroke.pts
            var last = pts[pts.length - 1]
            var dx = mouse.x - last.x
            var dy = mouse.y - last.y
            if (dx * dx + dy * dy < 3.0) return
            pts.push({ x: mouse.x, y: mouse.y })
            inkCanvas.requestPaint()
        }

        onReleased: {
            if (!pad.currentStroke) return
            var next = pad.strokes ? pad.strokes.slice(0) : []
            next.push(pad.currentStroke)
            pad.strokes = next
            pad.currentStroke = null
            pad.strokeCount = next.length
            inkCanvas.requestPaint()
        }

        onCanceled: {
            pad.currentStroke = null
            inkCanvas.requestPaint()
        }
    }
}
