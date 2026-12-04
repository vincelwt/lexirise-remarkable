import QtQuick 2.5

Rectangle {
    id: pairView
    property var appRoot
    color: "#FFFFFF"

    property string code: ""
    property bool submitting: false
    property string errorMessage: ""

    function px(v) { return appRoot ? appRoot.px(v) : v }

    function appendDigit(d) {
        if (submitting) return
        if (code.length >= 6) return
        errorMessage = ""
        code = code + d
        if (code.length === 6) {
            submitCode()
        }
    }

    function backspace() {
        if (submitting) return
        if (code.length === 0) return
        errorMessage = ""
        code = code.slice(0, code.length - 1)
    }

    function clearCode() {
        if (submitting) return
        errorMessage = ""
        code = ""
    }

    function submitCode() {
        if (!appRoot || code.length !== 6 || submitting) return
        submitting = true
        errorMessage = ""
        appRoot.claimPairCode(code)
    }

    function onPairFailed(message) {
        submitting = false
        errorMessage = message || "Invalid or expired pairing code. Try again."
        code = ""
    }

    function onPairSucceeded() {
        submitting = false
        errorMessage = ""
        code = ""
    }

    // Close button in top right
    Rectangle {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: px(36)
        anchors.rightMargin: px(40)
        width: px(68)
        height: px(64)
        radius: px(12)
        color: "#FFFFFF"
        border.color: "#CBD4E1"
        border.width: 2

        Text {
            anchors.centerIn: parent
            text: "×"
            font.family: "Noto Sans"
            font.pixelSize: px(36)
            color: "#16181D"
        }
        MouseArea {
            anchors.fill: parent
            onClicked: if (appRoot) appRoot.close()
        }
    }

    // Centered pairing flow
    Column {
        anchors.centerIn: parent
        width: Math.min(parent.width - px(96), px(760))
        spacing: px(28)

        // Lexirise brand lockup
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: px(20)

            Image {
                width: px(88)
                height: px(88)
                source: "../assets/logo.png"
                fillMode: Image.PreserveAspectFit
                smooth: true
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: px(2)

                Text {
                    text: "Lexirise"
                    font.family: "EB Garamond"
                    font.pixelSize: px(62)
                    font.bold: true
                    color: "#16181D"
                }
                Text {
                    text: "for reMarkable"
                    font.family: "Noto Sans"
                    font.pixelSize: px(22)
                    font.bold: true
                    color: "#1D7BE0"
                }
            }
        }

        // Heading and instructions
        Column {
            width: parent.width
            spacing: px(12)

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "Connect your account"
                font.family: "Noto Sans"
                font.pixelSize: px(34)
                font.bold: true
                color: "#16181D"
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: "Open lexirise.app/settings on your phone or computer, open Account -> reMarkable, and tap the 6-digit code below."
                font.family: "Noto Sans"
                font.pixelSize: px(24)
                color: "#555E6D"
            }
        }

        // 6-digit slots (3 + gap + 3)
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: px(14)

            Repeater {
                model: 6
                delegate: Item {
                    width: px(index === 2 ? 104 : 84)
                    height: px(108)

                    Rectangle {
                        width: px(84)
                        height: px(108)
                        radius: px(14)
                        color: index < pairView.code.length ? "#E8F3FF" : "#F5F7FA"
                        border.color: (index === pairView.code.length && !pairView.submitting)
                            ? "#1D7BE0"
                            : (index < pairView.code.length ? "#1D7BE0" : "#C5CEDB")
                        border.width: index === pairView.code.length ? 4 : 2

                        Text {
                            anchors.centerIn: parent
                            text: index < pairView.code.length ? pairView.code.charAt(index) : ""
                            font.family: "Noto Sans Mono"
                            font.pixelSize: px(50)
                            font.bold: true
                            color: "#16181D"
                        }
                    }
                }
            }
        }

        // Status / Error line
        Item {
            width: parent.width
            height: px(46)

            Text {
                anchors.centerIn: parent
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: pairView.submitting || pairView.errorMessage.length > 0
                text: pairView.submitting ? "Connecting to Lexirise..." : pairView.errorMessage
                font.family: "Noto Sans"
                font.pixelSize: px(23)
                font.bold: pairView.submitting
                color: pairView.submitting ? "#1D7BE0" : "#D94126"
            }
        }

        // Large e-ink 0-9 keypad
        Grid {
            anchors.horizontalCenter: parent.horizontalCenter
            columns: 3
            spacing: px(18)

            Repeater {
                model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "Clear", "0", "⌫"]
                delegate: Rectangle {
                    property bool isAction: modelData === "Clear" || modelData === "⌫"
                    width: px(190)
                    height: px(104)
                    radius: px(16)
                    color: keypadArea.pressed
                        ? (isAction ? "#E4EAF2" : "#1D7BE0")
                        : (isAction ? "#F5F7FA" : "#FFFFFF")
                    border.color: isAction ? "#C5CEDB" : "#16181D"
                    border.width: 2

                    Text {
                        anchors.centerIn: parent
                        text: modelData
                        font.family: isAction ? "Noto Sans" : "Noto Sans Mono"
                        font.pixelSize: isAction ? px(26) : px(42)
                        font.bold: true
                        color: keypadArea.pressed && !isAction ? "#FFFFFF" : "#16181D"
                    }

                    MouseArea {
                        id: keypadArea
                        anchors.fill: parent
                        enabled: !pairView.submitting
                        onClicked: {
                            if (modelData === "Clear") {
                                pairView.clearCode()
                            } else if (modelData === "⌫") {
                                pairView.backspace()
                            } else {
                                pairView.appendDigit(modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
