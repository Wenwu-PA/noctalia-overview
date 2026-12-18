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
    property string monitor
    property var enlarged: null
    property var cards: initialCards
    property var active: initialActive
    readonly property var outputs: Object.keys(active).sort()
    property var moving: null
    property var destination: null
    property point cursor
    property string notice
    function label(name) {
        return name === "HEADLESS-MAC" ? "MacBook" : name
    }
    function hit(repeater, position) {
        for (let i = 0; i < repeater.count; ++i) {
            const item = repeater.itemAt(i)
            if (item && item.contains(item.mapFromItem(root, position.x, position.y)))
                return item
        }
        return null
    }
    function track(position) {
        cursor = position
        destination = hit(monitors, position) || hit(workspaces, position)
    }
    function cancelMove() {
        floatingPreview.copyPreview(null)
        moving = null
        destination = null
    }
    function moveWindow(client, kind, target) {
        failure = ""
        let result
        if (demo) {
            const ws = kind === "monitor" ? active[target] : target
            const output = kind === "monitor" ? target : cards.find(c => c.ws === ws)?.monitorName
            cards = cards.map(c => c.pid === client.pid ? Object.assign({}, c, {ws: ws, monitorName: output}) : c)
            result = cards.find(c => c.pid === client.pid)
        } else {
            failure = backend.act(kind, client.address, target, client.pid)
            const snapshot = backend.snapshot()
            if (snapshot.error) {
                failure = failure || snapshot.error
                return
            }
            active = snapshot.active
            cards = snapshot.cards
            if (monitor && !active[monitor]) monitor = ""
            result = cards.find(c => c.address === client.address && c.pid === client.pid)
        }
        if (!failure && result) {
            notice = label(result.monitorName) + "  ·  Стол " + result.ws
            clearNotice.restart()
        }
        search.forceActiveFocus()
    }
    Timer { id: clearNotice; interval: 1800; onTriggered: root.notice = "" }
    function outputColor(name) {
        return [accent, theme.tertiary || "#b3dba0", theme.secondary || "#ffbfad"][outputs.indexOf(name) % 3]
    }
    property string selectedSpace
    property string failure
    property bool opened: false
    color: "transparent"
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }
    WheelHandler {
        id: wheel
        property real delta: 0
        target: null
        enabled: !root.enlarged && !root.moving
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: event => {
            delta += event.angleDelta.y || event.pixelDelta.y
            resetWheel.restart()
            if (Math.abs(delta) < 100 || cooldown.running) return
            const screens = [""].concat(root.outputs)
            const index = screens.indexOf(root.monitor)
            root.monitor = screens[(index + (delta < 0 ? 1 : -1) + screens.length) % screens.length]
            root.selectedSpace = ""
            delta = 0
            cooldown.start()
        }
    }
    Timer { id: cooldown; interval: 115 }
    Timer { id: resetWheel; interval: 220; onTriggered: wheel.delta = 0 }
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
    Shortcut { sequence: "Escape"; onActivated: { if (root.moving) root.cancelMove(); else if (root.enlarged) root.enlarged = null; else root.dismiss() } }
    function act(action, card, destination) {
        if (demo) return
        failure = backend.act(action, card?.address || "", destination || "", card?.pid || 0)
        if (!failure) dismiss()
    }
    component Pill: Button {
        id: pill
        property bool chosen: false
        padding: 7
        horizontalPadding: 13
        background: Rectangle {
            radius: height / 2
            color: pill.chosen ? root.accent : pill.hovered || pill.down ? Qt.alpha(root.accent, 0.18) : "transparent"
        }
        contentItem: Text {
            text: pill.text
            color: pill.chosen ? (theme.on_primary || "#171329") : root.ink
            font.pixelSize: 15
            horizontalAlignment: Text.AlignHCenter
        }
    }
    Rectangle {
        id: shell
        anchors.centerIn: parent
        width: Math.min(root.width * 0.89, 2050)
        height: Math.min(root.height * 0.84, 1320)
        radius: 26
        color: "transparent"
        Image {
            anchors.fill: parent
            source: wallpaperUrl ? wallpaperUrl + "/" + shell.radius : ""
            sourceSize: Qt.size(width, height)
            asynchronous: true
        }
        Rectangle {
            anchors.fill: parent
            radius: shell.radius
            color: Qt.alpha(root.surface, 0.64)
            border.color: Qt.alpha(root.ink, 0.12)
        }
        scale: root.opened ? 1 : 0.95
        Behavior on scale { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }
        MouseArea { anchors.fill: parent }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 6
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            TextField {
                id: search
                Layout.fillWidth: true
                Layout.maximumWidth: 320
                Layout.minimumWidth: 70
                placeholderText: "Поиск окон"
                placeholderTextColor: root.muted
                color: root.ink
                font.pixelSize: 15
                padding: 9
                leftPadding: 16
                background: Rectangle { radius: height/2; color: Qt.alpha(root.ink, 0.07) }
                onAccepted: if (grid.count) root.act("pick",grid.model[grid.currentIndex])
                Keys.onDownPressed: grid.moveCurrentIndexDown()
                Keys.onUpPressed: grid.moveCurrentIndexUp()
                Keys.onTabPressed: grid.currentIndex = (grid.currentIndex+1)%Math.max(grid.count,1)
            }
            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: root.moving ? (root.destination ? "Перенести → " + root.destination.text : "Перетащите на экран или номер стола") : root.notice
                elide: Text.ElideRight
                color: root.accent
            }
            Rectangle {
                color: theme.on_secondary || root.panel
                radius: height/2
                implicitWidth: actions.implicitWidth + 10
                implicitHeight: actions.implicitHeight + 8
                Row {
                    id: actions
                    anchors.centerIn: parent
            Pill { visible: remote; text: "Собрать все"; onClicked: root.act("all") }
            Pill { text: "Вернуть все"; onClicked: root.act("restore") }
                }
            }
            Pill {
                text: "Mac  ·  " + (displayMode === "auto" ? "Авто" : displayMode === "on" ? "Вкл" : "Выкл")
                onClicked: modes.popup()
                Menu {
                    id: modes
                    MenuItem { text: "Авто · Sunshine"; onTriggered: root.act("display", null, "auto") }
                    MenuItem { text: "Включить экран"; onTriggered: root.act("display", null, "on") }
                    MenuItem { text: "Вернуть окна и выключить"; onTriggered: root.act("display", null, "off") }
                }
            }
            Pill { text: "✕"; onClicked: root.dismiss() }
        }
        Text { visible: !!root.failure; text: root.failure; color: theme.error || "salmon" }
        Flow {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: shell.width-32
            spacing: 4
            Pill {
                text: "Все экраны"
                chosen: !root.monitor && !root.selectedSpace
                onClicked: { root.monitor = ""; root.selectedSpace = "" }
            }
            Repeater {
                id: monitors
                model: root.outputs
                Pill {
                    required property string modelData
                    id: outputButton
                    objectName: "monitor-" + modelData
                    property string kind: "monitor"
                    text: root.label(modelData) + "  ·  Стол " + root.active[modelData]
                    horizontalPadding: 20
                    verticalPadding: 12
                    chosen: root.moving ? root.destination === outputButton : root.monitor === modelData
                    background: Rectangle {
                        radius: height/2
                        color: outputButton.chosen ? root.accent : Qt.alpha(root.ink, root.moving ? 0.15 : 0.06)
                        border.width: root.moving ? 2 : 0
                        border.color: root.outputColor(outputButton.modelData)
                        Behavior on color { ColorAnimation { duration: 100 } }
                    }
                    ToolTip.visible: hovered && !root.moving
                    ToolTip.text: "Перетащите окно сюда · Стол " + root.active[modelData]
                    onClicked: {
                        root.monitor = chosen ? "" : modelData
                        root.selectedSpace = ""
                    }
                }
            }
        }
        GridView {
            id: grid
            Layout.fillHeight: true
            Layout.fillWidth: true
            clip: true
            model: cards.filter(c => (!root.monitor || c.monitorName === root.monitor) && (!root.selectedSpace || c.ws === root.selectedSpace) && [c.title,c.class,c.monitorName,c.ws].join(" ").toLowerCase().includes(search.text.toLowerCase()))
            onModelChanged: currentIndex = count ? 0 : -1
            interactive: false
            readonly property int columns: {
                let bestArea = -1, best = 1
                for (let n = 1; n <= count; ++n) {
                    const w = Math.max(0, width/n - 28)
                    const h = Math.max(0, height/Math.ceil(count/n) - 62)
                    const area = Math.min(w, h*1.6) * Math.min(h, w/1.6)
                    if (area > bestArea) {
                        bestArea = area
                        best = n
                    }
                }
                return best
            }
            cellWidth: Math.max(1, Math.floor(width / columns))
            cellHeight: Math.max(1, Math.floor(height / Math.max(1, Math.ceil(count / columns))))
            readonly property int gap: Math.min(9, cellHeight * 0.05, cellWidth * 0.04)
            Text { anchors.centerIn: parent; visible: !grid.count; text: "Окна не найдены"; color: root.muted }
            delegate: Item {
                id: tile
                required property var modelData
                required property int index
                width: grid.cellWidth
                height: grid.cellHeight
                Rectangle {
                    id: card
                    property real offset: grid.count - tile.index + tile.index % grid.columns < grid.columns
                        ? (grid.columns - grid.count % grid.columns) * grid.cellWidth / 2 : 0
                    x: grid.gap + offset; y: grid.gap
                    width: tile.width-2*grid.gap
                    height: tile.height-2*grid.gap
                    radius: Math.min(18, height/6)
                    color: Qt.alpha(tile.GridView.isCurrentItem ? (theme.surface_container_highest || root.panel) : root.panel, 1)
                    border.color: root.accent
                    scale: pointer.containsMouse ? 1 + Math.min(0.018, grid.gap/Math.max(width,height)) : 1
                    Behavior on scale { NumberAnimation { duration: 125; easing.type: Easing.OutCubic } }
                    property var client: tile.modelData
                    objectName: "window-" + tile.index
                    border.width: tile.GridView.isCurrentItem || (root.moving && pointer.tracking) ? 2 : 0
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Math.min(10, card.height/12)
                        spacing: 6
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Text {
                                anchors.centerIn: parent
                                visible: !preview.hasContent && icon.status !== Image.Ready
                                text: (card.client.class || "?").slice(0, 2).toUpperCase()
                                color: root.accent
                                font.pixelSize: Math.min(38, parent.height * 0.4)
                            }
                            Image {
                                id: icon
                                anchors.centerIn: parent
                                visible: !preview.hasContent
                                width: Math.min(76, parent.width*0.5, parent.height*0.6)
                                height: width
                                source: "image://apps/" + (card.client.class || "application-x-executable")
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
                        RowLayout {
                            visible: card.height > 55
                            Layout.fillWidth: true
                            spacing: 8
                            Rectangle {
                                width: 7; height: 7; radius: 4
                                color: root.outputColor(card.client.monitorName)
                            }
                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: card.client.title || card.client.class
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: root.ink
                                font.pixelSize: 15
                                font.weight: Font.Medium
                            }
                            Text {
                                visible: card.width > 215
                                text: card.client.monitorName
                                color: root.muted
                                font.pixelSize: 13
                            }
                            Text {
                                text: card.client.ws
                                Layout.maximumWidth: card.width * 0.24
                                elide: Text.ElideRight
                                color: root.accent
                                font.pixelSize: 15
                            }
                        }
                    }
                    MouseArea {
                        id: pointer
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        property point origin
                        property bool tracking: false
                        cursorShape: tracking ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        onEntered: if (!root.moving) grid.currentIndex = tile.index
                        onPressed: mouse => {
                            tracking = false
                            origin = mapToItem(root, mouse.x, mouse.y)
                        }
                        onPositionChanged: mouse => {
                            if (!(pressedButtons & Qt.LeftButton)) return
                            const point = mapToItem(root, mouse.x, mouse.y)
                            if (!tracking && Math.hypot(point.x - origin.x, point.y - origin.y) >= 8) {
                                tracking = true
                                floatingPreview.copyPreview(preview)
                                root.moving = card.client
                                root.notice = ""
                            }
                            if (tracking && root.moving) root.track(point)
                        }
                        onCanceled: {
                            tracking = false
                            root.cancelMove()
                        }
                        onReleased: mouse => {
                            if (!tracking) return
                            if (root.moving) {
                                root.track(mapToItem(root, mouse.x, mouse.y))
                                const target = root.destination
                                const client = root.moving
                                root.cancelMove()
                                if (target) Qt.callLater(root.moveWindow, client, target.kind, target.modelData)
                            }
                            Qt.callLater(() => tracking = false)
                        }
                        onClicked: mouse => {
                            if (tracking) return
                            if (mouse.button === Qt.MiddleButton) root.enlarged = card.client
                            else if (mouse.button === Qt.RightButton) menu.popup()
                            else root.act(remote && (mouse.modifiers & Qt.ShiftModifier) ? "group" : "pick",card.client)
                        }
                    }
                    Menu {
                        id: menu
                        Menu {
                            id: moveMenu
                            title: "Перенести на экран"
                            Instantiator {
                                model: root.outputs
                                delegate: MenuItem {
                                    required property string modelData
                                    text: root.label(modelData) + " · Стол " + root.active[modelData]
                                    onTriggered: Qt.callLater(root.moveWindow, card.client, "monitor", modelData)
                                }
                                onObjectAdded: (index, item) => moveMenu.insertItem(index, item)
                                onObjectRemoved: (index, item) => moveMenu.removeItem(item)
                            }
                        }
                        MenuItem { text: "Увеличить"; onTriggered: root.enlarged = card.client }
                        MenuItem { text: "Вернуть окно"; onTriggered: root.act("restore",card.client) }
                        MenuItem { enabled: remote; text: "Забрать окна стола"; onTriggered: root.act("group",card.client) }
                    }
                }
            }
        }
        Flow {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: shell.width-32
            spacing: 4
            Repeater {
                id: workspaces
                model: spaces
                delegate: Pill {
                    required property string modelData
                    id: spaceButton
                    objectName: "space-" + modelData
                    property string kind: "drop"
                    text: modelData
                    chosen: root.moving ? root.destination === spaceButton : root.selectedSpace === modelData
                    horizontalPadding: 14
                    onClicked: { root.monitor = ""; root.selectedSpace = chosen ? "" : modelData }

                }
            }
        }
    }
    }
    Rectangle {
        visible: !!root.moving
        z: 5
        width: 220
        height: floatingPreview.hasContent ? 162 : 46
        x: Math.max(0, Math.min(root.width - width, root.cursor.x - width/2))
        y: root.cursor.y < root.height/2 ? root.cursor.y + 20 : root.cursor.y - height - 20
        color: root.panel
        radius: 15
        border.color: root.accent
        Preview {
            id: floatingPreview
            anchors.horizontalCenter: parent.horizontalCenter
            y: 8
            property real ratio: implicitHeight ? implicitWidth/implicitHeight : 1
            width: Math.min(204, 112 * ratio)
            height: width / ratio
        }
        Text {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 12
            text: root.moving?.title || root.moving?.class || ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: root.ink
            verticalAlignment: Text.AlignVCenter
        }
    }
    Rectangle {
        anchors.fill: shell
        radius: shell.radius
        color: Qt.alpha(root.surface, 1)
        visible: !!root.enlarged
        Preview {
            anchors.centerIn: parent
            property real ratio: implicitHeight ? implicitWidth/implicitHeight : 1.6
            width: Math.min(parent.width-64, (parent.height-128)*ratio)
            height: width/ratio
            captureSource: root.enlarged?.address || ""
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 18
            width: parent.width-100
            horizontalAlignment: Text.AlignHCenter
            text: root.enlarged?.title || ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: root.ink
            font.pixelSize: 20
        }
        MouseArea { anchors.fill: parent; onClicked: root.enlarged = null }
        Pill { anchors.right: parent.right; anchors.margins: 12; text: "✕"; onClicked: root.enlarged = null }
    }
}
