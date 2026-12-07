import UpgradeTool
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root

    property var model: null
    property bool allChecked: false
    property bool allEnabled: false
    property bool editable: true
    property string emptyTitle: ""
    property string emptySubtitle: ""
    property url emptyIcon: Icons.folderGray

    signal rowChecked(int row, bool checked)
    signal allToggled(bool checked)
    signal addrEdited(int row, string addr)
    signal nameEdited(int row, string name)
    signal pathEdited(int row, string path)
    signal pathCommitted(int row, string path)
    signal browseClicked(int row)
    signal removeClicked(int row)
    signal pathDoubleClicked(int row)

    readonly property int cSel: 48
    readonly property int cNo: 44
    readonly property int cAddr: 140
    readonly property int cName: 168
    readonly property int cAct: 76
    readonly property int fixedWidth: cSel + cNo + cAddr + cName + cAct

    color: Theme.card
    radius: Theme.controlRadius
    border.width: 1
    border.color: Theme.border
    clip: true

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 44
            color: Theme.tableHeader

            Row {
                anchors.fill: parent

                Item {
                    width: root.cSel
                    height: parent.height
                    CheckSquare {
                        anchors.centerIn: parent
                        checked: root.allChecked
                        enabled: root.allEnabled && root.editable
                        onToggled: root.allToggled(checked)
                    }
                }

                Text { width: root.cNo; height: parent.height; leftPadding: 8; text: qsTr("#"); color: Theme.textPrimary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontNormal; font.bold: true; verticalAlignment: Text.AlignVCenter }
                Text { width: root.cAddr; height: parent.height; leftPadding: 10; text: qsTr("Address"); color: Theme.textPrimary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontNormal; font.bold: true; verticalAlignment: Text.AlignVCenter }
                Text { width: root.cName; height: parent.height; leftPadding: 10; text: qsTr("Name"); color: Theme.textPrimary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontNormal; font.bold: true; verticalAlignment: Text.AlignVCenter }
                Text { width: Math.max(80, parent.width - root.fixedWidth); height: parent.height; leftPadding: 10; text: qsTr("Path"); color: Theme.textPrimary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontNormal; font.bold: true; verticalAlignment: Text.AlignVCenter }
                Text { width: root.cAct; height: parent.height; horizontalAlignment: Text.AlignHCenter; text: qsTr("Action"); color: Theme.textPrimary; font.family: Theme.fontFamily; font.pixelSize: Theme.fontNormal; font.bold: true; verticalAlignment: Text.AlignVCenter }
            }

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Theme.border
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: list
                anchors.fill: parent
                visible: root.model !== null && list.count > 0
                model: root.model
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Rectangle {
                    id: rowItem
                    objectName: "rkImageRow_" + index
                    width: list.width
                    height: 44
                    color: rowHover.hovered ? Theme.hover
                                            : (index % 2 === 0 ? Theme.card : Theme.rowAlt)

                    HoverHandler { id: rowHover }

                    Row {
                        anchors.fill: parent

                        Item {
                            width: root.cSel
                            height: parent.height
                            CheckSquare {
                                objectName: "rkRowCheck_" + index
                                anchors.centerIn: parent
                                checked: model.checked
                                enabled: model.selectable && root.editable
                                onToggled: root.rowChecked(index, checked)
                            }
                        }

                        Text {
                            width: root.cNo
                            height: parent.height
                            leftPadding: 8
                            text: model.no
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontNormal
                            verticalAlignment: Text.AlignVCenter
                        }

                        Item {
                            width: root.cAddr
                            height: parent.height

                            TextField {
                                id: addrField
                                objectName: "rkRowAddr_" + index
                                anchors.fill: parent
                                anchors.margins: 5
                                leftPadding: 8
                                rightPadding: 8
                                verticalAlignment: TextInput.AlignVCenter
                                enabled: root.editable
                                text: model.addr
                                placeholderText: "0x..."
                                placeholderTextColor: Theme.textDisabled
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontNormal
                                selectByMouse: true
                                selectionColor: Theme.primary
                                selectedTextColor: Theme.textOnPrimary
                                onTextEdited: if (preeditText === "") root.addrEdited(index, text)
                                onEditingFinished: root.addrEdited(index, text.trim())
                                onAccepted: focus = false
                                background: Rectangle {
                                    radius: Theme.controlRadius - 2
                                    color: addrField.activeFocus ? Theme.card : "transparent"
                                    border.width: (addrField.activeFocus || addrField.hovered) ? 1 : 0
                                    border.color: addrField.activeFocus ? Theme.primary : Theme.borderStrong
                                }
                            }
                        }

                        Item {
                            width: root.cName
                            height: parent.height

                            TextField {
                                id: nameField
                                objectName: "rkRowName_" + index
                                anchors.fill: parent
                                anchors.margins: 5
                                leftPadding: 8
                                rightPadding: 8
                                verticalAlignment: TextInput.AlignVCenter
                                enabled: root.editable
                                text: model.name
                                placeholderText: qsTr("Partition name")
                                placeholderTextColor: Theme.textDisabled
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontNormal
                                selectByMouse: true
                                selectionColor: Theme.primary
                                selectedTextColor: Theme.textOnPrimary
                                onTextEdited: if (preeditText === "") root.nameEdited(index, text)
                                onEditingFinished: root.nameEdited(index, text.trim())
                                onAccepted: focus = false
                                background: Rectangle {
                                    radius: Theme.controlRadius - 2
                                    color: nameField.activeFocus ? Theme.card : "transparent"
                                    border.width: (nameField.activeFocus || nameField.hovered) ? 1 : 0
                                    border.color: nameField.activeFocus ? Theme.primary : Theme.borderStrong
                                }
                            }
                        }

                        Item {
                            width: Math.max(80, list.width - root.fixedWidth)
                            height: parent.height

                            TextField {
                                id: pathField
                                objectName: "rkRowPath_" + index
                                anchors.fill: parent
                                anchors.margins: 5
                                leftPadding: 8
                                rightPadding: 8
                                verticalAlignment: TextInput.AlignVCenter
                                enabled: root.editable
                                text: model.path
                                placeholderText: qsTr("Select or enter image file…")
                                placeholderTextColor: Theme.textDisabled
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontNormal
                                selectByMouse: true
                                selectionColor: Theme.primary
                                selectedTextColor: Theme.textOnPrimary
                                onTextEdited: if (preeditText === "") root.pathEdited(index, text)
                                onEditingFinished: root.pathCommitted(index, text)
                                onAccepted: focus = false
                                background: Rectangle {
                                    radius: Theme.controlRadius - 2
                                    color: pathField.activeFocus ? Theme.card : "transparent"
                                    border.width: (pathField.activeFocus || pathField.hovered) ? 1 : 0
                                    border.color: pathField.activeFocus ? Theme.primary : Theme.borderStrong
                                }

                                TapHandler {
                                    onDoubleTapped: if (root.editable) { root.browseClicked(index); root.pathDoubleClicked(index); }
                                }
                            }
                        }

                        Row {
                            width: root.cAct
                            height: parent.height
                            spacing: 4
                            leftPadding: 6

                            Button {
                                id: browseBtn
                                objectName: "rkRowBrowse_" + index
                                width: 30
                                height: 30
                                anchors.verticalCenter: parent.verticalCenter
                                focusPolicy: Qt.NoFocus
                                enabled: root.editable
                                hoverEnabled: true
                                onClicked: { root.browseClicked(index); root.pathDoubleClicked(index); }
                                ToolTip.visible: hovered
                                ToolTip.text: qsTr("Select image file")
                                contentItem: Item {
                                    Image {
                                        anchors.centerIn: parent
                                        source: Icons.folderGray
                                        sourceSize.width: 16
                                        sourceSize.height: 16
                                        opacity: browseBtn.enabled ? 1.0 : 0.45
                                    }
                                }
                                background: Rectangle {
                                    radius: Theme.controlRadius - 2
                                    color: browseBtn.pressed ? Theme.buttonFacePressed
                                                             : (browseBtn.hovered ? Theme.buttonFaceHover : "transparent")
                                    border.width: browseBtn.hovered ? 1 : 0
                                    border.color: Theme.border
                                }
                            }

                            Button {
                                id: removeBtn
                                objectName: "rkRowRemove_" + index
                                width: 30
                                height: 30
                                anchors.verticalCenter: parent.verticalCenter
                                focusPolicy: Qt.NoFocus
                                enabled: root.editable
                                hoverEnabled: true
                                onClicked: root.removeClicked(index)
                                ToolTip.visible: hovered
                                ToolTip.text: qsTr("Remove row")
                                contentItem: Item {
                                    Image {
                                        anchors.centerIn: parent
                                        source: Icons.trashGray
                                        sourceSize.width: 16
                                        sourceSize.height: 16
                                        opacity: removeBtn.enabled ? 1.0 : 0.45
                                    }
                                }
                                background: Rectangle {
                                    radius: Theme.controlRadius - 2
                                    color: removeBtn.pressed ? Theme.buttonFacePressed
                                                             : (removeBtn.hovered ? Theme.buttonFaceHover : "transparent")
                                    border.width: removeBtn.hovered ? 1 : 0
                                    border.color: Theme.border
                                }
                            }
                        }
                    }

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: Theme.rowDivider
                    }
                }
            }

            EmptyState {
                anchors.fill: parent
                visible: root.model === null || list.count === 0
                icon: root.emptyIcon
                title: root.emptyTitle
                subtitle: root.emptySubtitle
            }
        }
    }
}
