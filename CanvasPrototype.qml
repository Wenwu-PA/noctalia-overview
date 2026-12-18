import QtQuick
import QtQuick.Controls
import Native

Item {
    id: root
    width: 1280
    height: 800
    property bool overview: false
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
    property string failure
    readonly property real margin: Math.min(90, height * 0.11)

    function camera(x, y, factor) {
        zoom = factor
        panX = width / 2 - x * factor
        panY = height / 2 - y * factor
    }
    function zoomAt(x, y, factor) {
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
        if (!tiles.count) return
        let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity
        for (let i=0; i<tiles.count; ++i) {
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
        }
        fit()
    }
    function center(index) {
        const tile = tiles.itemAt(index)
        if (!tile) return
        selected = index
        tile.z = ++topZ
        frame(tile.x, tile.y, tile.width, tile.height)
    }
    function activate() {
        const c = initialCards[selected]
        if (demo || !c) return
        failure = backend.act("pick", c.address, "", c.pid)
        if (!failure) Qt.quit()
    }
    Component.onCompleted: Qt.callLater(arrange)
    Shortcut { sequence: "F11"; onActivated: root.overview = !root.overview }
    Shortcut { sequence: "Escape"; enabled: !root.overview; onActivated: Qt.quit() }
    Shortcut { sequence: "0"; enabled: !root.overview; onActivated: root.fit() }
    Shortcut { sequence: "Return"; enabled: !root.overview; onActivated: root.activate() }
    Shortcut {
        sequence: "Tab"
        enabled: !root.overview && tiles.count > 0
        onActivated: root.center((root.selected+1)%tiles.count)
    }

    Rectangle {
        id: stage
        anchors.fill: parent
        color: root.surface
        opacity: root.overview ? 0 : 1
        visible: opacity > 0
        enabled: !root.overview
        Behavior on opacity { NumberAnimation { duration: 200 } }
        Canvas {
            width: parent.width+64
            height: parent.height+64
            x: world.x % 32 - 32
            y: world.y % 32 - 32
            onPaint: {
                const ctx = getContext("2d")
                ctx.clearRect(0,0,width,height)
                ctx.fillStyle = Qt.alpha(root.muted, 0.18)
                for (let y=0; y<height; y+=32)
                    for (let x=0; x<width; x+=32) ctx.fillRect(x,y,2,2)
            }
        }
        MouseArea {
            id: background
            objectName: "background"
            anchors.fill: parent
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            property point start
            onPressed: mouse => {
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
        WheelHandler {
            target: null
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const delta = event.angleDelta.y || event.pixelDelta.y
                root.zoomAt(event.x, event.y, Math.pow(1.16, delta / 120))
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
                model: initialCards
                delegate: Rectangle {
                    id: tile
                    required property int index
                    required property var modelData
                    objectName: "tile-" + index
                    readonly property real aspect: modelData.size ? modelData.size[0]/Math.max(modelData.size[1],1) : [1.65,1.3,1.8,1.54][index%4]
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
                            text: demo ? tile.modelData.class : tile.modelData.title || tile.modelData.class
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            font.pixelSize: 24
                            font.weight: Font.Medium
                            color: root.ink
                        }
                        Text {
                            text: (tile.modelData.monitorName === "HEADLESS-MAC" ? "MacBook" : tile.modelData.monitorName) + "   ·   " + tile.modelData.ws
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
                            text: tile.modelData.class
                            font.pixelSize: 50
                            color: root.accent
                        }
                        Preview {
                            id: image
                            anchors.centerIn: parent
                            property real ratio: implicitHeight ? implicitWidth/implicitHeight : tile.aspect
                            width: Math.min(parent.width, parent.height * ratio)
                            height: width/ratio
                            captureSource: demo ? "" : tile.modelData.address
                            live: !remote && pointer.containsMouse && world.scale > 0.65 && !pointer.pressed
                        }
                    }
                    MouseArea {
                        id: pointer
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        drag.target: tile
                        onPressed: {
                            root.selected = tile.index
                            tile.z = ++root.topZ
                        }
                        onDoubleClicked: root.center(tile.index)
                    }
                }
            }
        }
        Text {
            anchors.centerIn: parent
            visible: !tiles.count
            text: "Нет открытых окон"
            color: root.muted
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 20
            text: root.failure
            color: theme.error || "salmon"
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 22
            radius: height/2
            color: root.panel
            border.color: Qt.alpha(root.ink, 0.13)
            width: controls.width+16
            height: controls.height+16
            Row {
                id: controls
                anchors.centerIn: parent
                spacing: 4
                Tool { text: "−"; onClicked: root.zoomAt(root.width/2,root.height/2,1/1.2) }
                Tool { text: Math.round(world.scale*100)+"%"; onClicked: root.zoomAt(root.width/2,root.height/2,1/root.zoom) }
                Tool { text: "+"; onClicked: root.zoomAt(root.width/2,root.height/2,1.2) }
                Tool { text: "Все окна"; onClicked: root.fit() }
                Tool { text: "Сетка   F11"; onClicked: root.overview = true }
                Tool { text: "Открыть   ↵"; highlighted: true; enabled: tiles.count>0; onClicked: root.activate() }
                Tool { text: "✕"; onClicked: Qt.quit() }
            }
        }
    }
    component Tool: Button {
        id: tool
        horizontalPadding: 16
        verticalPadding: 10
        background: Rectangle {
            radius: height/2
            color: tool.highlighted ? root.accent : tool.hovered ? Qt.alpha(root.ink,0.12) : "transparent"
        }
        contentItem: Text {
            text: tool.text
            color: tool.highlighted ? (theme.on_primary || "#221a31") : root.ink
            font.pixelSize: 16
            horizontalAlignment: Text.AlignHCenter
        }
    }
    Loader {
        anchors.fill: parent
        active: root.overview
        source: "Overview.qml"
    }
}
