import QtQuick 2.5

Rectangle {
    id: charView
    property var appRoot
    color: "#FFFFFF"

    property string selectedLanguage: ""
    property string selectedSource: "due"
    property var characters: []
    property int currentIndex: 0
    property bool loading: false
    property bool showTraceGuide: true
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

    function currentItem() {
        if (!characters || currentIndex < 0 || currentIndex >= characters.length) return null
        return characters[currentIndex]
    }

    function loadCharacters(lang, src) {
        if (!appRoot) return
        if (lang && lang.length > 0) selectedLanguage = lang
        if (src && src.length > 0) selectedSource = src
        loading = true
        appRoot.fetchCharacterPractice(effectiveLanguage(), selectedSource, 30)
    }

    function onCharactersLoaded(payload) {
        loading = false
        characters = (payload && payload.characters) ? payload.characters : []
        currentIndex = 0
        clearAllBoxes()
    }

    function clearAllBoxes() {
        for (var i = 0; i < gridRepeater.count; i++) {
            var item = gridRepeater.itemAt(i)
            if (item && item.clear) item.clear()
        }
    }

    function prevCharacter() {
        if (!characters || characters.length === 0) return
        if (currentIndex > 0) {
            currentIndex = currentIndex - 1
            clearAllBoxes()
        }
    }

    function nextCharacter() {
        if (!characters || characters.length === 0) return
        if (currentIndex + 1 < characters.length) {
            currentIndex = currentIndex + 1
            clearAllBoxes()
        }
    }

    function updateWordProficiency(vocabId, prof) {
        if (!appRoot) return
        appRoot.updateVocabProficiency(vocabId, prof)
        // Optimistically reflect state in current item
        var item = currentItem()
        if (!item || !item.words) return
        var copy = characters.slice(0)
        var words = item.words.slice(0)
        for (var i = 0; i < words.length; i++) {
            if (words[i].vocabularyId === vocabId) {
                words[i].proficiency = prof
            }
        }
        copy[currentIndex].words = words
        characters = copy
    }

    function practiceLinkedWordsInSrs() {
        var item = currentItem()
        if (!item || !item.words || item.words.length === 0 || !appRoot) return
        var ids = []
        for (var i = 0; i < item.words.length; i++) {
            ids.push(item.words[i].vocabularyId)
        }
        appRoot.openWordPracticeForVocabulary(effectiveLanguage(), ids)
    }

    function componentSummary(item) {
        if (!item || !item.components || item.components.length === 0) return ""
        var parts = []
        for (var i = 0; i < item.components.length; i++) {
            var c = item.components[i]
            var label = c.character
            if (c.hint && c.hint.length > 0) {
                label = label + " (" + c.hint + ")"
            }
            parts.push(label)
        }
        return parts.join("   +   ")
    }

    onVisibleChanged: {
        if (visible && (!characters || characters.length === 0) && !loading) {
            loadCharacters("", selectedSource)
        }
    }

    Column {
        anchors.fill: parent
        anchors.leftMargin: px(44)
        anchors.rightMargin: px(44)
        anchors.topMargin: px(20)
        anchors.bottomMargin: px(28)
        spacing: px(20)

        // Top filter & navigation bar
        Item {
            width: parent.width
            height: px(64)

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(10)

                // Languages
                Repeater {
                    model: charView.languageList()
                    delegate: Rectangle {
                        property bool active: charView.effectiveLanguage() === modelData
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
                            onClicked: charView.loadCharacters(modelData, charView.selectedSource)
                        }
                    }
                }

                Item { width: px(12); height: 1 }

                // Source filters
                Repeater {
                    model: [
                        { id: "due", label: "Due" },
                        { id: "learning", label: "Learning" },
                        { id: "recent", label: "Recent" },
                        { id: "all", label: "All" }
                    ]
                    delegate: Rectangle {
                        property bool active: charView.selectedSource === modelData.id
                        width: px(118)
                        height: px(52)
                        radius: px(10)
                        color: active ? "#16181D" : "#FFFFFF"
                        border.color: active ? "#16181D" : "#CBD4E1"
                        border.width: 2
                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            font.family: "Noto Sans"
                            font.pixelSize: px(20)
                            font.bold: active
                            color: active ? "#FFFFFF" : "#16181D"
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: charView.loadCharacters(charView.effectiveLanguage(), modelData.id)
                        }
                    }
                }
            }

            // Prev / Next counter
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(10)
                visible: charView.characters && charView.characters.length > 0

                Rectangle {
                    width: px(96)
                    height: px(52)
                    radius: px(10)
                    color: "#FFFFFF"
                    border.color: charView.currentIndex > 0 ? "#16181D" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "< Prev"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        color: charView.currentIndex > 0 ? "#16181D" : "#9AA7BA"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: charView.prevCharacter()
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: (charView.currentIndex + 1) + " / " + charView.characters.length
                    font.family: "Noto Sans Mono"
                    font.pixelSize: px(22)
                    font.bold: true
                    color: "#16181D"
                }

                Rectangle {
                    width: px(96)
                    height: px(52)
                    radius: px(10)
                    color: "#1D7BE0"
                    border.color: "#1D7BE0"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Next >"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: charView.nextCharacter()
                    }
                }
            }
        }

        // Loading / Empty state
        Item {
            visible: charView.loading || !charView.characters || charView.characters.length === 0
            width: parent.width
            height: px(420)

            Column {
                anchors.centerIn: parent
                width: Math.min(parent.width - px(80), px(640))
                spacing: px(16)

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: charView.loading ? "Loading practice characters..." : "No saved words found for this filter"
                    font.family: "Noto Sans"
                    font.pixelSize: px(30)
                    font.bold: true
                    color: "#16181D"
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    visible: !charView.loading
                    text: "Save words while reading comics or try switching language or filter to All."
                    font.family: "Noto Sans"
                    font.pixelSize: px(22)
                    color: "#555E6D"
                }
            }
        }

        // Reference character header
        Row {
            id: refRow
            visible: !charView.loading && !!charView.currentItem()
            width: parent.width
            spacing: px(28)

            property var item: charView.currentItem()

            // Big reference character in Tianzi-ge frame
            Rectangle {
                width: px(196)
                height: px(196)
                radius: px(14)
                color: "#F8FAFC"
                border.color: "#1D7BE0"
                border.width: 3

                Text {
                    anchors.centerIn: parent
                    text: refRow.item ? refRow.item.character : ""
                    font.family: "Noto Sans SC"
                    font.pixelSize: px(124)
                    color: "#16181D"
                }
            }

            Column {
                width: parent.width - px(224)
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(10)

                Row {
                    spacing: px(14)

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: (refRow.item && refRow.item.reading) ? refRow.item.reading : ""
                        font.family: "Noto Sans"
                        font.pixelSize: px(34)
                        font.bold: true
                        color: "#1D7BE0"
                    }

                    Rectangle {
                        visible: !!(refRow.item && refRow.item.strokeCount)
                        anchors.verticalCenter: parent.verticalCenter
                        width: strokeText.implicitWidth + px(24)
                        height: px(40)
                        radius: px(8)
                        color: "#F5F7FA"
                        border.color: "#CBD4E1"
                        border.width: 2
                        Text {
                            id: strokeText
                            anchors.centerIn: parent
                            text: (refRow.item && refRow.item.strokeCount) ? (refRow.item.strokeCount + " strokes") : ""
                            font.family: "Noto Sans"
                            font.pixelSize: px(20)
                            color: "#16181D"
                        }
                    }

                    Rectangle {
                        visible: !!(refRow.item && refRow.item.dueWordCount > 0)
                        anchors.verticalCenter: parent.verticalCenter
                        width: dueBadge.implicitWidth + px(24)
                        height: px(40)
                        radius: px(8)
                        color: "#FFF7E6"
                        border.color: "#D48806"
                        border.width: 2
                        Text {
                            id: dueBadge
                            anchors.centerIn: parent
                            text: (refRow.item ? refRow.item.dueWordCount : 0) + " SRS due"
                            font.family: "Noto Sans"
                            font.pixelSize: px(19)
                            font.bold: true
                            color: "#D48806"
                        }
                    }
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    text: (refRow.item && refRow.item.gloss) ? refRow.item.gloss : ""
                    font.family: "Noto Sans"
                    font.pixelSize: px(27)
                    font.bold: true
                    color: "#16181D"
                }

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    visible: !!(refRow.item && refRow.item.hint)
                    text: (refRow.item && refRow.item.hint) ? refRow.item.hint : ""
                    font.family: "Noto Sans"
                    font.pixelSize: px(21)
                    color: "#555E6D"
                }

                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    visible: charView.componentSummary(refRow.item).length > 0
                    text: "Parts: " + charView.componentSummary(refRow.item)
                    font.family: "Noto Sans SC"
                    font.pixelSize: px(21)
                    color: "#1F7A4C"
                }
            }
        }

        // Practice toolbar
        Row {
            visible: !charView.loading && !!charView.currentItem()
            width: parent.width
            spacing: px(14)

            Rectangle {
                width: px(220)
                height: px(54)
                radius: px(10)
                color: charView.showTraceGuide ? "#E8F3FF" : "#F5F7FA"
                border.color: charView.showTraceGuide ? "#1D7BE0" : "#CBD4E1"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "Trace Guide: " + (charView.showTraceGuide ? "On" : "Off")
                    font.family: "Noto Sans"
                    font.pixelSize: px(20)
                    font.bold: true
                    color: "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: charView.showTraceGuide = !charView.showTraceGuide
                }
            }

            Repeater {
                model: [
                    { label: "Fine", w: 3 },
                    { label: "Med", w: 5 },
                    { label: "Thick", w: 8 }
                ]
                delegate: Rectangle {
                    property bool active: charView.penThickness === modelData.w
                    width: px(92)
                    height: px(54)
                    radius: px(10)
                    color: active ? "#16181D" : "#FFFFFF"
                    border.color: active ? "#16181D" : "#CBD4E1"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: modelData.label
                        font.family: "Noto Sans"
                        font.pixelSize: px(19)
                        color: active ? "#FFFFFF" : "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: charView.penThickness = modelData.w
                    }
                }
            }

            Rectangle {
                width: px(136)
                height: px(54)
                radius: px(10)
                color: charView.manualEraser ? "#D94126" : "#FFFFFF"
                border.color: charView.manualEraser ? "#D94126" : "#CBD4E1"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: charView.manualEraser ? "Eraser: On" : "Eraser"
                    font.family: "Noto Sans"
                    font.pixelSize: px(20)
                    font.bold: charView.manualEraser
                    color: charView.manualEraser ? "#FFFFFF" : "#16181D"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: charView.manualEraser = !charView.manualEraser
                }
            }

            Rectangle {
                width: px(152)
                height: px(54)
                radius: px(10)
                color: "#FFFFFF"
                border.color: "#D94126"
                border.width: 2
                Text {
                    anchors.centerIn: parent
                    text: "Clear Sheet"
                    font.family: "Noto Sans"
                    font.pixelSize: px(20)
                    font.bold: true
                    color: "#D94126"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: charView.clearAllBoxes()
                }
            }
        }

        // 3x2 Tianzi-ge (田字格) stylus practice grid
        Grid {
            id: practiceGrid
            visible: !charView.loading && !!charView.currentItem()
            anchors.horizontalCenter: parent.horizontalCenter
            columns: 3
            spacing: px(20)

            property real cellSize: Math.min(
                Math.floor((charView.width - px(88) - px(40)) / 3),
                px(360)
            )

            Repeater {
                id: gridRepeater
                model: 6
                delegate: WritingCanvas {
                    appRoot: charView.appRoot
                    width: practiceGrid.cellSize
                    height: practiceGrid.cellSize
                    guideType: "tianzi"
                    ghostText: charView.currentItem() ? charView.currentItem().character : ""
                    showGhost: charView.showTraceGuide && index < 2
                    penWidth: px(charView.penThickness)
                    manualEraser: charView.manualEraser
                    activeBorder: index === 0
                }
            }
        }

        // Linked Lexirise Vocabulary strip
        Column {
            visible: !charView.loading && !!charView.currentItem() && charView.currentItem().words && charView.currentItem().words.length > 0
            width: parent.width
            spacing: px(12)

            Item {
                width: parent.width
                height: px(52)

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: "From your Lexirise vocabulary"
                    font.family: "Noto Sans"
                    font.pixelSize: px(23)
                    font.bold: true
                    color: "#16181D"
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: px(320)
                    height: px(50)
                    radius: px(10)
                    color: "#E8F3FF"
                    border.color: "#1D7BE0"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Practice these words ->"
                        font.family: "Noto Sans"
                        font.pixelSize: px(20)
                        font.bold: true
                        color: "#1D7BE0"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: charView.practiceLinkedWordsInSrs()
                    }
                }
            }

            Repeater {
                model: (charView.currentItem() && charView.currentItem().words) ? charView.currentItem().words : []
                delegate: Rectangle {
                    id: vocabWordRow
                    property int modelProficiency: modelData.proficiency
                    property int modelVocabId: modelData.vocabularyId
                    width: charView.width - px(88)
                    height: px(74)
                    radius: px(10)
                    color: "#F8FAFC"
                    border.color: "#CBD4E1"
                    border.width: 2

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: px(20)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: px(16)
                        width: parent.width - px(370)

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.text
                            font.family: "Noto Sans SC"
                            font.pixelSize: px(30)
                            font.bold: true
                            color: "#16181D"
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !!(modelData.reading)
                            text: modelData.reading || ""
                            font.family: "Noto Sans"
                            font.pixelSize: px(21)
                            color: "#1D7BE0"
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: px(280)
                            elide: Text.ElideRight
                            text: modelData.translation || ""
                            font.family: "Noto Sans"
                            font.pixelSize: px(21)
                            color: "#555E6D"
                        }
                    }

                    // Quick proficiency controls synced to Lexirise
                    Row {
                        anchors.right: parent.right
                        anchors.rightMargin: px(14)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: px(8)

                        Repeater {
                            model: [
                                { p: 2, label: "Learn", col: "#D48806", bg: "#FFF7E6" },
                                { p: 3, label: "Fresh", col: "#1D7BE0", bg: "#E8F3FF" },
                                { p: 4, label: "Known", col: "#1F7A4C", bg: "#E8F7EF" }
                            ]
                            delegate: Rectangle {
                                property bool selected: modelData.p === vocabWordRow.modelProficiency
                                width: px(98)
                                height: px(46)
                                radius: px(8)
                                color: selected ? modelData.col : "#FFFFFF"
                                border.color: selected ? modelData.col : "#CBD4E1"
                                border.width: 2

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(18)
                                    font.bold: selected
                                    color: selected ? "#FFFFFF" : "#16181D"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: charView.updateWordProficiency(vocabWordRow.modelVocabId, modelData.p)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
