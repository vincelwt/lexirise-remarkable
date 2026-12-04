import QtQuick 2.5

Rectangle {
    id: libView
    property var appRoot
    color: "#FFFFFF"

    // Sub-tabs: "library" | "catalog" | "downloaded"
    property string currentTab: "library"
    property bool showingChapters: false
    property string selectedLanguage: ""

    function px(v) { return appRoot ? appRoot.px(v) : v }

    readonly property int gridColumns: width > height ? 4 : 3

    function isChapterCached(chapterId) {
        if (!appRoot || !appRoot.cachedChapterIds) return false
        for (var i = 0; i < appRoot.cachedChapterIds.length; i++) {
            if (appRoot.cachedChapterIds[i] === chapterId) return true
        }
        return false
    }

    function seriesThumbUrl(item) {
        var _rev = appRoot ? appRoot.thumbnailRevision : 0
        if (!item) return ""
        if (appRoot && appRoot.thumbnailsBySeries && appRoot.thumbnailsBySeries[String(item.id)]) {
            return appRoot.thumbnailsBySeries[String(item.id)]
        }
        return item.thumbnailFileUrl || ""
    }

    function runSearch() {
        if (!appRoot) return
        if (currentTab === "downloaded") {
            appRoot.send(appRoot.msgGetState, {})
            return
        }
        showingChapters = false
        appRoot.requestLibrary(currentTab, searchInput.text, selectedLanguage)
    }

    // Controls strip (hidden when inspecting a series' chapter list)
    Column {
        id: controlsCol
        visible: !libView.showingChapters
        anchors.top: parent.top
        anchors.topMargin: px(16)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: px(40)
        anchors.rightMargin: px(40)
        spacing: px(16)

        // Sub-tabs + search on one clean row in landscape, stacked in portrait
        Row {
            width: parent.width
            spacing: px(12)

            Repeater {
                model: [
                    { id: "library", label: "My Library" },
                    { id: "catalog", label: "Catalog" },
                    { id: "downloaded", label: "Downloaded" }
                ]

                delegate: Rectangle {
                    property bool active: libView.currentTab === modelData.id
                    width: px(198)
                    height: px(56)
                    radius: px(10)
                    color: active ? "#16181D" : "#F5F7FA"
                    border.color: active ? "#16181D" : "#CBD4E1"
                    border.width: 2

                    Text {
                        anchors.centerIn: parent
                        text: modelData.id === "downloaded" && appRoot
                            ? (modelData.label + " (" + (appRoot.cachedChapters ? appRoot.cachedChapters.length : 0) + ")")
                            : modelData.label
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        font.bold: active
                        color: active ? "#FFFFFF" : "#16181D"
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            libView.currentTab = modelData.id
                            libView.runSearch()
                        }
                    }
                }
            }

            // Refresh button on right
            Item { width: Math.max(0, parent.width - px(740)); height: 1 }

            Rectangle {
                width: px(114)
                height: px(56)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "Refresh"
                    font.family: "Noto Sans"
                    font.pixelSize: px(20)
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: libView.runSearch()
                }
            }
        }

        // Search row
        Row {
            visible: libView.currentTab !== "downloaded"
            width: parent.width
            spacing: px(12)

            Rectangle {
                width: parent.width - px(142)
                height: px(60)
                radius: px(10)
                color: "#F8FAFC"
                border.color: "#CBD4E1"
                border.width: 2

                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: px(18)
                    anchors.rightMargin: px(18)
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: "Noto Sans"
                    font.pixelSize: px(23)
                    color: "#16181D"
                    clip: true
                    onAccepted: libView.runSearch()
                    onActiveFocusChanged: {
                        if (activeFocus) Qt.inputMethod.show()
                    }
                }

                Text {
                    visible: searchInput.text.length === 0 && !searchInput.activeFocus
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: px(18)
                    text: "Search comics..."
                    font.family: "Noto Sans"
                    font.pixelSize: px(22)
                    color: "#7C8798"
                }
            }

            Rectangle {
                width: px(130)
                height: px(60)
                radius: px(10)
                color: "#1D7BE0"
                Text {
                    anchors.centerIn: parent
                    text: "Search"
                    font.family: "Noto Sans"
                    font.pixelSize: px(22)
                    font.bold: true
                    color: "#FFFFFF"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: libView.runSearch()
                }
            }
        }

        // Notice banner if offline
        Rectangle {
            visible: !!(appRoot && appRoot.libraryNotice && appRoot.libraryNotice.length > 0 && libView.currentTab !== "downloaded")
            width: parent.width
            height: noticeText.implicitHeight + px(24)
            radius: px(10)
            color: "#FFF7E6"
            border.color: "#D48806"
            border.width: 2

            Text {
                id: noticeText
                anchors.fill: parent
                anchors.margins: px(12)
                text: appRoot ? appRoot.libraryNotice : ""
                font.family: "Noto Sans"
                font.pixelSize: px(20)
                color: "#16181D"
                wrapMode: Text.WordWrap
            }
        }
    }

    // === SERIES COVER GRID (My Library & Catalog) ===
    GridView {
        id: seriesGrid
        visible: !libView.showingChapters && libView.currentTab !== "downloaded"
        anchors.top: controlsCol.bottom
        anchors.topMargin: px(22)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: px(32)
        anchors.rightMargin: px(32)
        anchors.bottomMargin: px(24)
        clip: true

        cellWidth: Math.floor(width / libView.gridColumns)
        cellHeight: Math.round(cellWidth * 1.48)
        model: appRoot ? appRoot.libraryItems : []

        delegate: Item {
            id: seriesTile
            width: seriesGrid.cellWidth
            height: seriesGrid.cellHeight

            property string thumbUrl: libView.seriesThumbUrl(modelData)

            Column {
                anchors.fill: parent
                anchors.margins: px(12)
                spacing: px(10)

                // 3:4 Cover Thumbnail frame
                Rectangle {
                    id: coverBox
                    width: parent.width
                    height: Math.round(parent.width * 1.24)
                    radius: px(12)
                    color: "#EEF3F9"
                    border.color: "#CBD4E1"
                    border.width: 2
                    clip: true

                    // Clean typographic fallback while cover loads
                    Column {
                        visible: coverImg.status !== Image.Ready
                        anchors.centerIn: parent
                        width: parent.width - px(28)
                        spacing: px(8)

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: (modelData.title && modelData.title.length > 0) ? modelData.title.charAt(0) : "L"
                            font.family: "EB Garamond"
                            font.pixelSize: px(68)
                            font.bold: true
                            color: "#1D7BE0"
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            maximumLineCount: 2
                            wrapMode: Text.WordWrap
                            elide: Text.ElideRight
                            text: modelData.title || ""
                            font.family: "Noto Sans SC"
                            font.pixelSize: px(20)
                            color: "#555E6D"
                        }
                    }

                    Image {
                        id: coverImg
                        anchors.fill: parent
                        source: seriesTile.thumbUrl
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        smooth: true
                    }

                    // Language pill top-left
                    Rectangle {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.margins: px(10)
                        width: langTag.implicitWidth + px(18)
                        height: px(32)
                        radius: px(8)
                        color: "#EE16181D"
                        Text {
                            id: langTag
                            anchors.centerIn: parent
                            text: String(modelData.language || "").toUpperCase()
                            font.family: "Noto Sans"
                            font.pixelSize: px(16)
                            font.bold: true
                            color: "#FFFFFF"
                        }
                    }

                    // Resume pill bottom-left if user has progress
                    Rectangle {
                        visible: !!(modelData.lastChapterId)
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: px(10)
                        height: px(38)
                        radius: px(8)
                        color: "#EE1D7BE0"
                        Text {
                            anchors.centerIn: parent
                            width: parent.width - px(16)
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: modelData.lastEpisodeNo
                                ? ("Continue Ch. " + modelData.lastEpisodeNo)
                                : "Continue Reading"
                            font.family: "Noto Sans"
                            font.pixelSize: px(17)
                            font.bold: true
                            color: "#FFFFFF"
                        }
                    }
                }

                // Series title + chapter count
                Text {
                    width: parent.width
                    maximumLineCount: 2
                    wrapMode: Text.WordWrap
                    elide: Text.ElideRight
                    text: modelData.title || modelData.titleEn || ("Series " + modelData.id)
                    font.family: "Noto Sans SC"
                    font.pixelSize: px(21)
                    font.bold: true
                    color: "#16181D"
                }

                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: modelData.chapterCount + (modelData.chapterCount === 1 ? " chapter" : " chapters")
                    font.family: "Noto Sans"
                    font.pixelSize: px(18)
                    color: "#555E6D"
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: {
                    libView.showingChapters = true
                    if (appRoot) appRoot.requestChapters(modelData, "asc")
                }
            }
        }
    }

    // Loading / empty state for Library & Catalog
    Text {
        visible: !libView.showingChapters && libView.currentTab !== "downloaded" &&
            ((appRoot && appRoot.libraryLoading) || !appRoot || !appRoot.libraryItems || appRoot.libraryItems.length === 0)
        anchors.centerIn: seriesGrid
        text: (appRoot && appRoot.libraryLoading)
            ? "Loading your comics..."
            : (libView.currentTab === "library"
                ? "No comics in your library yet. Switch to Catalog to browse."
                : "No comics found.")
        font.family: "Noto Sans"
        font.pixelSize: px(26)
        color: "#555E6D"
    }

    // === DOWNLOADED CHAPTERS LIST ===
    ListView {
        id: downloadedList
        visible: !libView.showingChapters && libView.currentTab === "downloaded"
        anchors.top: controlsCol.bottom
        anchors.topMargin: px(22)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: px(40)
        anchors.rightMargin: px(40)
        anchors.bottomMargin: px(28)
        spacing: px(14)
        clip: true
        model: appRoot ? appRoot.cachedChapters : []

        delegate: Rectangle {
            width: downloadedList.width
            height: px(96)
            radius: px(12)
            color: "#F8FAFC"
            border.color: "#CBD4E1"
            border.width: 2

            Row {
                anchors.left: parent.left
                anchors.leftMargin: px(22)
                anchors.right: actionsRow.left
                anchors.rightMargin: px(16)
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(14)

                Column {
                    width: parent.width
                    spacing: px(6)
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: modelData.title
                        font.family: "Noto Sans SC"
                        font.pixelSize: px(25)
                        font.bold: true
                        color: "#16181D"
                    }
                    Text {
                        text: String(modelData.language || "").toUpperCase() +
                            "  ·  Page " + ((modelData.resumeSliceIndex || 0) + 1) + " of " + Math.max(1, modelData.sliceCount || 1)
                        font.family: "Noto Sans"
                        font.pixelSize: px(19)
                        color: "#555E6D"
                    }
                }
            }

            Row {
                id: actionsRow
                anchors.right: parent.right
                anchors.rightMargin: px(18)
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(12)

                Rectangle {
                    width: px(124)
                    height: px(56)
                    radius: px(10)
                    color: "#1D7BE0"
                    Text {
                        anchors.centerIn: parent
                        text: "Read"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (appRoot) appRoot.openChapter(modelData.chapterId, false)
                    }
                }

                Rectangle {
                    width: px(112)
                    height: px(56)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#D94126"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Remove"
                        font.family: "Noto Sans"
                        font.pixelSize: px(19)
                        color: "#D94126"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (appRoot) appRoot.send(appRoot.msgDeleteChapterCache, { chapterId: modelData.chapterId })
                    }
                }
            }
        }
    }

    Text {
        visible: !libView.showingChapters && libView.currentTab === "downloaded" &&
            (!appRoot || !appRoot.cachedChapters || appRoot.cachedChapters.length === 0)
        anchors.centerIn: downloadedList
        text: "No cached chapters yet. Open any comic to start reading instantly."
        font.family: "Noto Sans"
        font.pixelSize: px(24)
        color: "#555E6D"
    }

    // === SERIES CHAPTERS VIEW ===
    Item {
        id: chaptersView
        visible: libView.showingChapters
        anchors.fill: parent
        anchors.topMargin: px(16)
        anchors.leftMargin: px(40)
        anchors.rightMargin: px(40)
        anchors.bottomMargin: px(24)

        Row {
            id: chapHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: px(76)
            spacing: px(18)

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: px(134)
                height: px(58)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#16181D"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "< Comics"
                    font.family: "Noto Sans"
                    font.pixelSize: px(21)
                    font.bold: true
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: libView.showingChapters = false
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - px(320)
                spacing: px(2)
                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: (appRoot && appRoot.selectedSeries) ? (appRoot.selectedSeries.title || "") : ""
                    font.family: "Noto Sans SC"
                    font.pixelSize: px(28)
                    font.bold: true
                    color: "#16181D"
                }
                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    visible: !!(appRoot && appRoot.selectedSeries && appRoot.selectedSeries.titleEn && appRoot.selectedSeries.titleEn !== appRoot.selectedSeries.title)
                    text: (appRoot && appRoot.selectedSeries && appRoot.selectedSeries.titleEn) ? appRoot.selectedSeries.titleEn : ""
                    font.family: "Noto Sans"
                    font.pixelSize: px(20)
                    color: "#555E6D"
                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: px(150)
                height: px(56)
                radius: px(10)
                color: "#F5F7FA"
                border.color: "#CBD4E1"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: (appRoot && appRoot.chapterOrder === "desc") ? "Newest First" : "Oldest First"
                    font.family: "Noto Sans"
                    font.pixelSize: px(19)
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        if (!appRoot || !appRoot.selectedSeries) return
                        var nextOrder = appRoot.chapterOrder === "desc" ? "asc" : "desc"
                        appRoot.requestChapters(appRoot.selectedSeries, nextOrder)
                    }
                }
            }
        }

        ListView {
            id: chaptersList
            anchors.top: chapHeader.bottom
            anchors.topMargin: px(18)
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            spacing: px(12)
            clip: true
            model: appRoot ? appRoot.seriesChapters : []

            delegate: Rectangle {
                property bool cached: libView.isChapterCached(modelData.id)
                width: chaptersList.width
                height: px(90)
                radius: px(12)
                color: "#FFFFFF"
                border.color: cached ? "#1F7A4C" : "#CBD4E1"
                border.width: 2

                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: px(22)
                    anchors.right: openChapBtn.left
                    anchors.rightMargin: px(16)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: px(12)

                    Column {
                        width: parent.width
                        spacing: px(4)

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            text: {
                                var prefix = (modelData.episodeNo !== null && modelData.episodeNo !== undefined)
                                    ? ("Ch. " + modelData.episodeNo + "  ·  ")
                                    : ""
                                return prefix + (modelData.title || modelData.titleEn || ("Chapter " + modelData.id))
                            }
                            font.family: "Noto Sans SC"
                            font.pixelSize: px(24)
                            font.bold: true
                            color: "#16181D"
                        }

                        Text {
                            text: {
                                var parts = []
                                if (modelData.pageCount) parts.push(modelData.pageCount + " pages")
                                if (modelData.completedAt) parts.push("Completed")
                                else if (modelData.progress !== null && modelData.progress !== undefined) parts.push("Page " + (modelData.progress + 1))
                                if (cached) parts.push("Cached")
                                return parts.join("  ·  ")
                            }
                            font.family: "Noto Sans"
                            font.pixelSize: px(19)
                            color: cached ? "#1F7A4C" : "#555E6D"
                        }
                    }
                }

                Rectangle {
                    id: openChapBtn
                    anchors.right: parent.right
                    anchors.rightMargin: px(18)
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(136)
                    height: px(56)
                    radius: px(10)
                    color: "#1D7BE0"
                    Text {
                        anchors.centerIn: parent
                        text: "Read"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: if (appRoot) appRoot.openChapter(modelData.id, false)
                }
            }
        }

        Text {
            visible: (appRoot && appRoot.chaptersLoading) || !appRoot || !appRoot.seriesChapters || appRoot.seriesChapters.length === 0
            anchors.centerIn: chaptersList
            text: (appRoot && appRoot.chaptersLoading) ? "Loading chapters..." : "No chapters available."
            font.family: "Noto Sans"
            font.pixelSize: px(25)
            color: "#555E6D"
        }
    }
}
