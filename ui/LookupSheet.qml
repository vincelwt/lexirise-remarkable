import QtQuick 2.5

Rectangle {
    id: sheet
    property var appRoot
    property var bubble: null
    property int bubbleIndex: 0
    property int bubbleCount: 0
    property int chapterId: -1
    property string chapterLanguage: ""
    property var entriesMap: ({})
    property int vocabRevision: 0

    signal closeRequested()
    signal prevBubbleRequested()
    signal nextBubbleRequested()

    property int selectedTokenIndex: -1
    property bool showTranslation: false

    color: "#ffffff"
    border.color: "#111111"
    border.width: 0

    // Crisp 3px ink top border
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 3
        color: "#111111"
    }

    function px(v) { return appRoot ? appRoot.px(v) : v }

    function resetForBubble() {
        showTranslation = false
        if (appRoot) {
            appRoot.contextResult = null
            appRoot.onlineLookupResult = null
            appRoot.contextLoading = false
            appRoot.onlineLookupLoading = false
        }
        var tokens = bubble && bubble.tokens ? bubble.tokens : []
        var firstWordIdx = -1
        var firstUnknownIdx = -1
        for (var i = 0; i < tokens.length; i++) {
            var tok = tokens[i]
            if (tok.isWordLike) {
                if (firstWordIdx < 0) firstWordIdx = i
                if (firstUnknownIdx < 0 && (tok.proficiency || 0) < 3) {
                    firstUnknownIdx = i
                }
            }
        }
        selectedTokenIndex = firstUnknownIdx >= 0 ? firstUnknownIdx : firstWordIdx
    }

    onBubbleChanged: resetForBubble()

    function currentToken() {
        var _rev = vocabRevision
        if (!bubble || !bubble.tokens || selectedTokenIndex < 0 || selectedTokenIndex >= bubble.tokens.length) {
            return null
        }
        return bubble.tokens[selectedTokenIndex]
    }

    function currentEntry() {
        var _rev = vocabRevision
        var tok = currentToken()
        if (!tok) return null
        if (entriesMap) {
            if (tok.entryId !== null && tok.entryId !== undefined && entriesMap[String(tok.entryId)]) {
                return entriesMap[String(tok.entryId)]
            }
            if (tok.lemmaEntryId !== null && tok.lemmaEntryId !== undefined && entriesMap[String(tok.lemmaEntryId)]) {
                return entriesMap[String(tok.lemmaEntryId)]
            }
        }
        if (appRoot && appRoot.onlineLookupResult && appRoot.onlineLookupResult.ok &&
            appRoot.onlineLookupResult.surface === tok.surface && appRoot.onlineLookupResult.entry) {
            return appRoot.onlineLookupResult.entry
        }
        return null
    }

    function setProficiency(level) {
        var tok = currentToken()
        if (!tok || !appRoot) return
        var entry = currentEntry()
        var vocabId = tok.vocabularyId
        if ((vocabId === null || vocabId === undefined) && entry && entry.vocabularyId) {
            vocabId = entry.vocabularyId
        }
        appRoot.send(appRoot.msgSaveVocabulary, {
            chapterId: chapterId,
            segmentId: bubble ? bubble.segmentId : null,
            surface: tok.surface,
            lemma: tok.lemma || (entry ? entry.word : null),
            entryId: tok.entryId !== undefined ? tok.entryId : (entry ? entry.id : null),
            lemmaEntryId: tok.lemmaEntryId !== undefined ? tok.lemmaEntryId : null,
            language: chapterLanguage,
            proficiency: level,
            vocabularyId: vocabId !== undefined ? vocabId : null,
            translation: tok.contextualGloss || (entry && entry.definitions && entry.definitions.length > 0 ? entry.definitions[0] : null)
        })
    }

    function requestContextExplain() {
        var tok = currentToken()
        if (!tok || !bubble || !appRoot) return
        var start = tok.charStart !== null && tok.charStart !== undefined ? tok.charStart : bubble.text.indexOf(tok.surface)
        if (start < 0) start = 0
        var end = tok.charEnd !== null && tok.charEnd !== undefined ? tok.charEnd : (start + tok.surface.length)
        appRoot.contextLoading = true
        appRoot.contextResult = null
        appRoot.send(appRoot.msgExplainContext, {
            language: chapterLanguage,
            text: bubble.text,
            charStart: start,
            charEnd: Math.max(start + 1, end)
        })
    }

    function requestOnlineLookup() {
        var tok = currentToken()
        if (!tok || !appRoot) return
        appRoot.onlineLookupLoading = true
        appRoot.onlineLookupResult = null
        appRoot.send(appRoot.msgLookupOnline, {
            language: chapterLanguage,
            text: tok.lemma || tok.surface
        })
    }

    // Consume taps inside sheet so they don't turn comic pages underneath
    MouseArea { anchors.fill: parent }

    Column {
        anchors.fill: parent
        anchors.topMargin: px(18)
        anchors.leftMargin: px(32)
        anchors.rightMargin: px(32)
        anchors.bottomMargin: px(20)
        spacing: px(16)

        // Header row: Bubble nav + Translate toggle + Close
        Item {
            width: parent.width
            height: px(60)

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(12)

                Rectangle {
                    width: px(96)
                    height: px(56)
                    radius: px(6)
                    color: "#ffffff"
                    border.color: bubbleCount > 1 ? "#111111" : "#cccccc"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "< Prev"
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        color: bubbleCount > 1 ? "#111111" : "#999999"
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: bubbleCount > 1
                        onClicked: sheet.prevBubbleRequested()
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Bubble " + (bubbleIndex + 1) + " / " + Math.max(1, bubbleCount)
                    font.family: "Noto Sans"
                    font.pixelSize: px(22)
                    color: "#444444"
                }

                Rectangle {
                    width: px(96)
                    height: px(56)
                    radius: px(6)
                    color: "#ffffff"
                    border.color: bubbleCount > 1 ? "#111111" : "#cccccc"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Next >"
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        color: bubbleCount > 1 ? "#111111" : "#999999"
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: bubbleCount > 1
                        onClicked: sheet.nextBubbleRequested()
                    }
                }
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(14)

                Rectangle {
                    visible: !!(bubble && bubble.translation && bubble.translation.length > 0)
                    width: px(176)
                    height: px(56)
                    radius: px(6)
                    color: sheet.showTranslation ? "#111111" : "#ffffff"
                    border.color: "#111111"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: sheet.showTranslation ? "Hide Line" : "Translate"
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        font.bold: sheet.showTranslation
                        color: sheet.showTranslation ? "#ffffff" : "#111111"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: sheet.showTranslation = !sheet.showTranslation
                    }
                }

                Rectangle {
                    width: px(60)
                    height: px(56)
                    radius: px(6)
                    color: "#ffffff"
                    border.color: "#111111"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "×"
                        font.family: "Noto Sans"
                        font.pixelSize: px(32)
                        color: "#111111"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: sheet.closeRequested()
                    }
                }
            }
        }

        // Optional bubble translation strip
        Rectangle {
            visible: sheet.showTranslation && !!(bubble && bubble.translation)
            width: parent.width
            height: Math.max(px(52), lineTransText.implicitHeight + px(16))
            color: "#f4f4f4"
            radius: px(6)

            Text {
                id: lineTransText
                anchors.fill: parent
                anchors.margins: px(10)
                text: bubble && bubble.translation ? bubble.translation : ""
                font.family: "Noto Sans"
                font.pixelSize: px(24)
                color: "#111111"
                wrapMode: Text.WordWrap
            }
        }

        // Tokenized words chip flow
        Flickable {
            id: tokenFlick
            width: parent.width
            height: Math.min(px(150), Math.max(px(74), tokenFlow.implicitHeight + px(8)))
            contentWidth: width
            contentHeight: tokenFlow.implicitHeight
            clip: true

            Flow {
                id: tokenFlow
                width: tokenFlick.width
                spacing: px(10)

                Repeater {
                    model: (sheet.vocabRevision >= 0 && sheet.bubble && sheet.bubble.tokens && sheet.bubble.tokens.length > 0)
                        ? sheet.bubble.tokens
                        : (sheet.bubble ? [{ surface: sheet.bubble.text, isWordLike: true, proficiency: 0 }] : [])

                    delegate: Rectangle {
                        property bool isSelected: index === sheet.selectedTokenIndex
                        property int prof: modelData.proficiency || 0
                        property bool tappable: !!modelData.isWordLike

                        width: chipCol.implicitWidth + px(24)
                        height: chipCol.implicitHeight + px(14)
                        radius: px(8)
                        color: isSelected ? "#111111" : (tappable && prof === 0 ? "#f2f2f2" : "#ffffff")
                        border.color: isSelected ? "#111111" : (tappable ? (prof === 0 ? "#111111" : (prof <= 2 ? "#444444" : (prof === 3 ? "#aaaaaa" : "transparent"))) : "transparent")
                        border.width: isSelected ? 2 : (tappable ? (prof <= 2 ? 2 : (prof === 3 ? 1 : 0)) : 0)

                        Column {
                            id: chipCol
                            anchors.centerIn: parent
                            spacing: px(2)

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: modelData.surface || ""
                                font.family: "Noto Sans"
                                font.pixelSize: px(28)
                                font.bold: isSelected || (tappable && prof === 0)
                                color: isSelected ? "#ffffff" : "#111111"
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: tappable
                            onClicked: {
                                sheet.selectedTokenIndex = index
                                if (appRoot) {
                                    appRoot.contextResult = null
                                    appRoot.onlineLookupResult = null
                                }
                            }
                        }
                    }
                }
            }
        }

        // Scrollable detail card for the selected word
        Flickable {
            id: detailFlick
            width: parent.width
            height: parent.height - y
            contentWidth: width
            contentHeight: detailCol.implicitHeight + px(16)
            clip: true

            Column {
                id: detailCol
                width: detailFlick.width
                spacing: px(14)

                property var tok: sheet.currentToken()
                property var entry: sheet.currentEntry()

                // Headword + Reading + POS + Rank
                Row {
                    visible: !!detailCol.tok
                    width: parent.width
                    spacing: px(16)

                    Text {
                        text: detailCol.tok ? (detailCol.tok.lemma && detailCol.tok.lemma !== detailCol.tok.surface
                            ? (detailCol.tok.surface + " (" + detailCol.tok.lemma + ")")
                            : detailCol.tok.surface) : ""
                        font.family: "Noto Sans"
                        font.pixelSize: px(36)
                        font.bold: true
                        color: "#111111"
                    }

                    Text {
                        anchors.baseline: parent.children[0].baseline
                        text: detailCol.tok && detailCol.tok.reading
                            ? detailCol.tok.reading
                            : (detailCol.entry && detailCol.entry.reading ? detailCol.entry.reading : "")
                        font.family: "Noto Sans"
                        font.pixelSize: px(26)
                        color: "#333333"
                    }

                    Text {
                        anchors.baseline: parent.children[0].baseline
                        text: {
                            var bits = []
                            if (detailCol.entry && detailCol.entry.partOfSpeech && detailCol.entry.partOfSpeech.length > 0) {
                                bits.push(detailCol.entry.partOfSpeech.join(", "))
                            }
                            if (detailCol.entry && detailCol.entry.rank) {
                                bits.push("#" + detailCol.entry.rank)
                            }
                            return bits.join("  |  ")
                        }
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#555555"
                    }
                }

                // Contextual gloss callout
                Rectangle {
                    visible: !!(detailCol.tok && detailCol.tok.contextualGloss)
                    width: parent.width
                    height: ctxGlossText.implicitHeight + px(16)
                    radius: px(6)
                    color: "#f2f2f2"
                    border.color: "#111111"
                    border.width: 1

                    Text {
                        id: ctxGlossText
                        anchors.fill: parent
                        anchors.margins: px(8)
                        text: "In context: " + (detailCol.tok && detailCol.tok.contextualGloss ? detailCol.tok.contextualGloss : "")
                        font.family: "Noto Sans"
                        font.pixelSize: px(25)
                        font.bold: true
                        color: "#111111"
                        wrapMode: Text.WordWrap
                    }
                }

                // Definitions list
                Text {
                    visible: !!(detailCol.entry && detailCol.entry.definitions && detailCol.entry.definitions.length > 0)
                    width: parent.width
                    text: {
                        if (!detailCol.entry || !detailCol.entry.definitions) return ""
                        var lines = []
                        var defs = detailCol.entry.definitions
                        for (var i = 0; i < Math.min(defs.length, 5); i++) {
                            lines.push((i + 1) + ". " + defs[i])
                        }
                        return lines.join("\n")
                    }
                    font.family: "Noto Sans"
                    font.pixelSize: px(25)
                    lineHeight: 1.25
                    color: "#111111"
                    wrapMode: Text.WordWrap
                }

                // No offline definition fallback notice
                Text {
                    visible: !!detailCol.tok && !(detailCol.entry && detailCol.entry.definitions && detailCol.entry.definitions.length > 0) && !(detailCol.tok && detailCol.tok.contextualGloss)
                    width: parent.width
                    text: (appRoot && appRoot.onlineLookupLoading)
                        ? "Looking up word online..."
                        : "No cached definition yet. Tap 'Lookup Online' while on Wi-Fi."
                    font.family: "Noto Sans"
                    font.pixelSize: px(23)
                    color: "#555555"
                    wrapMode: Text.WordWrap
                }

                // 1-tap Proficiency bar (New / Learning / Familiar / Known)
                Row {
                    visible: !!detailCol.tok
                    width: parent.width
                    spacing: px(12)

                    Repeater {
                        model: [
                            { level: 0, label: "New", accent: "#555E6D" },
                            { level: 1, label: "Learning", accent: "#D48806" },
                            { level: 3, label: "Familiar", accent: "#1D7BE0" },
                            { level: 4, label: "Known", accent: "#1F7A4C" }
                        ]

                        delegate: Rectangle {
                            property int curProf: detailCol.tok ? (detailCol.tok.proficiency || 0) : 0
                            property bool active: (modelData.level === 1 && (curProf === 1 || curProf === 2)) || (curProf === modelData.level)

                            width: Math.floor((detailCol.width - px(36)) / 4)
                            height: px(64)
                            radius: px(10)
                            color: active ? modelData.accent : "#FFFFFF"
                            border.color: active ? modelData.accent : "#CBD4E1"
                            border.width: 2

                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                font.family: "Noto Sans"
                                font.pixelSize: px(23)
                                font.bold: active
                                color: active ? "#FFFFFF" : "#16181D"
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: sheet.setProficiency(modelData.level)
                            }
                        }
                    }
                }

                // Secondary actions (Explain in context + Online lookup)
                Row {
                    visible: !!detailCol.tok
                    spacing: px(14)

                    Rectangle {
                        width: px(250)
                        height: px(56)
                        radius: px(8)
                        color: "#ffffff"
                        border.color: "#111111"
                        border.width: 2

                        Text {
                            anchors.centerIn: parent
                            text: (appRoot && appRoot.contextLoading) ? "Explaining..." : "Explain in Context"
                            font.family: "Noto Sans"
                            font.pixelSize: px(22)
                            color: "#111111"
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: !(appRoot && appRoot.contextLoading)
                            onClicked: sheet.requestContextExplain()
                        }
                    }

                    Rectangle {
                        visible: !(detailCol.entry && detailCol.entry.definitions && detailCol.entry.definitions.length > 0)
                        width: px(220)
                        height: px(56)
                        radius: px(8)
                        color: "#ffffff"
                        border.color: "#111111"
                        border.width: 2

                        Text {
                            anchors.centerIn: parent
                            text: (appRoot && appRoot.onlineLookupLoading) ? "Looking up..." : "Lookup Online"
                            font.family: "Noto Sans"
                            font.pixelSize: px(22)
                            color: "#111111"
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: !(appRoot && appRoot.onlineLookupLoading)
                            onClicked: sheet.requestOnlineLookup()
                        }
                    }
                }

                // Online contextual AI explanation result
                Rectangle {
                    visible: !!(appRoot && appRoot.contextResult)
                    width: parent.width
                    height: aiText.implicitHeight + px(24)
                    radius: px(8)
                    color: "#f4f4f4"
                    border.color: "#111111"
                    border.width: 1

                    Text {
                        id: aiText
                        anchors.fill: parent
                        anchors.margins: px(12)
                        text: {
                            if (!appRoot || !appRoot.contextResult) return ""
                            return appRoot.contextResult.ok
                                ? (appRoot.contextResult.answer || "")
                                : ("Context unavailable: " + (appRoot.contextResult.error || "offline"))
                        }
                        font.family: "Noto Sans"
                        font.pixelSize: px(23)
                        lineHeight: 1.25
                        color: "#111111"
                        wrapMode: Text.WordWrap
                    }
                }

                // Example sentence
                Text {
                    visible: !!(detailCol.entry && detailCol.entry.examples && detailCol.entry.examples.length > 0)
                    width: parent.width
                    text: {
                        if (!detailCol.entry || !detailCol.entry.examples || detailCol.entry.examples.length === 0) return ""
                        var ex = detailCol.entry.examples[0]
                        return "Example: " + ex.text + "\n" + ex.translation
                    }
                    font.family: "Noto Sans"
                    font.pixelSize: px(21)
                    color: "#444444"
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
