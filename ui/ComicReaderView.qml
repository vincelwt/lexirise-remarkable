import QtQuick 2.5

Rectangle {
    id: reader
    property var appRoot
    color: "#FFFFFF"

    // Streaming page + slice indices
    property int currentPageIndex: 0
    property int currentSliceOffset: 0
    property int selectedBubbleIndex: -1
    property bool hudVisible: false
    property real pressStartX: 0
    property real pressStartY: 0
    property double pageOpenedAtMs: 0

    // Manual 90° / 270° tablet rotation for reading standard manga sideways
    property int manualRotation: 0
    // "fitPage" | "fitWidth" (fitWidth enables vertical scroll for huge crisp manga in landscape!)
    property string zoomMode: "fitPage"

    function px(v) { return appRoot ? appRoot.px(v) : v }

    property var chapter: appRoot ? appRoot.activeChapter : null
    property int totalPages: appRoot ? appRoot.activeTotalPages : 0
    property int cachedPageCount: appRoot ? appRoot.activeCachedPageCount : 0
    property bool isWebtoon: appRoot ? appRoot.activeIsWebtoon : false
    property bool isRtl: !appRoot || !appRoot.config || appRoot.config.readingDirection !== "ltr"
    property bool showOutlines: !appRoot || !appRoot.config || appRoot.config.showBubbleOutlines

    function currentPageData() {
        var _rev = appRoot ? appRoot.pageRevision : 0
        if (!appRoot || !appRoot.loadedPages) return null
        return appRoot.loadedPages[String(currentPageIndex)] || null
    }

    function currentSlices() {
        var pd = currentPageData()
        return (pd && pd.slices) ? pd.slices : []
    }

    function currentSlice() {
        var sl = currentSlices()
        if (!sl || sl.length === 0) return null
        var idx = Math.max(0, Math.min(sl.length - 1, currentSliceOffset))
        return sl[idx]
    }

    function currentEntries() {
        var pd = currentPageData()
        return (pd && pd.entries) ? pd.entries : ({})
    }

    function currentBubbles() {
        var sl = currentSlice()
        return (sl && sl.bubbles) ? sl.bubbles : []
    }

    function currentSelectedBubble() {
        var list = currentBubbles()
        if (selectedBubbleIndex < 0 || selectedBubbleIndex >= list.length) return null
        return list[selectedBubbleIndex]
    }

    readonly property bool lookupOpen: currentSelectedBubble() !== null
    readonly property bool rotatedSideways: manualRotation === 90 || manualRotation === 270
    readonly property bool effectiveLandscape: rotatedSideways || (width > height)

    function openChapterAt(startPageIndex) {
        selectedBubbleIndex = -1
        hudVisible = false
        currentPageIndex = Math.max(0, startPageIndex || 0)
        currentSliceOffset = 0
        pageOpenedAtMs = Date.now()
        pageFlick.contentY = 0
    }

    function cycleRotation() {
        if (manualRotation === 0) {
            manualRotation = 90
            if (!isWebtoon) zoomMode = "fitWidth"
        } else if (manualRotation === 90) {
            manualRotation = 270
        } else {
            manualRotation = 0
            zoomMode = "fitPage"
        }
        pageFlick.contentY = 0
    }

    function toggleZoomMode() {
        zoomMode = (zoomMode === "fitPage") ? "fitWidth" : "fitPage"
        pageFlick.contentY = 0
    }

    function sendProgressNow() {
        if (!appRoot || !chapter) return
        var now = Date.now()
        var elapsed = pageOpenedAtMs > 0 ? Math.max(0, Math.min(300, Math.round((now - pageOpenedAtMs) / 1000))) : 0
        pageOpenedAtMs = now
        var isLast = totalPages > 0 && currentPageIndex >= totalPages - 1
        appRoot.send(appRoot.msgUpdateProgress, {
            chapterId: chapter.id,
            pageIndex: currentPageIndex,
            sliceIndex: currentSliceOffset,
            totalPages: Math.max(1, totalPages),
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

    function goToPage(nextPageIdx, sliceOffset) {
        if (totalPages <= 0) return
        var clamped = Math.max(0, Math.min(totalPages - 1, nextPageIdx))
        selectedBubbleIndex = -1
        currentPageIndex = clamped
        currentSliceOffset = sliceOffset || 0
        pageFlick.contentY = 0
        progressDebounce.restart()
        if (appRoot && chapter) {
            appRoot.requestPage(chapter.id, clamped)
        }
    }

    function nextPage() {
        var sl = currentSlices()
        if (sl.length > 1 && currentSliceOffset + 1 < sl.length) {
            selectedBubbleIndex = -1
            currentSliceOffset = currentSliceOffset + 1
            pageFlick.contentY = 0
            return
        }
        if (currentPageIndex + 1 < totalPages) {
            goToPage(currentPageIndex + 1, 0)
        } else if (appRoot) {
            sendProgressNow()
            appRoot.showBanner("End of chapter", false)
        }
    }

    function prevPage() {
        if (currentSliceOffset > 0) {
            selectedBubbleIndex = -1
            currentSliceOffset = currentSliceOffset - 1
            pageFlick.contentY = 0
            return
        }
        if (currentPageIndex > 0) {
            var prevIdx = currentPageIndex - 1
            var prevData = (appRoot && appRoot.loadedPages) ? appRoot.loadedPages[String(prevIdx)] : null
            var lastSlice = (prevData && prevData.slices && prevData.slices.length > 0)
                ? (prevData.slices.length - 1)
                : 0
            goToPage(prevIdx, lastSlice)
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

    // Rotatable stage (rotates cleanly around center so touch + bubbles + lookup sheet stay aligned!)
    Item {
        id: readerStage
        anchors.centerIn: parent
        width: reader.rotatedSideways ? parent.height : parent.width
        height: reader.rotatedSideways ? parent.width : parent.height
        rotation: reader.manualRotation

        // Main comic viewport
        Item {
            id: viewport
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: reader.lookupOpen ? Math.round(parent.height * 0.56) : parent.height

            // Loading indicator when flipping to an uncached page
            Column {
                visible: !reader.currentSlice()
                anchors.centerIn: parent
                spacing: px(16)
                z: 5

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Loading page " + (reader.currentPageIndex + 1) + " of " + Math.max(1, reader.totalPages) + "..."
                    font.family: "Noto Sans"
                    font.pixelSize: px(28)
                    font.bold: true
                    color: "#1D7BE0"
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: px(180)
                    height: px(60)
                    radius: px(10)
                    color: "#F5F7FA"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Show Menu"
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.hudVisible = true
                    }
                }
            }

            // Flickable enables vertical scroll in Fit-Width landscape mode, and zero-scroll fit in Fit-Page mode
            Flickable {
                id: pageFlick
                anchors.fill: parent
                clip: true
                interactive: reader.zoomMode === "fitWidth" && contentHeight > height + 4
                boundsBehavior: Flickable.StopAtBounds

                property var slice: reader.currentSlice()
                property real aspect: (slice && slice.width > 0 && slice.height > 0)
                    ? (slice.height / slice.width)
                    : 1.4

                contentWidth: width
                contentHeight: reader.zoomMode === "fitWidth"
                    ? Math.max(height, Math.round(width * aspect))
                    : height

                Item {
                    id: pageSurface
                    width: pageFlick.width
                    height: pageFlick.contentHeight

                    // Background gesture layer for page turns, swipes, and HUD toggle
                    MouseArea {
                        anchors.fill: parent
                        onPressed: {
                            reader.pressStartX = mouse.x
                            reader.pressStartY = mouse.y
                        }
                        onReleased: {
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
                            if (relX < 0.22) {
                                if (reader.isRtl) reader.nextPage(); else reader.prevPage()
                            } else if (relX > 0.78) {
                                if (reader.isRtl) reader.prevPage(); else reader.nextPage()
                            } else {
                                reader.hudVisible = !reader.hudVisible
                            }
                        }
                    }

                    Image {
                        id: pageImage
                        anchors.fill: parent
                        anchors.margins: reader.lookupOpen ? px(8) : px(2)
                        fillMode: reader.zoomMode === "fitWidth" ? Image.PreserveAspectFit : Image.PreserveAspectFit
                        source: pageFlick.slice ? pageFlick.slice.imageFileUrl : ""
                        asynchronous: false
                        cache: true
                        smooth: true
                    }

                    // Exact rendered rectangle of pageImage for bubble coordinate mapping
                    Item {
                        id: overlayLayer
                        readonly property real imgW: pageImage.paintedWidth > 0 ? pageImage.paintedWidth : (
                            pageFlick.slice && pageFlick.slice.width > 0 && pageFlick.slice.height > 0
                                ? Math.min(pageImage.width, pageImage.height * (pageFlick.slice.width / pageFlick.slice.height))
                                : pageImage.width
                        )
                        readonly property real imgH: pageImage.paintedHeight > 0 ? pageImage.paintedHeight : (
                            pageFlick.slice && pageFlick.slice.width > 0 && pageFlick.slice.height > 0
                                ? Math.min(pageImage.height, pageImage.width * (pageFlick.slice.height / pageFlick.slice.width))
                                : pageImage.height
                        )
                        x: pageImage.x + Math.round((pageImage.width - imgW) / 2)
                        y: pageImage.y + Math.round((pageImage.height - imgH) / 2)
                        width: Math.round(imgW)
                        height: Math.round(imgH)

                        Repeater {
                            model: reader.currentBubbles()

                            delegate: Item {
                                property bool isSelected: index === reader.selectedBubbleIndex
                                property bool hasUnknown: reader.bubbleHasUnknownWords(modelData)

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
                                    radius: px(8)
                                    color: isSelected ? "#221D7BE0" : "transparent"
                                    border.color: isSelected
                                        ? "#1D7BE0"
                                        : (reader.showOutlines ? (hasUnknown ? "#D48806" : "#8FA3BF") : "transparent")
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
                }
            }

            // Minimal corner page counter + quick Rotate button when HUD & LookupSheet are hidden
            Row {
                visible: !reader.hudVisible && !reader.lookupOpen && reader.totalPages > 0
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: px(16)
                spacing: px(10)
                z: 10

                Rectangle {
                    width: px(92)
                    height: px(44)
                    radius: px(8)
                    color: "#EEFFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: reader.rotatedSideways ? "Portrait" : "Rotate"
                        font.family: "Noto Sans"
                        font.pixelSize: px(17)
                        font.bold: true
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.cycleRotation()
                    }
                }

                Rectangle {
                    width: pageBadgeText.implicitWidth + px(24)
                    height: px(44)
                    radius: px(8)
                    color: "#EEFFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2

                    Text {
                        id: pageBadgeText
                        anchors.centerIn: parent
                        text: (reader.currentPageIndex + 1) + " / " + reader.totalPages +
                            (reader.currentSlices().length > 1 ? (" (" + (reader.currentSliceOffset + 1) + "/" + reader.currentSlices().length + ")") : "")
                        font.family: "Noto Sans"
                        font.pixelSize: px(18)
                        font.bold: true
                        color: "#16181D"
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.hudVisible = true
                    }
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
            bubble: reader.currentSelectedBubble()
            bubbleIndex: Math.max(0, reader.selectedBubbleIndex)
            bubbleCount: reader.currentBubbles().length
            chapterId: reader.chapter ? reader.chapter.id : -1
            chapterLanguage: reader.chapter ? reader.chapter.language : ""
            entriesMap: reader.currentEntries()
            vocabRevision: reader.appRoot ? reader.appRoot.vocabRevision : 0

            onCloseRequested: reader.selectedBubbleIndex = -1
            onPrevBubbleRequested: {
                if (reader.currentBubbles().length === 0) return
                reader.selectedBubbleIndex = (reader.selectedBubbleIndex - 1 + reader.currentBubbles().length) % reader.currentBubbles().length
            }
            onNextBubbleRequested: {
                if (reader.currentBubbles().length === 0) return
                reader.selectedBubbleIndex = (reader.selectedBubbleIndex + 1) % reader.currentBubbles().length
            }
        }

        // Top HUD overlay
        Rectangle {
            visible: reader.hudVisible && !reader.lookupOpen
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: px(108)
            color: "#FFFFFF"
            z: 20

            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 2
                color: "#CBD4E1"
            }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: px(24)
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(14)

                Rectangle {
                    width: px(136)
                    height: px(58)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#16181D"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "< Library"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        font.bold: true
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            reader.sendProgressNow()
                            reader.hudVisible = false
                            reader.manualRotation = 0
                            reader.zoomMode = "fitPage"
                            if (appRoot) appRoot.activeScreen = "library"
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(px(160), readerStage.width - px(900))
                    elide: Text.ElideRight
                    text: reader.chapter ? (reader.chapter.title || reader.chapter.titleEn || ("Chapter " + reader.chapter.id)) : ""
                    font.family: "Noto Sans"
                    font.pixelSize: px(24)
                    font.bold: true
                    color: "#16181D"
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: px(24)
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(10)

                Rectangle {
                    width: px(116)
                    height: px(56)
                    radius: px(10)
                    color: reader.rotatedSideways ? "#1D7BE0" : "#F5F7FA"
                    border.color: reader.rotatedSideways ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: reader.manualRotation === 0 ? "Rotate" : (reader.manualRotation + "°")
                        font.family: "Noto Sans"
                        font.pixelSize: px(19)
                        font.bold: true
                        color: reader.rotatedSideways ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.cycleRotation()
                    }
                }

                Rectangle {
                    width: px(124)
                    height: px(56)
                    radius: px(10)
                    color: reader.zoomMode === "fitWidth" ? "#1D7BE0" : "#F5F7FA"
                    border.color: reader.zoomMode === "fitWidth" ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: reader.zoomMode === "fitWidth" ? "Fit Width" : "Fit Page"
                        font.family: "Noto Sans"
                        font.pixelSize: px(19)
                        font.bold: true
                        color: reader.zoomMode === "fitWidth" ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.toggleZoomMode()
                    }
                }

                Rectangle {
                    width: px(128)
                    height: px(56)
                    radius: px(10)
                    color: reader.showOutlines ? "#E8F3FF" : "#F5F7FA"
                    border.color: reader.showOutlines ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: reader.showOutlines ? "Boxes: On" : "Boxes: Off"
                        font.family: "Noto Sans"
                        font.pixelSize: px(18)
                        font.bold: true
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (!appRoot) return
                            appRoot.send(appRoot.msgSaveConfig, { showBubbleOutlines: !reader.showOutlines })
                        }
                    }
                }

                Rectangle {
                    width: px(84)
                    height: px(56)
                    radius: px(10)
                    color: "#F5F7FA"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: reader.isRtl ? "RTL" : "LTR"
                        font.family: "Noto Sans"
                        font.pixelSize: px(19)
                        font.bold: true
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (!appRoot) return
                            appRoot.send(appRoot.msgSaveConfig, { readingDirection: reader.isRtl ? "ltr" : "rtl" })
                        }
                    }
                }

                Rectangle {
                    width: px(162)
                    height: px(56)
                    radius: px(10)
                    color: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0) ? "#E8F7EF" : "#FFF7E6"
                    border.color: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0) ? "#1F7A4C" : "#D48806"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0)
                            ? "Offline Ready"
                            : ("Save (" + reader.cachedPageCount + "/" + reader.totalPages + ")")
                        font.family: "Noto Sans"
                        font.pixelSize: px(18)
                        font.bold: true
                        color: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0) ? "#1F7A4C" : "#D48806"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (appRoot && reader.chapter) {
                                appRoot.downloadFullChapter(reader.chapter.id)
                                appRoot.showBanner("Caching full chapter in background...", false)
                            }
                        }
                    }
                }
            }
        }

        // Bottom HUD page scrubber
        Rectangle {
            visible: reader.hudVisible && !reader.lookupOpen
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: px(112)
            color: "#FFFFFF"
            z: 20

            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 2
                color: "#CBD4E1"
            }

            Row {
                anchors.fill: parent
                anchors.leftMargin: px(28)
                anchors.rightMargin: px(28)
                spacing: px(16)

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(120)
                    height: px(60)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#16181D"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "< Prev"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.prevPage()
                    }
                }

                // Tappable progress bar
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - px(460)
                    height: px(60)

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: px(14)
                        radius: px(7)
                        color: "#E8F3FF"
                        border.color: "#1D7BE0"
                        border.width: 2

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            radius: px(5)
                            width: reader.totalPages > 1
                                ? Math.max(px(14), parent.width * (reader.currentPageIndex / (reader.totalPages - 1)))
                                : parent.width
                            color: "#1D7BE0"
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (reader.totalPages <= 1) return
                            var ratio = Math.max(0, Math.min(1, mouse.x / Math.max(1, width)))
                            var target = Math.round(ratio * (reader.totalPages - 1))
                            reader.goToPage(target, 0)
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(140)
                    horizontalAlignment: Text.AlignHCenter
                    text: "Page " + (reader.currentPageIndex + 1) + " / " + Math.max(1, reader.totalPages)
                    font.family: "Noto Sans Mono"
                    font.pixelSize: px(20)
                    font.bold: true
                    color: "#16181D"
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(120)
                    height: px(60)
                    radius: px(10)
                    color: "#1D7BE0"
                    Text {
                        anchors.centerIn: parent
                        text: "Next >"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.nextPage()
                    }
                }
            }
        }
    }
}
