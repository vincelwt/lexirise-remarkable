import QtQuick 2.5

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
    property var cards: []
    property int currentIndex: 0
    property bool revealed: false
    property bool scratchpadEnabled: true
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

    function launchSession(mode, sourceType, deckId) {
        if (!appRoot) return
        loadingSession = true
        emptyNotice = ""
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

    function onSessionLoaded(payload) {
        loadingSession = false
        if (!payload || !payload.cards || payload.cards.length === 0) {
            inSession = false
            sessionDone = false
            emptyNotice = (payload && payload.emptyMessage)
                ? payload.emptyMessage
                : "All caught up for this queue. Try Recent Words or Cram to keep reviewing."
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

        // In cram mode, "again" re-queues at the end of the session so you practice it again.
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

    // === LOBBY VIEW ===
    Flickable {
        visible: !reviewView.inSession
        anchors.fill: parent
        anchors.leftMargin: px(48)
        anchors.rightMargin: px(48)
        anchors.topMargin: px(28)
        anchors.bottomMargin: px(32)
        contentWidth: width
        contentHeight: lobbyCol.implicitHeight + px(40)
        clip: true

        Column {
            id: lobbyCol
            width: parent.width
            spacing: px(32)

            // Title + Language pills
            Row {
                width: parent.width
                spacing: px(20)

                Column {
                    width: parent.width - langRow.width - px(20)
                    spacing: px(6)

                    Text {
                        text: "Spaced Repetition Review"
                        font.family: "EB Garamond"
                        font.pixelSize: px(46)
                        font.bold: true
                        color: "#16181D"
                    }
                    Text {
                        text: "Reviews sync directly with your Lexirise FSRS schedule and streaks."
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        color: "#555E6D"
                    }
                }

                Row {
                    id: langRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: px(10)

                    Repeater {
                        model: reviewView.languageList()
                        delegate: Rectangle {
                            property bool active: reviewView.effectiveLanguage() === modelData
                            width: px(86)
                            height: px(56)
                            radius: px(10)
                            color: active ? "#1D7BE0" : "#F5F7FA"
                            border.color: active ? "#1D7BE0" : "#CBD4E1"
                            border.width: 2

                            Text {
                                anchors.centerIn: parent
                                text: reviewView.langLabel(modelData)
                                font.family: "Noto Sans"
                                font.pixelSize: px(22)
                                font.bold: true
                                color: active ? "#FFFFFF" : "#16181D"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: reviewView.refreshSummary(modelData)
                            }
                        }
                    }
                }
            }

            // Live SRS metrics row
            Row {
                width: parent.width
                spacing: px(20)

                Rectangle {
                    width: (parent.width - px(40)) / 3
                    height: px(140)
                    radius: px(14)
                    color: "#E8F3FF"
                    border.color: "#1D7BE0"
                    border.width: 2

                    Column {
                        anchors.centerIn: parent
                        spacing: px(6)
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: reviewView.summary ? String(reviewView.summary.dueCount) : "-"
                            font.family: "Noto Sans"
                            font.pixelSize: px(52)
                            font.bold: true
                            color: "#1D7BE0"
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Due Now"
                            font.family: "Noto Sans"
                            font.pixelSize: px(22)
                            font.bold: true
                            color: "#16181D"
                        }
                    }
                }

                Rectangle {
                    width: (parent.width - px(40)) / 3
                    height: px(140)
                    radius: px(14)
                    color: "#FFF7E6"
                    border.color: "#D48806"
                    border.width: 2

                    Column {
                        anchors.centerIn: parent
                        spacing: px(6)
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: reviewView.summary ? String(reviewView.summary.todayNewCount) : "-"
                            font.family: "Noto Sans"
                            font.pixelSize: px(52)
                            font.bold: true
                            color: "#D48806"
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "New Today"
                            font.family: "Noto Sans"
                            font.pixelSize: px(22)
                            font.bold: true
                            color: "#16181D"
                        }
                    }
                }

                Rectangle {
                    width: (parent.width - px(40)) / 3
                    height: px(140)
                    radius: px(14)
                    color: "#E8F7EF"
                    border.color: "#1F7A4C"
                    border.width: 2

                    Column {
                        anchors.centerIn: parent
                        spacing: px(6)
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: reviewView.summary ? String(reviewView.summary.reviewedToday) : "-"
                            font.family: "Noto Sans"
                            font.pixelSize: px(52)
                            font.bold: true
                            color: "#1F7A4C"
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Reviewed Today"
                            font.family: "Noto Sans"
                            font.pixelSize: px(22)
                            font.bold: true
                            color: "#16181D"
                        }
                    }
                }
            }

            // Primary Launch Actions
            Column {
                width: parent.width
                spacing: px(16)

                Rectangle {
                    width: parent.width
                    height: px(96)
                    radius: px(14)
                    color: "#1D7BE0"
                    border.color: "#1D7BE0"
                    border.width: 2

                    Text {
                        anchors.centerIn: parent
                        text: reviewView.loadingSession
                            ? "Starting session..."
                            : ("Study Today (" + (reviewView.summary ? reviewView.summary.todayCardCount : 0) + " cards)")
                        font.family: "Noto Sans"
                        font.pixelSize: px(30)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: !reviewView.loadingSession
                        onClicked: reviewView.launchSession("study", "today", 0)
                    }
                }

                Row {
                    width: parent.width
                    spacing: px(16)

                    Rectangle {
                        width: (parent.width - px(32)) / 3
                        height: px(82)
                        radius: px(12)
                        color: "#FFFFFF"
                        border.color: "#16181D"
                        border.width: 2
                        Text {
                            anchors.centerIn: parent
                            text: "All Due (SRS)"
                            font.family: "Noto Sans"
                            font.pixelSize: px(24)
                            font.bold: true
                            color: "#16181D"
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: !reviewView.loadingSession
                            onClicked: reviewView.launchSession("study", "all", 0)
                        }
                    }

                    Rectangle {
                        width: (parent.width - px(32)) / 3
                        height: px(82)
                        radius: px(12)
                        color: "#FFFFFF"
                        border.color: "#16181D"
                        border.width: 2
                        Text {
                            anchors.centerIn: parent
                            text: "Recent Words"
                            font.family: "Noto Sans"
                            font.pixelSize: px(24)
                            font.bold: true
                            color: "#16181D"
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: !reviewView.loadingSession
                            onClicked: reviewView.launchSession("cram", "recent", 0)
                        }
                    }

                    Rectangle {
                        width: (parent.width - px(32)) / 3
                        height: px(82)
                        radius: px(12)
                        color: "#FFFFFF"
                        border.color: "#16181D"
                        border.width: 2
                        Text {
                            anchors.centerIn: parent
                            text: "Cram All"
                            font.family: "Noto Sans"
                            font.pixelSize: px(24)
                            font.bold: true
                            color: "#16181D"
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: !reviewView.loadingSession
                            onClicked: reviewView.launchSession("cram", "all", 0)
                        }
                    }
                }
            }

            // Stylus scratchpad option + Refresh
            Row {
                width: parent.width
                spacing: px(16)

                Rectangle {
                    width: px(320)
                    height: px(64)
                    radius: px(10)
                    color: reviewView.scratchpadEnabled ? "#E8F3FF" : "#F5F7FA"
                    border.color: reviewView.scratchpadEnabled ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2

                    Text {
                        anchors.centerIn: parent
                        text: "Writing Scratchpad: " + (reviewView.scratchpadEnabled ? "On" : "Off")
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        font.bold: true
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reviewView.scratchpadEnabled = !reviewView.scratchpadEnabled
                    }
                }

                Rectangle {
                    width: px(180)
                    height: px(64)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2

                    Text {
                        anchors.centerIn: parent
                        text: reviewView.loadingSummary ? "Loading..." : "Refresh"
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reviewView.refreshSummary(reviewView.effectiveLanguage())
                    }
                }
            }

            // Empty notice
            Rectangle {
                visible: reviewView.emptyNotice.length > 0
                width: parent.width
                height: emptyText.implicitHeight + px(32)
                radius: px(12)
                color: "#FFF7E6"
                border.color: "#D48806"
                border.width: 2

                Text {
                    id: emptyText
                    anchors.fill: parent
                    anchors.margins: px(16)
                    wrapMode: Text.WordWrap
                    text: reviewView.emptyNotice
                    font.family: "Noto Sans"
                    font.pixelSize: px(23)
                    color: "#16181D"
                }
            }

            // Decks list if available
            Column {
                visible: !!(reviewView.summary && reviewView.summary.decks && reviewView.summary.decks.length > 0)
                width: parent.width
                spacing: px(12)

                Text {
                    text: "Your Decks"
                    font.family: "Noto Sans"
                    font.pixelSize: px(26)
                    font.bold: true
                    color: "#16181D"
                }

                Repeater {
                    model: (reviewView.summary && reviewView.summary.decks) ? reviewView.summary.decks : []
                    delegate: Rectangle {
                        width: lobbyCol.width
                        height: px(82)
                        radius: px(12)
                        color: "#FFFFFF"
                        border.color: "#CBD4E1"
                        border.width: 2

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: px(24)
                            anchors.rightMargin: px(24)
                            spacing: px(16)

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - px(280)
                                elide: Text.ElideRight
                                text: modelData.title
                                font.family: "Noto Sans"
                                font.pixelSize: px(25)
                                font.bold: true
                                color: "#16181D"
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: px(250)
                                horizontalAlignment: Text.AlignRight
                                text: modelData.dueCount + " due  ·  " + modelData.newCount + " new"
                                font.family: "Noto Sans"
                                font.pixelSize: px(22)
                                color: modelData.dueCount > 0 ? "#1D7BE0" : "#555E6D"
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: reviewView.launchSession("study", "deck", modelData.deckId)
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
        anchors.leftMargin: px(48)
        anchors.rightMargin: px(48)
        anchors.topMargin: px(20)
        anchors.bottomMargin: px(32)

        // Runner top strip
        Item {
            id: runnerHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: px(68)

            Rectangle {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: px(140)
                height: px(56)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "< Exit"
                    font.family: "Noto Sans"
                    font.pixelSize: px(23)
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
                spacing: px(16)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Card " + (reviewView.currentIndex + 1) + " of " + (reviewView.cards ? reviewView.cards.length : 0)
                    font.family: "Noto Sans"
                    font.pixelSize: px(25)
                    font.bold: true
                    color: "#16181D"
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(110)
                    height: px(40)
                    radius: px(8)
                    color: reviewView.sessionMode === "study" ? "#E8F3FF" : "#FFF7E6"
                    border.color: reviewView.sessionMode === "study" ? "#1D7BE0" : "#D48806"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: reviewView.sessionMode === "study" ? "FSRS" : "Cram"
                        font.family: "Noto Sans"
                        font.pixelSize: px(19)
                        font.bold: true
                        color: reviewView.sessionMode === "study" ? "#1D7BE0" : "#D48806"
                    }
                }
            }

            Row {
                visible: reviewView.scratchpadEnabled
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(10)

                Rectangle {
                    width: px(104)
                    height: px(52)
                    radius: px(10)
                    color: "#F5F7FA"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Undo"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reviewPad.undo()
                    }
                }
                Rectangle {
                    width: px(104)
                    height: px(52)
                    radius: px(10)
                    color: "#F5F7FA"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Clear"
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: reviewPad.clear()
                    }
                }
            }
        }

        // Card content body
        Column {
            id: cardBody
            anchors.top: runnerHeader.bottom
            anchors.topMargin: px(24)
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: bottomActionBar.top
            anchors.bottomMargin: px(24)
            spacing: px(22)

            // Prompt display
            Rectangle {
                id: promptBox
                width: parent.width
                height: reviewView.scratchpadEnabled ? px(360) : (parent.height - px(10))
                radius: px(16)
                color: "#F8FAFC"
                border.color: "#CBD4E1"
                border.width: 2

                Column {
                    id: promptContent
                    anchors.centerIn: parent
                    width: parent.width - px(64)
                    spacing: px(16)

                    property var card: reviewView.currentCard()
                    property bool isReverse: !!(card && card.direction === "reverse")

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: promptContent.isReverse ? "Recall word" : "Recall meaning"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: true
                        color: "#1D7BE0"
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: promptContent.card
                            ? (promptContent.isReverse
                                ? (promptContent.card.translation || promptContent.card.text)
                                : promptContent.card.text)
                            : ""
                        font.family: "Noto Sans SC"
                        font.pixelSize: promptContent.isReverse ? px(44) : px(72)
                        font.bold: true
                        color: "#16181D"
                    }

                    // Revealed reading + meaning/word
                    Column {
                        visible: reviewView.revealed && !!promptContent.card
                        width: parent.width
                        spacing: px(10)

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            visible: !!(promptContent.card && promptContent.card.reading)
                            text: (promptContent.card && promptContent.card.reading) ? promptContent.card.reading : ""
                            font.family: "Noto Sans"
                            font.pixelSize: px(28)
                            color: "#1D7BE0"
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: promptContent.card
                                ? (promptContent.isReverse
                                    ? promptContent.card.text
                                    : (promptContent.card.translation || "(No saved meaning)"))
                                : ""
                            font.family: "Noto Sans SC"
                            font.pixelSize: promptContent.isReverse ? px(56) : px(34)
                            font.bold: true
                            color: "#1F7A4C"
                        }
                    }

                    // Context sentence
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        visible: !!(promptContent.card && promptContent.card.sourceSentence && promptContent.card.sourceSentence.text)
                        text: (promptContent.card && promptContent.card.sourceSentence)
                            ? ((promptContent.isReverse && !reviewView.revealed)
                                ? reviewView.maskWordInSentence(promptContent.card.sourceSentence.text, promptContent.card.text)
                                : promptContent.card.sourceSentence.text)
                            : ""
                        font.family: "Noto Sans SC"
                        font.pixelSize: px(24)
                        color: "#555E6D"
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        visible: reviewView.revealed && !!(promptContent.card && promptContent.card.sourceSentence && promptContent.card.sourceSentence.translation)
                        text: (promptContent.card && promptContent.card.sourceSentence && promptContent.card.sourceSentence.translation)
                            ? promptContent.card.sourceSentence.translation
                            : ""
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#555E6D"
                    }
                }
            }

            // Optional stylus scratchpad
            WritingCanvas {
                id: reviewPad
                appRoot: reviewView.appRoot
                visible: reviewView.scratchpadEnabled
                width: parent.width
                height: Math.max(px(260), parent.height - promptBox.height - px(26))
                guideType: "lined"
                penWidth: px(5)
            }
        }

        // Bottom Reveal / FSRS Rating Bar
        Item {
            id: bottomActionBar
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: px(102)

            Rectangle {
                visible: !reviewView.revealed
                anchors.fill: parent
                radius: px(14)
                color: "#1D7BE0"
                Text {
                    anchors.centerIn: parent
                    text: "Show Answer"
                    font.family: "Noto Sans"
                    font.pixelSize: px(32)
                    font.bold: true
                    color: "#FFFFFF"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: reviewView.revealed = true
                }
            }

            Row {
                visible: reviewView.revealed
                anchors.fill: parent
                spacing: px(16)

                Repeater {
                    model: [
                        { id: "again", label: "Again", bg: "#FFECE8", fg: "#D94126" },
                        { id: "hard", label: "Hard", bg: "#FFF7E6", fg: "#D48806" },
                        { id: "good", label: "Good", bg: "#E8F3FF", fg: "#1D7BE0" },
                        { id: "easy", label: "Easy", bg: "#E8F7EF", fg: "#1F7A4C" }
                    ]
                    delegate: Rectangle {
                        width: (bottomActionBar.width - px(48)) / 4
                        height: bottomActionBar.height
                        radius: px(14)
                        color: modelData.bg
                        border.color: modelData.fg
                        border.width: 3

                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            font.family: "Noto Sans"
                            font.pixelSize: px(28)
                            font.bold: true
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
        spacing: px(24)

        Image {
            anchors.horizontalCenter: parent.horizontalCenter
            width: px(96)
            height: px(96)
            source: "../assets/logo.png"
            fillMode: Image.PreserveAspectFit
            smooth: true
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "Session Complete"
            font.family: "EB Garamond"
            font.pixelSize: px(54)
            font.bold: true
            color: "#16181D"
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "You reviewed " + reviewView.completedCount + " cards. Your Lexirise FSRS schedule has been updated."
            wrapMode: Text.WordWrap
            font.family: "Noto Sans"
            font.pixelSize: px(24)
            color: "#555E6D"
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: px(320)
            height: px(84)
            radius: px(14)
            color: "#1D7BE0"
            Text {
                anchors.centerIn: parent
                text: "Back to Review"
                font.family: "Noto Sans"
                font.pixelSize: px(26)
                font.bold: true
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
