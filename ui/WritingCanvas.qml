import QtQuick 2.15
import net.asivery.ApploadUtils 1.0

Rectangle {
    id: pad
    property var appRoot
    color: "#FFFFFF"
    border.color: isErasing ? "#D94126" : (activeBorder ? "#1D7BE0" : inactiveBorderColor)
    border.width: (isErasing || activeBorder) ? 3 : 2
    radius: 10
    clip: true

    // E-ink handwriting guide colours and widths (neutral greys avoid Gallery 3 colour dithering)
    readonly property string inactiveBorderColor: "#6E6E6E"
    readonly property string ghostTextColor: "#B4B4B4"
    readonly property string guideBaseLineColor: "#808080"
    readonly property string guidePrimaryColor: "#949494"
    readonly property string guideSecondaryColor: "#AAAAAA"

    readonly property real guideCrossWidth: 2.5
    readonly property real guideDiagonalWidth: 1.5
    readonly property real guideTopLineWidth: 1.5
    readonly property real guideMidLineWidth: 2
    readonly property real guideBaseLineWidth: 2.5

    // "tianzi" | "lined" | "blank"
    property string guideType: "tianzi"
    property string ghostText: ""
    property bool showGhost: false
    property real penWidth: 5
    property color inkColor: "#000000"
    property bool activeBorder: false

    // Stylus / eraser controls
    property bool manualEraser: false
    readonly property bool hardwareEraser: !!(appRoot && appRoot.stylusTool === "eraser")
    readonly property bool isErasing: manualEraser || hardwareEraser

    // Flat numeric stroke history: array of { w, minX, maxX, minY, maxY, coords: [x0, y0, x1, y1, ...] }
    property var strokes: []
    property var activeStroke: null
    property bool fullRepaintNeeded: true
    property int strokeCount: 0
    readonly property bool hasInk: strokeCount > 0

    // Zero-allocation ring buffer for incremental segments in the current frame (eliminates GC pauses!)
    property var segX0: []
    property var segY0: []
    property var segX1: []
    property var segY1: []
    property int segLen: 0
    property real lastX: 0
    property real lastY: 0
    property bool hasActivePoint: false

    function clear() {
        strokes = []
        activeStroke = null
        segLen = 0
        hasActivePoint = false
        strokeCount = 0
        fullRepaintNeeded = true
        inkCanvas.requestPaint()
    }

    function undo() {
        if (!strokes || strokes.length === 0) return
        var copy = strokes.slice(0, strokes.length - 1)
        strokes = copy
        strokeCount = copy.length
        segLen = 0
        fullRepaintNeeded = true
        inkCanvas.requestPaint()
    }

    function markSegmentDirty(x0, y0, x1, y1) {
        var margin = pad.penWidth + 6
        var rx = Math.max(0, Math.floor(Math.min(x0, x1) - margin))
        var ry = Math.max(0, Math.floor(Math.min(y0, y1) - margin))
        var rx2 = Math.min(inkCanvas.width, Math.ceil(Math.max(x0, x1) + margin))
        var ry2 = Math.min(inkCanvas.height, Math.ceil(Math.max(y0, y1) + margin))
        var rw = Math.max(4, rx2 - rx)
        var rh = Math.max(4, ry2 - ry)
        inkCanvas.markDirty(Qt.rect(rx, ry, rw, rh))
    }

    function beginStroke(px, py, eraserMode) {
        if (eraserMode) {
            hasActivePoint = false
            eraseAt(px, py)
            return
        }
        activeStroke = {
            w: pad.penWidth,
            minX: px,
            maxX: px,
            minY: py,
            maxY: py,
            coords: [px, py]
        }
        lastX = px
        lastY = py
        hasActivePoint = true

        var idx = segLen
        segX0[idx] = px
        segY0[idx] = py
        segX1[idx] = px + 0.1
        segY1[idx] = py + 0.1
        segLen = idx + 1
        markSegmentDirty(px, py, px, py)
    }

    function extendStroke(px, py, eraserMode) {
        if (eraserMode) {
            activeStroke = null
            hasActivePoint = false
            eraseAt(px, py)
            return
        }
        if (!hasActivePoint || !activeStroke) {
            beginStroke(px, py, false)
            return
        }
        var dx = px - lastX
        var dy = py - lastY
        if (dx * dx + dy * dy < 3.0) return

        var coords = activeStroke.coords
        coords.push(px)
        coords.push(py)
        if (px < activeStroke.minX) activeStroke.minX = px
        if (px > activeStroke.maxX) activeStroke.maxX = px
        if (py < activeStroke.minY) activeStroke.minY = py
        if (py > activeStroke.maxY) activeStroke.maxY = py

        var idx = segLen
        segX0[idx] = lastX
        segY0[idx] = lastY
        segX1[idx] = px
        segY1[idx] = py
        segLen = idx + 1
        markSegmentDirty(lastX, lastY, px, py)

        lastX = px
        lastY = py
    }

    function finishStroke() {
        hasActivePoint = false
        if (!activeStroke) return
        strokes.push(activeStroke)
        activeStroke = null
        strokeCount = strokes.length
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
            var c = s.coords
            if (c.length === 2) {
                var dx = c[0] - ex
                var dy = c[1] - ey
                if (dx * dx + dy * dy <= r2) hit = true
            } else {
                for (var j = 2; j < c.length; j += 2) {
                    if (pointToSegmentDistSq(ex, ey, c[j - 2], c[j - 1], c[j], c[j + 1]) <= r2) {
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
            segLen = 0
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
                pad.hasActivePoint = false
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
                    ctx.strokeStyle = pad.guideSecondaryColor
                    ctx.lineWidth = pad.guideDiagonalWidth
                    ctx.beginPath()
                    ctx.moveTo(8, 8)
                    ctx.lineTo(width - 8, height - 8)
                    ctx.moveTo(width - 8, 8)
                    ctx.lineTo(8, height - 8)
                    ctx.stroke()

                    ctx.strokeStyle = pad.guidePrimaryColor
                    ctx.lineWidth = pad.guideCrossWidth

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
                    ctx.restore()
                } else if (pad.guideType === "lined") {
                    ctx.save()
                    var left = 24
                    var right = width - 24
                    var topLine = Math.round(height * 0.24)
                    var midLine = Math.round(height * 0.52)
                    var baseLine = Math.round(height * 0.78)

                    ctx.strokeStyle = pad.guideSecondaryColor
                    ctx.lineWidth = pad.guideTopLineWidth
                    ctx.beginPath()
                    ctx.moveTo(left, topLine)
                    ctx.lineTo(right, topLine)
                    ctx.stroke()

                    ctx.strokeStyle = pad.guidePrimaryColor
                    ctx.lineWidth = pad.guideMidLineWidth
                    ctx.beginPath()
                    for (var lx = left; lx < right; lx += 16) {
                        ctx.moveTo(lx, midLine)
                        ctx.lineTo(Math.min(right, lx + 8), midLine)
                    }
                    ctx.stroke()

                    ctx.strokeStyle = pad.guideBaseLineColor
                    ctx.lineWidth = pad.guideBaseLineWidth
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
            color: pad.ghostTextColor
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }

        // Persistent incremental ink layer with dirty-rect batching and zero per-sample allocations
        Canvas {
            id: inkCanvas
            anchors.fill: parent
            renderTarget: Canvas.Image
            renderStrategy: Canvas.Cooperative
            smooth: false

            onPaint: {
                var ctx = getContext("2d")
                ctx.strokeStyle = pad.inkColor
                ctx.lineWidth = pad.penWidth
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
                    pad.segLen = 0
                    return
                }

                var count = pad.segLen
                if (count <= 0) return
                var xs0 = pad.segX0
                var ys0 = pad.segY0
                var xs1 = pad.segX1
                var ys1 = pad.segY1
                ctx.beginPath()
                for (var i = 0; i < count; i++) {
                    ctx.moveTo(xs0[i], ys0[i])
                    ctx.lineTo(xs1[i], ys1[i])
                }
                ctx.stroke()
                pad.segLen = 0
            }

            function drawFullStroke(ctx, stroke) {
                var c = stroke.coords
                if (!c || c.length < 2) return
                ctx.lineWidth = stroke.w || pad.penWidth
                ctx.beginPath()
                ctx.moveTo(c[0], c[1])
                if (c.length === 2) {
                    ctx.lineTo(c[0] + 0.1, c[1] + 0.1)
                } else {
                    for (var i = 2; i < c.length; i += 2) {
                        ctx.lineTo(c[i], c[i + 1])
                    }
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
        width: 34
        height: 34
        radius: 6
        color: "#FFECE8"
        border.color: "#D94126"
        border.width: 2
        Icon {
            anchors.centerIn: parent
            width: 20
            height: 20
            name: "eraser"
            color: "#D94126"
        }
    }

    // Primary Marker & touch drawing area
    MouseArea {
        id: drawArea
        anchors.fill: parent
        z: 10
        preventStealing: true

        onPressed: function(mouse) {
            pad.beginStroke(mouse.x, mouse.y, pad.isErasing)
        }

        onPositionChanged: function(mouse) {
            if (!pressed) return
            pad.extendStroke(mouse.x, mouse.y, pad.isErasing)
        }

        onReleased: function(mouse) {
            pad.finishStroke()
        }

        onCanceled: {
            pad.finishStroke()
        }
    }
}
