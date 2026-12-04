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

    // Proportional UI scale across Paper Pro (1620), rM2 (1404), and Move (954)
    readonly property real uiScale: Math.max(0.66, Math.min(1.12, width / 1440.0))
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

    // Active screen when paired: "library" | "review" | "characters" | "words" | "reader" | "settings"
    property string activeScreen: "library"
    property bool stateLoaded: false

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

    // Library state
    property string libraryScope: "library"
    property var libraryItems: []
    property bool libraryLoading: false
    property bool libraryOfflineOnly: false
    property string libraryNotice: ""

    // Selected series & chapters
    property var selectedSeries: null
    property var seriesChapters: []
    property bool chaptersLoading: false
    property string chapterOrder: "asc"

    // Download & banner status
    property bool downloadActive: false
    property int downloadChapterId: -1
    property int downloadDone: 0
    property int downloadTotal: 1
    property string downloadStage: ""
    property string statusBanner: ""
    property bool statusIsError: false

    // Active comic chapter reader bundle
    property var activeBundle: null
    property int vocabRevision: 0

    // Lookup transient results (forwarded to LookupSheet)
    property var contextResult: null
    property bool contextLoading: false
    property var onlineLookupResult: null
    property bool onlineLookupLoading: false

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
        if (!activeBundle || !activeBundle.chapter || activeBundle.chapter.id !== payload.chapterId) {
            return
        }
        var targetEntryId = payload.entryId
        var targetLemmaId = payload.lemmaEntryId
        var slices = activeBundle.slices || []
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
        if (activeBundle.entries) {
            if (targetEntryId !== null && targetEntryId !== undefined && activeBundle.entries[String(targetEntryId)]) {
                activeBundle.entries[String(targetEntryId)].proficiency = payload.proficiency
                if (payload.vocabularyId !== null && payload.vocabularyId !== undefined) {
                    activeBundle.entries[String(targetEntryId)].vocabularyId = payload.vocabularyId
                }
            }
            if (targetLemmaId !== null && targetLemmaId !== undefined && activeBundle.entries[String(targetLemmaId)]) {
                activeBundle.entries[String(targetLemmaId)].proficiency = payload.proficiency
                if (payload.vocabularyId !== null && payload.vocabularyId !== undefined) {
                    activeBundle.entries[String(targetLemmaId)].vocabularyId = payload.vocabularyId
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
        activeBundle = null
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
        downloadActive = true
        downloadChapterId = chapterId
        downloadDone = 0
        downloadTotal = 1
        downloadStage = "Opening chapter..."
        send(msgOpenChapter, {
            chapterId: chapterId,
            forceRefresh: !!forceRefresh
        })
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
            } else if (type === 102) {
                // MSG_OUT_CHAPTERS
                root.chaptersLoading = false
                if (data.series) root.selectedSeries = data.series
                root.seriesChapters = data.chapters || []
                root.cachedChapterIds = data.cachedChapterIds || root.cachedChapterIds
            } else if (type === 103) {
                // MSG_OUT_CHAPTER_READY
                root.downloadActive = false
                root.activeBundle = data
                root.vocabRevision = root.vocabRevision + 1
                root.activeScreen = "reader"
                readerView.loadBundle(data)
            } else if (type === 104) {
                // MSG_OUT_DOWNLOAD_PROGRESS
                root.downloadActive = true
                root.downloadChapterId = data.chapterId || -1
                root.downloadDone = data.done || 0
                root.downloadTotal = Math.max(1, data.total || 1)
                root.downloadStage = data.stage || "Downloading..."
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
                // MSG_OUT_ONLINE_LOOKUP
                root.onlineLookupLoading = false
                root.onlineLookupResult = data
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
            } else if (type === 199) {
                // MSG_OUT_ERROR
                root.downloadActive = false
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

    Timer {
        id: stateRetryTimer
        interval: 600
        repeat: true
        running: !root.stateLoaded
        onTriggered: root.send(root.msgGetState, {})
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
        height: px(112)
        color: "#FFFFFF"

        // Brand lockup on left
        Row {
            anchors.left: parent.left
            anchors.leftMargin: px(36)
            anchors.verticalCenter: parent.verticalCenter
            spacing: px(14)

            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: px(50)
                height: px(50)
                source: "../assets/logo.png"
                fillMode: Image.PreserveAspectFit
                smooth: true
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Lexirise"
                font.family: "EB Garamond"
                font.pixelSize: px(44)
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
                    width: px(158)
                    height: px(60)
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
                width: px(132)
                height: px(58)
                radius: px(10)
                color: "#FFF7E6"
                border.color: "#D48806"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "Sync (" + root.pendingSyncCount + ")"
                    font.family: "Noto Sans"
                    font.pixelSize: px(20)
                    font.bold: true
                    color: "#D48806"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.send(root.msgFlushSyncQueue, {})
                }
            }

            Rectangle {
                width: px(126)
                height: px(58)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "Settings"
                    font.family: "Noto Sans"
                    font.pixelSize: px(21)
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.activeScreen = "settings"
                }
            }

            Rectangle {
                width: px(60)
                height: px(58)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "×"
                    font.family: "Noto Sans"
                    font.pixelSize: px(32)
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

    // Chapter download modal overlay
    Rectangle {
        visible: root.downloadActive
        anchors.fill: parent
        color: "#CCFFFFFF"
        z: 50

        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - px(96), px(720))
            height: px(250)
            color: "#FFFFFF"
            border.color: "#1D7BE0"
            border.width: 3
            radius: px(14)

            Column {
                anchors.fill: parent
                anchors.margins: px(34)
                spacing: px(20)

                Text {
                    text: "Preparing Comic Chapter"
                    font.family: "EB Garamond"
                    font.pixelSize: px(38)
                    font.bold: true
                    color: "#16181D"
                }

                Text {
                    width: parent.width
                    text: root.downloadStage
                    font.family: "Noto Sans"
                    font.pixelSize: px(24)
                    color: "#555E6D"
                    elide: Text.ElideRight
                }

                Rectangle {
                    width: parent.width
                    height: px(24)
                    radius: px(6)
                    color: "#E8F3FF"
                    border.color: "#1D7BE0"
                    border.width: 2

                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        radius: px(4)
                        width: Math.max(px(16), parent.width * Math.min(1.0, root.downloadDone / Math.max(1, root.downloadTotal)))
                        color: "#1D7BE0"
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
