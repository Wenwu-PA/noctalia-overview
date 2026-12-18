import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Native

Rectangle {
    id: root
    width: 1280
    height: 800
    property color accent: theme.primary || "#c2b5ff"
    property color ink: theme.on_surface || "#f4efff"
    property color muted: theme.on_surface_variant || "#cabfd8"
    property color panel: theme.surface_container_high || "#292534"
    property color surface: theme.surface_container || "#191622"
    property string selectedSpace
    property string failure
    property bool opened: false
    color: Qt.alpha(theme.surface || "#111017", 0.94)
    opacity: opened ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 165 } }
    Component.onCompleted: {
        opened = true
        search.forceActiveFocus()
    }
    function dismiss() {
        opened = false
        exitTimer.start()
    }
    Timer { id: exitTimer; interval: 170; onTriggered: Qt.quit() }
    Shortcut { sequence: "Escape"; onActivated: root.dismiss() }
    function act(action, card, destination) {
        if (demo) return
        failure = backend.act(action, card?.address || "", destination || "", card?.pid || 0)
        if (!failure) dismiss()
    }
    component Pill: Button {
        id: pill
        padding: 12
        horizontalPadding: 20
        background: Rectangle {
            radius: height / 2
            color: pill.hovered || pill.down ? root.accent : root.panel
        }
        contentItem: Text {
            text: pill.text
            color: pill.hovered || pill.down ? (theme.on_primary || "#171329") : root.ink
            font.pixelSize: 15
            horizontalAlignment: Text.AlignHCenter
        }
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Math.min(width * 0.045, 76)
        spacing: 22
        scale: root.opened ? 1 : 0.94
        Behavior on scale { NumberAnimation { duration: 230; easing.type: Easing.OutCubic } }
        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            TextField {
                id: search
                Layout.fillWidth: true
                placeholderText: "Поиск окон"
                placeholderTextColor: root.muted
                color: root.ink
                font.pixelSize: 18
                padding: 16
                leftPadding: 24
                background: Rectangle { radius: 32; color: root.panel }
                onAccepted: if (grid.count) root.act("pick",grid.model[grid.currentIndex])
                Keys.onDownPressed: grid.moveCurrentIndexDown()
                Keys.onUpPressed: grid.moveCurrentIndexUp()
                Keys.onTabPressed: grid.currentIndex = (grid.currentIndex+1)%Math.max(grid.count,1)
            }
            Pill { visible: remote; text: "Собрать все"; onClicked: root.act("all") }
            Pill { text: "Вернуть все"; onClicked: root.act("restore") }
            Pill { text: "✕"; onClicked: root.dismiss() }
        }
        Text { visible: !!root.failure; text: root.failure; color: theme.error || "salmon" }
        GridView {
            id: grid
            Layout.fillHeight: true
            Layout.fillWidth: true
            clip: true
            model: cards.filter(c => (!root.selectedSpace || c.ws === root.selectedSpace) && [c.title,c.class,c.monitorName,c.ws].join(" ").toLowerCase().includes(search.text.toLowerCase()))
            onModelChanged: currentIndex = count ? 0 : -1
            cellWidth: width / Math.max(1, Math.min(Math.floor(width/280),Math.ceil(Math.sqrt(count*width/Math.max(1,height)*0.68))))
            cellHeight: Math.min(height,cellWidth*0.68+48)
            ScrollBar.vertical: ScrollBar {}
            Text { anchors.centerIn: parent; visible: !grid.count; text: "Окна не найдены"; color: root.muted }
            delegate: Item {
                id: tile
                required property var modelData
                required property int index
                width: grid.cellWidth
                height: grid.cellHeight
                Rectangle {
                    id: card
                    x: 10; y: 10
                    width: tile.width-20
                    height: tile.height-20
                    radius: 22
                    color: root.panel
                    border.width: tile.GridView.isCurrentItem ? 2 : 0
                    border.color: root.accent
                    scale: pointer.containsMouse ? 1.025 : 1
                    Behavior on scale { NumberAnimation { duration: 125; easing.type: Easing.OutCubic } }
                    Drag.active: pointer.drag.active
                    Drag.hotSpot.x: pointer.mouseX
                    Drag.hotSpot.y: pointer.mouseY
                    property var client: tile.modelData
                    states: State {
                        when: pointer.drag.active
                        ParentChange { target: card; parent: root }
                    }
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 6
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Text {
                                anchors.centerIn: parent
                                visible: !preview.hasContent
                                text: card.client.class.slice(0,2).toUpperCase()
                                color: root.accent
                                font.pixelSize: 38
                            }
                            Preview {
                                id: preview
                                anchors.centerIn: parent
                                property real ratio: implicitHeight ? implicitWidth/implicitHeight : 1.6
                                width: Math.min(parent.width,parent.height*ratio)
                                height: width/ratio
                                captureSource: demo ? "" : card.client.address
                                live: !remote && pointer.containsMouse
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            text: card.client.title || card.client.class
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: root.ink
                            font.pixelSize: 16
                            font.weight: Font.Medium
                        }
                        Text {
                            text: card.client.monitorName + "   ·   Стол " + card.client.ws
                            color: root.muted
                            font.pixelSize: 13
                        }
                    }
                    MouseArea {
                        id: pointer
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        drag.target: card
                        onEntered: grid.currentIndex = tile.index
                        onReleased: {
                            if (drag.active) card.Drag.drop()
                            card.x = 10
                            card.y = 10
                        }
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) menu.popup()
                            else root.act(remote && (mouse.modifiers & Qt.ShiftModifier) ? "group" : "pick",card.client)
                        }
                    }
                    Menu {
                        id: menu
                        MenuItem { text: "Вернуть окно"; onTriggered: root.act("restore",card.client) }
                        MenuItem { enabled: remote; text: "Забрать окна стола"; onTriggered: root.act("group",card.client) }
                    }
                }
            }
        }
        Flow {
            Layout.fillWidth: true
            spacing: 8
            Repeater {
                model: spaces
                delegate: Pill {
                    required property string modelData
                    text: (root.selectedSpace === modelData ? "✓ " : "") + modelData
                    onClicked: root.selectedSpace = root.selectedSpace === modelData ? "" : modelData
                    DropArea {
                        anchors.fill: parent
                        onDropped: drop => root.act("drop",drop.source.client,modelData)
                    }
                }
            }
        }
    }
}
