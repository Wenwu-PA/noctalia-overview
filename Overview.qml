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
    readonly property color barColor: Qt.alpha(theme.surface || "#100d0b", 0.70)
    property color panel: theme.surface_container_high || "#292534"
    property color surface: theme.surface_container || "#191622"
    property bool canvas: startCanvas
    readonly property bool menuOpen: collectMenu.visible || modes.visible
    readonly property bool overview: !canvas
    property var spaces: initialSpaces
    property string mode: displayMode
    readonly property bool remote: currentOutput === remoteOutput
    property string monitor
    property var enlarged: null
    property var cards: initialCards
    property var active: initialActive
    readonly property var outputs: Object.keys(active).sort()
    property var moving: null
    property var destination: null
    property var hoveredOutput: null
    property var previousWindow: null
    property point cursor
    property bool busy: false
    property var demoHomes: null
    function batch(action, target, client) {
        if (busy) return
        failure = ""
        busy = true
        notice = action === "all" ? "Собираю окна…" : action === "restore" ? "Возвращаю окна…" : "Переношу окна…"
        clearNotice.stop()
        previousWindow = null
        if (demo) {
            if (action === "group") {
                if (!demoHomes) demoHomes = cards
                cards = cards.map(c => c.ws === client.ws ? Object.assign({},c,{monitorName: currentOutput, ws: active[currentOutput]}) : c)
            } else if (action === "all") {
                if (!demoHomes) demoHomes = cards
                cards = cards.map(c => Object.assign({}, c, {monitorName: target, ws: active[target]}))
            } else if (demoHomes) {
                cards = cards.map((c,i) => !client || client.pid === c.pid ? demoHomes[i] : c)
                if (!client) demoHomes = null
            }
            finishBatch("", {cards: cards, active: active})
        } else backend.batch(action, target || "", client?.address || "", client?.pid || 0)
    }
    function applyState(state) {
        if (state.error) {
            failure = state.error
            return
        }
        active = state.active
        if (state.spaces) spaces = state.spaces
        if (state.mode) mode = state.mode
        cards = state.cards
        if (monitor && !active[monitor]) monitor = ""
    }
    Timer {
        id: pendingRefresh
        interval: 180
        onTriggered: {
            if (root.moving || root.busy || root.menuOpen) restart()
            else root.applyState(backend.snapshot())
        }
    }
    function finishBatch(error, state) {
        busy = false
        failure = error || state.error || ""
        applyState(state)
        notice = ""
        if (!canvas) grid.forceActiveFocus()
    }
    Connections {
        target: backend
        function onDesktopChanged() { pendingRefresh.restart() }
        function onBatchFinished(error, state) { root.finishBatch(error, state) }
    }
    property string notice
    function label(name) {
        return name === remoteOutput ? "Виртуальный" : name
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
        const output = hit(monitors, position)
        if (output) hoveredOutput = output
        destination = output || (hoveredOutput ? hit(workspaceTargets, position) : null)
        if (hoveredOutput && !destination) {
            const local = workspaceStrip.mapFromItem(root, position.x, position.y)
            if (local.y > workspaceStrip.height + 16 || local.y < -60)
                hoveredOutput = null
        }
    }
    function cancelMove() {
        floatingPreview.copyPreview(null)
        moving = null
        destination = null
        hoveredOutput = null
    }
    function moveWindow(client, kind, target) {
        failure = ""
        let result
        if (demo) {
            if (!demoHomes) demoHomes = cards
            const ws = kind === "monitor" ? active[target] : target
            const output = kind === "monitor" ? target : outputs.find(name => spaces[name]?.includes(ws))
            cards = cards.map(c => c.pid === client.pid ? Object.assign({}, c, {ws: ws, monitorName: output}) : c)
            result = cards.find(c => c.pid === client.pid)
        } else {
            failure = backend.act(kind, client.address, target, client.pid)
            const snapshot = backend.snapshot()
            if (snapshot.error) {
                failure = failure || snapshot.error
                return
            }
            applyState(snapshot)
            result = cards.find(c => c.address === client.address && c.pid === client.pid)
        }
        if (!failure && result && result.ws !== client.ws) {
            previousWindow = client
            notice = label(result.monitorName) + "  ·  Стол " + result.ws
            clearNotice.restart()
        }
        if (!canvas) grid.forceActiveFocus()
    }
    Timer {
        id: clearNotice
        interval: 5000
        onTriggered: { root.notice = ""; root.previousWindow = null }
    }
    function outputColor(name) {
        return [accent, theme.tertiary || "#b3dba0", theme.secondary || "#ffbfad"][outputs.indexOf(name) % 3]
    }
    property string failure
    property bool opened: false
    color: "transparent"
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }
    WheelHandler {
        id: wheel
        property real delta: 0
        target: null
        enabled: !root.canvas && !root.enlarged && !root.moving && !root.busy
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: event => {
            delta += event.angleDelta.y || event.pixelDelta.y
            resetWheel.restart()
            if (Math.abs(delta) < 100 || cooldown.running) return
            root.cycleMonitor(delta < 0 ? 1 : -1)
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
        if (!canvas) grid.forceActiveFocus()
    }
    function dismiss() {
        if (busy) return
        opened = false
        exitTimer.start()
    }
    Timer { id: exitTimer; interval: 170; onTriggered: Qt.quit() }
    Shortcut {
        sequence: "F11"
        enabled: !root.busy && !root.moving && !root.enlarged
        onActivated: root.canvas = !root.canvas
    }
    Shortcut {
        sequence: "Escape"
        onActivated: {
            if (root.moving && root.canvas) plane.cancelDrag()
            else if (root.moving) root.cancelMove()
            else if (root.enlarged) root.enlarged = null
            else root.dismiss()
        }
    }
    onCanvasChanged: if (!canvas) grid.forceActiveFocus()
    function cycleMonitor(direction) {
        const screens = [""].concat(outputs)
        monitor = screens[(screens.indexOf(monitor) + direction + screens.length) % screens.length]
    }
    function act(action, card, destination) {
        if (busy) return
        if (action === "pick" || action === "group") destination = currentOutput
        if (action === "restore" || action === "group") {
            batch(action, destination, card)
            return
        }
        if (demo) return
        failure = backend.act(action, card?.address || "", destination || "", card?.pid || 0)
        if (!failure) dismiss()
    }
    component Pill: Button {
        id: pill
        property bool chosen: false
        focusPolicy: Qt.NoFocus
        scale: down ? 0.96 : 1
        Behavior on scale { NumberAnimation { duration: 135; easing.type: Easing.OutCubic } }
        padding: 7
        horizontalPadding: 13
        background: Rectangle {
            radius: height / 2
            Behavior on color { ColorAnimation { duration: 145 } }
            color: pill.chosen ? root.accent : pill.hovered || pill.down ? Qt.alpha(root.accent, 0.18) : "transparent"
        }
        contentItem: Text {
            text: pill.text
            Behavior on color { ColorAnimation { duration: 145 } }
            color: pill.chosen ? (theme.on_primary || "#171329") : root.ink
            font.pixelSize: 15
            horizontalAlignment: Text.AlignHCenter
        }
    }
    component MonitorPill: Pill {
        id: button
        property string outputName: ""
        horizontalPadding: 14
        verticalPadding: 6
        background: Rectangle {
            radius: height / 2
            color: button.chosen ? root.accent : Qt.alpha(root.ink, root.moving && button.outputName ? 0.15 : button.hovered ? 0.12 : 0)
            border.width: root.moving && button.outputName ? 2 : 0
            border.color: button.outputName ? root.outputColor(button.outputName) : "transparent"
            Behavior on color { ColorAnimation { duration: 100 } }
        }
    }
    CanvasPrototype {
        id: plane
        host: root
        anchors.fill: parent
        enabled: root.canvas && !root.busy && !root.enlarged
        visible: opacity > 0
        opacity: root.canvas ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180 } }
    }
    Rectangle {
        id: shell
        anchors.centerIn: parent
        width: root.canvas ? root.width : Math.min(root.width * 0.89, 2050)
        height: root.canvas ? root.height : Math.min(root.height * 0.84, 1320)
        radius: 26
        color: "transparent"
        Image {
            anchors.fill: parent
            source: !root.canvas && wallpaperUrl ? wallpaperUrl + "/" + shell.radius : ""
            sourceSize: Qt.size(width, height)
            asynchronous: true
        }
        Rectangle {
            anchors.fill: parent
            radius: shell.radius
            visible: !root.canvas
            color: Qt.alpha(root.surface, 0.64)
            border.color: Qt.alpha(root.ink, 0.12)
        }
        scale: root.opened ? 1 : 0.95
        Behavior on scale { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }
        MouseArea { visible: !root.canvas; anchors.fill: parent }
    ColumnLayout {
        enabled: !root.busy
        anchors.fill: parent
        anchors.margins: 14
        spacing: 6
        Rectangle {
            id: commandBar
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.min(shell.width-28, 1980)
            implicitHeight: commandRow.implicitHeight + 10
            radius: 12
            color: root.barColor
            border.color: Qt.alpha(root.ink, 0.09)
            RowLayout {
                id: commandRow
                anchors.fill: parent
                anchors.margins: 5
                spacing: 5
                Pill {
                    text: root.canvas ? "Сетка   F11" : "Холст   F11"
                    onClicked: root.canvas = !root.canvas
                }
                Item { Layout.fillWidth: true }
                Rectangle {
                    color: theme.on_secondary || root.panel
                    radius: height/2
                    implicitWidth: actions.implicitWidth + 4
                    implicitHeight: actions.implicitHeight
                    Row {
                        id: actions
                        anchors.centerIn: parent
                        Pill {
                            objectName: "collect"
                            text: root.monitor ? "Собрать на " + root.label(root.monitor) : "Собрать все  ▾"
                            onClicked: {
                                if (root.monitor) root.batch("all", root.monitor)
                                else collectMenu.popup()
                            }
                            Menu {
                                id: collectMenu
                                Instantiator {
                                    model: root.outputs
                                    delegate: MenuItem {
                                        required property string modelData
                                        text: root.label(modelData) + " · Стол " + root.active[modelData]
                                        onTriggered: root.batch("all", modelData)
                                    }
                                    onObjectAdded: (index, item) => collectMenu.insertItem(index, item)
                                    onObjectRemoved: (index, item) => collectMenu.removeItem(item)
                                }
                            }
                        }
                        Pill { objectName: "restore"; text: "Вернуть все"; onClicked: root.batch("restore") }
                    }
                }
                Pill {
                    text: "⚙"
                    Accessible.name: "Виртуальный экран"
                    ToolTip.visible: hovered && !modes.visible
                    ToolTip.text: "Виртуальный экран"
                    onClicked: modes.popup()
                    Menu {
                        id: modes
                        MenuItem { checkable: true; checked: root.mode === "auto"; text: "Авто · Sunshine"; onTriggered: root.act("display", null, "auto") }
                        MenuItem { checkable: true; checked: root.mode === "on"; text: "Включить виртуальный экран"; onTriggered: root.act("display", null, "on") }
                        MenuItem { checkable: true; checked: root.mode === "off"; text: "Вернуть окна и выключить"; onTriggered: root.act("display", null, "off") }
                    }
                }
                Pill { text: "✕"; onClicked: root.dismiss() }
            }
            Rectangle {
                id: outputBar
                readonly property bool compact: commandBar.width < monitorRow.implicitWidth + 980
                parent: compact ? compactHolder : commandBar
                anchors.centerIn: parent
                scale: Math.min(1, parent.width / implicitWidth)
                color: theme.on_secondary || root.panel
                implicitWidth: monitorRow.implicitWidth + 6
                implicitHeight: monitorRow.implicitHeight
                radius: height/2
                Row {
                    id: monitorRow
                    anchors.centerIn: parent
                    spacing: 3
                    MonitorPill {
                        objectName: "all-outputs"
                        text: "Все экраны"
                        chosen: !root.monitor && !root.moving
                        onClicked: root.monitor = ""
                    }
                    Repeater {
                        id: monitors
                        model: root.outputs
                        MonitorPill {
                            required property string modelData
                            id: outputButton
                            outputName: modelData
                            objectName: "monitor-" + modelData
                            property string kind: "monitor"
                            text: root.label(modelData) + "  ·  Стол " + root.active[modelData]
                            chosen: root.moving ? root.hoveredOutput === outputButton : root.monitor === modelData
                            ToolTip.visible: hovered && !root.moving
                            ToolTip.text: "Перетащите окно сюда · Стол " + root.active[modelData]
                            onClicked: {
                                root.monitor = chosen ? "" : modelData
                            }
                        }
                    }
                }
            }
        }
        Item {
            id: compactHolder
            Layout.fillWidth: true
            visible: outputBar.compact
            implicitHeight: outputBar.implicitHeight
        }
        Text { visible: !!root.failure; text: root.failure; color: theme.error || "salmon" }
        Item {
            id: grid
            enabled: !root.canvas
            opacity: root.canvas ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: 160 } }
            Layout.fillHeight: true
            Layout.fillWidth: true
            clip: true
            readonly property var model: root.cards.map((c, i) => i).filter(i =>
                !root.monitor || root.cards[i].monitorName === root.monitor)
            readonly property int count: model.length
            property int currentIndex: 0
            onModelChanged: currentIndex = 0
            function step(delta) {
                if (count) currentIndex = (currentIndex + delta + count) % count
            }
            Keys.onLeftPressed: step(-1)
            Keys.onRightPressed: step(1)
            Keys.onTabPressed: step(1)
            Keys.onBacktabPressed: step(-1)
            Keys.onDownPressed: step(columns)
            Keys.onUpPressed: step(-columns)
            Keys.onReturnPressed: if (count) root.act("pick", root.cards[model[currentIndex]])
            Keys.onEnterPressed: if (count) root.act("pick", root.cards[model[currentIndex]])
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
            readonly property real cellWidth: Math.max(1, Math.floor(width / columns))
            readonly property real cellHeight: Math.max(1, Math.floor(height / Math.max(1, Math.ceil(count / columns))))
            readonly property int gap: Math.min(9, cellHeight * 0.05, cellWidth * 0.04)
            Text { anchors.centerIn: parent; visible: !grid.count; text: "Окна не найдены"; color: root.muted }
            // Keep each capture alive across filters and animate its position.
            Repeater {
                model: root.canvas ? 0 : root.cards.length
                delegate: Item {
                    id: tile
                    required property int index
                    readonly property var modelData: root.cards[index]
                    readonly property int slot: grid.model.indexOf(index)
                    readonly property bool selected: slot === grid.currentIndex
                    readonly property int row: Math.floor(Math.max(slot, 0) / grid.columns)
                    readonly property int rowCount: Math.min(grid.columns, grid.count - row * grid.columns)
                    enabled: slot >= 0
                    visible: opacity > 0
                    opacity: slot >= 0 ? 1 : 0
                    scale: slot >= 0 ? 1 : 0.92
                    z: selected ? 1 : 0
                    property bool ready: false
                    Component.onCompleted: ready = true
                    x: slot < 0 ? lastX : (slot % grid.columns + (grid.columns - rowCount)/2) * grid.cellWidth
                    y: slot < 0 ? lastY : row * grid.cellHeight
                    property real lastX: 0
                    property real lastY: 0
                    onXChanged: if (slot >= 0) lastX = x
                    onYChanged: if (slot >= 0) lastY = y
                    width: grid.cellWidth
                    height: grid.cellHeight
                    Behavior on opacity { NumberAnimation { duration: 155; easing.type: Easing.InOutQuad } }
                    Behavior on scale { NumberAnimation { duration: 215; easing.type: Easing.OutCubic } }
                    Behavior on x { enabled: tile.ready && tile.enabled; NumberAnimation { duration: 245; easing.type: Easing.OutCubic } }
                    Behavior on y { enabled: tile.ready && tile.enabled; NumberAnimation { duration: 245; easing.type: Easing.OutCubic } }
                    Behavior on width { enabled: tile.ready; NumberAnimation { duration: 245; easing.type: Easing.OutCubic } }
                    Behavior on height { enabled: tile.ready; NumberAnimation { duration: 245; easing.type: Easing.OutCubic } }
                Rectangle {
                    id: card
                    x: grid.gap; y: grid.gap
                    width: tile.width-2*grid.gap
                    height: tile.height-2*grid.gap
                    radius: Math.min(18, height/6)
                    color: Qt.alpha(tile.selected ? (theme.surface_container_highest || root.panel) : root.panel, 1)
                    Behavior on color { ColorAnimation { duration: 155 } }
                    border.color: root.accent
                    scale: pointer.containsMouse ? 1 + Math.min(0.018, grid.gap/Math.max(width,height)) : 1
                    Behavior on scale { NumberAnimation { duration: 125; easing.type: Easing.OutCubic } }
                    property var client: tile.modelData
                    objectName: "window-" + tile.index
                    border.width: tile.selected || (root.moving && pointer.tracking) ? 2 : 0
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
                        onEntered: if (!root.moving) grid.currentIndex = tile.slot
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
                                if (target) Qt.callLater(root.moveWindow, client, target.kind, target.modelData)
                                root.cancelMove()
                            }
                            Qt.callLater(() => tracking = false)
                        }
                        onClicked: mouse => {
                            if (tracking) return
                            if (mouse.button !== Qt.LeftButton) root.enlarged = card.client
                            else root.act((mouse.modifiers & Qt.ShiftModifier) ? "group" : "pick",card.client)
                        }
                    }

                }
            }
        }
        }
    }
    }
    Rectangle {
        id: workspaceStrip
        z: 8
        visible: !!root.moving && !!root.hoveredOutput && workspaceTargets.count > 0
        width: workspaceRow.width + 12
        height: workspaceRow.height + 10
        radius: height/2
        color: root.panel
        border.color: Qt.alpha(root.ink, 0.18)
        scale: Math.min(1, (root.width-24)/width)
        readonly property point anchor: root.hoveredOutput
            ? root.hoveredOutput.mapToItem(root, root.hoveredOutput.width/2, root.hoveredOutput.height)
            : Qt.point(0,0)
        x: Math.max(12, Math.min(root.width-width-12, anchor.x-width/2))
        y: anchor.y+7
        Row {
            id: workspaceRow
            anchors.centerIn: parent
            spacing: 4
            Repeater {
                id: workspaceTargets
                model: root.hoveredOutput ? root.spaces[root.hoveredOutput.modelData] || [] : []
                delegate: Pill {
                    required property string modelData
                    property string kind: "drop"
                    objectName: "workspace-" + modelData
                    text: /^\d+$/.test(modelData) ? "Стол " + modelData : modelData.replace(/^name:/, "")
                    chosen: root.destination === this
                }
            }
        }
    }
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: outputBar.mapToItem(root, 0, outputBar.height).y + 10
        visible: !root.enlarged && (root.moving ? !root.hoveredOutput : !!root.notice)
        z: 7
        width: feedback.width + 24
        height: feedback.height + 10
        radius: height/2
        color: root.panel
        Row {
            id: feedback
            anchors.centerIn: parent
            spacing: 12
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.moving ? "Перетащите окно на нужный экран" : root.notice
                color: root.ink
            }
            Pill {
                objectName: "undo-move"
                text: "Отменить"
                visible: !root.moving && !!root.previousWindow && !root.busy
                chosen: true
                onClicked: {
                    const previous = root.previousWindow
                    const current = root.cards.find(c => c.address === previous.address && c.pid === previous.pid)
                    if (current) root.moveWindow(current, "drop", previous.ws)
                    root.previousWindow = null
                    root.notice = ""
                }
            }
        }
    }
    Rectangle {
        visible: !!root.moving && !root.canvas
        z: 5
        width: 220
        height: floatingPreview.hasContent ? 162 : 46
        x: Math.max(0, Math.min(root.width - width, root.cursor.x - width/2))
        y: root.cursor.y < root.height/2 ? root.cursor.y + (root.hoveredOutput ? 80 : 20) : root.cursor.y - height - 20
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
        visible: opacity > 0
        opacity: root.enlarged ? 1 : 0
        scale: root.enlarged ? 1 : 0.96
        Behavior on opacity { NumberAnimation { duration: 155 } }
        Behavior on scale { NumberAnimation { duration: 205; easing.type: Easing.OutCubic } }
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
