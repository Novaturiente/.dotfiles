// The Mod+S menu shape every island list page shares: a search field with an
// icon and a count, then two-line rows (title, dim subtitle) with an icon.
//
// The page owns the data: it filters on `text` and hands back `model`, an
// array of rows { title, sub, icon (image url), glyph (Nerd Font text),
// thumb (large image url, makes the row tall), dim (bool), section (group
// name: a header and divider show where it changes; keep groups contiguous) }.
//
// Keys: Up/Down, Ctrl+K/J or Ctrl+P/N move (wrapping), Enter emits accepted(), Esc emits
// escaped(). A page sees every key first through keyPressed(e) and can take it
// by setting e.accepted.
import QtQuick
import QtQuick.Controls
import common

Column {
    id: sl

    property alias text: field.text
    property alias field: field
    property string glyph
    property string placeholder
    property var model: []
    property int currentIndex: 0
    property string countText: model.length + ""
    property string emptyText: "Nothing here"
    property int listWidth: 720
    property int rowHeight: 56
    property int maxRows: 8
    readonly property int headerHeight: compact ? 26 : 30
    // Slim bar for Spotlight: borderless field with an accent underline, then
    // one-line rows (small icon, title left, dim subtitle right) under group headers.
    property bool compact: false

    readonly property var current: model[currentIndex]
    // Last pointer position seen over a row; null after reset() so a cursor resting
    // where the list opens is recorded, not treated as a move.
    property var lastPointer: null

    signal accepted(int index, var row)
    signal escaped
    signal keyPressed(var e)

    function focusField(): void {
        field.forceActiveFocus();
    }
    function reset(): void {
        field.text = "";
        currentIndex = 0;
        lastPointer = null;
    }
    // Section name to show above row i, or "" when it continues the group.
    function headerAt(i: int): string {
        const s = model[i] && model[i].section || "";
        return s !== "" && (i === 0 || model[i - 1].section !== s) ? s : "";
    }
    function move(d: int): void {
        if (model.length)
            currentIndex = (currentIndex + d + model.length) % model.length;
    }

    spacing: Tokens.spacing.small

    onModelChanged: if (currentIndex >= model.length) currentIndex = 0

    Rectangle {
        width: sl.listWidth
        height: sl.compact ? 40 : 50
        radius: Tokens.rounding.large
        color: sl.compact ? "transparent" : Colors.inputBg
        border.color: field.activeFocus ? Qt.alpha(Colors.accent, 0.6) : Colors.outline
        border.width: sl.compact ? 0 : 1

        // Compact: the island surface is the bar; this line marks where to type.
        Rectangle {
            visible: sl.compact
            anchors.bottom: parent.bottom
            width: parent.width
            height: 2
            radius: 1
            color: Colors.accent
        }

        T {
            id: icon
            x: sl.compact ? Tokens.padding.small : Tokens.padding.large
            text: sl.glyph
            color: Colors.accent
            font.pixelSize: Tokens.fontSize.large
        }
        StyledTextField {
            id: field
            anchors.left: icon.right
            anchors.leftMargin: Tokens.spacing.small
            anchors.right: countLabel.left
            anchors.rightMargin: Tokens.spacing.small
            anchors.verticalCenter: parent.verticalCenter
            font.family: "SFMono Nerd Font Mono"
            font.pixelSize: Tokens.fontSize.larger
            background: null
            placeholderText: sl.placeholder
            onTextChanged: sl.currentIndex = 0
            Keys.onPressed: e => {
                sl.keyPressed(e);
                if (e.accepted)
                    return;
                const ctrl = e.modifiers & Qt.ControlModifier;
                if (e.key === Qt.Key_Escape)
                    sl.escaped();
                else if (e.key === Qt.Key_Down || (ctrl && (e.key === Qt.Key_N || e.key === Qt.Key_J)))
                    sl.move(1);
                else if (e.key === Qt.Key_Up || (ctrl && (e.key === Qt.Key_P || e.key === Qt.Key_K)))
                    sl.move(-1);
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)
                    sl.accepted(sl.currentIndex, sl.current);
                else
                    return;
                e.accepted = true;
            }
        }
        T {
            id: countLabel
            anchors.right: parent.right
            anchors.rightMargin: Tokens.padding.large
            text: sl.countText
            color: Colors.subtext
            font.pixelSize: Tokens.fontSize.smaller
        }
    }

    T {
        visible: sl.model.length === 0 && sl.emptyText !== ""
        anchors.verticalCenter: undefined
        width: sl.listWidth
        topPadding: Tokens.padding.medium
        bottomPadding: Tokens.padding.medium
        horizontalAlignment: Text.AlignHCenter
        text: sl.emptyText
        color: Colors.subtext
    }

    Rectangle {
        visible: sl.model.length > 0
        width: sl.listWidth
        height: list.height
        color: "transparent"

        ListView {
            id: list
            width: parent.width
            // From the model, not contentHeight: a 0-high ListView builds no rows.
            // Tall enough for the first maxRows items, whatever their height.
            height: sl.model.slice(0, sl.maxRows).reduce((h, r, i) => h + (r.thumb ? 2 : 1) * sl.rowHeight + (sl.headerAt(i) ? sl.headerHeight : 0), 0)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: sl.model
            currentIndex: sl.currentIndex
            onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
            ScrollBar.vertical: StyledScrollBar {
                flickable: list
            }
            delegate: Item {
                id: slot
                required property int index
                required property var modelData
                readonly property string header: sl.headerAt(index)
                width: ListView.view.width
                height: (header ? sl.headerHeight : 0) + row.height

                // Group header: divider (not above the first group) and a small label.
                Rectangle {
                    visible: slot.header !== "" && slot.index > 0
                    x: Tokens.padding.medium
                    y: 4
                    width: parent.width - 2 * Tokens.padding.medium
                    height: 1
                    color: Colors.outline
                }
                T {
                    visible: slot.header !== ""
                    anchors.verticalCenter: undefined
                    x: Tokens.padding.medium
                    y: sl.compact ? 8 : 10
                    text: slot.header.toUpperCase()
                    color: Colors.accent
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1
                }

            Rectangle {
                id: row
                readonly property int index: slot.index
                readonly property var modelData: slot.modelData
                readonly property bool sel: index === sl.currentIndex
                y: slot.header ? sl.headerHeight : 0
                width: parent.width
                height: modelData.thumb ? sl.rowHeight * 2 : sl.rowHeight
                radius: Tokens.rounding.medium
                color: sel ? (sl.compact ? Qt.alpha(Colors.accent, 0.18) : Colors.surface2) : hover.containsMouse ? Colors.surface0 : "transparent"

                // Compact: one line, icon and title left, subtitle right.
                Item {
                    id: compactIcon
                    visible: sl.compact
                    x: Tokens.padding.medium
                    width: 20
                    height: 20
                    anchors.verticalCenter: parent.verticalCenter
                    Image {
                        anchors.fill: parent
                        visible: !!row.modelData.icon
                        source: row.modelData.icon || ""
                        sourceSize: Qt.size(40, 40)
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                    }
                    T {
                        anchors.centerIn: parent
                        visible: !row.modelData.icon
                        text: row.modelData.glyph || ""
                        color: row.sel ? Colors.accent : Colors.subtext0
                    }
                }
                T {
                    id: compactSub
                    visible: sl.compact
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.padding.medium
                    width: Math.min(implicitWidth, parent.width * 0.45)
                    text: row.modelData.sub || ""
                    elide: Text.ElideMiddle
                    font.pixelSize: Tokens.fontSize.smaller
                    color: Colors.subtext
                }
                T {
                    visible: sl.compact
                    x: compactIcon.x + compactIcon.width + Tokens.spacing.small
                    width: compactSub.x - x - Tokens.spacing.medium
                    text: row.modelData.title || ""
                    elide: Text.ElideRight
                    font.weight: Font.Medium
                    color: row.sel ? Colors.accent : row.modelData.dim ? Colors.subtext0 : Colors.fg
                }

                Row {
                    visible: !sl.compact
                    x: Tokens.padding.medium
                    width: parent.width - 2 * Tokens.padding.medium
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Tokens.spacing.medium

                    // Leading icon: thumbnail, image icon, or glyph.
                    Item {
                        width: row.modelData.thumb ? 200 : 32
                        height: row.modelData.thumb ? row.height - Tokens.padding.small * 2 : 32
                        anchors.verticalCenter: parent.verticalCenter
                        Image {
                            anchors.fill: parent
                            visible: !!(row.modelData.thumb || row.modelData.icon)
                            source: row.modelData.thumb || row.modelData.icon || ""
                            sourceSize: Qt.size(width * 2, height * 2)
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                        }
                        T {
                            anchors.centerIn: parent
                            visible: !row.modelData.thumb && !row.modelData.icon
                            text: row.modelData.glyph || ""
                            color: row.sel ? Colors.accent : Colors.subtext0
                            font.pixelSize: Tokens.fontSize.large
                        }
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - parent.children[0].width - parent.spacing
                        spacing: 2
                        T {
                            anchors.verticalCenter: undefined
                            width: parent.width
                            text: row.modelData.title || ""
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            font.weight: Font.Medium
                            color: row.modelData.dim ? Colors.subtext0 : Colors.fg
                        }
                        T {
                            anchors.verticalCenter: undefined
                            visible: text !== ""
                            width: parent.width
                            text: row.modelData.sub || ""
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            font.pixelSize: Tokens.fontSize.smaller
                            color: Colors.subtext
                        }
                    }
                }
                MouseArea {
                    id: hover
                    anchors.fill: parent
                    hoverEnabled: true
                    // Select on real pointer movement only: a row that slides under a
                    // resting cursor while the island grows must not steal the selection.
                    onPositionChanged: m => {
                        const p = mapToGlobal(m.x, m.y);
                        const last = sl.lastPointer;
                        sl.lastPointer = p;
                        if (last && (p.x !== last.x || p.y !== last.y))
                            sl.currentIndex = row.index;
                    }
                    onClicked: {
                        sl.currentIndex = row.index;
                        sl.accepted(row.index, row.modelData);
                    }
                }
            }
            }
        }
    }
}
