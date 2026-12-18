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
    readonly property color barColor: Qt.alpha(theme.surface || "#100d0b", 0.70)
    property color panel: theme.surface_container_high || "#292534"
    property color surface: theme.surface_container || "#191622"
    readonly property bool menuOpen: collectMenu.visible || modes.visible
    property string mode: displayMode
    readonly property bool remote: currentOutput === remoteOutput
    property string monitor
    property var enlarged: null
    property var cards: initialCards
    property var active: initialActive
    readonly property var outputs: Object.keys(active).sort()
    property var moving: null
    property var destination: null
    property var previousWindow: null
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
        destination = hit(monitors, position)
    }
    function cancelMove() {
        moving = null
        destination = null
    }
    function moveWindow(client, output, restoreWorkspace = null) {
        failure = ""
        let result
        if (demo) {
            if (!demoHomes) demoHomes = cards
            const ws = restoreWorkspace || active[output]
            cards = cards.map(c => c.pid === client.pid ? Object.assign({}, c, {ws: ws, monitorName: output}) : c)
            result = cards.find(c => c.pid === client.pid)
        } else {
            failure = backend.act(restoreWorkspace ? "drop" : "monitor", client.address, restoreWorkspace || output, client.pid)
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
    opacity: opened ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 165 } }
    Component.onCompleted: {
        opened = true
    }
    function dismiss() {
        if (busy) return
        opened = false
        exitTimer.start()
    }
    Timer { id: exitTimer; interval: 170; onTriggered: Qt.quit() }
    Shortcut {
        sequence: "Escape"
        onActivated: {
            if (root.moving) plane.cancelDrag()
            else if (root.enlarged) root.enlarged = null
            else root.dismiss()
        }
    }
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
    WindowCanvas {
        id: plane
        host: root
        anchors.fill: parent
        enabled: !root.busy && !root.enlarged
    }
    ColumnLayout {
        enabled: !root.busy
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 14
        spacing: 6
        Rectangle {
            id: commandBar
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.min(root.width-28, 1980)
            implicitHeight: commandRow.implicitHeight + 10
            radius: 12
            color: root.barColor
            border.color: Qt.alpha(root.ink, 0.09)
            RowLayout {
                id: commandRow
                anchors.fill: parent
                anchors.margins: 5
                spacing: 5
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
                                        text: root.label(modelData)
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
                            text: root.label(modelData)
                            chosen: root.moving ? root.destination === outputButton : root.monitor === modelData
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
    }
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: outputBar.mapToItem(root, 0, outputBar.height).y + 10
        visible: !root.enlarged && (root.moving ? !root.destination : !!root.notice)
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
                    if (current) root.moveWindow(current, previous.monitorName, previous.ws)
                    root.previousWindow = null
                    root.notice = ""
                }
            }
        }
    }
    Rectangle {
        anchors.fill: parent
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
