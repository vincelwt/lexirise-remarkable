import QtQuick 2.15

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
    property bool dockedTop: false

    signal closeRequested()
    signal prevBubbleRequested()
    signal nextBubbleRequested()

    property int selectedTokenIndex: -1
    // Lexirise Web tabs: "definition" | "translation" | "context" | "examples" | "characters" | "notes"
    property string activeTab: "definition"
    // Optional drilled-in single character from breakdown
    property string inspectingChar: ""
    property string noteDraft: ""
    property bool noteSavedNotice: false

    // Content-hugging height so short definitions/breakdowns have zero wasted white space
    readonly property int chromeHeight: px(28) + px(44) + tokenFlick.height + headwordRow.height + px(44) + px(36)
    readonly property int preferredHeight: chromeHeight + Math.min(px(360), Math.max(px(92), bodyCol.implicitHeight + px(24)))

    color: "#FFFFFF"
    border.width: 0

    // Crisp 3px ink border on the edge facing the comic
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: sheet.dockedTop ? undefined : parent.top
        anchors.bottom: sheet.dockedTop ? parent.bottom : undefined
        height: 3
        color: "#16181D"
        z: 5
    }

    function px(v) { return appRoot ? appRoot.px(v) : v }

    function currentToken() {
        var _rev = vocabRevision
        if (!bubble || !bubble.tokens || selectedTokenIndex < 0 || selectedTokenIndex >= bubble.tokens.length) {
            return null
        }
        return bubble.tokens[selectedTokenIndex]
    }

    function activeQueryWord() {
        if (inspectingChar && inspectingChar.length > 0) return inspectingChar
        var tok = currentToken()
        if (!tok) return ""
        return tok.lemma || tok.surface || ""
    }

    function offlineEntry() {
        var _rev = vocabRevision
        if (inspectingChar && inspectingChar.length > 0) return null
        var tok = currentToken()
        if (!tok || !entriesMap) return null
        if (tok.entryId !== null && tok.entryId !== undefined && entriesMap[String(tok.entryId)]) {
            return entriesMap[String(tok.entryId)]
        }
        if (tok.lemmaEntryId !== null && tok.lemmaEntryId !== undefined && entriesMap[String(tok.lemmaEntryId)]) {
            return entriesMap[String(tok.lemmaEntryId)]
        }
        return null
    }

    function richDetails() {
        var _rev = appRoot ? appRoot.wordDetailsRevision : 0
        var q = activeQueryWord()
        if (!q || !appRoot) return null
        var key = chapterLanguage + ":" + q
        if (appRoot.wordDetailsCache && appRoot.wordDetailsCache[key]) {
            return appRoot.wordDetailsCache[key]
        }
        if (appRoot.onlineLookupResult && appRoot.onlineLookupResult.ok &&
            appRoot.onlineLookupResult.details &&
            (appRoot.onlineLookupResult.surface === q || appRoot.onlineLookupResult.details.word === q)) {
            return appRoot.onlineLookupResult.details
        }
        return null
    }

    function allExamples() {
        var d = richDetails()
        if (d && d.examples && d.examples.length > 0) return d.examples
        var off = offlineEntry()
        if (off && off.examples && off.examples.length > 0) return off.examples
        return []
    }

    function hasCharacterTab() {
        var d = richDetails()
        if (d && d.characterInfo) return true
        if (d && d.breakdown && d.breakdown.length > 1) return true
        var q = activeQueryWord()
        if (chapterLanguage && (chapterLanguage.indexOf("zh") === 0 || chapterLanguage === "ja" || chapterLanguage === "yue" || chapterLanguage === "lzh")) {
            return q.length > 0
        }
        return false
    }

    function triggerRichLookup() {
        if (!appRoot || !chapterLanguage) return
        var q = activeQueryWord()
        if (!q) return
        var tok = currentToken()
        var off = offlineEntry()
        var vid = null
        if (!inspectingChar && tok) {
            vid = tok.vocabularyId
            if ((vid === null || vid === undefined) && off && off.vocabularyId) vid = off.vocabularyId
        }
        appRoot.lookupWordDetails(chapterLanguage, q, vid)
    }

    function selectToken(idx) {
        selectedTokenIndex = idx
        inspectingChar = ""
        noteSavedNotice = false
        if (appRoot) {
            appRoot.contextResult = null
            appRoot.contextLoading = false
        }
        triggerRichLookup()
        syncNoteDraftFromDetails()
        if (activeTab === "context") {
            requestContextExplain(null)
        }
    }

    function inspectCharacter(ch) {
        if (!ch || ch.length === 0) return
        inspectingChar = ch
        triggerRichLookup()
    }

    function syncNoteDraftFromDetails() {
        var d = richDetails()
        noteDraft = (d && d.notes) ? d.notes : ""
    }

    function resetForBubble() {
        inspectingChar = ""
        noteSavedNotice = false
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
        if (selectedTokenIndex >= 0) {
            triggerRichLookup()
            syncNoteDraftFromDetails()
            if (activeTab === "context") {
                requestContextExplain(null)
            }
        }
    }

    onBubbleChanged: resetForBubble()

    Connections {
        target: sheet.appRoot || null
        function onWordDetailsRevisionChanged() {
            if (!noteInput.activeFocus) {
                sheet.syncNoteDraftFromDetails()
            }
        }
    }

    function setProficiency(level) {
        var tok = currentToken()
        if (!tok || !appRoot) return
        var off = offlineEntry()
        var d = richDetails()
        var vocabId = tok.vocabularyId
        if ((vocabId === null || vocabId === undefined) && off && off.vocabularyId) {
            vocabId = off.vocabularyId
        }
        var firstDef = tok.contextualGloss
            || (d && d.definitions && d.definitions.length > 0 ? d.definitions[0] : null)
            || (off && off.definitions && off.definitions.length > 0 ? off.definitions[0] : null)
        appRoot.send(appRoot.msgSaveVocabulary, {
            chapterId: chapterId,
            segmentId: bubble ? bubble.segmentId : null,
            surface: tok.surface,
            lemma: tok.lemma || (off ? off.word : (d ? d.word : null)),
            entryId: tok.entryId !== undefined ? tok.entryId : (off ? off.id : (d ? d.id : null)),
            lemmaEntryId: tok.lemmaEntryId !== undefined ? tok.lemmaEntryId : null,
            language: chapterLanguage,
            proficiency: level,
            vocabularyId: vocabId !== undefined ? vocabId : null,
            translation: firstDef
        })
    }

    function saveNote(noteText) {
        var tok = currentToken()
        if (!tok || !appRoot) return
        var off = offlineEntry()
        var d = richDetails()
        var vocabId = tok.vocabularyId
        if ((vocabId === null || vocabId === undefined) && off && off.vocabularyId) {
            vocabId = off.vocabularyId
        }
        var curProf = tok.proficiency || 0
        var profToSave = curProf > 0 ? curProf : 1
        var firstDef = tok.contextualGloss
            || (d && d.definitions && d.definitions.length > 0 ? d.definitions[0] : null)
            || (off && off.definitions && off.definitions.length > 0 ? off.definitions[0] : null)
        appRoot.send(appRoot.msgSaveVocabulary, {
            chapterId: chapterId,
            segmentId: bubble ? bubble.segmentId : null,
            surface: tok.surface,
            lemma: tok.lemma || (off ? off.word : (d ? d.word : null)),
            entryId: tok.entryId !== undefined ? tok.entryId : (off ? off.id : (d ? d.id : null)),
            lemmaEntryId: tok.lemmaEntryId !== undefined ? tok.lemmaEntryId : null,
            language: chapterLanguage,
            proficiency: profToSave,
            vocabularyId: vocabId !== undefined ? vocabId : null,
            translation: firstDef,
            notes: noteText
        })
        noteDraft = noteText
        noteSavedNotice = true
        if (appRoot) appRoot.showBanner("Note saved to Lexirise", false)
    }

    function requestContextExplain(questionText) {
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
            charEnd: Math.max(start + 1, end),
            question: questionText || null
        })
    }

    function selectTab(tabId) {
        activeTab = tabId
        if (tabId === "context" && appRoot && !appRoot.contextResult && !appRoot.contextLoading) {
            requestContextExplain(null)
        } else if (tabId === "characters" && !inspectingChar) {
            var d = richDetails()
            if (d && !d.characterInfo && d.breakdown && d.breakdown.length > 0) {
                for (var i = 0; i < d.breakdown.length; i++) {
                    if (d.breakdown[i].isWordLike) {
                        inspectCharacter(d.breakdown[i].text)
                        break
                    }
                }
            }
        }
    }

    // Consume taps inside sheet so comic underneath never responds or scrolls
    MouseArea { anchors.fill: parent }

    Column {
        id: mainCol
        anchors.fill: parent
        anchors.topMargin: px(12)
        anchors.leftMargin: px(26)
        anchors.rightMargin: px(26)
        anchors.bottomMargin: px(12)
        spacing: px(8)

        // Row 1: Bubble nav + Close (crisp icon buttons)
        Item {
            width: parent.width
            height: px(44)

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(8)

                Rectangle {
                    width: px(46)
                    height: px(42)
                    radius: px(8)
                    color: "#FFFFFF"
                    border.color: bubbleCount > 1 ? "#CBD4E1" : "#E5EAF1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(22)
                        height: px(22)
                        name: "prev"
                        color: bubbleCount > 1 ? "#16181D" : "#B0BAC8"
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: bubbleCount > 1
                        onClicked: sheet.prevBubbleRequested()
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: (bubbleIndex + 1) + " / " + Math.max(1, bubbleCount)
                    font.family: "Noto Sans Mono"
                    font.pixelSize: px(18)
                    color: "#555E6D"
                }

                Rectangle {
                    width: px(46)
                    height: px(42)
                    radius: px(8)
                    color: "#FFFFFF"
                    border.color: bubbleCount > 1 ? "#CBD4E1" : "#E5EAF1"
                    border.width: 2
                    Icon {
                        anchors.centerIn: parent
                        width: px(22)
                        height: px(22)
                        name: "next"
                        color: bubbleCount > 1 ? "#16181D" : "#B0BAC8"
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: bubbleCount > 1
                        onClicked: sheet.nextBubbleRequested()
                    }
                }

                // Back pill when inspecting a constituent character
                Rectangle {
                    visible: sheet.inspectingChar.length > 0
                    width: backWordRow.implicitWidth + px(22)
                    height: px(42)
                    radius: px(8)
                    color: "#E8F3FF"
                    border.color: "#1D7BE0"
                    border.width: 2
                    Row {
                        id: backWordRow
                        anchors.centerIn: parent
                        spacing: px(6)
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: px(18)
                            height: px(18)
                            name: "back"
                            color: "#1D7BE0"
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: sheet.currentToken() ? sheet.currentToken().surface : "Word"
                            font.family: "Noto Sans SC"
                            font.pixelSize: px(20)
                            color: "#1D7BE0"
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            sheet.inspectingChar = ""
                            sheet.triggerRichLookup()
                        }
                    }
                }
            }

            Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: px(44)
                height: px(42)
                radius: px(8)
                color: "#FFFFFF"
                border.color: "#CBD4E1"
                border.width: 2
                Icon {
                    anchors.centerIn: parent
                    width: px(22)
                    height: px(22)
                    name: "close"
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: sheet.closeRequested()
                }
            }
        }

        // Row 2: Compact bubble token selector chips (no bold on CJK for crisp e-ink legibility!)
        Flickable {
            id: tokenFlick
            width: parent.width
            height: Math.min(px(96), Math.max(px(48), tokenFlow.implicitHeight + px(4)))
            contentWidth: width
            contentHeight: tokenFlow.implicitHeight
            clip: true

            Flow {
                id: tokenFlow
                width: tokenFlick.width
                spacing: px(8)

                Repeater {
                    model: (sheet.vocabRevision >= 0 && sheet.bubble && sheet.bubble.tokens && sheet.bubble.tokens.length > 0)
                        ? sheet.bubble.tokens
                        : (sheet.bubble ? [{ surface: sheet.bubble.text, isWordLike: true, proficiency: 0 }] : [])

                    delegate: Rectangle {
                        property bool isSelected: index === sheet.selectedTokenIndex && sheet.inspectingChar.length === 0
                        property int prof: modelData.proficiency || 0
                        property bool tappable: !!modelData.isWordLike

                        width: chipText.implicitWidth + px(18)
                        height: px(42)
                        radius: px(8)
                        color: isSelected ? "#1D7BE0" : (tappable && prof === 0 ? "#F0F4F9" : "#FFFFFF")
                        border.color: isSelected ? "#1D7BE0" : (tappable ? (prof === 0 ? "#16181D" : (prof <= 2 ? "#D48806" : (prof === 3 ? "#8FA3BF" : "transparent"))) : "transparent")
                        border.width: isSelected ? 2 : (tappable ? (prof <= 2 ? 2 : (prof === 3 ? 1 : 0)) : 0)

                        Text {
                            id: chipText
                            anchors.centerIn: parent
                            text: modelData.surface || ""
                            font.family: "Noto Sans SC"
                            font.pixelSize: px(24)
                            color: isSelected ? "#FFFFFF" : "#16181D"
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: tappable
                            onClicked: sheet.selectToken(index)
                        }
                    }
                }
            }
        }

        // Row 3: Word Headword + Reading + Tags + Compact 1-tap Proficiency Buttons
        Item {
            id: headwordRow
            visible: !!(sheet.currentToken() || sheet.inspectingChar.length > 0)
            width: parent.width
            height: Math.max(px(64), headLeftCol.implicitHeight)

            property var tok: sheet.currentToken()
            property var off: sheet.offlineEntry()
            property var det: sheet.richDetails()

            Column {
                id: headLeftCol
                anchors.left: parent.left
                anchors.right: sheet.inspectingChar.length === 0 ? profButtonsRow.left : parent.right
                anchors.rightMargin: px(12)
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(4)

                Flow {
                    width: parent.width
                    spacing: px(10)

                    Text {
                        text: {
                            if (sheet.inspectingChar.length > 0) return sheet.inspectingChar
                            var t = headwordRow.tok
                            if (!t) return ""
                            var base = (t.lemma && t.lemma !== t.surface) ? (t.surface + " (" + t.lemma + ")") : t.surface
                            var d = headwordRow.det
                            if (d && d.otherForms && d.otherForms.length > 0) {
                                return base + " [" + d.otherForms.join(", ") + "]"
                            }
                            return base
                        }
                        font.family: "Noto Sans SC"
                        font.pixelSize: px(34)
                        color: "#16181D"
                    }

                    Text {
                        text: {
                            var d = headwordRow.det
                            var t = headwordRow.tok
                            var o = headwordRow.off
                            var primary = (d && d.reading)
                                ? d.reading
                                : ((t && t.reading && sheet.inspectingChar.length === 0) ? t.reading : (o && o.reading ? o.reading : ""))
                            if (d && d.alternativeReadings && d.alternativeReadings.length > 0) {
                                return primary + "  /  " + d.alternativeReadings.slice(0, 2).join(", ")
                            }
                            return primary
                        }
                        font.family: "Noto Sans"
                        font.pixelSize: px(23)
                        color: "#1D7BE0"
                    }
                }

                // Rank + System Tags (HSK / JLPT) + POS pills
                Flow {
                    id: metaFlow
                    width: parent.width
                    spacing: px(8)

                    property var d: headwordRow.det
                    property var o: headwordRow.off
                    property var rankVal: (d && d.rank) ? d.rank : (o && o.rank ? o.rank : null)

                    Rectangle {
                        visible: !!(metaFlow.rankVal)
                        width: rankLbl.implicitWidth + px(14)
                        height: px(28)
                        radius: px(6)
                        color: "#F0F4F9"
                        Text {
                            id: rankLbl
                            anchors.centerIn: parent
                            text: metaFlow.rankVal ? ("#" + metaFlow.rankVal) : ""
                            font.family: "Noto Sans Mono"
                            font.pixelSize: px(16)
                            font.bold: true
                            color: "#16181D"
                        }
                    }

                    Repeater {
                        model: (headwordRow.det && headwordRow.det.systemTags) ? headwordRow.det.systemTags : []
                        delegate: Rectangle {
                            width: tagLbl.implicitWidth + px(14)
                            height: px(28)
                            radius: px(6)
                            color: "#E8F3FF"
                            Text {
                                id: tagLbl
                                anchors.centerIn: parent
                                text: modelData
                                font.family: "Noto Sans"
                                font.pixelSize: px(15)
                                font.bold: true
                                color: "#1D7BE0"
                            }
                        }
                    }

                    Repeater {
                        model: (headwordRow.det && headwordRow.det.partOfSpeech && headwordRow.det.partOfSpeech.length > 0)
                            ? headwordRow.det.partOfSpeech.slice(0, 3)
                            : ((headwordRow.off && headwordRow.off.partOfSpeech) ? headwordRow.off.partOfSpeech.slice(0, 3) : [])
                        delegate: Rectangle {
                            width: posLbl.implicitWidth + px(14)
                            height: px(28)
                            radius: px(6)
                            color: "#F5F7FA"
                            border.color: "#CBD4E1"
                            border.width: 1
                            Text {
                                id: posLbl
                                anchors.centerIn: parent
                                text: modelData
                                font.family: "Noto Sans"
                                font.pixelSize: px(15)
                                color: "#555E6D"
                            }
                        }
                    }
                }
            }

            // Compact Lexirise Proficiency buttons (New / Learning / Familiar / Known)
            Row {
                id: profButtonsRow
                visible: !!headwordRow.tok && sheet.inspectingChar.length === 0
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(6)

                Repeater {
                    model: [
                        { level: 0, label: "New", accent: "#555E6D" },
                        { level: 1, label: "Learn", accent: "#D48806" },
                        { level: 3, label: "Fam", accent: "#1D7BE0" },
                        { level: 4, label: "Known", accent: "#1F7A4C" }
                    ]

                    delegate: Rectangle {
                        property int curProf: headwordRow.tok ? (headwordRow.tok.proficiency || 0) : 0
                        property bool active: (modelData.level === 1 && (curProf === 1 || curProf === 2)) || (curProf === modelData.level)

                        width: px(92)
                        height: px(48)
                        radius: px(8)
                        color: active ? modelData.accent : "#FFFFFF"
                        border.color: active ? modelData.accent : "#CBD4E1"
                        border.width: 2

                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            font.family: "Noto Sans"
                            font.pixelSize: px(18)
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
        }

        // Row 4: Lexirise Web Modal Tab Strip (underline tabs)
        Item {
            id: tabStrip
            width: parent.width
            height: px(48)

            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 2
                color: "#E2E8F0"
            }

            Row {
                anchors.fill: parent
                spacing: px(22)

                Repeater {
                    model: [
                        { id: "definition", label: "Definition", show: true },
                        { id: "translation", label: "Translation", show: true },
                        { id: "context", label: "Context", show: true },
                        { id: "examples", label: "Examples", show: true },
                        { id: "characters", label: "Characters", show: sheet.hasCharacterTab() },
                        { id: "notes", label: "Notes", show: sheet.inspectingChar.length === 0 }
                    ]

                    delegate: Item {
                        visible: modelData.show
                        width: visible ? (tabTxt.implicitWidth + px(12)) : 0
                        height: parent.height
                        property bool isActive: sheet.activeTab === modelData.id

                        Text {
                            id: tabTxt
                            anchors.centerIn: parent
                            text: {
                                if (modelData.id === "examples") {
                                    var cnt = sheet.allExamples().length
                                    return cnt > 0 ? ("Examples (" + cnt + ")") : "Examples"
                                }
                                return modelData.label
                            }
                            font.family: "Noto Sans"
                            font.pixelSize: px(21)
                            font.bold: isActive
                            color: isActive ? "#1D7BE0" : "#555E6D"
                        }

                        Rectangle {
                            visible: isActive
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: 4
                            color: "#1D7BE0"
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: sheet.selectTab(modelData.id)
                        }
                    }
                }
            }
        }

        // Row 5: Scrollable active tab body
        Flickable {
            id: bodyFlick
            width: parent.width
            height: Math.max(px(120), mainCol.height - y)
            contentWidth: width
            contentHeight: bodyCol.implicitHeight + px(16)
            clip: true

            Column {
                id: bodyCol
                width: bodyFlick.width
                spacing: px(12)

                property var tok: sheet.currentToken()
                property var off: sheet.offlineEntry()
                property var det: sheet.richDetails()

                // =============================================================
                // TAB 1: DEFINITION (Contextual gloss + grouped senses + origin + char breakdown + supplemental)
                // =============================================================
                Column {
                    visible: sheet.activeTab === "definition"
                    width: parent.width
                    spacing: px(12)

                    // Contextual gloss callout
                    Rectangle {
                        visible: sheet.inspectingChar.length === 0 && !!(bodyCol.tok && bodyCol.tok.contextualGloss)
                        width: parent.width
                        height: ctxGlossText.implicitHeight + px(14)
                        radius: px(8)
                        color: "#F0F6FF"
                        border.color: "#1D7BE0"
                        border.width: 2

                        Text {
                            id: ctxGlossText
                            anchors.fill: parent
                            anchors.margins: px(8)
                            text: "In context: " + (bodyCol.tok && bodyCol.tok.contextualGloss ? bodyCol.tok.contextualGloss : "")
                            font.family: "Noto Sans"
                            font.pixelSize: px(23)
                            font.bold: true
                            color: "#16181D"
                            wrapMode: Text.WordWrap
                        }
                    }

                    // Rich senses list (preferred when online lookup arrived)
                    Repeater {
                        model: (bodyCol.det && bodyCol.det.senses && bodyCol.det.senses.length > 0) ? bodyCol.det.senses : []
                        delegate: Column {
                            width: bodyCol.width
                            spacing: px(4)

                            Row {
                                width: parent.width
                                spacing: px(8)

                                Text {
                                    text: (index + 1) + "."
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(22)
                                    font.bold: true
                                    color: "#555E6D"
                                }

                                Rectangle {
                                    visible: !!(modelData.partOfSpeech && modelData.partOfSpeech.length > 0)
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: sPosTxt.implicitWidth + px(12)
                                    height: px(26)
                                    radius: px(5)
                                    color: "#E8F3FF"
                                    Text {
                                        id: sPosTxt
                                        anchors.centerIn: parent
                                        text: modelData.partOfSpeech ? modelData.partOfSpeech.join("/") : ""
                                        font.family: "Noto Sans"
                                        font.pixelSize: px(15)
                                        font.bold: true
                                        color: "#1D7BE0"
                                    }
                                }

                                Text {
                                    width: parent.width - px(140)
                                    wrapMode: Text.WordWrap
                                    text: {
                                        var prefix = ""
                                        if (modelData.labels && modelData.labels.length > 0) {
                                            prefix = "[" + modelData.labels.join(", ") + "] "
                                        }
                                        return prefix + (modelData.translation || "")
                                    }
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(23)
                                    color: "#16181D"
                                }
                            }

                            Text {
                                visible: !!(modelData.notes && modelData.notes.length > 0)
                                width: parent.width - px(28)
                                x: px(28)
                                wrapMode: Text.WordWrap
                                text: modelData.notes || ""
                                font.family: "Noto Sans"
                                font.pixelSize: px(19)
                                color: "#555E6D"
                            }
                        }
                    }

                    // Offline definitions fallback (shown instantly while rich details load or when offline)
                    Text {
                        visible: !(bodyCol.det && bodyCol.det.senses && bodyCol.det.senses.length > 0) &&
                            !!(bodyCol.off && bodyCol.off.definitions && bodyCol.off.definitions.length > 0)
                        width: parent.width
                        text: {
                            if (!bodyCol.off || !bodyCol.off.definitions) return ""
                            var lines = []
                            var defs = bodyCol.off.definitions
                            for (var i = 0; i < Math.min(defs.length, 6); i++) {
                                lines.push((i + 1) + ". " + defs[i])
                            }
                            return lines.join("\n")
                        }
                        font.family: "Noto Sans"
                        font.pixelSize: px(23)
                        lineHeight: 1.25
                        color: "#16181D"
                        wrapMode: Text.WordWrap
                    }

                    // Loading notice when neither offline nor rich senses are ready yet
                    Text {
                        visible: !(bodyCol.det && bodyCol.det.senses && bodyCol.det.senses.length > 0) &&
                            !(bodyCol.off && bodyCol.off.definitions && bodyCol.off.definitions.length > 0) &&
                            !(bodyCol.tok && bodyCol.tok.contextualGloss && sheet.inspectingChar.length === 0)
                        width: parent.width
                        text: (appRoot && appRoot.onlineLookupLoading)
                            ? "Loading dictionary entry..."
                            : "No dictionary entry found."
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#555E6D"
                    }

                    // Word Origin / Etymology
                    Text {
                        visible: !!(bodyCol.det && bodyCol.det.origin && bodyCol.det.origin.length > 0)
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: "Origin: " + (bodyCol.det && bodyCol.det.origin ? bodyCol.det.origin : "")
                        font.family: "Noto Sans"
                        font.pixelSize: px(19)
                        color: "#555E6D"
                    }

                    // Inline Character Breakdown chips (tap any character to inspect its components & top words!)
                    Column {
                        visible: !!(bodyCol.det && bodyCol.det.breakdown && bodyCol.det.breakdown.length > 1)
                        width: parent.width
                        spacing: px(8)

                        Text {
                            text: "Characters (tap to inspect)"
                            font.family: "Noto Sans"
                            font.pixelSize: px(18)
                            font.bold: true
                            color: "#555E6D"
                        }

                        Flow {
                            width: parent.width
                            spacing: px(8)
                            Repeater {
                                model: (bodyCol.det && bodyCol.det.breakdown) ? bodyCol.det.breakdown : []
                                delegate: Rectangle {
                                    visible: !!modelData.isWordLike
                                    width: visible ? px(56) : 0
                                    height: px(52)
                                    radius: px(8)
                                    color: "#F5F7FA"
                                    border.color: "#1D7BE0"
                                    border.width: 2
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.text || ""
                                        font.family: "Noto Sans SC"
                                        font.pixelSize: px(28)
                                        color: "#16181D"
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: {
                                            sheet.inspectCharacter(modelData.text)
                                            sheet.activeTab = "characters"
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Supplemental dictionaries (CC-CEDICT, JMdict, etc.)
                    Repeater {
                        model: (bodyCol.det && bodyCol.det.supplemental) ? bodyCol.det.supplemental : []
                        delegate: Column {
                            width: bodyCol.width
                            spacing: px(4)

                            Text {
                                text: modelData.dictionary || "Dictionary"
                                font.family: "Noto Sans"
                                font.pixelSize: px(18)
                                font.bold: true
                                color: "#1D7BE0"
                            }
                            Text {
                                width: parent.width
                                wrapMode: Text.WordWrap
                                text: modelData.definitions ? modelData.definitions.join(" ; ") : ""
                                font.family: "Noto Sans"
                                font.pixelSize: px(20)
                                color: "#16181D"
                            }
                        }
                    }
                }

                // =============================================================
                // TAB 2: TRANSLATION (Full speech bubble original + translation)
                // =============================================================
                Column {
                    visible: sheet.activeTab === "translation"
                    width: parent.width
                    spacing: px(14)

                    Text {
                        text: "SPEECH BUBBLE"
                        font.family: "Noto Sans"
                        font.pixelSize: px(16)
                        font.bold: true
                        color: "#555E6D"
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: sheet.bubble ? (sheet.bubble.text || "") : ""
                        font.family: "Noto Sans SC"
                        font.pixelSize: px(28)
                        lineHeight: 1.3
                        color: "#16181D"
                    }

                    Text {
                        text: "TRANSLATION"
                        font.family: "Noto Sans"
                        font.pixelSize: px(16)
                        font.bold: true
                        color: "#1D7BE0"
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: (sheet.bubble && sheet.bubble.translation && sheet.bubble.translation.length > 0)
                            ? sheet.bubble.translation
                            : "No translation stored for this bubble. Switch to Context to ask Lexirise."
                        font.family: "Noto Sans"
                        font.pixelSize: px(24)
                        lineHeight: 1.3
                        color: "#16181D"
                    }
                }

                // =============================================================
                // TAB 3: CONTEXT (AI contextual explanation + quick follow-up pills)
                // =============================================================
                Column {
                    visible: sheet.activeTab === "context"
                    width: parent.width
                    spacing: px(12)

                    // Quick 1-tap question pills
                    Flow {
                        width: parent.width
                        spacing: px(10)

                        Repeater {
                            model: [
                                { label: "In this line", q: null },
                                { label: "Grammar", q: "Explain the grammar role of this word in this sentence." },
                                { label: "Literal meaning", q: "Break down the literal meaning of this word and how it fits here." },
                                { label: "Tone / Nuance", q: "Explain the tone, register, or nuance of this expression here." }
                            ]
                            delegate: Rectangle {
                                width: qPillTxt.implicitWidth + px(22)
                                height: px(42)
                                radius: px(8)
                                color: "#F5F7FA"
                                border.color: "#CBD4E1"
                                border.width: 2
                                Text {
                                    id: qPillTxt
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(18)
                                    font.bold: true
                                    color: "#16181D"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !(appRoot && appRoot.contextLoading)
                                    onClicked: sheet.requestContextExplain(modelData.q)
                                }
                            }
                        }
                    }

                    Text {
                        visible: !!(appRoot && appRoot.contextLoading)
                        width: parent.width
                        text: "Explaining in context..."
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        font.bold: true
                        color: "#1D7BE0"
                    }

                    Text {
                        visible: !!(appRoot && appRoot.contextResult)
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: {
                            if (!appRoot || !appRoot.contextResult) return ""
                            return appRoot.contextResult.ok
                                ? (appRoot.contextResult.answer || "")
                                : ("Context unavailable: " + (appRoot.contextResult.error || "offline"))
                        }
                        font.family: "Noto Sans"
                        font.pixelSize: px(22)
                        lineHeight: 1.32
                        color: "#16181D"
                    }
                }

                // =============================================================
                // TAB 4: EXAMPLES (All dictionary example sentences)
                // =============================================================
                Column {
                    visible: sheet.activeTab === "examples"
                    width: parent.width
                    spacing: px(14)

                    Repeater {
                        model: sheet.allExamples()
                        delegate: Column {
                            width: bodyCol.width
                            spacing: px(4)

                            Text {
                                width: parent.width
                                wrapMode: Text.WordWrap
                                text: (index + 1) + ".  " + (modelData.text || "")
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
                                font.pixelSize: px(21)
                                color: "#555E6D"
                            }
                        }
                    }

                    Text {
                        visible: sheet.allExamples().length === 0
                        width: parent.width
                        text: (appRoot && appRoot.onlineLookupLoading)
                            ? "Loading example sentences..."
                            : "No example sentences available for this word."
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#555E6D"
                    }
                }

                // =============================================================
                // TAB 5: CHARACTERS & TOP WORDS (CJK decomposition + common words)
                // =============================================================
                Column {
                    id: charsTabCol
                    visible: sheet.activeTab === "characters"
                    width: parent.width
                    spacing: px(12)

                    property var ci: (bodyCol.det && bodyCol.det.characterInfo) ? bodyCol.det.characterInfo : null

                    // Character picker if parent word has multiple characters
                    Flow {
                        visible: !!(bodyCol.det && bodyCol.det.breakdown && bodyCol.det.breakdown.length > 1)
                        width: parent.width
                        spacing: px(8)

                        Repeater {
                            model: (bodyCol.det && bodyCol.det.breakdown) ? bodyCol.det.breakdown : []
                            delegate: Rectangle {
                                visible: !!modelData.isWordLike
                                width: visible ? px(56) : 0
                                height: px(50)
                                radius: px(8)
                                color: sheet.inspectingChar === modelData.text ? "#1D7BE0" : "#F5F7FA"
                                border.color: "#1D7BE0"
                                border.width: 2
                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.text || ""
                                    font.family: "Noto Sans SC"
                                    font.pixelSize: px(26)
                                    color: sheet.inspectingChar === modelData.text ? "#FFFFFF" : "#16181D"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: sheet.inspectCharacter(modelData.text)
                                }
                            }
                        }
                    }

                    // Radical + strokes
                    Row {
                        visible: !!(charsTabCol.ci && (charsTabCol.ci.radical || charsTabCol.ci.strokeCount))
                        spacing: px(14)

                        Text {
                            visible: !!(charsTabCol.ci && charsTabCol.ci.radical)
                            text: "Radical: " + (charsTabCol.ci && charsTabCol.ci.radical ? charsTabCol.ci.radical : "")
                            font.family: "Noto Sans SC"
                            font.pixelSize: px(22)
                            color: "#16181D"
                        }
                        Text {
                            visible: !!(charsTabCol.ci && charsTabCol.ci.strokeCount)
                            text: (charsTabCol.ci && charsTabCol.ci.strokeCount ? charsTabCol.ci.strokeCount : 0) + " strokes"
                            font.family: "Noto Sans"
                            font.pixelSize: px(21)
                            color: "#555E6D"
                        }
                    }

                    // Mnemonic / etymology hint
                    Text {
                        visible: !!(charsTabCol.ci && charsTabCol.ci.hint)
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: charsTabCol.ci && charsTabCol.ci.hint ? charsTabCol.ci.hint : ""
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        lineHeight: 1.28
                        color: "#16181D"
                    }

                    // Components list
                    Repeater {
                        model: (charsTabCol.ci && charsTabCol.ci.components) ? charsTabCol.ci.components : []
                        delegate: Row {
                            width: bodyCol.width
                            spacing: px(10)
                            Text {
                                text: modelData.character || ""
                                font.family: "Noto Sans SC"
                                font.pixelSize: px(26)
                                color: "#1D7BE0"
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - px(56)
                                wrapMode: Text.WordWrap
                                text: {
                                    var t = (modelData.types && modelData.types.length > 0) ? ("[" + modelData.types.join(", ") + "] ") : ""
                                    return t + (modelData.hint || "")
                                }
                                font.family: "Noto Sans"
                                font.pixelSize: px(20)
                                color: "#16181D"
                            }
                        }
                    }

                    // Top words containing this character
                    Text {
                        visible: !!(charsTabCol.ci && charsTabCol.ci.topWords && charsTabCol.ci.topWords.length > 0)
                        text: "COMMON WORDS"
                        font.family: "Noto Sans"
                        font.pixelSize: px(16)
                        font.bold: true
                        color: "#555E6D"
                    }

                    Repeater {
                        model: (charsTabCol.ci && charsTabCol.ci.topWords) ? charsTabCol.ci.topWords : []
                        delegate: Row {
                            width: bodyCol.width
                            spacing: px(12)
                            Text {
                                text: modelData.word || ""
                                font.family: "Noto Sans SC"
                                font.pixelSize: px(23)
                                color: "#16181D"
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !!(modelData.reading && modelData.reading.length > 0)
                                text: modelData.reading || ""
                                font.family: "Noto Sans"
                                font.pixelSize: px(19)
                                color: "#1D7BE0"
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(px(120), parent.width - px(240))
                                elide: Text.ElideRight
                                text: modelData.gloss || ""
                                font.family: "Noto Sans"
                                font.pixelSize: px(20)
                                color: "#555E6D"
                            }
                        }
                    }

                    Text {
                        visible: !charsTabCol.ci && !(bodyCol.det && bodyCol.det.breakdown && bodyCol.det.breakdown.length > 1)
                        width: parent.width
                        text: (appRoot && appRoot.onlineLookupLoading)
                            ? "Loading character breakdown..."
                            : "Tap a character or connect to Wi-Fi for component details."
                        font.family: "Noto Sans"
                        font.pixelSize: px(21)
                        color: "#555E6D"
                    }
                }

                // =============================================================
                // TAB 6: NOTES (View & edit Lexirise saved word note)
                // =============================================================
                Column {
                    visible: sheet.activeTab === "notes"
                    width: parent.width
                    spacing: px(12)

                    Rectangle {
                        width: parent.width
                        height: px(110)
                        radius: px(8)
                        color: "#F8FAFC"
                        border.color: noteInput.activeFocus ? "#1D7BE0" : "#CBD4E1"
                        border.width: 2

                        TextEdit {
                            id: noteInput
                            anchors.fill: parent
                            anchors.margins: px(12)
                            text: sheet.noteDraft
                            font.family: "Noto Sans"
                            font.pixelSize: px(21)
                            color: "#16181D"
                            wrapMode: TextEdit.Wrap
                            onActiveFocusChanged: {
                                if (activeFocus) Qt.inputMethod.show()
                            }
                        }

                        Text {
                            visible: noteInput.text.length === 0 && !noteInput.activeFocus
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.margins: px(12)
                            text: "Tap to add a personal note for this word..."
                            font.family: "Noto Sans"
                            font.pixelSize: px(20)
                            color: "#7C8798"
                        }
                    }

                    Row {
                        spacing: px(12)

                        Rectangle {
                            width: px(176)
                            height: px(50)
                            radius: px(8)
                            color: "#1D7BE0"
                            Text {
                                anchors.centerIn: parent
                                text: "Save Note"
                                font.family: "Noto Sans"
                                font.pixelSize: px(20)
                                font.bold: true
                                color: "#FFFFFF"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: sheet.saveNote(noteInput.text)
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: sheet.noteSavedNotice
                            text: "Saved"
                            font.family: "Noto Sans"
                            font.pixelSize: px(19)
                            font.bold: true
                            color: "#1F7A4C"
                        }
                    }
                }
            }
        }
    }
}
