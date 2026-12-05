import QtQuick 2.15

Rectangle {
    id: reviewView
    property var appRoot
    color: "#FFFFFF"

    // Session state
    property bool inSession: false
    property bool sessionDone: false
    property bool loadingSummary: false
    property bool loadingSession: false
    property string sessionId: ""
    property string sessionMode: "study"
    property string sessionTitle: ""
    property var cards: []
    property int currentIndex: 0
    property bool revealed: false
    property bool scratchpadEnabled: true
    property bool manualEraser: false
    property int completedCount: 0
    property double cardStartedMs: 0
    property string emptyNotice: ""

    property var summary: null
    property string selectedLanguage: ""

    function px(v) { return appRoot ? appRoot.px(v) : v }

    function currentCard() {
        if (!cards || currentIndex < 0 || currentIndex >= cards.length) return null
        return cards[currentIndex]
    }

    function cardRichFallback(card) {
        var _rev = appRoot ? appRoot.wordDetailsRevision : 0
        if (!card || !appRoot || !appRoot.wordDetailsCache) return null
        var key = effectiveLanguage() + ":" + (card.text || "")
        return appRoot.wordDetailsCache[key] || null
    }

    function languageList() {
        if (appRoot && appRoot.config && appRoot.config.userLanguages && appRoot.config.userLanguages.length > 0) {
            return appRoot.config.userLanguages
        }
        if (summary && summary.languages && summary.languages.length > 0) {
            return summary.languages
        }
        if (selectedLanguage.length > 0) return [selectedLanguage]
        return ["ja", "zh", "ko"]
    }

    function effectiveLanguage() {
        if (selectedLanguage.length > 0) return selectedLanguage
        if (appRoot && appRoot.config && appRoot.config.activeLanguage && appRoot.config.activeLanguage.length > 0) {
            return appRoot.config.activeLanguage
        }
        var langs = languageList()
        return langs.length > 0 ? langs[0] : "ja"
    }

    function langLabel(code) {
        if (!code) return ""
        return String(code).toUpperCase()
    }

    function formatSessionSubtitle(sess) {
        if (!sess) return ""
        var parts = []
        if (sess.unitType === "sentence") parts.push("Sentences")
        else if (sess.unitType === "word") parts.push("Words")
        else parts.push("Words & Sentences")
        if (sess.direction === "forward") parts.push("Forward")
        else if (sess.direction === "reverse") parts.push("Reverse")
        else if (sess.direction === "both") parts.push("Both ways")
        else if (sess.direction === "listen") parts.push("Listening")
        return parts.join("  ·  ")
    }

    function formatFsrsBadge(card) {
        if (!card) return ""
        var state = card.fsrsState || (card.isNew ? "new" : "review")
        var label = state.charAt(0).toUpperCase() + state.slice(1)
        var parts = [label]
        if (card.reps && card.reps > 0) {
            parts.push(card.reps + (card.reps === 1 ? " review" : " reviews"))
        }
        if (card.lapses && card.lapses > 0) {
            parts.push(card.lapses + (card.lapses === 1 ? " lapse" : " lapses"))
        }
        if (card.stability && card.stability > 0) {
            parts.push(card.stability + "d stability")
        }
        return parts.join("  ·  ")
    }

    function refreshSummary(lang) {
        if (!appRoot) return
        if (lang && lang.length > 0) selectedLanguage = lang
        loadingSummary = true
        emptyNotice = ""
        appRoot.requestStudySummary(effectiveLanguage())
    }

    function onSummaryLoaded(payload) {
        loadingSummary = false
        summary = payload
        if (payload && payload.language && selectedLanguage.length === 0) {
            selectedLanguage = payload.language
        }
    }

    function launchSession(mode, sourceType, deckId, titleText) {
        if (!appRoot) return
        loadingSession = true
        emptyNotice = ""
        sessionTitle = titleText || ""
        var req = {
            purpose: "review",
            language: effectiveLanguage(),
            mode: mode,
            sourceType: sourceType,
            limit: 30
        }
        if (deckId && deckId > 0) {
            req.deckId = deckId
        }
        appRoot.startStudySession(req)
    }

    function launchSavedSession(savedId, mode, titleText) {
        if (!appRoot || !savedId) return
        loadingSession = true
        emptyNotice = ""
        sessionTitle = titleText || "Study Session"
        appRoot.startStudySession({
            purpose: "review",
            language: effectiveLanguage(),
            mode: mode || "study",
            sourceType: "saved",
            savedSessionId: savedId,
            limit: 30
        })
    }

    function onSessionLoaded(payload) {
        loadingSession = false
        if (!payload || !payload.cards || payload.cards.length === 0) {
            inSession = false
            sessionDone = false
            emptyNotice = (payload && payload.emptyMessage)
                ? payload.emptyMessage
                : "All caught up for this session. Try Cram or another study plan."
            return
        }
        sessionId = payload.sessionId || ""
        sessionMode = payload.mode || "study"
        cards = payload.cards
        currentIndex = 0
        completedCount = 0
        revealed = false
        sessionDone = false
        inSession = true
        emptyNotice = ""
        cardStartedMs = Date.now()
        reviewPad.clear()
    }

    function revealCurrentCard() {
        revealed = true
        cardBackFlick.contentY = 0
        var card = currentCard()
        if (card && appRoot && card.unitType !== "sentence") {
            var needsEnrich = (!card.examples || card.examples.length === 0) || !card.characterInfo
            if (needsEnrich && card.text) {
                appRoot.lookupWordDetails(effectiveLanguage(), card.text, card.vocabularyId)
            }
        }
    }

    function rateCard(rating) {
        var card = currentCard()
        if (!card || !appRoot) return
        var elapsed = Math.max(0, Math.round(Date.now() - cardStartedMs))
        var reviewId = "rm-" + Date.now() + "-" + currentIndex + "-" + card.vocabularyId

        if (sessionId.length > 0 && sessionMode === "study") {
            appRoot.submitStudyReview({
                sessionId: sessionId,
                reviewId: reviewId,
                vocabularyId: card.vocabularyId,
                direction: card.direction || "forward",
                rating: rating,
                durationMs: elapsed
            })
        }

        completedCount = completedCount + 1
        reviewPad.clear()
        revealed = false

        if (sessionMode === "cram" && rating === "again") {
            var nextCards = cards.slice(0)
            nextCards.push(card)
            cards = nextCards
        }

        if (currentIndex + 1 < cards.length) {
            currentIndex = currentIndex + 1
            cardStartedMs = Date.now()
        } else {
            sessionDone = true
        }
    }

    function maskWordInSentence(sentence, word) {
        if (!sentence || !word || word.length === 0) return sentence || ""
        return sentence.split(word).join("_____")
    }

    onVisibleChanged: {
        if (visible && !inSession && !summary) {
            refreshSummary("")
        }
    }

    // === LOBBY VIEW (Matches Lexirise Study Home + Saved Sessions List) ===
    Flickable {
        visible: !reviewView.inSession
        anchors.fill: parent
        anchors.leftMargin: px(44)
        anchors.rightMargin: px(44)
        anchors.topMargin: px(24)
        anchors.bottomMargin: px(28)
        contentWidth: width
        contentHeight: lobbyCol.implicitHeight + px(40)
        clip: true

        Column {
            id: lobbyCol
            width: parent.width
            spacing: px(24)

            // Header + Language pills + Refresh icon
            Row {
                width: parent.width
                spacing: px(16)

                Column {
                    width: parent.width - langToolsRow.width - px(16)
                    spacing: px(4)

                    Text {
                        text: "Review"
                        font.family: "EB Garamond"
                        font.pixelSize: px(44)
                        color: "#16181D"
                    }
                    Text {
                        text: "FSRS sessions and decks synced with Lexirise."
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        color: "#555E6D"
                    }
                }

                Row {
                    id: langToolsRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: px(10)

                    Repeater {
                        model: reviewView.languageList()
                        delegate: Rectangle {
                            property bool active: reviewView.effectiveLanguage() === modelData
                            width: px(76)
                            height: px(50)
                            radius: px(10)
                            color: active ? "#1D7BE0" : "#F5F7FA"
                            border.color: active ? "#1D7BE0" : "#CBD4E1"
                            border.width: 2

                            Text {
                                anchors.centerIn: parent
                                text: reviewView.langLabel(modelData)
                                font.family: "Noto Sans"
                                font.pixelSize: px(20)
                                color: active ? "#FFFFFF" : "#16181D"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: reviewView.refreshSummary(modelData)
                            }
                        }
                    }

                    // Scratchpad toggle icon
                    Rectangle {
                        width: px(52)
                        height: px(50)
                        radius: px(10)
                        color: reviewView.scratchpadEnabled ? "#E8F3FF" : "#FFFFFF"
                        border.color: reviewView.scratchpadEnabled ? "#1D7BE0" : "#CBD4E1"
                        border.width: 2
                        Icon {
                            anchors.centerIn: parent
                            width: px(24)
                            height: px(24)
                            name: "pad"
                            color: reviewView.scratchpadEnabled ? "#1D7BE0" : "#555E6D"
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: reviewView.scratchpadEnabled = !reviewView.scratchpadEnabled
                        }
                    }

                    // Refresh icon
                    Rectangle {
                        width: px(52)
                        height: px(50)
                        radius: px(10)
                        color: "#FFFFFF"
                        border.color: "#CBD4E1"
                        border.width: 2
                        Icon {
                            anchors.centerIn: parent
                            width: px(24)
                            height: px(24)
                            name: "refresh"
                            color: reviewView.loadingSummary ? "#1D7BE0" : "#16181D"
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: reviewView.refreshSummary(reviewView.effectiveLanguage())
                        }
                    }
                }
            }

            // Compact live SRS metrics strip
            Row {
                width: parent.width
                spacing: px(16)

                Rectangle {
                    width: (parent.width - px(32)) / 3
                    height: px(110)
                    radius: px(12)
                    color: "#F0F6FF"
                    border.color: "#1D7BE0"
                    border.width: 2
                    Column {
                        anchors.centerIn: parent
                        spacing: px(2)
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: reviewView.summary ? String(reviewView.summary.dueCount) : "-"
                            font.family: "Noto Sans"
                            font.pixelSize: px(42)
                            color: "#1D7BE0"
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Due Now"
                            font.family: "Noto Sans"
                            font.pixelSize: px(19)
                            color: "#555E6D"
                        }
                    }
                }

                Rectangle {
                    width: (parent.width - px(32)) / 3
                    height: px(110)
                    radius: px(12)
                    color: "#FFF9EC"
                    border.color: "#D48806"
                    border.width: 2
                    Column {
                        anchors.centerIn: parent
                        spacing: px(2)
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: reviewView.summary ? String(reviewView.summary.todayNewCount) : "-"
                            font.family: "Noto Sans"
                            font.pixelSize: px(42)
                            color: "#D48806"
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "New Today"
                            font.family: "Noto Sans"
                            font.pixelSize: px(19)
                            color: "#555E6D"
                        }
                    }
                }

                Rectangle {
                    width: (parent.width - px(32)) / 3
                    height: px(110)
                    radius: px(12)
                    color: "#EEF9F3"
                    border.color: "#1F7A4C"
                    border.width: 2
                    Column {
                        anchors.centerIn: parent
                        spacing: px(2)
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: reviewView.summary ? String(reviewView.summary.reviewedToday) : "-"
                            font.family: "Noto Sans"
                            font.pixelSize: px(42)
                            color: "#1F7A4C"
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Reviewed Today"
                            font.family: "Noto Sans"
                            font.pixelSize: px(19)
                            color: "#555E6D"
                        }
                    }
                }
            }

            // Primary Study Today CTA
            Rectangle {
                width: parent.width
                height: px(84)
                radius: px(12)
                color: "#1D7BE0"

                Text {
                    anchors.centerIn: parent
                    text: reviewView.loadingSession
                        ? "Starting session..."
                        : ("Study Today  (" + (reviewView.summary ? reviewView.summary.todayCardCount : 0) + " cards)")
                    font.family: "Noto Sans"
                    font.pixelSize: px(27)
                    color: "#FFFFFF"
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !reviewView.loadingSession
                    onClicked: reviewView.launchSession("study", "today", 0, "Study Today")
                }
            }

            // Empty notice
            Rectangle {
                visible: reviewView.emptyNotice.length > 0
                width: parent.width
                height: emptyText.implicitHeight + px(28)
                radius: px(10)
                color: "#FFF7E6"
                border.color: "#D48806"
                border.width: 2

                Text {
                    id: emptyText
                    anchors.fill: parent
                    anchors.margins: px(14)
                    wrapMode: Text.WordWrap
                    text: reviewView.emptyNotice
                    font.family: "Noto Sans"
                    font.pixelSize: px(21)
                    color: "#16181D"
                }
            }

            // === SAVED STUDY SESSIONS (Matches Lexirise Web/Mobile Study Plans) ===
            Column {
                visible: !!(reviewView.summary && reviewView.summary.savedSessions && reviewView.summary.savedSessions.length > 0)
                width: parent.width
                spacing: px(12)

                Text {
                    text: "Your Study Sessions"
                    font.family: "Noto Sans"
                    font.pixelSize: px(24)
                    color: "#16181D"
                }

                Repeater {
                    model: (reviewView.summary && reviewView.summary.savedSessions) ? reviewView.summary.savedSessions : []
                    delegate: Rectangle {
                        width: lobbyCol.width
                        height: px(102)
                        radius: px(12)
                        color: "#F8FAFC"
                        border.color: (modelData.dueCount > 0 || modelData.newCount > 0) ? "#CBD4E1" : "#E5EAF1"
                        border.width: 2

                        Column {
                            anchors.left: parent.left
                            anchors.leftMargin: px(22)
                            anchors.right: sessActionsRow.left
                            anchors.rightMargin: px(16)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: px(6)

                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                text: modelData.title || "Study Session"
                                font.family: "Noto Sans SC"
                                font.pixelSize: px(24)
                                color: "#16181D"
                            }

                            Row {
                                spacing: px(14)

                                Text {
                                    text: reviewView.formatSessionSubtitle(modelData)
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(18)
                                    color: "#555E6D"
                                }

                                Text {
                                    visible: modelData.dueCount > 0 || modelData.newCount > 0
                                    text: {
                                        var bits = []
                                        if (modelData.newCount > 0) bits.push(modelData.newCount + " new")
                                        if (modelData.learningCount > 0) bits.push(modelData.learningCount + " learning")
                                        if (modelData.reviewCount > 0) bits.push(modelData.reviewCount + " due")
                                        else if (modelData.dueCount > 0 && modelData.learningCount === 0) bits.push(modelData.dueCount + " due")
                                        return bits.join("  ·  ")
                                    }
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(18)
                                    color: "#1D7BE0"
                                }

                                Text {
                                    visible: modelData.dueCount === 0 && modelData.newCount === 0
                                    text: "Caught up"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(18)
                                    color: "#1F7A4C"
                                }
                            }
                        }

                        Row {
                            id: sessActionsRow
                            anchors.right: parent.right
                            anchors.rightMargin: px(18)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: px(10)

                            Rectangle {
                                width: px(92)
                                height: px(50)
                                radius: px(8)
                                color: "#FFFFFF"
                                border.color: "#CBD4E1"
                                border.width: 2
                                Text {
                                    anchors.centerIn: parent
                                    text: "Cram"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(19)
                                    color: "#555E6D"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !reviewView.loadingSession
                                    onClicked: reviewView.launchSavedSession(modelData.id, "cram", modelData.title)
                                }
                            }

                            Rectangle {
                                width: px(110)
                                height: px(50)
                                radius: px(8)
                                color: (modelData.dueCount > 0 || modelData.newCount > 0) ? "#1D7BE0" : "#E5EAF1"
                                Text {
                                    anchors.centerIn: parent
                                    text: "Study"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(20)
                                    color: (modelData.dueCount > 0 || modelData.newCount > 0) ? "#FFFFFF" : "#555E6D"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !reviewView.loadingSession
                                    onClicked: reviewView.launchSavedSession(modelData.id, "study", modelData.title)
                                }
                            }
                        }
                    }
                }
            }

            // Quick Queue Shortcuts
            Row {
                width: parent.width
                spacing: px(14)

                Repeater {
                    model: [
                        { label: "All Due", mode: "study", src: "all" },
                        { label: "Recent Words", mode: "cram", src: "recent" },
                        { label: "Cram All", mode: "cram", src: "all" }
                    ]
                    delegate: Rectangle {
                        width: (lobbyCol.width - px(28)) / 3
                        height: px(66)
                        radius: px(10)
                        color: "#FFFFFF"
                        border.color: "#CBD4E1"
                        border.width: 2
                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            font.family: "Noto Sans"
                            font.pixelSize: px(21)
                            color: "#16181D"
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: !reviewView.loadingSession
                            onClicked: reviewView.launchSession(modelData.mode, modelData.src, 0, modelData.label)
                        }
                    }
                }
            }

            // Decks list if available
            Column {
                visible: !!(reviewView.summary && reviewView.summary.decks && reviewView.summary.decks.length > 0)
                width: parent.width
                spacing: px(12)

                Text {
                    text: "Decks"
                    font.family: "Noto Sans"
                    font.pixelSize: px(24)
                    color: "#16181D"
                }

                Repeater {
                    model: (reviewView.summary && reviewView.summary.decks) ? reviewView.summary.decks : []
                    delegate: Rectangle {
                        width: lobbyCol.width
                        height: px(78)
                        radius: px(12)
                        color: "#FFFFFF"
                        border.color: "#CBD4E1"
                        border.width: 2

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: px(22)
                            anchors.rightMargin: px(22)
                            spacing: px(14)

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - px(260)
                                elide: Text.ElideRight
                                text: modelData.title
                                font.family: "Noto Sans SC"
                                font.pixelSize: px(23)
                                color: "#16181D"
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: px(230)
                                horizontalAlignment: Text.AlignRight
                                text: modelData.dueCount + " due  ·  " + modelData.newCount + " new"
                                font.family: "Noto Sans"
                                font.pixelSize: px(20)
                                color: modelData.dueCount > 0 ? "#1D7BE0" : "#555E6D"
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: reviewView.launchSession("study", "deck", modelData.deckId, modelData.title)
                        }
                    }
                }
            }
        }
    }

    // === ACTIVE SESSION RUNNER ===
    Item {
        visible: reviewView.inSession && !reviewView.sessionDone
        anchors.fill: parent
        anchors.leftMargin: px(44)
        anchors.rightMargin: px(44)
        anchors.topMargin: px(18)
        anchors.bottomMargin: px(26)

        // Runner top bar with crisp icons
        Item {
            id: runnerHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: px(60)

            Rectangle {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: px(54)
                height: px(50)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                Icon {
                    anchors.centerIn: parent
                    width: px(24)
                    height: px(24)
                    name: "back"
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        reviewView.inSession = false
                        reviewView.refreshSummary(reviewView.effectiveLanguage())
                    }
                }
            }

            Row {
                anchors.centerIn: parent
                spacing: px(14)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: (reviewView.currentIndex + 1) + " / " + (reviewView.cards ? reviewView.cards.length : 0)
                    font.family: "Noto Sans Mono"
                    font.pixelSize: px(22)
                    color: "#16181D"
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: modeBadgeTxt.implicitWidth + px(20)
                    height: px(36)
                    radius: px(8)
                    color: reviewView.sessionMode === "study" ? "#E8F3FF" : "#FFF7E6"
                    border.color: reviewView.sessionMode === "study" ? "#1D7BE0" : "#D48806"
                    border.width: 2
                    Text {
                        id: modeBadgeTxt
                        anchors.centerIn: parent
                        text: reviewView.sessionMode === "study" ? "FSRS" : "Cram"
                        font.family: "Noto Sans"
                        font.pixelSize: px(17)
                        color: reviewView.sessionMode === "study" ? "#1D7BE0" : "#D48806"
                    }
                }
            }

            // Icon toolbar for scratchpad (toggle pad, eraser, undo, clear)
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(8)

                Rectangle {
                    width: px(50)
                    height: px(50)
                    radius: px(10)
                    color: reviewView.scratchpadEnabled ? "#E8F3FF" : "#FFFFFF"
                    border.color: reviewView.scratchpadEnabled ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(24)
                        height: px(24)
                        name: "pad"
                        color: reviewView.scratchpadEnabled ? "#1D7BE0" : "#555E6D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reviewView.scratchpadEnabled = !reviewView.scratchpadEnabled
                    }
                }

                Rectangle {
                    visible: reviewView.scratchpadEnabled && !reviewView.revealed
                    width: px(50)
                    height: px(50)
                    radius: px(10)
                    color: reviewView.manualEraser ? "#D94126" : "#FFFFFF"
                    border.color: reviewView.manualEraser ? "#D94126" : "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(24)
                        height: px(24)
                        name: "eraser"
                        color: reviewView.manualEraser ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reviewView.manualEraser = !reviewView.manualEraser
                    }
                }

                Rectangle {
                    visible: reviewView.scratchpadEnabled && !reviewView.revealed
                    width: px(50)
                    height: px(50)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(24)
                        height: px(24)
                        name: "undo"
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reviewPad.undo()
                    }
                }

                Rectangle {
                    visible: reviewView.scratchpadEnabled && !reviewView.revealed
                    width: px(50)
                    height: px(50)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(24)
                        height: px(24)
                        name: "clear"
                        color: "#D94126"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reviewPad.clear()
                    }
                }
            }
        }

        // Card stage (Front + optional scratchpad; when flipped, expands into full rich scrollable card back!)
        Column {
            id: cardBody
            anchors.top: runnerHeader.bottom
            anchors.topMargin: px(18)
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: bottomActionBar.top
            anchors.bottomMargin: px(20)
            spacing: px(18)

            property var card: reviewView.currentCard()
            property var fallbackDet: reviewView.cardRichFallback(card)
            property bool isReverse: !!(card && card.direction === "reverse")

            // === CARD FRONT (shown before flipping) ===
            Rectangle {
                id: frontBox
                visible: !reviewView.revealed
                width: parent.width
                height: reviewView.scratchpadEnabled ? px(360) : parent.height
                radius: px(14)
                color: "#F8FAFC"
                border.color: "#CBD4E1"
                border.width: 2

                Column {
                    anchors.centerIn: parent
                    width: parent.width - px(64)
                    spacing: px(16)

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: cardBody.isReverse ? "Recall word" : "Recall meaning"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        color: "#1D7BE0"
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: cardBody.card
                            ? (cardBody.isReverse
                                ? (cardBody.card.translation || cardBody.card.text)
                                : cardBody.card.text)
                            : ""
                        font.family: "Noto Sans SC"
                        font.pixelSize: cardBody.isReverse ? px(42) : px(76)
                        color: "#16181D"
                    }

                    // Context clue sentence on front (masked in reverse mode)
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        visible: !!(cardBody.card && cardBody.card.sourceSentence && cardBody.card.sourceSentence.text)
                        text: (cardBody.card && cardBody.card.sourceSentence)
                            ? (cardBody.isReverse
                                ? reviewView.maskWordInSentence(cardBody.card.sourceSentence.text, cardBody.card.text)
                                : cardBody.card.sourceSentence.text)
                            : ""
                        font.family: "Noto Sans SC"
                        font.pixelSize: px(24)
                        color: "#555E6D"
                    }
                }
            }

            // Optional scratchpad on front side
            WritingCanvas {
                id: reviewPad
                appRoot: reviewView.appRoot
                visible: reviewView.scratchpadEnabled && !reviewView.revealed
                width: parent.width
                height: Math.max(px(260), parent.height - frontBox.height - px(18))
                guideType: "lined"
                penWidth: px(5)
                manualEraser: reviewView.manualEraser
            }

            // === RICH SCROLLABLE CARD BACK (shown when flipped!) ===
            Rectangle {
                visible: reviewView.revealed
                width: parent.width
                height: parent.height
                radius: px(14)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                clip: true

                Flickable {
                    id: cardBackFlick
                    anchors.fill: parent
                    anchors.margins: px(28)
                    contentWidth: width
                    contentHeight: backCol.implicitHeight + px(24)
                    clip: true

                    Column {
                        id: backCol
                        width: cardBackFlick.width
                        spacing: px(18)

                        property var card: cardBody.card
                        property var det: cardBody.fallbackDet
                        property var defs: {
                            if (card && card.definitions && card.definitions.length > 0) return card.definitions
                            if (det && det.definitions && det.definitions.length > 0) return det.definitions
                            if (card && card.translation) return [card.translation]
                            return []
                        }
                        property var posList: (card && card.partOfSpeech && card.partOfSpeech.length > 0)
                            ? card.partOfSpeech
                            : ((det && det.partOfSpeech) ? det.partOfSpeech : [])
                        property var tagsList: (card && card.systemTags && card.systemTags.length > 0)
                            ? card.systemTags
                            : ((det && det.systemTags) ? det.systemTags : [])
                        property var rankVal: (card && card.rank) ? card.rank : ((det && det.rank) ? det.rank : null)
                        property var examplesList: (card && card.examples && card.examples.length > 0)
                            ? card.examples
                            : ((det && det.examples) ? det.examples : [])
                        property var charInfo: (card && card.characterInfo)
                            ? card.characterInfo
                            : ((det && det.characterInfo) ? det.characterInfo : null)
                        property string cardNotes: (card && card.notes && card.notes.length > 0)
                            ? card.notes
                            : ((det && det.notes) ? det.notes : "")

                        // Headword + Other forms + Readings
                        Column {
                            width: parent.width
                            spacing: px(6)

                            Flow {
                                width: parent.width
                                spacing: px(14)

                                Text {
                                    text: backCol.card ? (backCol.card.text || "") : ""
                                    font.family: "Noto Sans SC"
                                    font.pixelSize: px(58)
                                    color: "#16181D"
                                }

                                Text {
                                    visible: !!(backCol.card && backCol.card.otherForms && backCol.card.otherForms.length > 0)
                                    text: (backCol.card && backCol.card.otherForms && backCol.card.otherForms.length > 0)
                                        ? ("[" + backCol.card.otherForms.join(", ") + "]")
                                        : ""
                                    font.family: "Noto Sans SC"
                                    font.pixelSize: px(32)
                                    color: "#555E6D"
                                }
                            }

                            Text {
                                visible: !!(backCol.card && backCol.card.reading) || !!(backCol.det && backCol.det.reading)
                                width: parent.width
                                wrapMode: Text.WordWrap
                                text: {
                                    var mainR = (backCol.card && backCol.card.reading)
                                        ? backCol.card.reading
                                        : ((backCol.det && backCol.det.reading) ? backCol.det.reading : "")
                                    var alts = (backCol.card && backCol.card.alternativeReadings && backCol.card.alternativeReadings.length > 0)
                                        ? backCol.card.alternativeReadings
                                        : ((backCol.det && backCol.det.alternativeReadings) ? backCol.det.alternativeReadings : [])
                                    if (alts && alts.length > 0) {
                                        return mainR + "   /   " + alts.slice(0, 3).join(", ")
                                    }
                                    return mainR
                                }
                                font.family: "Noto Sans"
                                font.pixelSize: px(28)
                                color: "#1D7BE0"
                            }

                            // Badges: Rank, HSK/JLPT tags, POS, FSRS stats
                            Flow {
                                width: parent.width
                                spacing: px(8)

                                Rectangle {
                                    visible: !!(backCol.rankVal)
                                    width: cRankTxt.implicitWidth + px(16)
                                    height: px(32)
                                    radius: px(6)
                                    color: "#F0F4F9"
                                    Text {
                                        id: cRankTxt
                                        anchors.centerIn: parent
                                        text: backCol.rankVal ? ("#" + backCol.rankVal) : ""
                                        font.family: "Noto Sans Mono"
                                        font.pixelSize: px(17)
                                        color: "#16181D"
                                    }
                                }

                                Repeater {
                                    model: backCol.tagsList
                                    delegate: Rectangle {
                                        width: cTagTxt.implicitWidth + px(16)
                                        height: px(32)
                                        radius: px(6)
                                        color: "#E8F3FF"
                                        Text {
                                            id: cTagTxt
                                            anchors.centerIn: parent
                                            text: modelData
                                            font.family: "Noto Sans"
                                            font.pixelSize: px(17)
                                            color: "#1D7BE0"
                                        }
                                    }
                                }

                                Repeater {
                                    model: backCol.posList
                                    delegate: Rectangle {
                                        width: cPosTxt.implicitWidth + px(16)
                                        height: px(32)
                                        radius: px(6)
                                        color: "#F5F7FA"
                                        border.color: "#CBD4E1"
                                        border.width: 1
                                        Text {
                                            id: cPosTxt
                                            anchors.centerIn: parent
                                            text: modelData
                                            font.family: "Noto Sans"
                                            font.pixelSize: px(17)
                                            color: "#555E6D"
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: reviewView.formatFsrsBadge(backCol.card).length > 0
                                    width: fsrsBadgeTxt.implicitWidth + px(18)
                                    height: px(32)
                                    radius: px(6)
                                    color: "#EEF9F3"
                                    Text {
                                        id: fsrsBadgeTxt
                                        anchors.centerIn: parent
                                        text: reviewView.formatFsrsBadge(backCol.card)
                                        font.family: "Noto Sans"
                                        font.pixelSize: px(16)
                                        color: "#1F7A4C"
                                    }
                                }
                            }
                        }

                        // Definitions block
                        Column {
                            visible: backCol.defs.length > 0
                            width: parent.width
                            spacing: px(8)

                            Text {
                                text: "MEANING"
                                font.family: "Noto Sans"
                                font.pixelSize: px(16)
                                color: "#555E6D"
                            }

                            Repeater {
                                model: backCol.defs
                                delegate: Text {
                                    width: backCol.width
                                    wrapMode: Text.WordWrap
                                    text: (backCol.defs.length > 1 ? ((index + 1) + ".  ") : "") + modelData
                                    font.family: "Noto Sans"
                                    font.pixelSize: index === 0 ? px(30) : px(24)
                                    lineHeight: 1.25
                                    color: index === 0 ? "#16181D" : "#384152"
                                }
                            }
                        }

                        // Source sentence (where you encountered this word)
                        Rectangle {
                            visible: !!(backCol.card && backCol.card.sourceSentence && backCol.card.sourceSentence.text)
                            width: parent.width
                            height: srcCol.implicitHeight + px(24)
                            radius: px(10)
                            color: "#F8FAFC"

                            Column {
                                id: srcCol
                                anchors.fill: parent
                                anchors.margins: px(12)
                                spacing: px(6)

                                Text {
                                    text: "FROM YOUR READING"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(15)
                                    color: "#1D7BE0"
                                }
                                Text {
                                    width: parent.width
                                    wrapMode: Text.WordWrap
                                    text: (backCol.card && backCol.card.sourceSentence) ? backCol.card.sourceSentence.text : ""
                                    font.family: "Noto Sans SC"
                                    font.pixelSize: px(26)
                                    lineHeight: 1.3
                                    color: "#16181D"
                                }
                                Text {
                                    visible: !!(backCol.card && backCol.card.sourceSentence && backCol.card.sourceSentence.translation)
                                    width: parent.width
                                    wrapMode: Text.WordWrap
                                    text: (backCol.card && backCol.card.sourceSentence && backCol.card.sourceSentence.translation)
                                        ? backCol.card.sourceSentence.translation
                                        : ""
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(21)
                                    color: "#555E6D"
                                }
                            }
                        }

                        // Dictionary Example Sentences
                        Column {
                            visible: backCol.examplesList.length > 0
                            width: parent.width
                            spacing: px(10)

                            Text {
                                text: "EXAMPLES"
                                font.family: "Noto Sans"
                                font.pixelSize: px(16)
                                color: "#555E6D"
                            }

                            Repeater {
                                model: backCol.examplesList
                                delegate: Column {
                                    width: backCol.width
                                    spacing: px(4)

                                    Text {
                                        width: parent.width
                                        wrapMode: Text.WordWrap
                                        text: modelData.text || ""
                                        font.family: "Noto Sans SC"
                                        font.pixelSize: px(24)
                                        color: "#16181D"
                                    }
                                    Text {
                                        visible: !!(modelData.reading && modelData.reading.length > 0)
                                        width: parent.width
                                        wrapMode: Text.WordWrap
                                        text: modelData.reading || ""
                                        font.family: "Noto Sans"
                                        font.pixelSize: px(18)
                                        color: "#1D7BE0"
                                    }
                                    Text {
                                        width: parent.width
                                        wrapMode: Text.WordWrap
                                        text: modelData.translation || ""
                                        font.family: "Noto Sans"
                                        font.pixelSize: px(20)
                                        color: "#555E6D"
                                    }
                                }
                            }
                        }

                        // Character Breakdown (CJK)
                        Column {
                            visible: !!(backCol.charInfo)
                            width: parent.width
                            spacing: px(8)

                            Text {
                                text: "CHARACTER BREAKDOWN"
                                font.family: "Noto Sans"
                                font.pixelSize: px(16)
                                color: "#555E6D"
                            }

                            Row {
                                visible: !!(backCol.charInfo && (backCol.charInfo.radical || backCol.charInfo.strokeCount))
                                spacing: px(16)

                                Text {
                                    visible: !!(backCol.charInfo && backCol.charInfo.radical)
                                    text: "Radical: " + (backCol.charInfo && backCol.charInfo.radical ? backCol.charInfo.radical : "")
                                    font.family: "Noto Sans SC"
                                    font.pixelSize: px(22)
                                    color: "#16181D"
                                }
                                Text {
                                    visible: !!(backCol.charInfo && backCol.charInfo.strokeCount)
                                    text: (backCol.charInfo && backCol.charInfo.strokeCount ? backCol.charInfo.strokeCount : 0) + " strokes"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(20)
                                    color: "#555E6D"
                                }
                            }

                            Text {
                                visible: !!(backCol.charInfo && backCol.charInfo.hint)
                                width: parent.width
                                wrapMode: Text.WordWrap
                                text: (backCol.charInfo && backCol.charInfo.hint) ? backCol.charInfo.hint : ""
                                font.family: "Noto Sans"
                                font.pixelSize: px(21)
                                color: "#16181D"
                            }

                            Repeater {
                                model: (backCol.charInfo && backCol.charInfo.components) ? backCol.charInfo.components : []
                                delegate: Row {
                                    width: backCol.width
                                    spacing: px(10)
                                    Text {
                                        text: modelData.character || ""
                                        font.family: "Noto Sans SC"
                                        font.pixelSize: px(25)
                                        color: "#1D7BE0"
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - px(52)
                                        wrapMode: Text.WordWrap
                                        text: {
                                            var t = (modelData.types && modelData.types.length > 0) ? ("[" + modelData.types.join(", ") + "] ") : ""
                                            return t + (modelData.hint || "")
                                        }
                                        font.family: "Noto Sans"
                                        font.pixelSize: px(20)
                                        color: "#555E6D"
                                    }
                                }
                            }
                        }

                        // Personal Note
                        Rectangle {
                            visible: backCol.cardNotes.length > 0
                            width: parent.width
                            height: noteBackCol.implicitHeight + px(22)
                            radius: px(10)
                            color: "#FFF9EC"

                            Column {
                                id: noteBackCol
                                anchors.fill: parent
                                anchors.margins: px(12)
                                spacing: px(4)

                                Text {
                                    text: "YOUR NOTE"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(15)
                                    color: "#D48806"
                                }
                                Text {
                                    width: parent.width
                                    wrapMode: Text.WordWrap
                                    text: backCol.cardNotes
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(21)
                                    color: "#16181D"
                                }
                            }
                        }
                    }
                }
            }
        }

        // Bottom Reveal / FSRS Rating Bar
        Item {
            id: bottomActionBar
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: px(96)

            Rectangle {
                visible: !reviewView.revealed
                anchors.fill: parent
                radius: px(12)
                color: "#1D7BE0"
                Text {
                    anchors.centerIn: parent
                    text: "Show Answer"
                    font.family: "Noto Sans"
                    font.pixelSize: px(29)
                    color: "#FFFFFF"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: reviewView.revealCurrentCard()
                }
            }

            Row {
                visible: reviewView.revealed
                anchors.fill: parent
                spacing: px(14)

                Repeater {
                    model: [
                        { id: "again", label: "Again", bg: "#FFECE8", fg: "#D94126" },
                        { id: "hard", label: "Hard", bg: "#FFF7E6", fg: "#D48806" },
                        { id: "good", label: "Good", bg: "#E8F3FF", fg: "#1D7BE0" },
                        { id: "easy", label: "Easy", bg: "#E8F7EF", fg: "#1F7A4C" }
                    ]
                    delegate: Rectangle {
                        width: (bottomActionBar.width - px(42)) / 4
                        height: bottomActionBar.height
                        radius: px(12)
                        color: modelData.bg
                        border.color: modelData.fg
                        border.width: 2

                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            font.family: "Noto Sans"
                            font.pixelSize: px(26)
                            color: modelData.fg
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: reviewView.rateCard(modelData.id)
                        }
                    }
                }
            }
        }
    }

    // === SESSION COMPLETE ===
    Column {
        visible: reviewView.inSession && reviewView.sessionDone
        anchors.centerIn: parent
        width: Math.min(parent.width - px(96), px(640))
        spacing: px(22)

        Image {
            anchors.horizontalCenter: parent.horizontalCenter
            width: px(92)
            height: px(92)
            source: "../assets/logo.png"
            fillMode: Image.PreserveAspectFit
            smooth: true
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "Session Complete"
            font.family: "EB Garamond"
            font.pixelSize: px(50)
            color: "#16181D"
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "You reviewed " + reviewView.completedCount + " cards. Your Lexirise FSRS schedule has been updated."
            wrapMode: Text.WordWrap
            font.family: "Noto Sans"
            font.pixelSize: px(22)
            color: "#555E6D"
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: px(300)
            height: px(76)
            radius: px(12)
            color: "#1D7BE0"
            Text {
                anchors.centerIn: parent
                text: "Back to Review"
                font.family: "Noto Sans"
                font.pixelSize: px(24)
                color: "#FFFFFF"
            }
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    reviewView.inSession = false
                    reviewView.sessionDone = false
                    reviewView.refreshSummary(reviewView.effectiveLanguage())
                }
            }
        }
    }
}
