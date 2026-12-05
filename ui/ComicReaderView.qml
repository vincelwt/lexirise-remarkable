import QtQuick 2.15

Rectangle {
    id: reader
    property var appRoot
    color: "#FFFFFF"

    // Streaming page + slice indices
    property int currentPageIndex: 0
    property int currentSliceOffset: 0

    // Selected bubble coordinates (independent of scroll/page cursor so webtoon bubbles always resolve)
    property int selectedPageIndex: -1
    property int selectedSliceOffset: 0
    property int selectedBubbleIndex: -1
    // Dock LookupSheet on top half when tapped bubble is in bottom half -> ZERO comic scroll/redraw!
    property bool lookupDockTop: false

    // Webtoon continuous vertical scroll mode (auto-enabled for webtoons, toggleable in HUD)
    property bool scrollMode: false
    property int webtoonStartPage: 0
    property int appendedUpToPage: -1
    property int lastRequestedWebtoonPage: -1

    property bool hudVisible: false
    property real pressStartX: 0
    property real pressStartY: 0
    property double pageOpenedAtMs: 0

    // Manual 90 / 270 degree rotation for reading standard vertical manga sideways
    property int manualRotation: 0
    // "fitPage" | "fitWidth" (for paged manga mode)
    property string zoomMode: "fitPage"

    function px(v) { return appRoot ? appRoot.px(v) : v }

    property var chapter: appRoot ? appRoot.activeChapter : null
    property int totalPages: appRoot ? appRoot.activeTotalPages : 0
    property int cachedPageCount: appRoot ? appRoot.activeCachedPageCount : 0
    property bool isWebtoon: appRoot ? appRoot.activeIsWebtoon : false
    property bool isRtl: !appRoot || !appRoot.config || appRoot.config.readingDirection !== "ltr"
    property bool showOutlines: !appRoot || !appRoot.config || appRoot.config.showBubbleOutlines

    function pageDataAt(pageIdx) {
        var _rev = appRoot ? appRoot.pageRevision : 0
        if (!appRoot || !appRoot.loadedPages || pageIdx < 0) return null
        return appRoot.loadedPages[String(pageIdx)] || null
    }

    function sliceAt(pageIdx, sliceOff) {
        var pd = pageDataAt(pageIdx)
        if (!pd || !pd.slices || sliceOff < 0 || sliceOff >= pd.slices.length) return null
        return pd.slices[sliceOff]
    }

    function bubblesAt(pageIdx, sliceOff) {
        var sl = sliceAt(pageIdx, sliceOff)
        return (sl && sl.bubbles) ? sl.bubbles : []
    }

    function currentPageData() {
        return pageDataAt(currentPageIndex)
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

    function selectedBubblesList() {
        if (selectedPageIndex < 0) return []
        return bubblesAt(selectedPageIndex, selectedSliceOffset)
    }

    function currentSelectedBubble() {
        var list = selectedBubblesList()
        if (selectedBubbleIndex < 0 || selectedBubbleIndex >= list.length) return null
        return list[selectedBubbleIndex]
    }

    function selectedEntries() {
        var pd = pageDataAt(selectedPageIndex >= 0 ? selectedPageIndex : currentPageIndex)
        return (pd && pd.entries) ? pd.entries : ({})
    }

    readonly property bool lookupOpen: currentSelectedBubble() !== null
    readonly property bool rotatedSideways: manualRotation === 90 || manualRotation === 270

    function closeLookup() {
        selectedBubbleIndex = -1
        selectedPageIndex = -1
    }

    function selectBubble(pageIdx, sliceOff, bubbleIdx, bubbleCenterYInStage) {
        hudVisible = false
        selectedPageIndex = pageIdx
        selectedSliceOffset = sliceOff
        selectedBubbleIndex = bubbleIdx
        lookupDockTop = bubbleCenterYInStage > (readerStage.height * 0.5)
    }

    function openChapterAt(startPageIndex) {
        closeLookup()
        hudVisible = false
        currentPageIndex = Math.max(0, startPageIndex || 0)
        currentSliceOffset = 0
        pageOpenedAtMs = Date.now()
        scrollMode = isWebtoon
        manualRotation = 0
        zoomMode = "fitPage"
        pageFlick.contentY = 0
        resetWebtoonStream(currentPageIndex)
    }

    // Flat scalar ListModel for zero-jump continuous webtoon scrolling
    ListModel {
        id: webtoonModel
    }

    function resetWebtoonStream(startPage) {
        webtoonModel.clear()
        webtoonStartPage = Math.max(0, startPage || 0)
        appendedUpToPage = webtoonStartPage - 1
        lastRequestedWebtoonPage = -1
        webtoonList.contentY = 0
        syncWebtoonModel()
    }

    function syncWebtoonModel() {
        if (!scrollMode || !appRoot || !appRoot.loadedPages || totalPages <= 0) return
        while (appendedUpToPage + 1 < totalPages) {
            var nextIdx = appendedUpToPage + 1
            var pd = appRoot.loadedPages[String(nextIdx)]
            if (!pd || !pd.slices) break
            for (var s = 0; s < pd.slices.length; s++) {
                var sl = pd.slices[s]
                webtoonModel.append({
                    pageIndex: nextIdx,
                    sliceOffset: s,
                    imageFileUrl: sl.imageFileUrl || "",
                    imgW: sl.width || 1000,
                    imgH: sl.height || 1400
                })
            }
            appendedUpToPage = nextIdx
        }
        maybeRequestNextWebtoonPage()
    }

    function maybeRequestNextWebtoonPage() {
        if (!scrollMode || !appRoot || !chapter) return
        var nextPage = appendedUpToPage + 1
        if (nextPage >= totalPages) return
        // Request next page when near bottom OR if only 1 page is loaded so scrolling is seamless
        var remaining = webtoonList.contentHeight - (webtoonList.contentY + webtoonList.height)
        if ((remaining < webtoonList.height * 1.6 || webtoonModel.count <= 2) && lastRequestedWebtoonPage < nextPage) {
            lastRequestedWebtoonPage = nextPage
            appRoot.requestPage(chapter.id, nextPage)
        }
    }

    function loadPreviousWebtoonPage() {
        if (!appRoot || !chapter || webtoonStartPage <= 0) return
        var prev = webtoonStartPage - 1
        currentPageIndex = prev
        resetWebtoonStream(prev)
        appRoot.requestPage(chapter.id, prev)
    }

    function scrollWebtoonBy(deltaY) {
        var maxY = Math.max(0, webtoonList.contentHeight - webtoonList.height)
        var target = Math.max(0, Math.min(maxY, webtoonList.contentY + deltaY))
        webtoonList.contentY = target
        maybeRequestNextWebtoonPage()
    }

    function toggleScrollMode() {
        closeLookup()
        scrollMode = !scrollMode
        if (scrollMode) {
            manualRotation = 0
            zoomMode = "fitPage"
            resetWebtoonStream(currentPageIndex)
            if (appRoot && chapter && !pageDataAt(currentPageIndex)) {
                appRoot.requestPage(chapter.id, currentPageIndex)
            }
        } else {
            currentSliceOffset = 0
            pageFlick.contentY = 0
        }
    }

    function cycleRotation() {
        closeLookup()
        if (manualRotation === 0) {
            manualRotation = 90
            if (!scrollMode) zoomMode = "fitWidth"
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

    // React whenever newly streamed pages arrive without disturbing existing scroll position!
    Connections {
        target: reader.appRoot || null
        function onPageRevisionChanged() {
            if (reader.scrollMode) {
                reader.syncWebtoonModel()
            }
        }
    }

    function goToPage(nextPageIdx, sliceOffset) {
        if (totalPages <= 0) return
        var clamped = Math.max(0, Math.min(totalPages - 1, nextPageIdx))
        closeLookup()
        currentPageIndex = clamped
        currentSliceOffset = sliceOffset || 0
        pageFlick.contentY = 0
        progressDebounce.restart()
        if (scrollMode) {
            resetWebtoonStream(clamped)
        }
        if (appRoot && chapter) {
            appRoot.requestPage(chapter.id, clamped)
        }
    }

    function nextPage() {
        if (scrollMode) {
            scrollWebtoonBy(Math.round(readerStage.height * 0.72))
            return
        }
        var sl = currentSlices()
        if (sl.length > 1 && currentSliceOffset + 1 < sl.length) {
            closeLookup()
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
        if (scrollMode) {
            scrollWebtoonBy(-Math.round(readerStage.height * 0.72))
            return
        }
        if (currentSliceOffset > 0) {
            closeLookup()
            currentSliceOffset = currentSliceOffset - 1
            pageFlick.contentY = 0
            return
        }
        if (currentPageIndex > 0) {
            var prevIdx = currentPageIndex - 1
            var prevData = pageDataAt(prevIdx)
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

    // Rotatable stage (touch, bubbles, and floating word modal stay 100% aligned)
    Item {
        id: readerStage
        anchors.centerIn: parent
        width: reader.rotatedSideways ? parent.height : parent.width
        height: reader.rotatedSideways ? parent.width : parent.height
        rotation: reader.manualRotation

        // FULL-SCREEN PERMANENT VIEWPORT: NEVER resizes or scrolls when opening LookupSheet -> minimal e-ink redraws!
        Item {
            id: viewport
            anchors.fill: parent

            // =================================================================
            // MODE A: CONTINUOUS VERTICAL SCROLL (Webtoons & vertical strips)
            // =================================================================
            ListView {
                id: webtoonList
                visible: reader.scrollMode
                anchors.fill: parent
                clip: true
                spacing: 0
                boundsBehavior: Flickable.StopAtBounds
                cacheBuffer: Math.max(800, height * 2)
                displayMarginBeginning: 240
                displayMarginEnd: 480
                model: webtoonModel

                onContentYChanged: {
                    if (!reader.scrollMode || webtoonModel.count === 0) return
                    var midIdx = indexAt(width / 2, contentY + height * 0.4)
                    if (midIdx >= 0 && midIdx < webtoonModel.count) {
                        var item = webtoonModel.get(midIdx)
                        if (item && item.pageIndex !== reader.currentPageIndex) {
                            reader.currentPageIndex = item.pageIndex
                            progressDebounce.restart()
                        }
                    }
                    reader.maybeRequestNextWebtoonPage()
                }

                // Header button when resuming mid-chapter so reader can jump back to earlier pages
                header: Item {
                    width: webtoonList.width
                    height: reader.webtoonStartPage > 0 ? px(96) : 0
                    visible: reader.webtoonStartPage > 0

                    Rectangle {
                        anchors.centerIn: parent
                        width: px(340)
                        height: px(58)
                        radius: px(10)
                        color: "#F5F7FA"
                        border.color: "#1D7BE0"
                        border.width: 2
                        Text {
                            anchors.centerIn: parent
                            text: "Load Previous Page (" + reader.webtoonStartPage + ")"
                            font.family: "Noto Sans"
                            font.pixelSize: px(21)
                            font.bold: true
                            color: "#1D7BE0"
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: reader.loadPreviousWebtoonPage()
                        }
                    }
                }

                footer: Item {
                    width: webtoonList.width
                    height: px(110)

                    Text {
                        anchors.centerIn: parent
                        text: (reader.appendedUpToPage + 1 < reader.totalPages)
                            ? ("Loading page " + (reader.appendedUpToPage + 2) + " of " + reader.totalPages + "...")
                            : (reader.totalPages > 0 ? "End of chapter" : "")
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        color: "#555E6D"
                    }
                }

                delegate: Item {
                    id: sliceItem
                    width: webtoonList.width
                    property real safeAspect: (model.imgW > 0 && model.imgH > 0) ? (model.imgH / model.imgW) : 1.4
                    height: Math.max(px(120), Math.round(width * safeAspect))

                    property int slicePageIdx: model.pageIndex
                    property int sliceOff: model.sliceOffset

                    // Tap background of strip to close lookup OR toggle top/bottom HUD
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (reader.lookupOpen) {
                                reader.closeLookup()
                            } else {
                                reader.hudVisible = !reader.hudVisible
                            }
                        }
                    }

                    Image {
                        id: stripImg
                        anchors.fill: parent
                        source: model.imageFileUrl
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        cache: true
                        smooth: true
                    }

                    // Speech bubble hit boxes aligned 1:1 over stripImg
                    Repeater {
                        model: reader.bubblesAt(sliceItem.slicePageIdx, sliceItem.sliceOff)

                        delegate: Item {
                            id: wtBubble
                            property bool isSelected: reader.lookupOpen &&
                                reader.selectedPageIndex === sliceItem.slicePageIdx &&
                                reader.selectedSliceOffset === sliceItem.sliceOff &&
                                index === reader.selectedBubbleIndex
                            property bool hasUnknown: reader.bubbleHasUnknownWords(modelData)

                            readonly property real pad: px(8)
                            x: Math.max(0, Math.round(modelData.x * sliceItem.width - pad))
                            y: Math.max(0, Math.round(modelData.y * sliceItem.height - pad))
                            width: Math.min(sliceItem.width - x, Math.max(px(48), Math.round(modelData.w * sliceItem.width + pad * 2)))
                            height: Math.min(sliceItem.height - y, Math.max(px(48), Math.round(modelData.h * sliceItem.height + pad * 2)))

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
                                    var mapped = wtBubble.mapToItem(readerStage, 0, wtBubble.height / 2)
                                    reader.selectBubble(sliceItem.slicePageIdx, sliceItem.sliceOff, index, mapped.y)
                                }
                            }
                        }
                    }
                }
            }

            // Loading state for webtoon when first page is still fetching
            Text {
                visible: reader.scrollMode && webtoonModel.count === 0
                anchors.centerIn: parent
                text: "Loading page " + (reader.currentPageIndex + 1) + " of " + Math.max(1, reader.totalPages) + "..."
                font.family: "Noto Sans"
                font.pixelSize: px(28)
                font.bold: true
                color: "#1D7BE0"
            }

            // =================================================================
            // MODE B: PAGED MANGA READER (Fit Page or Fit Width + Rotate)
            // =================================================================
            Item {
                id: pagedContainer
                visible: !reader.scrollMode
                anchors.fill: parent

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

                        MouseArea {
                            anchors.fill: parent
                            onPressed: function(mouse) {
                                reader.pressStartX = mouse.x
                                reader.pressStartY = mouse.y
                            }
                            onReleased: function(mouse) {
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
                                    reader.closeLookup()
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
                            anchors.margins: px(2)
                            fillMode: Image.PreserveAspectFit
                            source: pageFlick.slice ? pageFlick.slice.imageFileUrl : ""
                            asynchronous: false
                            cache: true
                            smooth: true
                        }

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
                                model: reader.bubblesAt(reader.currentPageIndex, reader.currentSliceOffset)

                                delegate: Item {
                                    id: pgBubble
                                    property bool isSelected: reader.lookupOpen &&
                                        reader.selectedPageIndex === reader.currentPageIndex &&
                                        reader.selectedSliceOffset === reader.currentSliceOffset &&
                                        index === reader.selectedBubbleIndex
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
                                            var mapped = pgBubble.mapToItem(readerStage, 0, pgBubble.height / 2)
                                            reader.selectBubble(reader.currentPageIndex, reader.currentSliceOffset, index, mapped.y)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Minimal corner controls when HUD & LookupSheet are hidden
            Row {
                visible: !reader.hudVisible && !reader.lookupOpen && reader.totalPages > 0
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: px(16)
                spacing: px(10)
                z: 10

                // Quick 1-tap scroll up/down icon buttons for comfortable e-ink webtoon reading
                Rectangle {
                    visible: reader.scrollMode
                    width: px(48)
                    height: px(46)
                    radius: px(8)
                    color: "#EEFFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(24)
                        height: px(24)
                        name: "up"
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.scrollWebtoonBy(-Math.round(readerStage.height * 0.72))
                    }
                }

                Rectangle {
                    visible: reader.scrollMode
                    width: px(48)
                    height: px(46)
                    radius: px(8)
                    color: "#EEFFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(24)
                        height: px(24)
                        name: "down"
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.scrollWebtoonBy(Math.round(readerStage.height * 0.72))
                    }
                }

                // Quick Rotate icon button for standard manga
                Rectangle {
                    visible: !reader.scrollMode
                    width: px(48)
                    height: px(46)
                    radius: px(8)
                    color: reader.rotatedSideways ? "#EE1D7BE0" : "#EEFFFFFF"
                    border.color: reader.rotatedSideways ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(24)
                        height: px(24)
                        name: "rotate"
                        color: reader.rotatedSideways ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.cycleRotation()
                    }
                }

                Rectangle {
                    width: pageBadgeText.implicitWidth + px(24)
                    height: px(46)
                    radius: px(8)
                    color: "#EEFFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2

                    Text {
                        id: pageBadgeText
                        anchors.centerIn: parent
                        text: (reader.currentPageIndex + 1) + " / " + reader.totalPages +
                            (!reader.scrollMode && reader.currentSlices().length > 1
                                ? (" (" + (reader.currentSliceOffset + 1) + "/" + reader.currentSlices().length + ")")
                                : "")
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

        // FLOATING COMPACT OVERLAY WORD MODAL: Hugs content tightly and docks opposite the tapped bubble!
        LookupSheet {
            id: lookupSheet
            visible: reader.lookupOpen
            z: 30
            anchors.left: parent.left
            anchors.right: parent.right
            y: reader.lookupDockTop ? 0 : (parent.height - height)
            height: Math.min(Math.round(parent.height * 0.37), Math.max(px(290), preferredHeight))
            dockedTop: reader.lookupDockTop

            appRoot: reader.appRoot
            bubble: reader.currentSelectedBubble()
            bubbleIndex: Math.max(0, reader.selectedBubbleIndex)
            bubbleCount: reader.selectedBubblesList().length
            chapterId: reader.chapter ? reader.chapter.id : -1
            chapterLanguage: reader.chapter ? reader.chapter.language : ""
            entriesMap: reader.selectedEntries()
            vocabRevision: reader.appRoot ? reader.appRoot.vocabRevision : 0

            onCloseRequested: reader.closeLookup()
            onPrevBubbleRequested: {
                var cnt = reader.selectedBubblesList().length
                if (cnt === 0) return
                reader.selectedBubbleIndex = (reader.selectedBubbleIndex - 1 + cnt) % cnt
            }
            onNextBubbleRequested: {
                var cnt = reader.selectedBubblesList().length
                if (cnt === 0) return
                reader.selectedBubbleIndex = (reader.selectedBubbleIndex + 1) % cnt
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
            z: 40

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
                    width: px(56)
                    height: px(56)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(26)
                        height: px(26)
                        name: "back"
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            reader.sendProgressNow()
                            reader.hudVisible = false
                            reader.closeLookup()
                            reader.manualRotation = 0
                            reader.zoomMode = "fitPage"
                            if (appRoot) appRoot.activeScreen = "library"
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(px(160), readerStage.width - px(620))
                    elide: Text.ElideRight
                    text: reader.chapter ? (reader.chapter.title || reader.chapter.titleEn || ("Chapter " + reader.chapter.id)) : ""
                    font.family: "Noto Sans SC"
                    font.pixelSize: px(24)
                    color: "#16181D"
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: px(24)
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(10)

                // Toggle Webtoon Scroll vs Paged Manga
                Rectangle {
                    width: px(56)
                    height: px(56)
                    radius: px(10)
                    color: reader.scrollMode ? "#1D7BE0" : "#F5F7FA"
                    border.color: reader.scrollMode ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(26)
                        height: px(26)
                        name: reader.scrollMode ? "scroll" : "pages"
                        color: reader.scrollMode ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.toggleScrollMode()
                    }
                }

                Rectangle {
                    visible: !reader.scrollMode
                    width: px(56)
                    height: px(56)
                    radius: px(10)
                    color: reader.rotatedSideways ? "#1D7BE0" : "#F5F7FA"
                    border.color: reader.rotatedSideways ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(26)
                        height: px(26)
                        name: "rotate"
                        color: reader.rotatedSideways ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.cycleRotation()
                    }
                }

                Rectangle {
                    visible: !reader.scrollMode
                    width: px(56)
                    height: px(56)
                    radius: px(10)
                    color: reader.zoomMode === "fitWidth" ? "#1D7BE0" : "#F5F7FA"
                    border.color: reader.zoomMode === "fitWidth" ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(26)
                        height: px(26)
                        name: reader.zoomMode === "fitWidth" ? "fitWidth" : "fitPage"
                        color: reader.zoomMode === "fitWidth" ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reader.toggleZoomMode()
                    }
                }

                Rectangle {
                    width: px(56)
                    height: px(56)
                    radius: px(10)
                    color: reader.showOutlines ? "#E8F3FF" : "#F5F7FA"
                    border.color: reader.showOutlines ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(26)
                        height: px(26)
                        name: "boxes"
                        color: reader.showOutlines ? "#1D7BE0" : "#555E6D"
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
                    visible: !reader.scrollMode
                    width: px(68)
                    height: px(56)
                    radius: px(10)
                    color: "#F5F7FA"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: reader.isRtl ? "RTL" : "LTR"
                        font.family: "Noto Sans"
                        font.pixelSize: px(18)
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
                    width: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0) ? px(56) : px(112)
                    height: px(56)
                    radius: px(10)
                    color: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0) ? "#E8F7EF" : "#FFF7E6"
                    border.color: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0) ? "#1F7A4C" : "#D48806"
                    border.width: 2
                    Row {
                        anchors.centerIn: parent
                        spacing: px(6)
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: px(24)
                            height: px(24)
                            name: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0) ? "check" : "download"
                            color: (reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0) ? "#1F7A4C" : "#D48806"
                        }
                        Text {
                            visible: !(reader.cachedPageCount >= reader.totalPages && reader.totalPages > 0)
                            anchors.verticalCenter: parent.verticalCenter
                            text: reader.cachedPageCount + "/" + reader.totalPages
                            font.family: "Noto Sans Mono"
                            font.pixelSize: px(16)
                            color: "#D48806"
                        }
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
            z: 40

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
                        onClicked: reader.goToPage(reader.currentPageIndex - 1, 0)
                    }
                }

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
                        onClicked: function(mouse) {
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
                        onClicked: reader.goToPage(reader.currentPageIndex + 1, 0)
                    }
                }
            }
        }
    }
}
