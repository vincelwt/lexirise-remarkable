import QtQuick 2.5

Rectangle {
    id: wordView
    property var appRoot
    color: "#FFFFFF"

    property string selectedLanguage: ""
    // "srs" (real FSRS reverse recall) | "drill" (cram recent/learning words)
    property string practiceMode: "srs"
    property bool loading: false
    property string sessionId: ""
    property string sessionMode: "study"
    property var cards: []
    property int currentIndex: 0
    property bool checked: false
    property bool showReadingHint: false
    property bool showGhostTrace: false
    property bool finished: false
    property int practicedCount: 0
    property double wordStartedMs: 0
    property string emptyMessage: ""
    property int penThickness: 5
    property bool manualEraser: false

    function px(v) { return appRoot ? appRoot.px(v) : v }

    function languageList() {
        if (appRoot && appRoot.config && appRoot.config.userLanguages && appRoot.config.userLanguages.length > 0) {
            return appRoot.config.userLanguages
        }
        return ["zh", "ja", "ko"]
    }

    function effectiveLanguage() {
        if (selectedLanguage.length > 0) return selectedLanguage
        if (appRoot && appRoot.config && appRoot.config.activeLanguage && appRoot.config.activeLanguage.length > 0) {
            return appRoot.config.activeLanguage
        }
        var langs = languageList()
        return langs.length > 0 ? langs[0] : "zh"
    }

    function currentCard() {
        if (!cards || currentIndex < 0 || currentIndex >= cards.length) return null
        return cards[currentIndex]
    }

    function clozeSentence(card) {
        if (!card || !card.sourceSentence || !card.sourceSentence.text) return ""
        var text = card.sourceSentence.text
        if (checked) return text
        if (card.text && card.text.length > 0) {
            return text.split(card.text).join("_____")
        }
        return text
    }

    function startPractice(lang, mode, customVocabIds) {
        if (!appRoot) return
        if (lang && lang.length > 0) selectedLanguage = lang
        if (mode && mode.length > 0) practiceMode = mode
        loading = true
        finished = false
        checked = false
        showReadingHint = false
        showGhostTrace = false
        emptyMessage = ""

        var req = {
            purpose: "word_practice",
            language: effectiveLanguage(),
            directions: ["reverse"],
            unitType: "word",
            limit: 20
        }

        if (customVocabIds && customVocabIds.length > 0) {
            req.mode = "cram"
            req.sourceType = "vocabulary"
            req.vocabularyIds = customVocabIds
            practiceMode = "drill"
        } else if (practiceMode === "srs") {
            req.mode = "study"
            req.sourceType = "all"
        } else {
            req.mode = "cram"
            req.sourceType = "recent"
            req.proficiency = [1, 2, 3]
        }

        appRoot.startStudySession(req)
    }

    function onSessionLoaded(payload) {
        loading = false
        if (!payload || !payload.cards || payload.cards.length === 0) {
            cards = []
            sessionId = ""
            emptyMessage = (payload && payload.emptyMessage)
                ? payload.emptyMessage
                : (practiceMode === "srs"
                    ? "All caught up on SRS writing recall! Switch to Writing Drill to practice recent words anytime."
                    : "No saved words found in this language yet.")
            return
        }
        sessionId = payload.sessionId || ""
        sessionMode = payload.mode || "study"
        cards = payload.cards
        currentIndex = 0
        practicedCount = 0
        checked = false
        showReadingHint = false
        showGhostTrace = false
        finished = false
        emptyMessage = ""
        wordStartedMs = Date.now()
        wordPad.clear()
    }

    function submitGrade(rating) {
        var card = currentCard()
        if (!card || !appRoot) return
        var elapsed = Math.max(0, Math.round(Date.now() - wordStartedMs))
        var reviewId = "rm-wp-" + Date.now() + "-" + currentIndex + "-" + card.vocabularyId

        if (sessionId.length > 0 && sessionMode === "study") {
            appRoot.submitStudyReview({
                sessionId: sessionId,
                reviewId: reviewId,
                vocabularyId: card.vocabularyId,
                direction: card.direction || "reverse",
                rating: rating,
                durationMs: elapsed
            })
        }

        practicedCount = practicedCount + 1
        wordPad.clear()
        checked = false
        showReadingHint = false
        showGhostTrace = false

        if (sessionMode === "cram" && rating === "again") {
            var nextCards = cards.slice(0)
            nextCards.push(card)
            cards = nextCards
        }

        if (currentIndex + 1 < cards.length) {
            currentIndex = currentIndex + 1
            wordStartedMs = Date.now()
        } else {
            finished = true
        }
    }

    onVisibleChanged: {
        if (visible && (!cards || cards.length === 0) && !loading && !finished) {
            startPractice("", practiceMode, null)
        }
    }

    Column {
        anchors.fill: parent
        anchors.leftMargin: px(48)
        anchors.rightMargin: px(48)
        anchors.topMargin: px(20)
        anchors.bottomMargin: px(32)
        spacing: px(22)

        // Top Mode & Language controls
        Item {
            width: parent.width
            height: px(64)

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(10)

                Repeater {
                    model: wordView.languageList()
                    delegate: Rectangle {
                        property bool active: wordView.effectiveLanguage() === modelData
                        width: px(78)
                        height: px(52)
                        radius: px(10)
                        color: active ? "#1D7BE0" : "#F5F7FA"
                        border.color: active ? "#1D7BE0" : "#CBD4E1"
                        border.width: 2
                        Text {
                            anchors.centerIn: parent
                            text: String(modelData).toUpperCase()
                            font.family: "Noto Sans"
                            font.pixelSize: px(20)
                            font.bold: true
                            color: active ? "#FFFFFF" : "#16181D"
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: wordView.startPractice(modelData, wordView.practiceMode, null)
                        }
                    }
                }

                Item { width: px(12); height: 1 }

                Rectangle {
                    property bool active: wordView.practiceMode === "srs"
                    width: px(188)
                    height: px(52)
                    radius: px(10)
                    color: active ? "#16181D" : "#FFFFFF"
                    border.color: active ? "#16181D" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "SRS Recall"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: active
                        color: active ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordView.startPractice(wordView.effectiveLanguage(), "srs", null)
                    }
                }

                Rectangle {
                    property bool active: wordView.practiceMode === "drill"
                    width: px(188)
                    height: px(52)
                    radius: px(10)
                    color: active ? "#16181D" : "#FFFFFF"
                    border.color: active ? "#16181D" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Writing Drill"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: active
                        color: active ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordView.startPractice(wordView.effectiveLanguage(), "drill", null)
                    }
                }
            }

            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: !wordView.loading && !wordView.finished && wordView.cards && wordView.cards.length > 0
                text: "Word " + (wordView.currentIndex + 1) + " / " + wordView.cards.length
                font.family: "Noto Sans Mono"
                font.pixelSize: px(22)
                font.bold: true
                color: "#16181D"
            }
        }

        // Loading or Empty state
        Item {
            visible: wordView.loading || (!wordView.finished && (!wordView.cards || wordView.cards.length === 0))
            width: parent.width
            height: px(520)

            Column {
                anchors.centerIn: parent
                width: Math.min(parent.width - px(80), px(680))
                spacing: px(20)

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: wordView.loading
                        ? "Preparing writing practice..."
                        : (wordView.emptyMessage || "No words ready right now.")
                    font.family: "Noto Sans"
                    font.pixelSize: px(28)
                    font.bold: true
                    color: "#16181D"
                }

                Rectangle {
                    visible: !wordView.loading && wordView.practiceMode === "srs"
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: px(320)
                    height: px(76)
                    radius: px(12)
                    color: "#1D7BE0"
                    Text {
                        anchors.centerIn: parent
                        text: "Switch to Writing Drill"
                        font.family: "Noto Sans"
                        font.pixelSize: px(24)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordView.startPractice(wordView.effectiveLanguage(), "drill", null)
                    }
                }
            }
        }

        // Finished state
        Item {
            visible: wordView.finished
            width: parent.width
            height: px(520)

            Column {
                anchors.centerIn: parent
                width: Math.min(parent.width - px(80), px(640))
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
                    text: "Writing Practice Complete"
                    font.family: "EB Garamond"
                    font.pixelSize: px(50)
                    font.bold: true
                    color: "#16181D"
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "You practiced writing " + wordView.practicedCount + " words."
                    font.family: "Noto Sans"
                    font.pixelSize: px(24)
                    color: "#555E6D"
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: px(320)
                    height: px(78)
                    radius: px(12)
                    color: "#1D7BE0"
                    Text {
                        anchors.centerIn: parent
                        text: "Start Another Set"
                        font.family: "Noto Sans"
                        font.pixelSize: px(25)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordView.startPractice(wordView.effectiveLanguage(), wordView.practiceMode, null)
                    }
                }
            }
        }

        // === ACTIVE WORD PRACTICE SHEET ===
        Item {
            id: activeWordSheet
            visible: !wordView.loading && !wordView.finished && !!wordView.currentCard()
            width: parent.width
            height: parent.height - px(90)

            property var card: wordView.currentCard()

            // Prompt & Reveal Panel
            Rectangle {
                id: wordPromptPanel
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: px(340)
                radius: px(16)
                color: "#F8FAFC"
                border.color: wordView.checked ? "#1F7A4C" : "#CBD4E1"
                border.width: wordView.checked ? 3 : 2

                Column {
                    anchors.centerIn: parent
                    width: parent.width - px(64)
                    spacing: px(14)

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: wordView.sessionMode === "study"
                            ? "Write this word from memory (FSRS)"
                            : "Write this word from memory (Drill)"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: true
                        color: "#1D7BE0"
                    }

                    // Meaning prompt
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        text: (activeWordSheet.card && activeWordSheet.card.translation)
                            ? activeWordSheet.card.translation
                            : "(Write the target word)"
                        font.family: "Noto Sans"
                        font.pixelSize: px(40)
                        font.bold: true
                        color: "#16181D"
                    }

                    // Reading hint (if toggled or checked)
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        visible: (wordView.showReadingHint || wordView.checked) && !!(activeWordSheet.card && activeWordSheet.card.reading)
                        text: (activeWordSheet.card && activeWordSheet.card.reading)
                            ? activeWordSheet.card.reading
                            : ""
                        font.family: "Noto Sans"
                        font.pixelSize: px(26)
                        color: "#1D7BE0"
                    }

                    // Revealed target word (shown big directly above handwriting for comparison!)
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        visible: wordView.checked && !!activeWordSheet.card
                        text: activeWordSheet.card ? activeWordSheet.card.text : ""
                        font.family: "Noto Sans SC"
                        font.pixelSize: px(66)
                        font.bold: true
                        color: "#1F7A4C"
                    }

                    // Cloze context sentence
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        visible: wordView.clozeSentence(activeWordSheet.card).length > 0
                        text: wordView.clozeSentence(activeWordSheet.card)
                        font.family: "Noto Sans SC"
                        font.pixelSize: px(24)
                        color: "#555E6D"
                    }
                }
            }

            // Writing toolbar
            Row {
                id: wordTools
                anchors.top: wordPromptPanel.bottom
                anchors.topMargin: px(18)
                anchors.left: parent.left
                anchors.right: parent.right
                height: px(54)
                spacing: px(12)

                Rectangle {
                    visible: !wordView.checked && !!(activeWordSheet.card && activeWordSheet.card.reading)
                    width: px(210)
                    height: px(54)
                    radius: px(10)
                    color: wordView.showReadingHint ? "#E8F3FF" : "#F5F7FA"
                    border.color: wordView.showReadingHint ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: wordView.showReadingHint ? "Hide Reading" : "Reading Hint"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: true
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordView.showReadingHint = !wordView.showReadingHint
                    }
                }

                Rectangle {
                    width: px(190)
                    height: px(54)
                    radius: px(10)
                    color: wordView.showGhostTrace ? "#E8F3FF" : "#F5F7FA"
                    border.color: wordView.showGhostTrace ? "#1D7BE0" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: wordView.showGhostTrace ? "Hide Trace" : "Show Trace"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: true
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordView.showGhostTrace = !wordView.showGhostTrace
                    }
                }

                Rectangle {
                    width: px(110)
                    height: px(54)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Undo"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordPad.undo()
                    }
                }

                Rectangle {
                    width: px(128)
                    height: px(54)
                    radius: px(10)
                    color: wordView.manualEraser ? "#D94126" : "#FFFFFF"
                    border.color: wordView.manualEraser ? "#D94126" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: wordView.manualEraser ? "Eraser: On" : "Eraser"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: wordView.manualEraser
                        color: wordView.manualEraser ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordView.manualEraser = !wordView.manualEraser
                    }
                }

                Rectangle {
                    width: px(110)
                    height: px(54)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: "#D94126"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Clear"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: true
                        color: "#D94126"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordPad.clear()
                    }
                }
            }

            // Large ruled writing sheet
            WritingCanvas {
                id: wordPad
                appRoot: wordView.appRoot
                anchors.top: wordTools.bottom
                anchors.topMargin: px(16)
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: wordBottomBar.top
                anchors.bottomMargin: px(22)
                guideType: "lined"
                ghostText: activeWordSheet.card ? activeWordSheet.card.text : ""
                showGhost: wordView.showGhostTrace
                penWidth: px(wordView.penThickness)
                manualEraser: wordView.manualEraser
                activeBorder: !wordView.checked
            }

            // Check / Grade action bar
            Item {
                id: wordBottomBar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: px(102)

                Rectangle {
                    visible: !wordView.checked
                    anchors.fill: parent
                    radius: px(14)
                    color: "#1D7BE0"
                    Text {
                        anchors.centerIn: parent
                        text: "Check Answer"
                        font.family: "Noto Sans"
                        font.pixelSize: px(32)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: wordView.checked = true
                    }
                }

                Row {
                    visible: wordView.checked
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
                            width: (wordBottomBar.width - px(48)) / 4
                            height: wordBottomBar.height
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
                                onClicked: wordView.submitGrade(modelData.id)
                            }
                        }
                    }
                }
            }
        }
    }
}
