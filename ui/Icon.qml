import QtQuick 2.15

// Crisp minimalist vector stroke icons for e-ink (paints once per name/color/size change).
Canvas {
    id: icon
    property string name: ""
    property color color: "#16181D"
    property real strokeWidth: 2.2

    width: 26
    height: 26
    renderTarget: Canvas.Image
    renderStrategy: Canvas.Cooperative

    onNameChanged: requestPaint()
    onColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    onPaint: {
        var ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)
        if (width < 4 || height < 4 || !name) return

        var s = Math.min(width, height) / 24.0
        ctx.save()
        ctx.translate((width - 24 * s) / 2, (height - 24 * s) / 2)
        ctx.scale(s, s)
        ctx.strokeStyle = icon.color
        ctx.fillStyle = icon.color
        ctx.lineWidth = icon.strokeWidth
        ctx.lineCap = "round"
        ctx.lineJoin = "round"

        if (name === "close") {
            ctx.beginPath()
            ctx.moveTo(6, 6); ctx.lineTo(18, 18)
            ctx.moveTo(18, 6); ctx.lineTo(6, 18)
            ctx.stroke()
        } else if (name === "back" || name === "prev") {
            ctx.beginPath()
            ctx.moveTo(15, 5); ctx.lineTo(8, 12); ctx.lineTo(15, 19)
            ctx.stroke()
        } else if (name === "next") {
            ctx.beginPath()
            ctx.moveTo(9, 5); ctx.lineTo(16, 12); ctx.lineTo(9, 19)
            ctx.stroke()
        } else if (name === "up") {
            ctx.beginPath()
            ctx.moveTo(5, 15); ctx.lineTo(12, 8); ctx.lineTo(19, 15)
            ctx.stroke()
        } else if (name === "down") {
            ctx.beginPath()
            ctx.moveTo(5, 9); ctx.lineTo(12, 16); ctx.lineTo(19, 9)
            ctx.stroke()
        } else if (name === "settings") {
            // Minimalist gear: center ring + 6 radial teeth
            ctx.beginPath()
            ctx.arc(12, 12, 3.6, 0, Math.PI * 2)
            ctx.stroke()
            ctx.beginPath()
            ctx.arc(12, 12, 7.2, 0, Math.PI * 2)
            ctx.stroke()
            for (var i = 0; i < 6; i++) {
                var a = (i * Math.PI) / 3.0
                ctx.beginPath()
                ctx.moveTo(12 + Math.cos(a) * 7.2, 12 + Math.sin(a) * 7.2)
                ctx.lineTo(12 + Math.cos(a) * 10.2, 12 + Math.sin(a) * 10.2)
                ctx.stroke()
            }
        } else if (name === "undo") {
            ctx.beginPath()
            ctx.moveTo(9, 8); ctx.lineTo(4.5, 12); ctx.lineTo(9, 16)
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(5, 12); ctx.lineTo(14.5, 12)
            ctx.arc(14.5, 15.5, 3.5, -Math.PI / 2, Math.PI / 2, false)
            ctx.lineTo(11, 19)
            ctx.stroke()
        } else if (name === "clear") {
            // Minimalist trash bin
            ctx.beginPath()
            ctx.moveTo(4.5, 7); ctx.lineTo(19.5, 7)
            ctx.moveTo(9.5, 7); ctx.lineTo(9.5, 4.5); ctx.lineTo(14.5, 4.5); ctx.lineTo(14.5, 7)
            ctx.moveTo(6.5, 7); ctx.lineTo(7.5, 19.5); ctx.lineTo(16.5, 19.5); ctx.lineTo(17.5, 7)
            ctx.moveTo(10, 10.5); ctx.lineTo(10, 16.5)
            ctx.moveTo(14, 10.5); ctx.lineTo(14, 16.5)
            ctx.stroke()
        } else if (name === "eraser") {
            ctx.beginPath()
            ctx.moveTo(7, 19.5); ctx.lineTo(20, 19.5)
            ctx.moveTo(14.5, 5.5); ctx.lineTo(19.5, 10.5); ctx.lineTo(11.5, 18.5); ctx.lineTo(6.5, 18.5); ctx.lineTo(4.5, 16.5); ctx.closePath()
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(10.5, 9.5); ctx.lineTo(15.5, 14.5)
            ctx.stroke()
        } else if (name === "pen" || name === "pad") {
            ctx.beginPath()
            ctx.moveTo(16.5, 4.5); ctx.lineTo(19.5, 7.5); ctx.lineTo(8.5, 18.5); ctx.lineTo(4.5, 19.5); ctx.lineTo(5.5, 15.5); ctx.closePath()
            ctx.stroke()
        } else if (name === "rotate") {
            ctx.beginPath()
            ctx.arc(12, 12, 7.2, -Math.PI * 0.7, Math.PI * 0.85, false)
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(15.2, 4.5); ctx.lineTo(17.5, 7.8); ctx.lineTo(13.6, 8.6)
            ctx.stroke()
        } else if (name === "refresh" || name === "sync") {
            ctx.beginPath()
            ctx.arc(12, 12, 7, -Math.PI * 0.8, Math.PI * 0.2, false)
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(16.2, 7.5); ctx.lineTo(18.6, 10.4); ctx.lineTo(15.2, 11.4)
            ctx.stroke()
            ctx.beginPath()
            ctx.arc(12, 12, 7, Math.PI * 0.25, Math.PI * 1.15, false)
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(7.8, 16.5); ctx.lineTo(5.4, 13.6); ctx.lineTo(8.8, 12.6)
            ctx.stroke()
        } else if (name === "download") {
            ctx.beginPath()
            ctx.moveTo(12, 4.5); ctx.lineTo(12, 15.5)
            ctx.moveTo(8, 11.5); ctx.lineTo(12, 15.8); ctx.lineTo(16, 11.5)
            ctx.moveTo(5, 18.5); ctx.lineTo(19, 18.5)
            ctx.stroke()
        } else if (name === "check") {
            ctx.beginPath()
            ctx.moveTo(5.5, 12.5); ctx.lineTo(10, 17); ctx.lineTo(18.8, 7.5)
            ctx.stroke()
        } else if (name === "eye") {
            ctx.beginPath()
            ctx.moveTo(3.5, 12)
            ctx.quadraticCurveTo(12, 5, 20.5, 12)
            ctx.quadraticCurveTo(12, 19, 3.5, 12)
            ctx.stroke()
            ctx.beginPath()
            ctx.arc(12, 12, 2.8, 0, Math.PI * 2)
            ctx.stroke()
        } else if (name === "eyeOff") {
            ctx.beginPath()
            ctx.moveTo(3.5, 12)
            ctx.quadraticCurveTo(12, 5.5, 20.5, 12)
            ctx.quadraticCurveTo(12, 18.5, 3.5, 12)
            ctx.stroke()
            ctx.beginPath()
            ctx.moveTo(5, 19); ctx.lineTo(19, 5)
            ctx.stroke()
        } else if (name === "boxes") {
            ctx.beginPath()
            ctx.rect(4.5, 5.5, 15, 11)
            ctx.moveTo(9, 16.5); ctx.lineTo(7, 20); ctx.lineTo(12.5, 16.5)
            ctx.stroke()
        } else if (name === "scroll") {
            ctx.beginPath()
            ctx.rect(5.5, 4, 13, 16)
            ctx.moveTo(12, 7.5); ctx.lineTo(12, 16.5)
            ctx.moveTo(9.5, 14); ctx.lineTo(12, 16.5); ctx.lineTo(14.5, 14)
            ctx.stroke()
        } else if (name === "pages") {
            ctx.beginPath()
            ctx.rect(5, 4.5, 14, 15)
            ctx.moveTo(9, 9); ctx.lineTo(15, 9)
            ctx.moveTo(9, 13); ctx.lineTo(15, 13)
            ctx.stroke()
        } else if (name === "fitWidth") {
            ctx.beginPath()
            ctx.moveTo(4, 12); ctx.lineTo(20, 12)
            ctx.moveTo(7.5, 8.5); ctx.lineTo(4, 12); ctx.lineTo(7.5, 15.5)
            ctx.moveTo(16.5, 8.5); ctx.lineTo(20, 12); ctx.lineTo(16.5, 15.5)
            ctx.stroke()
        } else if (name === "fitPage") {
            ctx.beginPath()
            ctx.rect(6, 4.5, 12, 15)
            ctx.stroke()
        } else if (name === "search") {
            ctx.beginPath()
            ctx.arc(10.5, 10.5, 5.8, 0, Math.PI * 2)
            ctx.moveTo(15, 15); ctx.lineTo(19.5, 19.5)
            ctx.stroke()
        }

        ctx.restore()
    }
}
