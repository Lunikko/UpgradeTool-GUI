import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import UpgradeTool

Item {
    id: page
    objectName: "RockchipDownloadImagePage"

    Card {
        anchors.fill: parent

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            SectionTitle {
                text: qsTr("Raw Image Flash")
                Layout.fillWidth: true
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                AppTextField {
                    id: dirField
                    objectName: "rkImageDir"
                    Layout.fillWidth: true
                    placeholderText: qsTr("Optional: split package directory or parameter.txt")
                    text: app.rockchip.imageDir
                    enabled: !app.interactionLocked
                    onAccepted: app.rockchip.setImageDir(text)
                    onEditingFinished: {
                        if (text.trim() !== app.rockchip.imageDir)
                            app.rockchip.setImageDir(text);
                    }
                }

                PrimaryButton {
                    objectName: "rkBrowseDir"
                    text: qsTr("Select Directory…")
                    iconSource: Icons.folderWhite
                    hPadding: 14
                    enabled: !app.interactionLocked
                    onClicked: folderDialog.open()
                }

                SecondaryButton {
                    objectName: "rkLoadParameter"
                    text: qsTr("Select parameter.txt…")
                    iconSource: Icons.fileGray
                    hPadding: 14
                    enabled: !app.interactionLocked
                    onClicked: parameterDialog.open()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                SecondaryButton {
                    objectName: "rkAddPartition"
                    text: qsTr("Add Partition")
                    iconSource: Icons.plusGray
                    hPadding: 14
                    enabled: !app.interactionLocked
                    onClicked: app.rockchip.imageEntries.addRow()
                }

                SecondaryButton {
                    objectName: "rkReadPartitions"
                    text: qsTr("Read Device Partitions")
                    iconSource: Icons.chipGray
                    hPadding: 14
                    enabled: !app.interactionLocked && app.hasDevice
                    onClicked: app.rockchip.readDevicePartitions()

                    ToolTip.visible: hovered && !enabled && !app.interactionLocked
                    ToolTip.text: qsTr("No device detected. Connect or switch to Loader/Maskrom mode")
                }

                Text {
                    id: imageHintText
                    objectName: "rkImageHint"
                    Layout.fillWidth: true
                    text: app.rockchip.imageHint
                    color: app.rockchip.imageHintError ? Theme.danger : Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontNormal
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.WordWrap
                }
            }

            ImageTable {
                objectName: "rkImageTable"
                Layout.fillWidth: true
                Layout.fillHeight: true
                model: app.rockchip.imageEntries
                editable: !app.interactionLocked
                emptyIcon: Icons.chipGray
                emptyTitle: qsTr("No partition entries")
                emptySubtitle: qsTr("Click \"Add Partition\" to flash a custom partition, \"Read Device Partitions\" to load from the device, or select a split package directory or parameter.txt above")
                allChecked: app.rockchip.imageEntries.checkedCount > 0
                            && app.rockchip.imageEntries.checkedCount === app.rockchip.imageEntries.checkableCount
                allEnabled: app.rockchip.imageEntries.checkableCount > 0 && !app.interactionLocked
                onRowChecked: (row, checked) => app.rockchip.imageEntries.setChecked(row, checked)
                onAllToggled: (checked) => app.rockchip.imageEntries.setAllChecked(checked)
                onAddrEdited: (row, addr) => app.rockchip.imageEntries.setAddr(row, addr)
                onNameEdited: (row, name) => app.rockchip.imageEntries.setName(row, name)
                onPathEdited: (row, path) => app.rockchip.imageEntries.editPath(row, path)
                onPathCommitted: (row, path) => app.rockchip.imageEntries.setPath(row, path)
                onBrowseClicked: (row) => {
                    pathDialog.targetRow = row;
                    pathDialog.open();
                }
                onRemoveClicked: (row) => app.rockchip.imageEntries.removeRow(row)
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 20

                AppCheckBox {
                    id: rebootBox
                    objectName: "rkImageReboot"
                    text: qsTr("Reboot device when done")
                    checked: true
                    enabled: !app.interactionLocked
                }

                AppCheckBox {
                    id: forceAddrBox
                    objectName: "rkForceByAddress"
                    text: qsTr("Force write by address")
                    enabled: !app.interactionLocked
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Ignore partition names and write directly to the sector addresses in the table")
                }

                Item { Layout.fillWidth: true }

                PrimaryButton {
                    objectName: "rkImageExecute"
                    text: qsTr("Execute")
                    iconSource: Icons.playWhite
                    enabled: !app.interactionLocked && app.rockchip.imageEntries.checkedCount > 0 && app.hasDevice
                    onClicked: app.rockchip.executeImageDownload(rebootBox.checked, forceAddrBox.checked)

                    ToolTip.visible: hovered && !enabled && !app.interactionLocked
                    ToolTip.text: !app.hasDevice ? qsTr("No device detected. Connect or switch to Loader/Maskrom mode")
                                                 : qsTr("Select at least one partition")
                }

                SecondaryButton {
                    objectName: "rkSwitchButton"
                    text: qsTr("Switch")
                    iconSource: Icons.switchBlue
                    busy: app.switching
                    enabled: !app.interactionLocked && app.adbReady
                    onClicked: app.switchToLoader()

                    ToolTip.visible: hovered && !enabled && !app.interactionLocked
                    ToolTip.text: qsTr("No ADB device detected")
                }

                SecondaryButton {
                    objectName: "rkImageClear"
                    text: qsTr("Clear")
                    iconSource: Icons.trashGray
                    enabled: !app.interactionLocked
                    onClicked: app.rockchip.clearImage()
                }
            }
        }
    }

    Connections {
        target: app.rockchip
        function onImageStateChanged() {
            if (!dirField.activeFocus)
                dirField.text = app.rockchip.imageDir;
        }
    }

    AppFilePicker {
        id: folderDialog
        mode: AppFilePicker.OpenFolder
        titleText: qsTr("Select Split Package Directory")
        persistKey: "image_dir"
        defaultFolder: app.rockchip.imageDir !== "" ? app.pathUrl(app.dirOf(app.rockchip.imageDir)) : ""
        onAccepted: {
            var dir = app.toLocalPath(selectedFolder.toString());
            app.rockchip.setImageDir(dir);
        }
    }

    AppFilePicker {
        id: parameterDialog
        mode: AppFilePicker.OpenFile
        titleText: qsTr("Select Parameter File")
        nameFilters: [qsTr("Parameter files (parameter* *.txt)"), qsTr("All files (*)")]
        persistKey: "parameter_file"
        defaultFolder: app.rockchip.imageDir !== "" ? app.pathUrl(app.dirOf(app.rockchip.imageDir)) : ""
        onAccepted: {
            var file = app.toLocalPath(selectedFile.toString());
            app.rockchip.setImageDir(file);
        }
    }

    AppFilePicker {
        id: pathDialog
        mode: AppFilePicker.OpenFile
        property int targetRow: -1
        titleText: qsTr("Select Image File")
        nameFilters: [qsTr("Image files (*.img *.bin *.txt)"), qsTr("All files (*)")]
        persistKey: "open_file"
        defaultFolder: app.rockchip.imageDir !== "" ? app.pathUrl(app.dirOf(app.rockchip.imageDir)) : ""
        onAccepted: {
            var file = app.toLocalPath(selectedFile.toString());
            app.rockchip.imageEntries.setPath(pathDialog.targetRow, file);
        }
    }
}
