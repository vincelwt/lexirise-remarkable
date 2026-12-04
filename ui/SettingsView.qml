import QtQuick 2.5

Rectangle {
    id: settingsView
    property var appRoot
    color: "#FFFFFF"

    property string draftProfile: "rmpp"
    property string draftDirection: "rtl"
    property bool draftOutlines: true
    property bool draftGrayscale: false
    property bool confirmingDisconnect: false

    function px(v) { return appRoot ? appRoot.px(v) : v }

    function loadDraftFromConfig() {
        if (!appRoot || !appRoot.config) return
        draftProfile = appRoot.config.deviceProfile || "rmpp"
        draftDirection = appRoot.config.readingDirection || "rtl"
        draftOutlines = !!appRoot.config.showBubbleOutlines
        draftGrayscale = !!appRoot.config.grayscale
        confirmingDisconnect = false
    }

    onVisibleChanged: {
        if (visible) loadDraftFromConfig()
    }

    // Header
    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: px(112)

        Rectangle {
            anchors.left: parent.left
            anchors.leftMargin: px(40)
            anchors.verticalCenter: parent.verticalCenter
            width: px(140)
            height: px(60)
            radius: px(10)
            color: "#FFFFFF"
            border.color: "#CBD4E1"
            border.width: 2
            Text {
                anchors.centerIn: parent
                text: "< Back"
                font.family: "Noto Sans"
                font.pixelSize: px(23)
                color: "#16181D"
            }
            MouseArea {
                anchors.fill: parent
                onClicked: if (appRoot) appRoot.activeScreen = "library"
            }
        }

        Row {
            anchors.centerIn: parent
            spacing: px(14)

            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: px(44)
                height: px(44)
                source: "../assets/logo.png"
                fillMode: Image.PreserveAspectFit
                smooth: true
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Settings"
                font.family: "EB Garamond"
                font.pixelSize: px(46)
                font.bold: true
                color: "#16181D"
            }
        }
    }

    Flickable {
        anchors.top: header.bottom
        anchors.topMargin: px(20)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: px(48)
        anchors.rightMargin: px(48)
        contentWidth: width
        contentHeight: formCol.implicitHeight + px(80)
        clip: true

        Column {
            id: formCol
            width: parent.width
            spacing: px(32)

            // Connected Lexirise Account
            Rectangle {
                width: parent.width
                height: accountRow.implicitHeight + px(48)
                radius: px(14)
                color: "#F8FAFC"
                border.color: "#CBD4E1"
                border.width: 2

                Row {
                    id: accountRow
                    anchors.fill: parent
                    anchors.margins: px(24)
                    spacing: px(20)

                    Column {
                        width: parent.width - px(290)
                        spacing: px(8)

                        Row {
                            spacing: px(12)
                            Text {
                                text: "Lexirise Account"
                                font.family: "Noto Sans"
                                font.pixelSize: px(26)
                                font.bold: true
                                color: "#16181D"
                            }
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: px(126)
                                height: px(34)
                                radius: px(8)
                                color: "#E8F7EF"
                                border.color: "#1F7A4C"
                                border.width: 2
                                Text {
                                    anchors.centerIn: parent
                                    text: "Connected"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(17)
                                    font.bold: true
                                    color: "#1F7A4C"
                                }
                            }
                        }

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            text: (appRoot && appRoot.config && appRoot.config.userName && appRoot.config.userName.length > 0)
                                ? appRoot.config.userName
                                : ("Linked device (" + (appRoot && appRoot.config ? appRoot.config.apiKeyPreview : "") + ")")
                            font.family: "Noto Sans"
                            font.pixelSize: px(23)
                            color: "#16181D"
                        }

                        Text {
                            visible: !!(appRoot && appRoot.config && appRoot.config.userLanguages && appRoot.config.userLanguages.length > 0)
                            text: "Study languages: " + (appRoot && appRoot.config && appRoot.config.userLanguages
                                ? appRoot.config.userLanguages.join(", ").toUpperCase()
                                : "")
                            font.family: "Noto Sans"
                            font.pixelSize: px(20)
                            color: "#555E6D"
                        }
                    }

                    // Disconnect button with 2-tap safety
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: px(260)
                        spacing: px(10)

                        Rectangle {
                            visible: !settingsView.confirmingDisconnect
                            width: parent.width
                            height: px(62)
                            radius: px(10)
                            color: "#FFFFFF"
                            border.color: "#D94126"
                            border.width: 2
                            Text {
                                anchors.centerIn: parent
                                text: "Disconnect"
                                font.family: "Noto Sans"
                                font.pixelSize: px(22)
                                font.bold: true
                                color: "#D94126"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: settingsView.confirmingDisconnect = true
                            }
                        }

                        Row {
                            visible: settingsView.confirmingDisconnect
                            spacing: px(10)
                            width: parent.width

                            Rectangle {
                                width: px(130)
                                height: px(62)
                                radius: px(10)
                                color: "#D94126"
                                Text {
                                    anchors.centerIn: parent
                                    text: "Confirm"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(21)
                                    font.bold: true
                                    color: "#FFFFFF"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        settingsView.confirmingDisconnect = false
                                        if (appRoot) appRoot.disconnectAccount()
                                    }
                                }
                            }
                            Rectangle {
                                width: px(120)
                                height: px(62)
                                radius: px(10)
                                color: "#FFFFFF"
                                border.color: "#CBD4E1"
                                border.width: 2
                                Text {
                                    anchors.centerIn: parent
                                    text: "Cancel"
                                    font.family: "Noto Sans"
                                    font.pixelSize: px(21)
                                    color: "#16181D"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: settingsView.confirmingDisconnect = false
                                }
                            }
                        }
                    }
                }
            }

            // Reading direction
            Column {
                width: parent.width
                spacing: px(12)
                Text {
                    text: "Comic Reading Direction"
                    font.family: "Noto Sans"
                    font.pixelSize: px(25)
                    font.bold: true
                    color: "#16181D"
                }
                Row {
                    spacing: px(14)
                    Repeater {
                        model: [
                            { id: "rtl", label: "Right-to-Left (Manga)" },
                            { id: "ltr", label: "Left-to-Right (Webtoon)" }
                        ]
                        delegate: Rectangle {
                            property bool active: settingsView.draftDirection === modelData.id
                            width: px(330)
                            height: px(64)
                            radius: px(10)
                            color: active ? "#1D7BE0" : "#FFFFFF"
                            border.color: active ? "#1D7BE0" : "#CBD4E1"
                            border.width: 2
                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                font.family: "Noto Sans"
                                font.pixelSize: px(22)
                                font.bold: active
                                color: active ? "#FFFFFF" : "#16181D"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: settingsView.draftDirection = modelData.id
                            }
                        }
                    }
                }
            }

            // Bubble outlines
            Column {
                width: parent.width
                spacing: px(12)
                Text {
                    text: "Speech Bubble Outlines"
                    font.family: "Noto Sans"
                    font.pixelSize: px(25)
                    font.bold: true
                    color: "#16181D"
                }
                Row {
                    spacing: px(14)
                    Repeater {
                        model: [
                            { val: true, label: "Show Subtle Outlines" },
                            { val: false, label: "Hide Outlines" }
                        ]
                        delegate: Rectangle {
                            property bool active: settingsView.draftOutlines === modelData.val
                            width: px(300)
                            height: px(64)
                            radius: px(10)
                            color: active ? "#1D7BE0" : "#FFFFFF"
                            border.color: active ? "#1D7BE0" : "#CBD4E1"
                            border.width: 2
                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                font.family: "Noto Sans"
                                font.pixelSize: px(22)
                                font.bold: active
                                color: active ? "#FFFFFF" : "#16181D"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: settingsView.draftOutlines = modelData.val
                            }
                        }
                    }
                }
            }

            // Device display profile
            Column {
                width: parent.width
                spacing: px(12)
                Text {
                    text: "Device Display Profile"
                    font.family: "Noto Sans"
                    font.pixelSize: px(25)
                    font.bold: true
                    color: "#16181D"
                }
                Row {
                    spacing: px(14)
                    Repeater {
                        model: [
                            { id: "rmpp", label: "Paper Pro" },
                            { id: "move", label: "Paper Pro Move" },
                            { id: "rm2", label: "reMarkable 2" }
                        ]
                        delegate: Rectangle {
                            property bool active: settingsView.draftProfile === modelData.id
                            width: px(230)
                            height: px(64)
                            radius: px(10)
                            color: active ? "#1D7BE0" : "#FFFFFF"
                            border.color: active ? "#1D7BE0" : "#CBD4E1"
                            border.width: 2
                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                font.family: "Noto Sans"
                                font.pixelSize: px(22)
                                font.bold: active
                                color: active ? "#FFFFFF" : "#16181D"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    settingsView.draftProfile = modelData.id
                                    settingsView.draftGrayscale = (modelData.id === "rm2")
                                }
                            }
                        }
                    }
                }
            }

            // Color vs Grayscale download
            Column {
                width: parent.width
                spacing: px(12)
                Text {
                    text: "Comic Image Mode"
                    font.family: "Noto Sans"
                    font.pixelSize: px(25)
                    font.bold: true
                    color: "#16181D"
                }
                Row {
                    spacing: px(14)
                    Repeater {
                        model: [
                            { val: false, label: "Color (Paper Pro / Move)" },
                            { val: true, label: "Grayscale (rM2 / smaller)" }
                        ]
                        delegate: Rectangle {
                            property bool active: settingsView.draftGrayscale === modelData.val
                            width: px(320)
                            height: px(64)
                            radius: px(10)
                            color: active ? "#1D7BE0" : "#FFFFFF"
                            border.color: active ? "#1D7BE0" : "#CBD4E1"
                            border.width: 2
                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                font.family: "Noto Sans"
                                font.pixelSize: px(22)
                                font.bold: active
                                color: active ? "#FFFFFF" : "#16181D"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: settingsView.draftGrayscale = modelData.val
                            }
                        }
                    }
                }
            }

            // Save + Sync row
            Row {
                spacing: px(18)

                Rectangle {
                    width: px(280)
                    height: px(76)
                    radius: px(12)
                    color: "#1D7BE0"
                    Text {
                        anchors.centerIn: parent
                        text: "Save Settings"
                        font.family: "Noto Sans"
                        font.pixelSize: px(26)
                        font.bold: true
                        color: "#FFFFFF"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (!appRoot) return
                            appRoot.send(appRoot.msgSaveConfig, {
                                deviceProfile: settingsView.draftProfile,
                                readingDirection: settingsView.draftDirection,
                                showBubbleOutlines: settingsView.draftOutlines,
                                grayscale: settingsView.draftGrayscale
                            })
                            appRoot.showBanner("Settings saved", false)
                            appRoot.activeScreen = "library"
                        }
                    }
                }

                Rectangle {
                    width: px(280)
                    height: px(76)
                    radius: px(12)
                    color: "#FFFFFF"
                    border.color: "#16181D"
                    border.width: 2
                    Text {
                        anchors.centerIn: parent
                        text: "Sync Queue (" + (appRoot ? appRoot.pendingSyncCount : 0) + ")"
                        font.family: "Noto Sans"
                        font.pixelSize: px(24)
                        font.bold: true
                        color: "#16181D"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (appRoot) appRoot.send(appRoot.msgFlushSyncQueue, {})
                    }
                }
            }
        }
    }
}
