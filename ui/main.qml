import QtQuick 2.5
import net.asivery.AppLoad 1.0

Rectangle {
    id: root
    anchors.fill: parent
    color: "#FFFFFF"

    // Required AppLoad lifecycle interface
    signal close
    function unloading() {
        if (pendingSyncCount > 0) {
            endpoint.sendMessage(11, "{}")
        }
    }

    // Scale from shortest side so landscape rotation never overscales UI chrome
    readonly property real uiScale: Math.max(0.66, Math.min(1.12, Math.min(width, height) / 1440.0))
    function px(v) { return Math.round(v * uiScale) }

    // Inbound message constants (QML -> Backend)
    readonly property int msgGetState: 1
    readonly property int msgSaveConfig: 2
    readonly property int msgFetchLibrary: 3
    readonly property int msgFetchChapters: 4
    readonly property int msgOpenChapter: 5
    readonly property int msgDeleteChapterCache: 6
    readonly property int msgSaveVocabulary: 7
    readonly property int msgExplainContext: 8
    readonly property int msgLookupOnline: 9
    readonly property int msgUpdateProgress: 10
    readonly property int msgFlushSyncQueue: 11
    readonly property int msgClaimPairCode: 12
    readonly property int msgDisconnectAccount: 13
    readonly property int msgFetchStudySummary: 14
    readonly property int msgStartStudySession: 15
    readonly property int msgSubmitStudyReview: 16
    readonly property int msgFetchCharacterPractice: 17
    readonly property int msgUpdateVocabProficiency: 18
    readonly property int msgGetPage: 19
    readonly property int msgDownloadFullChapter: 20

    // Active screen when paired: "library" | "review" | "characters" | "words" | "reader" | "settings"
    property string activeScreen: "library"
    property bool stateLoaded: false

    // Hardware Marker tool state updated passively from kernel evdev ("pen" | "eraser")
    property string stylusTool: "pen"
    signal hardwareErasePoint(real nx, real ny)

    // App state from backend
    property var config: ({
        hasApiKey: false,
        apiKeyPreview: "",
        userName: "",
        userLanguages: [],
        activeLanguage: "",
        deviceProfile: "rmpp",
        readingDirection: "rtl",
        showBubbleOutlines: true,
        grayscale: false,
        deviceId: "remarkable-rmpp"
    })
    property var cachedChapters: []
    property var cachedChapterIds: []
    property int pendingSyncCount: 0

    readonly property bool isPaired: !!(config && config.hasApiKey)
    readonly property bool showTopBar: isPaired && activeScreen !== "reader" && activeScreen !== "settings"

    // Library state + cached cover thumbnails map
    property string libraryScope: "library"
    property var libraryItems: []
    property bool libraryLoading: false
    property bool libraryOfflineOnly: false
    property string libraryNotice: ""
    property var thumbnailsBySeries: ({})
    property int thumbnailRevision: 0

    // Selected series & chapters
    property var selectedSeries: null
    property var seriesChapters: []
    property bool chaptersLoading: false
    property string chapterOrder: "asc"

    // Brief opening modal (only until page 0 lands, ~1s)
    property bool openingChapter: false
    property string openingStage: ""
    property string statusBanner: ""
    property bool statusIsError: false

    // Streaming comic chapter reader state (kept tiny per page!)
    property var activeChapter: null
    property int activeTotalPages: 0
    property int activeCachedPageCount: 0
    property bool activeIsWebtoon: false
    property var loadedPages: ({})
    property int pageRevision: 0
    property int vocabRevision: 0

    // Lookup transient results & in-session word detail cache (forwarded to LookupSheet)
    property var contextResult: null
    property bool contextLoading: false
    property var onlineLookupResult: null
    property bool onlineLookupLoading: false
    property var wordDetailsCache: ({})
    property int wordDetailsRevision: 0

    function send(type, obj) {
        endpoint.sendMessage(type, obj ? JSON.stringify(obj) : "{}")
    }

    function showBanner(msg, isErr) {
        statusBanner = msg || ""
        statusIsError = !!isErr
        if (statusBanner.length > 0) {
            bannerTimer.restart()
        }
    }

    function rebuildCachedIds(list) {
        var ids = []
        if (list) {
            for (var i = 0; i < list.length; i++) {
                ids.push(list[i].chapterId)
            }
        }
        cachedChapterIds = ids
    }

    function applyLocalVocabUpdate(payload) {
        if (!activeChapter || activeChapter.id !== payload.chapterId || !loadedPages) {
            return
        }
        var targetEntryId = payload.entryId
        var targetLemmaId = payload.lemmaEntryId
        var keys = Object.keys(loadedPages)
        for (var k = 0; k < keys.length; k++) {
            var pd = loadedPages[keys[k]]
            if (!pd) continue
            var slices = pd.slices || []
            for (var si = 0; si < slices.length; si++) {
                var bubbles = slices[si].bubbles || []
                for (var bi = 0; bi < bubbles.length; bi++) {
                    var tokens = bubbles[bi].tokens || []
                    for (var ti = 0; ti < tokens.length; ti++) {
                        var tok = tokens[ti]
                        var matchId =
                            (targetEntryId !== null && targetEntryId !== undefined && (tok.entryId === targetEntryId || tok.lemmaEntryId === targetEntryId)) ||
                            (targetLemmaId !== null && targetLemmaId !== undefined && (tok.entryId === targetLemmaId || tok.lemmaEntryId === targetLemmaId))
                        var matchSurface = (targetEntryId === null || targetEntryId === undefined) &&
                            (targetLemmaId === null || targetLemmaId === undefined) &&
                            tok.surface === payload.surface
                        if (matchId || matchSurface) {
                            tok.proficiency = payload.proficiency
                            if (payload.vocabularyId !== null && payload.vocabularyId !== undefined) {
                                tok.vocabularyId = payload.vocabularyId
                            }
                        }
                    }
                }
            }
            if (pd.entries) {
                if (targetEntryId !== null && targetEntryId !== undefined && pd.entries[String(targetEntryId)]) {
                    pd.entries[String(targetEntryId)].proficiency = payload.proficiency
                    if (payload.vocabularyId !== null && payload.vocabularyId !== undefined) {
                        pd.entries[String(targetEntryId)].vocabularyId = payload.vocabularyId
                    }
                }
                if (targetLemmaId !== null && targetLemmaId !== undefined && pd.entries[String(targetLemmaId)]) {
                    pd.entries[String(targetLemmaId)].proficiency = payload.proficiency
                    if (payload.vocabularyId !== null && payload.vocabularyId !== undefined) {
                        pd.entries[String(targetLemmaId)].vocabularyId = payload.vocabularyId
                    }
                }
            }
        }
        vocabRevision = vocabRevision + 1
    }

    // === Actions invoked by child views ===

    function claimPairCode(code) {
        send(msgClaimPairCode, { code: code })
    }

    function disconnectAccount() {
        send(msgDisconnectAccount, {})
        activeChapter = null
        loadedPages = ({})
        libraryItems = []
        activeScreen = "library"
    }

    function requestLibrary(scope, q, language) {
        libraryScope = scope || "library"
        libraryLoading = true
        libraryNotice = ""
        send(msgFetchLibrary, {
            scope: libraryScope,
            q: q || "",
            language: language || ""
        })
    }

    function requestChapters(series, order) {
        selectedSeries = series
        chapterOrder = order || "asc"
        seriesChapters = []
        chaptersLoading = true
        send(msgFetchChapters, {
            seriesId: series.id,
            order: chapterOrder
        })
    }

    function openChapter(chapterId, forceRefresh) {
        openingChapter = true
        openingStage = "Opening chapter..."
        loadedPages = ({})
        pageRevision = pageRevision + 1
        send(msgOpenChapter, {
            chapterId: chapterId,
            forceRefresh: !!forceRefresh
        })
    }

    function requestPage(chapterId, pageIndex) {
        send(msgGetPage, {
            chapterId: chapterId,
            pageIndex: pageIndex
        })
    }

    function lookupWordDetails(language, text, vocabularyId) {
        if (!language || !text) return
        var key = language + ":" + text
        if (wordDetailsCache && wordDetailsCache[key]) {
            onlineLookupLoading = false
            onlineLookupResult = { ok: true, surface: text, details: wordDetailsCache[key], error: null }
            return
        }
        onlineLookupLoading = true
        send(msgLookupOnline, {
            language: language,
            text: text,
            vocabularyId: (vocabularyId !== null && vocabularyId !== undefined) ? vocabularyId : null
        })
    }

    function downloadFullChapter(chapterId) {
        send(msgDownloadFullChapter, { chapterId: chapterId })
    }

    function requestStudySummary(language) {
        send(msgFetchStudySummary, { language: language || "" })
    }

    function startStudySession(req) {
        send(msgStartStudySession, req)
    }

    function submitStudyReview(req) {
        send(msgSubmitStudyReview, req)
    }

    function fetchCharacterPractice(language, source, limit) {
        send(msgFetchCharacterPractice, {
            language: language,
            source: source || "due",
            limit: limit || 30
        })
    }

    function updateVocabProficiency(vocabularyId, proficiency) {
        send(msgUpdateVocabProficiency, {
            vocabularyId: vocabularyId,
            proficiency: proficiency
        })
    }

    function openWordPracticeForVocabulary(language, vocabIds) {
        activeScreen = "words"
        wordPracticeView.startPractice(language, "drill", vocabIds)
    }

    function navigateTab(tabId) {
        activeScreen = tabId
        if (tabId === "library" && libraryItems.length === 0 && !libraryLoading) {
            requestLibrary("library", "", "")
        } else if (tabId === "review" && !reviewView.inSession) {
            reviewView.refreshSummary("")
        } else if (tabId === "characters" && (!charPracticeView.characters || charPracticeView.characters.length === 0)) {
            charPracticeView.loadCharacters("", charPracticeView.selectedSource)
        } else if (tabId === "words" && (!wordPracticeView.cards || wordPracticeView.cards.length === 0) && !wordPracticeView.loading) {
            wordPracticeView.startPractice("", wordPracticeView.practiceMode, null)
        }
    }

    Timer {
        id: bannerTimer
        interval: 4500
        repeat: false
        onTriggered: root.statusBanner = ""
    }

    Timer {
        id: stateRetryTimer
        interval: 600
        repeat: true
        running: !root.stateLoaded
        onTriggered: root.send(root.msgGetState, {})
    }

    AppLoad {
        id: endpoint
        applicationID: "lexirise"

        onMessageReceived: function(type, contents) {
            var data = {}
            try {
                data = contents && contents.length > 0 ? JSON.parse(contents) : {}
            } catch (e) {
                root.showBanner("Protocol parse error: " + e, true)
                return
            }

            if (type === 100) {
                // MSG_OUT_STATE
                var wasPaired = root.isPaired
                root.stateLoaded = true
                root.config = data.config || root.config
                root.cachedChapters = data.cachedChapters || []
                root.rebuildCachedIds(root.cachedChapters)
                root.pendingSyncCount = data.pendingSyncCount || 0

                if (root.isPaired && (!wasPaired || (root.activeScreen === "library" && root.libraryItems.length === 0 && !root.libraryLoading))) {
                    root.requestLibrary("library", "", "")
                }
            } else if (type === 101) {
                // MSG_OUT_LIBRARY
                root.libraryLoading = false
                root.libraryScope = data.scope || root.libraryScope
                root.libraryItems = data.items || []
                root.cachedChapterIds = data.cachedChapterIds || root.cachedChapterIds
                root.libraryOfflineOnly = !!data.offlineOnly
                root.libraryNotice = data.notice || ""
                // Seed thumbnail map from cached URLs
                var items = root.libraryItems
                for (var i = 0; i < items.length; i++) {
                    if (items[i].thumbnailFileUrl) {
                        root.thumbnailsBySeries[String(items[i].id)] = items[i].thumbnailFileUrl
                    }
                }
                root.thumbnailRevision = root.thumbnailRevision + 1
            } else if (type === 102) {
                // MSG_OUT_CHAPTERS
                root.chaptersLoading = false
                if (data.series) root.selectedSeries = data.series
                root.seriesChapters = data.chapters || []
                root.cachedChapterIds = data.cachedChapterIds || root.cachedChapterIds
            } else if (type === 103) {
                // MSG_OUT_CHAPTER_OPENED (tiny header -> opens Reader immediately!)
                root.openingChapter = false
                root.activeChapter = data.chapter || null
                root.activeTotalPages = data.totalPages || 0
                root.activeCachedPageCount = data.cachedPageCount || 1
                root.activeIsWebtoon = !!data.isWebtoon
                root.activeScreen = "reader"
                readerView.openChapterAt(data.currentPageIndex || 0)
            } else if (type === 104) {
                // MSG_OUT_DOWNLOAD_PROGRESS
                if (root.openingChapter) {
                    root.openingStage = data.stage || "Opening chapter..."
                } else if (root.activeChapter && data.chapterId === root.activeChapter.id) {
                    root.activeCachedPageCount = data.done || root.activeCachedPageCount
                    if (data.done >= data.total && data.total > 0) {
                        root.showBanner("Chapter saved for offline reading", false)
                    }
                }
            } else if (type === 105) {
                // MSG_OUT_VOCAB_UPDATED
                root.pendingSyncCount = data.pendingSyncCount || 0
                root.applyLocalVocabUpdate(data)
                if (data.queued) {
                    root.showBanner("Saved offline (" + root.pendingSyncCount + " pending sync)", false)
                }
            } else if (type === 106) {
                // MSG_OUT_CONTEXT_EXPLANATION
                root.contextLoading = false
                root.contextResult = data
            } else if (type === 107) {
                // MSG_OUT_ONLINE_LOOKUP (rich word details for Lexirise Web-style modal tabs)
                root.onlineLookupLoading = false
                root.onlineLookupResult = data
                if (data.ok && data.details && data.surface) {
                    var langKey = (data.details.lang || "") + ":" + data.surface
                    root.wordDetailsCache[langKey] = data.details
                    if (data.details.word && data.details.word !== data.surface) {
                        root.wordDetailsCache[(data.details.lang || "") + ":" + data.details.word] = data.details
                    }
                    root.wordDetailsRevision = root.wordDetailsRevision + 1
                }
            } else if (type === 108) {
                // MSG_OUT_SYNC_STATUS
                root.pendingSyncCount = data.pendingCount || 0
                if (data.syncedCount && data.syncedCount > 0) {
                    root.showBanner("Synced " + data.syncedCount + " updates to Lexirise", false)
                } else if (data.lastError) {
                    root.showBanner("Sync paused: " + data.lastError, true)
                }
            } else if (type === 109) {
                // MSG_OUT_PAIR_RESULT
                if (data.ok) {
                    pairView.onPairSucceeded()
                    root.activeScreen = "library"
                    var name = data.userName ? ("Connected as " + data.userName) : "Connected to Lexirise"
                    root.showBanner(name, false)
                    root.requestLibrary("library", "", "")
                } else {
                    pairView.onPairFailed(data.error || "Could not pair device")
                }
            } else if (type === 110) {
                // MSG_OUT_STUDY_SUMMARY
                reviewView.onSummaryLoaded(data)
            } else if (type === 111) {
                // MSG_OUT_STUDY_SESSION
                if (data.purpose === "word_practice") {
                    wordPracticeView.onSessionLoaded(data)
                } else {
                    reviewView.onSessionLoaded(data)
                }
            } else if (type === 112) {
                // MSG_OUT_REVIEW_ACK
                root.pendingSyncCount = data.pendingSyncCount || 0
                if (data.queuedOffline) {
                    root.showBanner("Review saved offline (" + root.pendingSyncCount + " queued)", false)
                }
            } else if (type === 113) {
                // MSG_OUT_CHARACTER_PRACTICE
                charPracticeView.onCharactersLoaded(data)
            } else if (type === 114) {
                // MSG_OUT_VOCAB_PROFICIENCY_ACK
                root.pendingSyncCount = data.pendingSyncCount || 0
                if (data.queuedOffline) {
                    root.showBanner("Saved offline (" + root.pendingSyncCount + " queued)", false)
                }
            } else if (type === 115) {
                // MSG_OUT_PAGE_READY (single streamed page + page-scoped dictionary entries!)
                if (root.activeChapter && data.chapterId === root.activeChapter.id) {
                    root.loadedPages[String(data.pageIndex)] = {
                        slices: data.slices || [],
                        entries: data.entries || ({})
                    }
                    if (data.cachedPageCount !== undefined && data.cachedPageCount !== null) {
                        root.activeCachedPageCount = data.cachedPageCount
                    }
                    root.pageRevision = root.pageRevision + 1
                }
            } else if (type === 116) {
                // MSG_OUT_THUMBNAIL_READY
                if (data.seriesId && data.fileUrl) {
                    root.thumbnailsBySeries[String(data.seriesId)] = data.fileUrl
                    root.thumbnailRevision = root.thumbnailRevision + 1
                }
            } else if (type === 117) {
                // MSG_OUT_STYLUS_TOOL (hardware Marker Plus scrubber / pen switch + direct erase coords)
                if (data.tool === "eraser" || data.tool === "pen") {
                    root.stylusTool = data.tool
                }
                if (data.tool === "eraser" && data.touching && data.nx !== undefined && data.ny !== undefined) {
                    root.hardwareErasePoint(data.nx, data.ny)
                }
            } else if (type === 199) {
                // MSG_OUT_ERROR
                root.openingChapter = false
                root.libraryLoading = false
                root.chaptersLoading = false
                root.contextLoading = false
                root.onlineLookupLoading = false
                reviewView.loadingSummary = false
                reviewView.loadingSession = false
                charPracticeView.loading = false
                wordPracticeView.loading = false
                root.showBanner(data.message || "Unexpected error", true)
            }
        }
    }

    Component.onCompleted: {
        send(msgGetState, {})
    }

    // === UNPAIRED FIRST-PARTY PAIRING VIEW ===
    PairView {
        id: pairView
        anchors.fill: parent
        visible: !root.isPaired
        appRoot: root
    }

    // === UNIFIED FIRST-PARTY TOP NAVIGATION BAR ===
    Rectangle {
        id: topNavBar
        visible: root.showTopBar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: px(108)
        color: "#FFFFFF"

        // Brand lockup on left
        Row {
            anchors.left: parent.left
            anchors.leftMargin: px(36)
            anchors.verticalCenter: parent.verticalCenter
            spacing: px(14)

            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: px(48)
                height: px(48)
                source: "../assets/logo.png"
                fillMode: Image.PreserveAspectFit
                smooth: true
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Lexirise"
                font.family: "EB Garamond"
                font.pixelSize: px(42)
                font.bold: true
                color: "#16181D"
            }
        }

        // Primary 4-tab navigation in center
        Row {
            anchors.centerIn: parent
            spacing: px(10)

            Repeater {
                model: [
                    { id: "library", label: "Comics" },
                    { id: "review", label: "Review" },
                    { id: "characters", label: "Characters" },
                    { id: "words", label: "Words" }
                ]
                delegate: Rectangle {
                    property bool active: root.activeScreen === modelData.id
                    width: px(154)
                    height: px(58)
                    radius: px(12)
                    color: active ? "#1D7BE0" : "#F5F7FA"
                    border.color: active ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2

                    Text {
                        anchors.centerIn: parent
                        text: modelData.label
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        font.bold: true
                        color: active ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.navigateTab(modelData.id)
                    }
                }
            }
        }

        // Sync, Settings, Close on right
        Row {
            anchors.right: parent.right
            anchors.rightMargin: px(36)
            anchors.verticalCenter: parent.verticalCenter
            spacing: px(10)

            Rectangle {
                visible: root.pendingSyncCount > 0
                width: syncBadgeRow.implicitWidth + px(24)
                height: px(54)
                radius: px(10)
                color: "#FFF7E6"
                border.color: "#D48806"
                border.width: 2
                Row {
                    id: syncBadgeRow
                    anchors.centerIn: parent
                    spacing: px(8)
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: px(22)
                        height: px(22)
                        name: "sync"
                        color: "#D48806"
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(root.pendingSyncCount)
                        font.family: "Noto Sans Mono"
                        font.pixelSize: px(19)
                        color: "#D48806"
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.send(root.msgFlushSyncQueue, {})
                }
            }

            Rectangle {
                width: px(56)
                height: px(54)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                Icon {
                    anchors.centerIn: parent
                    width: px(26)
                    height: px(26)
                    name: "settings"
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.activeScreen = "settings"
                }
            }

            Rectangle {
                width: px(56)
                height: px(54)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                Icon {
                    anchors.centerIn: parent
                    width: px(24)
                    height: px(24)
                    name: "close"
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.close()
                }
            }
        }
    }

    // === PAIRED MAIN CONTENT AREA ===
    Item {
        visible: root.isPaired
        anchors.top: root.showTopBar ? topNavBar.bottom : parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom

        LibraryView {
            id: libraryView
            anchors.fill: parent
            visible: root.activeScreen === "library"
            appRoot: root
        }

        ReviewView {
            id: reviewView
            anchors.fill: parent
            visible: root.activeScreen === "review"
            appRoot: root
        }

        CharacterPracticeView {
            id: charPracticeView
            anchors.fill: parent
            visible: root.activeScreen === "characters"
            appRoot: root
        }

        WordPracticeView {
            id: wordPracticeView
            anchors.fill: parent
            visible: root.activeScreen === "words"
            appRoot: root
        }

        ComicReaderView {
            id: readerView
            anchors.fill: parent
            visible: root.activeScreen === "reader"
            appRoot: root
        }

        SettingsView {
            id: settingsView
            anchors.fill: parent
            visible: root.activeScreen === "settings"
            appRoot: root
        }
    }

    // Brief chapter-opening modal (~1s while page 0 downloads, with Cancel button!)
    Rectangle {
        visible: root.openingChapter
        anchors.fill: parent
        color: "#CCFFFFFF"
        z: 50

        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - px(96), px(640))
            height: px(230)
            color: "#FFFFFF"
            border.color: "#1D7BE0"
            border.width: 3
            radius: px(14)

            Column {
                anchors.fill: parent
                anchors.margins: px(32)
                spacing: px(18)

                Text {
                    text: "Opening Comic"
                    font.family: "EB Garamond"
                    font.pixelSize: px(38)
                    font.bold: true
                    color: "#16181D"
                }

                Text {
                    width: parent.width
                    text: root.openingStage
                    font.family: "Noto Sans"
                    font.pixelSize: px(24)
                    color: "#555E6D"
                    elide: Text.ElideRight
                }

                Rectangle {
                    width: px(140)
                    height: px(52)
                    radius: px(10)
                    color: "#F5F7FA"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Cancel"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.openingChapter = false
                    }
                }
            }
        }
    }

    // Non-intrusive toast banner at bottom
    Rectangle {
        visible: root.statusBanner.length > 0
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: px(36)
        width: Math.min(parent.width - px(96), bannerText.implicitWidth + px(64))
        height: px(74)
        radius: px(12)
        color: root.statusIsError ? "#D94126" : "#16181D"
        border.color: root.statusIsError ? "#D94126" : "#16181D"
        border.width: 2
        z: 60

        Text {
            id: bannerText
            anchors.centerIn: parent
            width: Math.min(root.width - px(160), implicitWidth)
            text: root.statusBanner
            font.family: "Noto Sans"
            font.pixelSize: px(24)
            color: "#FFFFFF"
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.statusBanner = ""
        }
    }
}
