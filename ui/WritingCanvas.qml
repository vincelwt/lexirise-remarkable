import QtQuick 2.15
import net.asivery.ApploadUtils 1.0

Rectangle {
    id: pad
    property var appRoot
    color: "#FFFFFF"
    border.color: isErasing ? "#D94126" : (activeBorder ? "#1D7BE0" : "#C5CEDB")
    border.width: (isErasing || activeBorder) ? 3 : 2
    radius: 10
    clip: true

    // "tianzi" | "lined" | "blank"
    property string guideType: "tianzi"
    property string ghostText: ""
    property bool showGhost: false
    property real penWidth: 5
    property color inkColor: "#000000"
    property bool activeBorder: false

    // Stylus / eraser / palm rejection controls
    property bool manualEraser: false
    property bool allowFingerDraw: false
    property bool pointerIsEraser: false
    readonly property bool hardwareEraser: !!(appRoot && appRoot.stylusTool === "eraser")
    readonly property bool isErasing: manualEraser || hardwareEraser || pointerIsEraser

    // Stroke history: array of { w, minX, maxX, minY, maxY, pts: [{x, y, w}] }
    property var strokes: []
    property var activeStroke: null
    property var pendingSegments: []
    property bool fullRepaintNeeded: true
    property int strokeCount: 0
    readonly property bool hasInk: strokeCount > 0

    function clear() {
        strokes = []
        activeStroke = null
        pendingSegments = []
        strokeCount = 0
        fullRepaintNeeded = true
        inkCanvas.requestPaint()
    }

    function undo() {
        if (!strokes || strokes.length === 0) return
        var copy = strokes.slice(0, strokes.length - 1)
        strokes = copy
        strokeCount = copy.length
        pendingSegments = []
        fullRepaintNeeded = true
        inkCanvas.requestPaint()
    }

    function beginStroke(px, py, pressure, eraserMode) {
        if (eraserMode) {
            eraseAt(px, py)
            return
        }
        var w = computeWidth(pressure)
        activeStroke = {
            w: w,
            minX: px,
            maxX: px,
            minY: py,
            maxY: py,
            pts: [{ x: px, y: py, w: w }]
        }
        pendingSegments.push({ x0: px, y0: py, x1: px, y1: py, w: w, dot: true })
        inkCanvas.requestPaint()
    }

    function extendStroke(px, py, pressure, eraserMode) {
        if (eraserMode) {
            activeStroke = null
            eraseAt(px, py)
            return
        }
        if (!activeStroke) {
            beginStroke(px, py, pressure, false)
            return
        }
        var pts = activeStroke.pts
        var last = pts[pts.length - 1]
        var dx = px - last.x
        var dy = py - last.y
        if (dx * dx + dy * dy < 4.0) return

        var w = computeWidth(pressure)
        pts.push({ x: px, y: py, w: w })
        if (px < activeStroke.minX) activeStroke.minX = px
        if (px > activeStroke.maxX) activeStroke.maxX = px
        if (py < activeStroke.minY) activeStroke.minY = py
        if (py > activeStroke.maxY) activeStroke.maxY = py

        pendingSegments.push({ x0: last.x, y0: last.y, x1: px, y1: py, w: w, dot: false })
        inkCanvas.requestPaint()
    }

    function finishStroke() {
        if (!activeStroke) return
        var next = strokes ? strokes.slice(0) : []
        next.push(activeStroke)
        strokes = next
        activeStroke = null
        strokeCount = next.length
    }

    function computeWidth(pressure) {
        if (pressure && pressure > 0.05) {
            var clamped = Math.max(0.15, Math.min(1.0, pressure))
            return Math.max(2, pad.penWidth * (0.65 + 0.65 * clamped))
        }
        return pad.penWidth
    }

    function pointToSegmentDistSq(px, py, ax, ay, bx, by) {
        var dx = bx - ax
        var dy = by - ay
        var lenSq = dx * dx + dy * dy
        if (lenSq <= 0.0001) {
            var d0x = px - ax
            var d0y = py - ay
            return d0x * d0x + d0y * d0y
        }
        var t = ((px - ax) * dx + (py - ay) * dy) / lenSq
        if (t < 0) t = 0
        else if (t > 1) t = 1
        var cx = ax + t * dx
        var cy = ay + t * dy
        var ex = px - cx
        var ey = py - cy
        return ex * ex + ey * ey
    }

    // Native-style stroke eraser: scrubbing across any stroke segment removes it cleanly
    function eraseAt(ex, ey) {
        if (!strokes || strokes.length === 0) return
        var radius = 28
        var r2 = radius * radius
        var kept = []
        var removed = false

        for (var i = 0; i < strokes.length; i++) {
            var s = strokes[i]
            if (ex < s.minX - radius || ex > s.maxX + radius || ey < s.minY - radius || ey > s.maxY + radius) {
                kept.push(s)
                continue
            }
            var hit = false
            var pts = s.pts
            if (pts.length === 1) {
                var dx = pts[0].x - ex
                var dy = pts[0].y - ey
                if (dx * dx + dy * dy <= r2) hit = true
            } else {
                for (var j = 1; j < pts.length; j++) {
                    if (pointToSegmentDistSq(ex, ey, pts[j - 1].x, pts[j - 1].y, pts[j].x, pts[j].y) <= r2) {
                        hit = true
                        break
                    }
                }
            }
            if (hit) {
                removed = true
            } else {
                kept.push(s)
            }
        }

        if (removed) {
            strokes = kept
            strokeCount = kept.length
            pendingSegments = []
            fullRepaintNeeded = true
            inkCanvas.requestPaint()
        }
    }

    onGuideTypeChanged: guideCanvas.requestPaint()
    onWidthChanged: {
        guideCanvas.requestPaint()
        fullRepaintNeeded = true
        inkCanvas.requestPaint()
    }
    onHeightChanged: {
        guideCanvas.requestPaint()
        fullRepaintNeeded = true
        inkCanvas.requestPaint()
    }

    // Direct hardware Marker Plus eraser bridge (works even when xochitl suppresses Qt UI events for BTN_TOOL_RUBBER)
    Connections {
        target: pad.appRoot || null
        function onHardwareErasePoint(nx, ny) {
            if (!pad.visible || !pad.appRoot || pad.width <= 0 || pad.height <= 0) return
            var gx = nx * pad.appRoot.width
            var gy = ny * pad.appRoot.height
            var pt = pad.mapFromItem(pad.appRoot, gx, gy)
            if (pt.x >= -24 && pt.x <= pad.width + 24 && pt.y >= -24 && pt.y <= pad.height + 24) {
                pad.activeStroke = null
                pad.eraseAt(pt.x, pt.y)
            }
        }
    }

    // Native reMarkable ultra-fast e-ink pen waveform container (DU / FastMono)
    DisplayMethodArea {
        anchors.fill: parent
        displayMethod: DisplayMethodArea.UFast

        // Static background guide layer (Tianzi-ge / Lined)
        Canvas {
            id: guideCanvas
            anchors.fill: parent
            renderTarget: Canvas.Image
            renderStrategy: Canvas.Cooperative

            onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                if (width <= 8 || height <= 8) return

                if (pad.guideType === "tianzi") {
                    ctx.save()
                    ctx.strokeStyle = "#CBD4E1"
                    ctx.lineWidth = 1.5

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

        // Optional faint ghost trace character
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

        // Persistent incremental ink layer (never clears while writing!)
        Canvas {
            id: inkCanvas
            anchors.fill: parent
            renderTarget: Canvas.Image
            renderStrategy: Canvas.Immediate
            smooth: false

            onPaint: {
                var ctx = getContext("2d")
                ctx.strokeStyle = pad.inkColor
                ctx.fillStyle = pad.inkColor
                ctx.lineCap = "round"
                ctx.lineJoin = "round"

                if (pad.fullRepaintNeeded) {
                    ctx.clearRect(0, 0, width, height)
                    pad.fullRepaintNeeded = false
                    var list = pad.strokes || []
                    for (var s = 0; s < list.length; s++) {
                        drawFullStroke(ctx, list[s])
                    }
                    if (pad.activeStroke) {
                        drawFullStroke(ctx, pad.activeStroke)
                    }
                    pad.pendingSegments = []
                    return
                }

                var segs = pad.pendingSegments
                if (!segs || segs.length === 0) return
                for (var i = 0; i < segs.length; i++) {
                    var seg = segs[i]
                    ctx.lineWidth = seg.w || pad.penWidth
                    if (seg.dot) {
                        ctx.beginPath()
                        ctx.arc(seg.x0, seg.y0, ctx.lineWidth / 2, 0, Math.PI * 2)
                        ctx.fill()
                    } else {
                        ctx.beginPath()
                        ctx.moveTo(seg.x0, seg.y0)
                        ctx.lineTo(seg.x1, seg.y1)
                        ctx.stroke()
                    }
                }
                pad.pendingSegments = []
            }

            function drawFullStroke(ctx, stroke) {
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
    }

    // Subtle badge when Marker Plus scrubber / eraser is active
    Rectangle {
        visible: pad.isErasing
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: 8
        width: eraserLabel.implicitWidth + 18
        height: 30
        radius: 6
        color: "#FFECE8"
        border.color: "#D94126"
        border.width: 2
        Text {
            id: eraserLabel
            anchors.centerIn: parent
            text: "Eraser"
            font.family: "Noto Sans"
            font.pixelSize: 16
            font.bold: true
            color: "#D94126"
        }
    }

    // Native Marker stylus handler (accepts Stylus + xochitl's Marker mouse dispatch; rejects TouchScreen palm touches!)
    PointHandler {
        id: stylusHandler
        target: null
        acceptedDevices: PointerDevice.Stylus | PointerDevice.Mouse | PointerDevice.Airbrush | PointerDevice.Puck
        acceptedPointerTypes: PointerDevice.AllPointerTypes

        function checkEraser() {
            if (point && point.device && point.device.pointerType === PointerDevice.Eraser) {
                pad.pointerIsEraser = true
                return true
            }
            pad.pointerIsEraser = false
            return pad.manualEraser || pad.hardwareEraser
        }

        onActiveChanged: {
            if (active) {
                var erasing = checkEraser()
                pad.beginStroke(point.position.x, point.position.y, point.pressure, erasing)
            } else {
                pad.pointerIsEraser = false
                pad.finishStroke()
            }
        }

        onPointChanged: {
            if (!active) return
            var erasing = checkEraser()
            pad.extendStroke(point.position.x, point.position.y, point.pressure, erasing)
        }
    }

    // Optional finger drawing (disabled by default for full palm rejection)
    PointHandler {
        id: fingerHandler
        target: null
        enabled: pad.allowFingerDraw
        acceptedDevices: PointerDevice.TouchScreen

        onActiveChanged: {
            if (active) {
                pad.beginStroke(point.position.x, point.position.y, 0.5, pad.manualEraser)
            } else {
                pad.finishStroke()
            }
        }

        onPointChanged: {
            if (!active) return
            pad.extendStroke(point.position.x, point.position.y, 0.5, pad.manualEraser)
        }
    }
}
