import QtQuick 2.5

Rectangle {
    id: reader
    property var appRoot
    color: "#ffffff"

    property int currentSliceIndex: 0
    property int selectedBubbleIndex: -1
    property bool hudVisible: false
    property real pressStartX: 0
    property real pressStartY: 0
    property double pageOpenedAtMs: 0

    function px(v) { return appRoot ? appRoot.px(v) : v }

    property var bundle: appRoot ? appRoot.activeBundle : null
    property var slices: (bundle && bundle.slices) ? bundle.slices : []
    property var currentSlice: (slices.length > 0 && currentSliceIndex >= 0 && currentSliceIndex < slices.length)
        ? slices[currentSliceIndex]
        : null
    property var currentBubbles: (currentSlice && currentSlice.bubbles) ? currentSlice.bubbles : []
    property var selectedBubble: (selectedBubbleIndex >= 0 && selectedBubbleIndex < currentBubbles.length)
        ? currentBubbles[selectedBubbleIndex]
        : null
    property bool lookupOpen: selectedBubble !== null
    property bool isRtl: !appRoot || !appRoot.config || appRoot.config.readingDirection !== "ltr"
    property bool showOutlines: !appRoot || !appRoot.config || appRoot.config.showBubbleOutlines

    onBundleChanged: {
        selectedBubbleIndex = -1
        hudVisible = false
        if (bundle && bundle.slices && bundle.slices.length > 0) {
            var resume = bundle.resumeSliceIndex || 0
            if (resume < 0 || resume >= bundle.slices.length) resume = 0
            currentSliceIndex = resume
        } else {
            currentSliceIndex = 0
        }
        pageOpenedAtMs = Date.now()
    }

    function sendProgressNow() {
        if (!appRoot || !bundle || !bundle.chapter || !currentSlice) return
        var now = Date.now()
        var elapsed = pageOpenedAtMs > 0 ? Math.max(0, Math.min(300, Math.round((now - pageOpenedAtMs) / 1000))) : 0
        pageOpenedAtMs = now
        var isLast = slices.length > 0 && currentSliceIndex >= slices.length - 1
        appRoot.send(appRoot.msgUpdateProgress, {
            chapterId: bundle.chapter.id,
            pageIndex: currentSlice.sourcePageIndex || 0,
            sliceIndex: currentSliceIndex,
            totalPages: Math.max(1, bundle.chapter.totalPages || slices.length),
            completed: isLast ? true : undefined,
            activeSeconds: elapsed > 0 ? elapsed : undefined
        })
    }

    Timer {
        id: progressDebounce
        interval: 1200
        repeat: false
        onTriggered: reader.sendProgressNow()
    }

    function goToSlice(nextIdx) {
        if (slices.length === 0) return
        var clamped = Math.max(0, Math.min(slices.length - 1, nextIdx))
        if (clamped === currentSliceIndex) return
        selectedBubbleIndex = -1
        currentSliceIndex = clamped
        progressDebounce.restart()
    }

    function nextPage() {
        if (currentSliceIndex + 1 < slices.length) {
            goToSlice(currentSliceIndex + 1)
        } else if (appRoot) {
            sendProgressNow()
            appRoot.showBanner("End of chapter", false)
        }
    }

    function prevPage() {
        if (currentSliceIndex > 0) {
            goToSlice(currentSliceIndex - 1)
        }
    }

    function bubbleHasUnknownWords(bubble) {
        var _rev = appRoot ? appRoot.vocabRevision : 0
        if (!bubble || !bubble.tokens) return false
        for (var i = 0; i < bubble.tokens.length; i++) {
            var tok = bubble.tokens[i]
            if (tok.isWordLike && (tok.proficiency || 0) === 0) return true
        }
        return false
    }

    // Main comic page viewport (automatically rises above LookupSheet when open)
    Item {
        id: viewport
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: reader.lookupOpen ? Math.round(parent.height * 0.56) : parent.height

        // Background gesture layer for page turns, swipes, and HUD toggle
        MouseArea {
            anchors.fill: parent
            onPressed: (mouse) => {
                reader.pressStartX = mouse.x
                reader.pressStartY = mouse.y
            }
            onReleased: (mouse) => {
                var dx = mouse.x - reader.pressStartX
                var dy = mouse.y - reader.pressStartY
                if (Math.abs(dx) > 70 && Math.abs(dx) > Math.abs(dy) * 1.4) {
                    if (dx < 0) {
                        if (reader.isRtl) reader.prevPage(); else reader.nextPage()
                    } else {
                        if (reader.isRtl) reader.nextPage(); else reader.prevPage()
                    }
                    return
                }
                if (Math.abs(dx) > 25 || Math.abs(dy) > 25) return

                if (reader.lookupOpen) {
                    reader.selectedBubbleIndex = -1
                    return
                }

                var relX = mouse.x / Math.max(1, width)
                if (relX < 0.24) {
                    if (reader.isRtl) reader.nextPage(); else reader.prevPage()
                } else if (relX > 0.76) {
                    if (reader.isRtl) reader.prevPage(); else reader.nextPage()
                } else {
                    reader.hudVisible = !reader.hudVisible
                }
            }
        }

        Image {
            id: pageImage
            anchors.fill: parent
            anchors.margins: reader.lookupOpen ? px(10) : px(4)
            fillMode: Image.PreserveAspectFit
            source: reader.currentSlice ? reader.currentSlice.imageFileUrl : ""
            asynchronous: false
            cache: true
            smooth: true
        }

        // Exact rendered rectangle of pageImage for bubble coordinate mapping
        Item {
            id: overlayLayer
            readonly property real imgW: pageImage.paintedWidth > 0 ? pageImage.paintedWidth : (
                reader.currentSlice && reader.currentSlice.width > 0 && reader.currentSlice.height > 0
                    ? Math.min(pageImage.width, pageImage.height * (reader.currentSlice.width / reader.currentSlice.height))
                    : pageImage.width
            )
            readonly property real imgH: pageImage.paintedHeight > 0 ? pageImage.paintedHeight : (
                reader.currentSlice && reader.currentSlice.width > 0 && reader.currentSlice.height > 0
                    ? Math.min(pageImage.height, pageImage.width * (reader.currentSlice.height / reader.currentSlice.width))
                    : pageImage.height
            )
            x: pageImage.x + Math.round((pageImage.width - imgW) / 2)
            y: pageImage.y + Math.round((pageImage.height - imgH) / 2)
            width: Math.round(imgW)
            height: Math.round(imgH)

            Repeater {
                model: reader.currentBubbles

                delegate: Item {
                    property bool isSelected: index === reader.selectedBubbleIndex
                    property bool hasUnknown: reader.bubbleHasUnknownWords(modelData)

                    // Ensure generous finger/stylus tap area while anchoring around exact OCR box
                    readonly property real rawX: modelData.x * overlayLayer.width
                    readonly property real rawY: modelData.y * overlayLayer.height
                    readonly property real rawW: modelData.w * overlayLayer.width
                    readonly property real rawH: modelData.h * overlayLayer.height
                    readonly property real pad: px(8)

                    x: Math.max(0, Math.round(rawX - pad))
                    y: Math.max(0, Math.round(rawY - pad))
                    width: Math.min(overlayLayer.width - x, Math.max(px(48), Math.round(rawW + pad * 2)))
                    height: Math.min(overlayLayer.height - y, Math.max(px(48), Math.round(rawH + pad * 2)))

                    Rectangle {
                        anchors.fill: parent
                        radius: px(6)
                        color: isSelected ? "#22111111" : "transparent"
                        border.color: isSelected
                            ? "#111111"
                            : (reader.showOutlines ? (hasUnknown ? "#555555" : "#aaaaaa") : "transparent")
                        border.width: isSelected ? 3 : (reader.showOutlines ? (hasUnknown ? 2 : 1) : 0)
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            reader.hudVisible = false
                            reader.selectedBubbleIndex = index
                        }
                    }
                }
            }
        }

        // Minimal corner page counter when HUD & LookupSheet are hidden
        Rectangle {
            visible: !reader.hudVisible && !reader.lookupOpen && reader.slices.length > 0
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: px(16)
            width: pageBadgeText.implicitWidth + px(24)
            height: px(42)
            radius: px(6)
            color: "#eeffffff"
            border.color: "#cccccc"
            border.width: 1

            Text {
                id: pageBadgeText
                anchors.centerIn: parent
                text: (reader.currentSliceIndex + 1) + " / " + reader.slices.length +
                    (reader.currentBubbles.length > 0 ? ("  ·  " + reader.currentBubbles.length + " bubbles") : "")
                font.family: "Noto Sans"
                font.pixelSize: px(18)
                color: "#333333"
            }

            MouseArea {
                anchors.fill: parent
                onClicked: reader.hudVisible = true
            }
        }
    }

    // Interactive word lookup bottom sheet
    LookupSheet {
        id: lookupSheet
        visible: reader.lookupOpen
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: Math.round(parent.height * 0.44)
        appRoot: reader.appRoot
        bubble: reader.selectedBubble
        bubbleIndex: Math.max(0, reader.selectedBubbleIndex)
        bubbleCount: reader.currentBubbles.length
        chapterId: (reader.bundle && reader.bundle.chapter) ? reader.bundle.chapter.id : -1
        chapterLanguage: (reader.bundle && reader.bundle.chapter) ? reader.bundle.chapter.language : ""
        entriesMap: (reader.bundle && reader.bundle.entries) ? reader.bundle.entries : ({})
        vocabRevision: reader.appRoot ? reader.appRoot.vocabRevision : 0

        onCloseRequested: reader.selectedBubbleIndex = -1
        onPrevBubbleRequested: {
            if (reader.currentBubbles.length > 0) {
                reader.selectedBubbleIndex = (reader.selectedBubbleIndex - 1 + reader.currentBubbles.length) % reader.currentBubbles.length
            }
        }
        onNextBubbleRequested: {
            if (reader.currentBubbles.length > 0) {
                reader.selectedBubbleIndex = (reader.selectedBubbleIndex + 1) % reader.currentBubbles.length
            }
        }
    }

    // Top HUD bar (toggled via center tap)
    Rectangle {
        visible: reader.hudVisible
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: px(96)
        color: "#ffffff"
        z: 30

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 2
            color: "#111111"
        }

        MouseArea { anchors.fill: parent }

        Row {
            anchors.left: parent.left
            anchors.leftMargin: px(24)
            anchors.verticalCenter: parent.verticalCenter
            spacing: px(16)

            Rectangle {
                width: px(130)
                height: px(60)
                radius: px(8)
                color: "#ffffff"
                border.color: "#111111"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "< Library"
                    font.family: "Noto Sans"
                    font.pixelSize: px(24)
                    color: "#111111"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        reader.sendProgressNow()
                        reader.selectedBubbleIndex = -1
                        reader.hudVisible = false
                        if (reader.appRoot) reader.appRoot.activeScreen = "library"
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(px(200), reader.width - px(620))
                text: {
                    if (!reader.bundle || !reader.bundle.chapter) return "Comic"
                    var c = reader.bundle.chapter
                    var ep = c.episodeNo ? ("Ch. " + c.episodeNo + "  ") : ""
                    return ep + (c.title || c.titleEn || ("Chapter " + c.id))
                }
                font.family: "Noto Sans"
                font.pixelSize: px(28)
                font.bold: true
                color: "#111111"
                elide: Text.ElideRight
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: px(24)
            anchors.verticalCenter: parent.verticalCenter
            spacing: px(12)

            Rectangle {
                width: px(160)
                height: px(60)
                radius: px(8)
                color: reader.showOutlines ? "#111111" : "#ffffff"
                border.color: "#111111"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: reader.showOutlines ? "Boxes: On" : "Boxes: Off"
                    font.family: "Noto Sans"
                    font.pixelSize: px(22)
                    color: reader.showOutlines ? "#ffffff" : "#111111"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        if (reader.appRoot) {
                            reader.appRoot.send(reader.appRoot.msgSaveConfig, {
                                showBubbleOutlines: !reader.showOutlines
                            })
                        }
                    }
                }
            }

            Rectangle {
                width: px(126)
                height: px(60)
                radius: px(8)
                color: "#ffffff"
                border.color: "#111111"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: reader.isRtl ? "RTL" : "LTR"
                    font.family: "Noto Sans"
                    font.pixelSize: px(22)
                    font.bold: true
                    color: "#111111"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        if (reader.appRoot) {
                            reader.appRoot.send(reader.appRoot.msgSaveConfig, {
                                readingDirection: reader.isRtl ? "ltr" : "rtl"
                            })
                        }
                    }
                }
            }

            Rectangle {
                visible: reader.currentBubbles.length > 0
                width: px(140)
                height: px(60)
                radius: px(8)
                color: "#ffffff"
                border.color: "#111111"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "Lookup"
                    font.family: "Noto Sans"
                    font.pixelSize: px(22)
                    color: "#111111"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        reader.hudVisible = false
                        reader.selectedBubbleIndex = 0
                    }
                }
            }
        }
    }

    // Bottom HUD page navigation bar
    Rectangle {
        visible: reader.hudVisible && !reader.lookupOpen
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: px(108)
        color: "#ffffff"
        z: 30

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 2
            color: "#111111"
        }

        MouseArea { anchors.fill: parent }

        Row {
            anchors.centerIn: parent
            spacing: px(16)

            Rectangle {
                width: px(104); height: px(64); radius: px(8)
                color: "#ffffff"; border.color: "#111111"; border.width: 2
                Text { anchors.centerIn: parent; text: "-5"; font.family: "Noto Sans"; font.pixelSize: px(24); color: "#111111" }
                MouseArea { anchors.fill: parent; onClicked: reader.goToSlice(reader.currentSliceIndex - 5) }
            }

            Rectangle {
                width: px(136); height: px(64); radius: px(8)
                color: "#ffffff"; border.color: "#111111"; border.width: 2
                Text { anchors.centerIn: parent; text: "< Prev"; font.family: "Noto Sans"; font.pixelSize: px(24); color: "#111111" }
                MouseArea { anchors.fill: parent; onClicked: reader.prevPage() }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: px(220)
                horizontalAlignment: Text.AlignHCenter
                text: "Page " + (reader.currentSliceIndex + 1) + " / " + Math.max(1, reader.slices.length)
                font.family: "Noto Sans"
                font.pixelSize: px(26)
                font.bold: true
                color: "#111111"
            }

            Rectangle {
                width: px(136); height: px(64); radius: px(8)
                color: "#ffffff"; border.color: "#111111"; border.width: 2
                Text { anchors.centerIn: parent; text: "Next >"; font.family: "Noto Sans"; font.pixelSize: px(24); color: "#111111" }
                MouseArea { anchors.fill: parent; onClicked: reader.nextPage() }
            }

            Rectangle {
                width: px(104); height: px(64); radius: px(8)
                color: "#ffffff"; border.color: "#111111"; border.width: 2
                Text { anchors.centerIn: parent; text: "+5"; font.family: "Noto Sans"; font.pixelSize: px(24); color: "#111111" }
                MouseArea { anchors.fill: parent; onClicked: reader.goToSlice(reader.currentSliceIndex + 5) }
            }
        }
    }
}
