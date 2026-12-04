import QtQuick 2.5

Rectangle {
    id: libView
    property var appRoot
    color: "#ffffff"

    // Sub-tabs: "library" | "catalog" | "downloaded"
    property string currentTab: "library"
    // When non-null, we are inspecting chapters of a selected series
    property bool showingChapters: false
    property string selectedLanguage: ""

    function px(v) { return appRoot ? appRoot.px(v) : v }

    function isChapterCached(chapterId) {
        if (!appRoot || !appRoot.cachedChapterIds) return false
        for (var i = 0; i < appRoot.cachedChapterIds.length; i++) {
            if (appRoot.cachedChapterIds[i] === chapterId) return true
        }
        return false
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

    // Top anchor spacer (navigation bar is owned by main.qml)
    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: px(8)
    }

    // Tab bar & search controls (hidden when inside a series' chapter list)
    Column {
        id: controlsCol
        visible: !libView.showingChapters
        anchors.top: header.bottom
        anchors.topMargin: px(22)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: px(40)
        anchors.rightMargin: px(40)
        spacing: px(18)

        // Tabs row
        Row {
            spacing: px(14)

            Repeater {
                model: [
                    { id: "library", label: "My Library" },
                    { id: "catalog", label: "Catalog" },
                    { id: "downloaded", label: "Downloaded" }
                ]

                delegate: Rectangle {
                    property bool active: libView.currentTab === modelData.id
                    width: px(206)
                    height: px(58)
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
                        font.pixelSize: px(22)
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
        }

        // Search + language filter row (for Library & Catalog)
        Row {
            visible: libView.currentTab !== "downloaded"
            width: parent.width
            spacing: px(12)

            Rectangle {
                width: parent.width - px(250)
                height: px(64)
                radius: px(8)
                color: "#ffffff"
                border.color: "#111111"
                border.width: 2

                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.leftMargin: px(18)
                    anchors.rightMargin: px(18)
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: "Noto Sans"
                    font.pixelSize: px(24)
                    color: "#111111"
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
                    font.pixelSize: px(24)
                    color: "#777777"
                }
            }

            Rectangle {
                width: px(140)
                height: px(64)
                radius: px(8)
                color: "#111111"
                Text {
                    anchors.centerIn: parent
                    text: "Search"
                    font.family: "Noto Sans"
                    font.pixelSize: px(23)
                    font.bold: true
                    color: "#ffffff"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        searchInput.focus = false
                        libView.runSearch()
                    }
                }
            }

            Rectangle {
                width: px(86)
                height: px(64)
                radius: px(8)
                color: "#ffffff"
                border.color: "#111111"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "↻"
                    font.family: "Noto Sans"
                    font.pixelSize: px(30)
                    color: "#111111"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: libView.runSearch()
                }
            }
        }

        // Language filter pills
        Row {
            visible: libView.currentTab !== "downloaded"
            spacing: px(10)

            Repeater {
                model: [
                    { code: "", label: "All" },
                    { code: "ja", label: "JA" },
                    { code: "zh", label: "ZH" },
                    { code: "ko", label: "KO" },
                    { code: "es", label: "ES" },
                    { code: "fr", label: "FR" },
                    { code: "de", label: "DE" }
                ]

                delegate: Rectangle {
                    property bool active: libView.selectedLanguage === modelData.code
                    width: px(82)
                    height: px(48)
                    radius: px(6)
                    color: active ? "#111111" : "#ffffff"
                    border.color: "#111111"
                    border.width: active ? 2 : 1

                    Text {
                        anchors.centerIn: parent
                        text: modelData.label
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        font.bold: active
                        color: active ? "#ffffff" : "#111111"
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            libView.selectedLanguage = modelData.code
                            libView.runSearch()
                        }
                    }
                }
            }
        }

        // Setup / offline notice strip
        Rectangle {
            visible: !!(appRoot && (!appRoot.config.hasApiKey || appRoot.libraryNotice.length > 0)) && libView.currentTab !== "downloaded"
            width: parent.width
            height: noticeRow.implicitHeight + px(28)
            radius: px(8)
            color: "#f4f4f4"
            border.color: "#111111"
            border.width: 2

            Row {
                id: noticeRow
                anchors.fill: parent
                anchors.margins: px(14)
                spacing: px(20)

                Text {
                    width: parent.width - px(210)
                    anchors.verticalCenter: parent.verticalCenter
                    text: (appRoot && !appRoot.config.hasApiKey)
                        ? "Add your Lexirise Pro API key (from Settings on lexirise.app) to sync your comic library."
                        : (appRoot ? appRoot.libraryNotice : "")
                    font.family: "Noto Sans"
                    font.pixelSize: px(23)
                    color: "#111111"
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    visible: !!(appRoot && !appRoot.config.hasApiKey)
                    width: px(180)
                    height: px(56)
                    anchors.verticalCenter: parent.verticalCenter
                    radius: px(8)
                    color: "#111111"
                    Text {
                        anchors.centerIn: parent
                        text: "Open Settings"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        font.bold: true
                        color: "#ffffff"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (appRoot) appRoot.activeScreen = "settings"
                    }
                }
            }
        }
    }

    // Chapter list header bar (when viewing a series' chapters)
    Item {
        id: chapterHeader
        visible: libView.showingChapters
        anchors.top: header.bottom
        anchors.topMargin: px(20)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: px(40)
        anchors.rightMargin: px(40)
        height: px(76)

        Rectangle {
            id: backSeriesBtn
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: px(144)
            height: px(60)
            radius: px(8)
            color: "#ffffff"
            border.color: "#111111"
            border.width: 2
            Text {
                anchors.centerIn: parent
                text: "< Series"
                font.family: "Noto Sans"
                font.pixelSize: px(24)
                color: "#111111"
            }
            MouseArea {
                anchors.fill: parent
                onClicked: libView.showingChapters = false
            }
        }

        Column {
            anchors.left: backSeriesBtn.right
            anchors.leftMargin: px(22)
            anchors.right: sortBtn.left
            anchors.rightMargin: px(16)
            anchors.verticalCenter: parent.verticalCenter
            spacing: px(4)

            Text {
                width: parent.width
                text: (appRoot && appRoot.selectedSeries) ? appRoot.selectedSeries.title : ""
                font.family: "Noto Sans"
                font.pixelSize: px(30)
                font.bold: true
                color: "#111111"
                elide: Text.ElideRight
            }

            Text {
                visible: !!(appRoot && appRoot.selectedSeries && appRoot.selectedSeries.titleEn)
                width: parent.width
                text: (appRoot && appRoot.selectedSeries && appRoot.selectedSeries.titleEn) ? appRoot.selectedSeries.titleEn : ""
                font.family: "Noto Sans"
                font.pixelSize: px(21)
                color: "#555555"
                elide: Text.ElideRight
            }
        }

        Rectangle {
            id: sortBtn
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: px(164)
            height: px(60)
            radius: px(8)
            color: "#ffffff"
            border.color: "#111111"
            border.width: 2
            Text {
                anchors.centerIn: parent
                text: (appRoot && appRoot.chapterOrder === "desc") ? "Newest first" : "Ch 1 first"
                font.family: "Noto Sans"
                font.pixelSize: px(22)
                color: "#111111"
            }
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    if (appRoot && appRoot.selectedSeries) {
                        var nextOrder = appRoot.chapterOrder === "asc" ? "desc" : "asc"
                        appRoot.requestChapters(appRoot.selectedSeries.id, nextOrder)
                    }
                }
            }
        }
    }

    // Content area: Series list / Downloaded list / Chapters list
    Item {
        anchors.top: libView.showingChapters ? chapterHeader.bottom : controlsCol.bottom
        anchors.topMargin: px(24)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: px(40)
        anchors.rightMargin: px(40)
        anchors.bottomMargin: px(28)

        // 1. Series List (Library / Catalog)
        ListView {
            id: seriesList
            visible: !libView.showingChapters && libView.currentTab !== "downloaded"
            anchors.fill: parent
            clip: true
            spacing: px(16)
            model: appRoot ? appRoot.libraryItems : []

            delegate: Rectangle {
                width: seriesList.width
                height: px(120)
                radius: px(10)
                color: seriesTap.pressed ? "#eeeeee" : "#fafafa"

                MouseArea {
                    id: seriesTap
                    anchors.fill: parent
                    onClicked: {
                        libView.showingChapters = true
                        if (appRoot) appRoot.requestChapters(modelData.id, appRoot.chapterOrder)
                    }
                }

                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: px(24)
                    anchors.right: resumeBtn.visible ? resumeBtn.left : parent.right
                    anchors.rightMargin: px(20)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: px(6)

                    Text {
                        width: parent.width
                        text: modelData.title || ""
                        font.family: "Noto Sans"
                        font.pixelSize: px(30)
                        font.bold: true
                        color: "#111111"
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: {
                            var parts = []
                            if (modelData.language) parts.push(modelData.language.toUpperCase())
                            parts.push((modelData.chapterCount || 0) + " chapters")
                            if (modelData.isUserUpload) parts.push("Upload")
                            if (modelData.titleEn && modelData.titleEn !== modelData.title) parts.push(modelData.titleEn)
                            return parts.join("  ·  ")
                        }
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        color: "#555555"
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    id: resumeBtn
                    visible: modelData.lastChapterId !== null && modelData.lastChapterId !== undefined
                    anchors.right: parent.right
                    anchors.rightMargin: px(20)
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(196)
                    height: px(64)
                    radius: px(8)
                    color: "#111111"

                    Text {
                        anchors.centerIn: parent
                        text: modelData.lastEpisodeNo ? ("Resume Ch. " + modelData.lastEpisodeNo) : "Resume"
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        font.bold: true
                        color: "#ffffff"
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (appRoot && modelData.lastChapterId) {
                                appRoot.openChapter(modelData.lastChapterId, false)
                            }
                        }
                    }
                }
            }

            Text {
                visible: seriesList.count === 0
                anchors.centerIn: parent
                text: (appRoot && appRoot.libraryLoading)
                    ? "Loading comics..."
                    : (libView.currentTab === "library"
                        ? "No comics in your library yet. Switch to Catalog to browse."
                        : "No comics found.")
                font.family: "Noto Sans"
                font.pixelSize: px(26)
                color: "#555555"
            }
        }

        // 2. Downloaded offline chapters list
        ListView {
            id: downloadedList
            visible: !libView.showingChapters && libView.currentTab === "downloaded"
            anchors.fill: parent
            clip: true
            spacing: px(16)
            model: appRoot ? appRoot.cachedChapters : []

            delegate: Rectangle {
                width: downloadedList.width
                height: px(108)
                radius: px(10)
                color: dlTap.pressed ? "#eeeeee" : "#fafafa"

                MouseArea {
                    id: dlTap
                    anchors.fill: parent
                    onClicked: if (appRoot) appRoot.openChapter(modelData.chapterId, false)
                }

                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: px(24)
                    anchors.right: delBtn.left
                    anchors.rightMargin: px(16)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: px(6)

                    Text {
                        width: parent.width
                        text: modelData.title || ("Chapter " + modelData.chapterId)
                        font.family: "Noto Sans"
                        font.pixelSize: px(28)
                        font.bold: true
                        color: "#111111"
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: (modelData.language || "").toUpperCase() + "  ·  Page " + ((modelData.resumeSliceIndex || 0) + 1) + " / " + Math.max(1, modelData.sliceCount || 1) + "  ·  Ready offline"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#555555"
                    }
                }

                Rectangle {
                    id: delBtn
                    anchors.right: parent.right
                    anchors.rightMargin: px(20)
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(116)
                    height: px(58)
                    radius: px(8)
                    color: "#ffffff"
                    border.color: "#111111"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Remove"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#111111"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (appRoot) appRoot.send(appRoot.msgDeleteChapterCache, { chapterId: modelData.chapterId })
                    }
                }
            }

            Text {
                visible: downloadedList.count === 0
                anchors.centerIn: parent
                text: "No downloaded chapters yet. Open any chapter on Wi-Fi to cache it offline."
                font.family: "Noto Sans"
                font.pixelSize: px(26)
                color: "#555555"
                width: parent.width - px(80)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
            }
        }

        // 3. Chapters List for selected series
        ListView {
            id: chaptersList
            visible: libView.showingChapters
            anchors.fill: parent
            clip: true
            spacing: px(14)
            model: appRoot ? appRoot.seriesChapters : []

            delegate: Rectangle {
                property bool cached: libView.isChapterCached(modelData.id)
                width: chaptersList.width
                height: px(104)
                radius: px(10)
                color: chapTap.pressed ? "#eeeeee" : (cached ? "#f3f3f3" : "#fafafa")

                MouseArea {
                    id: chapTap
                    anchors.fill: parent
                    onClicked: if (appRoot) appRoot.openChapter(modelData.id, false)
                }

                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: px(24)
                    anchors.right: chapStatusBadge.left
                    anchors.rightMargin: px(16)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: px(4)

                    Text {
                        width: parent.width
                        text: {
                            var prefix = modelData.episodeNo ? ("Ch. " + modelData.episodeNo + "  ") : ""
                            return prefix + (modelData.title || modelData.titleEn || ("Chapter " + modelData.id))
                        }
                        font.family: "Noto Sans"
                        font.pixelSize: px(27)
                        font.bold: true
                        color: "#111111"
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: {
                            var parts = [(modelData.pageCount || 0) + " pages"]
                            if (modelData.completedAt) {
                                parts.push("Completed")
                            } else if (modelData.progress !== null && modelData.progress !== undefined && modelData.progress > 0) {
                                parts.push("At p. " + (modelData.progress + 1))
                            }
                            return parts.join("  ·  ")
                        }
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#555555"
                    }
                }

                Rectangle {
                    id: chapStatusBadge
                    anchors.right: parent.right
                    anchors.rightMargin: px(20)
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(152)
                    height: px(54)
                    radius: px(8)
                    color: cached ? "#111111" : "#ffffff"
                    border.color: "#111111"
                    border.width: 2

                    Text {
                        anchors.centerIn: parent
                        text: cached ? "Read Offline" : "Download"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        font.bold: cached
                        color: cached ? "#ffffff" : "#111111"
                    }
                }
            }

            Text {
                visible: chaptersList.count === 0
                anchors.centerIn: parent
                text: (appRoot && appRoot.chaptersLoading) ? "Loading chapters..." : "No chapters available."
                font.family: "Noto Sans"
                font.pixelSize: px(26)
                color: "#555555"
            }
        }
    }
}
