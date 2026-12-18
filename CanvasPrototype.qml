import QtQuick
import QtQuick.Controls
import Native

Item {
    id: root
    width: 1280
    height: 800
    required property var host
    readonly property var cards: host.cards
    readonly property var matching: cards.map((c,i) => i).filter(i =>
        !host.monitor || cards[i].monitorName === host.monitor)
    readonly property bool canNavigate: enabled && !host.moving && !popupOpen
    readonly property bool popupOpen: host.menuOpen
    property var positions: ({})
    property string selectedKey: ""
    property string zoomedKey: ""
    onSelectedKeyChanged: zoomedKey = ""
    property var dragged: null
    property point original
    property bool initialized: false
    function key(c) { return c.address + "/" + c.pid + "/" + c.initialClass }
    function remember(tile) {
        positions[key(tile.client)] = {x: tile.x, y: tile.y, z: tile.z}
    }
    function cancelDrag() {
        if (dragged) {
            dragged.x = original.x
            dragged.y = original.y
            dragged = null
        }
        host.cancelMove()
    }
    function select(index) {
        if (!cards[index]) return
        selected = index
        selectedKey = key(cards[index])
        const tile = tiles.itemAt(index)
        if (tile) tile.z = ++topZ
    }
    function sync() {
        if (!host.canvas || !tiles.count) return
        if (!initialized) {
            initialized = true
            arrange()
        } else {
            let edge = -Infinity
            const next = {}
            for (let i=0; i<tiles.count; ++i) {
                const tile = tiles.itemAt(i)
                const id = key(tile.client)
                const pos = positions[id]
                if (!pos) continue
                tile.x = pos.x
                tile.y = pos.y
                tile.z = pos.z
                next[id] = pos
                edge = Math.max(edge, tile.x + tile.width)
            }
            positions = next
            if (!isFinite(edge)) edge = -60
            for (let i=0; i<tiles.count; ++i) {
                const tile = tiles.itemAt(i)
                if (positions[key(tile.client)]) continue
                tile.x = edge+60
                tile.y = 0
                edge = tile.x+tile.width
                remember(tile)
            }
        }
        const current = matching.find(i => key(cards[i]) === selectedKey)
        if (matching.length) select(current === undefined ? matching[0] : current)
        else selected = -1
    }
    onCardsChanged: Qt.callLater(sync)
    Connections {
        target: root.host
        function onMonitorChanged() {
            if (root.host.canvas) Qt.callLater(() => { root.sync(); root.fit() })
        }
        function onCanvasChanged() {
            root.zoomedKey = ""
            if (root.host.canvas) Qt.callLater(root.sync)
        }
    }
    property color ink: theme.on_surface || "#f4efff"
    property color muted: theme.on_surface_variant || "#cabfd8"
    property color accent: theme.primary || "#c2b5ff"
    property color panel: theme.surface_container_high || "#292534"
    property color surface: theme.surface_container_low || "#151320"
    property real zoom: 1
    property real panX: 0
    property real panY: 0
    property bool panning: false
    property int selected: 0
    property int topZ: 1
    readonly property real margin: Math.min(148, height * 0.19)

    function camera(x, y, factor) {
        zoom = factor
        panX = width / 2 - x * factor
        panY = height / 2 - y * factor
    }
    function zoomAt(x, y, factor) {
        zoomedKey = ""
        const next = Math.max(0.025, Math.min(3, zoom * factor))
        panX = x - (x - panX) * next / zoom
        panY = y - (y - panY) * next / zoom
        zoom = next
    }
    function frame(x, y, w, h) {
        const factor = Math.min((width-100)/w, (height-2*margin)/h, 1.5)
        camera(x + w/2, y + h/2, Math.max(0.001, factor))
    }
    function fit() {
        zoomedKey = ""
        if (!matching.length) return
        let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity
        for (const i of matching) {
            const tile = tiles.itemAt(i)
            left = Math.min(left, tile.x)
            top = Math.min(top, tile.y)
            right = Math.max(right, tile.x + tile.width)
            bottom = Math.max(bottom, tile.y + tile.height)
        }
        frame(left, top, right-left, bottom-top)
    }
    function arrange() {
        const columns = Math.max(1, Math.ceil(Math.sqrt(tiles.count * width / height / 1.5)))
        const heights = Array(columns).fill(0)
        for (let i=0; i<tiles.count; ++i) {
            const tile = tiles.itemAt(i)
            const column = heights.indexOf(Math.min(...heights))
            tile.x = column * 1060 + (1000-tile.width)/2
            tile.y = heights[column]
            heights[column] += tile.height + 54
            remember(tile)
        }
        fit()
    }
    function center(index) {
        const tile = tiles.itemAt(index)
        if (!tile) return
        select(index)
        frame(tile.x, tile.y, tile.width, tile.height)
        zoomedKey = key(tile.client)
    }
    function activate() {
        if (matching.includes(selected)) host.act("pick", cards[selected])
    }
    function step(direction) {
        if (matching.length) center(matching[(matching.indexOf(selected)+direction+matching.length)%matching.length])
    }
    Component.onCompleted: Qt.callLater(sync)
    Shortcut { sequence: "0"; enabled: root.canNavigate; onActivated: root.fit() }
    Shortcut { sequences: ["Return", "Enter"]; enabled: root.canNavigate; onActivated: root.activate() }
    Shortcut { sequences: ["Tab","Right","Down"]; enabled: root.canNavigate; onActivated: root.step(1) }
    Shortcut { sequences: ["Shift+Tab","Left","Up"]; enabled: root.canNavigate; onActivated: root.step(-1) }
    Shortcut { sequence: "Space"; enabled: root.canNavigate; onActivated: root.center(root.selected) }

    Rectangle {
        id: stage
        anchors.fill: parent
        color: root.surface
        Image {
            anchors.fill: parent
            source: root.host.canvas && wallpaperUrl ? wallpaperUrl + "/0" : ""
            sourceSize: Qt.size(width, height)
            asynchronous: true
            opacity: status === Image.Ready ? 0.62 : 0
            Behavior on opacity { NumberAnimation { duration: 180 } }
        }
        MouseArea {
            id: background
            objectName: "background"
            anchors.fill: parent
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            property point start
            onPressed: mouse => {
                root.zoomedKey = ""
                root.panning = true
                root.panX = world.x
                root.panY = world.y
                root.zoom = world.scale
                start = Qt.point(mouse.x-root.panX,mouse.y-root.panY)
            }
            onPositionChanged: mouse => {
                if (!pressed) return
                root.panX = mouse.x-start.x
                root.panY = mouse.y-start.y
            }
            onReleased: root.panning = false
            onCanceled: root.panning = false
            onDoubleClicked: root.fit()
        }
        Timer { id: scrollDelay; interval: 170 }
        WheelHandler {
            enabled: root.canNavigate
            target: null
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const delta = event.angleDelta.y || event.pixelDelta.y
                if (event.modifiers & Qt.ControlModifier || Math.abs(event.angleDelta.x) > Math.abs(delta)) {
                    if (!scrollDelay.running) {
                        root.host.cycleMonitor((event.angleDelta.x || delta) < 0 ? 1 : -1)
                        scrollDelay.start()
                    }
                } else root.zoomAt(event.x, event.y, Math.pow(1.16, delta / 120))
                event.accepted = true
            }
        }
        Item {
            id: world
            objectName: "world"
            transformOrigin: Item.TopLeft
            x: root.panX
            y: root.panY
            scale: root.zoom
            Behavior on x { enabled: !root.panning; NumberAnimation { duration: 225; easing.type: Easing.OutCubic } }
            Behavior on y { enabled: !root.panning; NumberAnimation { duration: 225; easing.type: Easing.OutCubic } }
            Behavior on scale { enabled: !root.panning; NumberAnimation { duration: 225; easing.type: Easing.OutCubic } }
            Repeater {
                id: tiles
                model: root.host.canvas ? root.cards.length : 0
                delegate: Rectangle {
                    id: tile
                    required property int index
                    readonly property var client: root.cards[index] || ({})
                    readonly property bool included: root.matching.includes(index)
                    enabled: included
                    opacity: included ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity { NumberAnimation { duration: 145 } }
                    objectName: "tile-" + index
                    readonly property real aspect: client.size && client.size[0] > 0 ? client.size[0]/Math.max(client.size[1],1) : [1.65,1.3,1.8,1.54][index%4]
                    width: Math.max(300, Math.min(1000, 980*aspect))
                    height: Math.min(980, width/aspect)+66
                    radius: 24
                    color: root.panel
                    border.width: 3
                    border.color: root.selected === index ? root.accent : Qt.alpha(root.ink, pointer.containsMouse ? 0.55 : 0.09)
                    Behavior on border.color { ColorAnimation { duration: 125 } }
                    Row {
                        x: 24
                        y: 13
                        spacing: 16
                        Text {
                            width: Math.max(1,tile.width-250)
                            text: demo ? tile.client.class : tile.client.title || tile.client.class
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            font.pixelSize: 24
                            font.weight: Font.Medium
                            color: root.ink
                        }
                        Text {
                            text: root.host.label(tile.client.monitorName) + "   ·   " + tile.client.ws
                            color: root.muted
                            font.pixelSize: 22
                        }
                    }
                    Rectangle {
                        x: 12; y: 54
                        width: parent.width-24
                        height: parent.height-66
                        color: root.surface
                        radius: 14
                        Text {
                            anchors.centerIn: parent
                            visible: !image.hasContent
                            text: tile.client.class
                            font.pixelSize: 50
                            color: root.accent
                        }
                        Preview {
                            id: image
                            // Use the camera destination, not every intermediate animation frame.
                            readonly property real screenX: root.panX + tile.x * root.zoom
                            readonly property real screenY: root.panY + tile.y * root.zoom
                            readonly property bool inView: tile.included &&
                                screenX < root.width && screenY < root.height &&
                                screenX + tile.width * root.zoom > 0 &&
                                screenY + tile.height * root.zoom > 0
                            captureScale: inView ? root.zoom : 0
                            anchors.centerIn: parent
                            property real ratio: implicitHeight ? implicitWidth/implicitHeight : tile.aspect
                            width: Math.min(parent.width, parent.height * ratio)
                            height: width/ratio
                            captureSource: demo ? "" : tile.client.address
                            live: !root.host.remote && inView && pointer.containsMouse && world.scale > 0.65 && !pointer.pressed
                        }
                    }
                    MouseArea {
                        id: pointer
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                        property point start
                        property bool tracking: false
                        onPressed: mouse => {
                            root.select(tile.index)
                            tracking = false
                            start = mapToItem(root.host, mouse.x, mouse.y)
                            root.original = Qt.point(tile.x,tile.y)
                        }
                        onPositionChanged: mouse => {
                            if (!(pressedButtons & Qt.LeftButton)) return
                            const point = mapToItem(root.host, mouse.x, mouse.y)
                            const dx = point.x-start.x, dy = point.y-start.y
                            if (!tracking && Math.hypot(dx,dy) >= 8) {
                                root.zoomedKey = ""
                                tracking = true
                                root.dragged = tile
                                root.host.moving = tile.client
                            }
                            if (root.dragged !== tile) return
                            tile.x = root.original.x + dx/world.scale
                            tile.y = root.original.y + dy/world.scale
                            root.host.track(point)
                        }
                        onCanceled: if (root.dragged === tile) root.cancelDrag()
                        onReleased: mouse => {
                            if (root.dragged !== tile) return
                            const point = mapToItem(root.host, mouse.x, mouse.y)
                            root.host.track(point)
                            const target = root.host.destination
                            if (target) {
                                const output = target.modelData
                                root.cancelDrag()
                                Qt.callLater(root.host.moveWindow, tile.client, "monitor", output)
                            } else if (point.y < 115 || point.y > root.height-85 ||
                                       point.x < 0 || point.x > root.width) {
                                root.cancelDrag()
                            } else {
                                root.remember(tile)
                                root.dragged = null
                                root.host.cancelMove()
                            }
                        }
                        onClicked: mouse => {
                            if (tracking) return
                            if (mouse.button === Qt.LeftButton && mouse.modifiers === Qt.NoModifier &&
                                    root.zoomedKey === root.key(tile.client)) {
                                root.zoomedKey = ""
                                root.activate()
                                return
                            }
                            if (mouse.button === Qt.RightButton) root.host.showMenu(tile.client)
                            else if (mouse.button === Qt.MiddleButton) root.host.enlarged = tile.client
                            else if (root.host.remote && (mouse.modifiers & Qt.ShiftModifier)) root.host.act("group",tile.client)
                        }
                        onDoubleClicked: mouse => {
                            if (mouse.button === Qt.LeftButton) root.center(tile.index)
                        }
                    }
                }
            }
        }
        Text {
            anchors.centerIn: parent
            visible: !root.matching.length
            text: "Нет открытых окон"
            color: root.muted
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 12
            radius: 12
            color: root.host.barColor
            border.color: Qt.alpha(root.ink, 0.09)
            width: controls.width+12
            height: controls.height+8
            scale: Math.min(1, (root.width-24)/width)
            transformOrigin: Item.Bottom
            Row {
                id: controls
                anchors.centerIn: parent
                spacing: 4
                Rectangle {
                    color: theme.on_secondary || root.panel
                    radius: height/2
                    width: zoomTools.width
                    height: zoomTools.height
                    Row {
                        id: zoomTools
                        Tool { text: "−"; onClicked: root.zoomAt(root.width/2,root.height/2,1/1.2) }
                        Tool { width: 62; text: Math.round(world.scale*100)+"%"; onClicked: root.zoomAt(root.width/2,root.height/2,1/root.zoom) }
                        Tool { text: "+"; onClicked: root.zoomAt(root.width/2,root.height/2,1.2) }
                    }
                }
                Tool { text: "Все окна"; onClicked: root.fit() }
                Tool { text: "Упорядочить"; onClicked: root.arrange() }
                Tool { objectName: "canvas-actions"; text: "Действия"; enabled: root.matching.length > 0; onClicked: root.host.showMenu(root.cards[root.selected]) }
                Tool { text: root.host.remote && root.cards[root.selected]?.monitorName !== remoteOutput ? "На MacBook   ↵" : "Открыть   ↵"; highlighted: true; enabled: root.matching.length>0; onClicked: root.activate() }
                Tool { text: "✕"; onClicked: Qt.quit() }
            }
        }
    }
    component Tool: Button {
        id: tool
        focusPolicy: Qt.NoFocus
        horizontalPadding: 12
        verticalPadding: 6
        background: Rectangle {
            radius: height/2
            Behavior on color { ColorAnimation { duration: 130 } }
            color: tool.highlighted ? root.accent : tool.hovered ? Qt.alpha(root.ink,0.12) : "transparent"
        }
        contentItem: Text {
            text: tool.text
            Behavior on color { ColorAnimation { duration: 130 } }
            color: tool.highlighted ? (theme.on_primary || "#221a31") : root.ink
            font.pixelSize: 15
            horizontalAlignment: Text.AlignHCenter
        }
    }
}
