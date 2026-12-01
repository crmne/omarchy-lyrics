//@ pragma OmarchyLoadPatch
// Renders the plugin on a made-up desktop for the README and marketplace
// images. The desktop is a full-screen layer holding the theme's wallpaper
// and a stand-in for the Omarchy bar, with the production widget in it; the
// reader opens beneath it, as a popup of that window, as on a real bar.
//
// The production BarWidget, LyricsView, Service and Model are copied next to
// this file by render-preview.py, which removes only the plumbing: the
// service reads no MPRIS player and starts no lookup. This host hands it an
// invented player and lyrics record (fixtures.json) instead.
//
// The pragma loads the plugin as Omarchy's shell does.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

ShellRoot {
  id: shell

  readonly property string plugin: "file://" + Quickshell.env("LYRICS_PREVIEW_PLUGIN")
  readonly property string outDir: Quickshell.env("LYRICS_PREVIEW_OUT")
  readonly property string wallpaper: Quickshell.env("LYRICS_PREVIEW_WALLPAPER") || ""
  property var fixtures: null
  // The reader's height setting, as a share of the screen. A few are tried
  // so the list ends on a whole line, not a sliver of one.
  property var heights: [46, 45, 47, 44, 48, 43, 49, 42, 50]
  property int heightTry: 0
  readonly property int panelHeight: heights[heightTry]
  onPanelHeightChanged: if (widget.item) widget.item.settings = shell.widgetSettings()
  function widgetSettings() {
    return { hideWhenIdle: true, panelWidthPercent: 30, panelHeightPercent: shell.panelHeight }
  }

  FileView {
    path: Quickshell.env("LYRICS_PREVIEW_FIXTURES")
    onLoaded: shell.fixtures = JSON.parse(text())
  }

  // Stands in for an MPRIS player, with the fields the service reads.
  QtObject {
    id: player
    property string trackTitle: ""
    property string trackArtist: ""
    property string trackAlbum: ""
    property string trackArtUrl: ""
    property bool isPlaying: true
    property bool positionSupported: true
    property bool lengthSupported: true
    property real length: 0
    property real position: 0
    property bool canSeek: true
  }

  Loader { id: service; source: shell.plugin + "/Service.qml" }

  // ---- Stand-in for the bar the widget sits in.
  QtObject {
    id: fakeBar
    property string position: "top"
    property bool vertical: false
    property int barSize: Style.bar.sizeHorizontal
    property var activePopout: null
    property var clickTargets: []
    property color barForeground: Commons.Color.bar.text
    property color foreground: Commons.Color.bar.text
    property color background: Commons.Color.bar.background
    property color urgent: Commons.Color.urgent
    property bool foregroundAnimationEnabled: false
    property bool transparent: false
    property string fontFamily: Style.font.family
    property var shell: QtObject {
      property var barConfig: null
      property var pluginRegistry: null
      function serviceFor(id) { return service.item }
      function updateEntryInline(id, entry) { return true }
    }
    function run(command) {}
    function requestPopout(key) { activePopout = key }
    function releasePopout(key) { if (activePopout === key) activePopout = null }
    function targetBelongsToWindow(target, window) { return false }
    function switchPanelFrom(item, direction) { return false }
    function setCenterHoverRevealSuppressed(value) {}
    function showTooltip(item, text) {}
    function hideTooltip(item) {}
  }

  // A glyph in the bar, drawn the way Omarchy's status icons are.
  component BarGlyph: Text {
    property bool dim: false
    width: Style.bar.iconSlot
    height: fakeBar.barSize
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    color: Commons.Color.bar.text
    opacity: dim ? 0.5 : 1
    font.family: Style.font.family
    font.pixelSize: Style.bar.iconFont
  }

  // A layer-shell surface, so nothing on the desktop is retiled, and one
  // that never takes the keyboard.
  PanelWindow {
    id: desktop
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: Commons.Color.background
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "lyrics-preview"

    Item {
      id: desktopContent
      anchors.fill: parent

      Image {
        anchors.fill: parent
        source: shell.wallpaper ? "file://" + shell.wallpaper : ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        smooth: true
        mipmap: true
      }

      Rectangle {
        id: barStrip
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: fakeBar.barSize
        color: Commons.Color.bar.background

        Row {
          anchors { left: parent.left; leftMargin: Style.space(4); verticalCenter: parent.verticalCenter }
          BarGlyph { text: "\ue900"; font.family: "omarchy" }
          Repeater {
            model: 5
            BarGlyph {
              required property int index
              width: Style.space(20)
              text: index === 0 ? "\u{F14FB}" : String(index + 1)
              dim: index > 2
            }
          }
        }

        Text {
          anchors.centerIn: parent
          text: "Tuesday 14:32"
          color: Commons.Color.bar.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Row {
          anchors { right: parent.right; rightMargin: Style.space(4); top: parent.top; bottom: parent.bottom }
          spacing: Style.space(6)

          Loader {
            id: widget
            height: parent.height
            width: item ? item.implicitWidth : 0
            active: !!service.item
            source: shell.plugin + "/BarWidget.qml"
            onLoaded: {
              item.settings = shell.widgetSettings()
              item.bar = fakeBar
            }
          }

          Row {
            height: parent.height
            BarGlyph { text: "\u{F00AF}" }
            BarGlyph { text: "\u{F057E}" }
            BarGlyph { text: "\u{F05A9}" }
          }
        }
      }
    }
  }

  function popup() {
    var data = widget.item ? widget.item.data : []
    for (var i = 0; i < data.length; i++)
      if (data[i] && data[i].triggerMode !== undefined) return data[i]
    return null
  }
  function cardItem() {
    var p = popup()
    var card = p && p.contentItem.length ? p.contentItem[0] : null
    while (card && card.borderSpec === undefined) card = card.parent
    return card
  }

  function reader() {
    var p = popup()
    return p && p.contentItem.length ? p.contentItem[0] : null
  }
  function lyricsList() {
    var r = reader()
    if (!r) return null
    for (var i = 0; i < r.children.length; i++)
      if (r.children[i].contentY !== undefined) return r.children[i]
    return null
  }

  // How much of a line the list cuts off at its top and bottom edges; a cut
  // through a blank line shows nothing.
  function cuts() {
    var list = lyricsList()
    var top = list.itemAt(0, list.contentY + 1)
    var bottom = list.itemAt(0, list.contentY + list.height - 1)
    return {
      top: top ? list.contentY - top.y : -1,
      bottom: bottom ? bottom.y + bottom.height - (list.contentY + list.height) : -1,
      topText: top ? top.lineText : "", bottomText: bottom ? bottom.lineText : ""
    }
  }
  function clean(c) {
    return (c.top <= 1 || c.topText === "") && (c.bottom <= 1 || c.bottomText === "")
  }
  // Scrolls by three lines at most so both edges fall on a whole line. The
  // sung line stays in view; it is only no longer exactly centred.
  function align() {
    var list = lyricsList()
    var top = list.itemAt(0, list.contentY + 1)
    if (!top) return false
    var start = list.contentY
    var options = [top.y]
    var below = top, above = top
    for (var k = 0; k < 3; k++) {
      if (below) below = list.itemAt(0, below.y + below.height + 1)
      if (below) options.push(below.y)
      if (above) above = list.itemAt(0, above.y - 1)
      if (above) options.push(above.y)
    }
    for (var i = 0; i < options.length; i++) {
      list.contentY = options[i]
      if (clean(cuts())) return true
    }
    list.contentY = start
    return false
  }

  // Grabs come out at the window's device scale, so as sharp as the screen.
  function grab(item, name, next) {
    item.grabToImage(function (result) {
      result.saveToFile(shell.outDir + "/" + name + ".png")
      next()
    })
  }

  property int step: 0
  function next() {
    step++
    if (step === 1) {
      if (!service.item || !widget.item || !shell.fixtures) { step--; wait.restart(); return }
      // Clicking outside a real reader closes it through Hyprland's focus
      // grab; here nobody clicks, and the preview must not take the input.
      shell.popup().triggerMode = "hover"
      var f = shell.fixtures.player
      player.trackTitle = f.trackTitle
      player.trackArtist = f.trackArtist
      player.trackAlbum = f.trackAlbum
      player.trackArtUrl = "file://" + Quickshell.env("LYRICS_PREVIEW_COVER")
      player.length = f.length
      player.position = f.position
      service.item.activePlayer = player
      widget.item.popupOpen = true
      service.item.adopt(shell.fixtures.record)
      wait.interval = 1200
      wait.restart()
    } else if (step === 2) {
      // Back to the sung line once the layout has settled, then line up.
      shell.reader().scrollToActive()
      wait.interval = 400
      wait.restart()
    } else if (step === 3) {
      if (!shell.align()) {
        if (shell.heightTry + 1 >= shell.heights.length) {
          console.log("LYRICS-ERROR no height ends the list on a whole line " + JSON.stringify(shell.cuts()))
          Qt.quit()
          return
        }
        shell.heightTry++
        step = 1
        wait.interval = 800
        wait.restart()
        return
      }
      wait.interval = 600
      wait.restart()
    } else if (step === 4) {
      var card = shell.cardItem()
      var s = service.item.statusObject()
      console.log("LYRICS-STATE " + JSON.stringify({ state: s.state, synced: s.synced, activeIndex: s.activeIndex,
        line: service.item.currentLine, panelHeight: shell.panelHeight, cuts: shell.cuts() }))
      if (!card) { console.log("LYRICS-ERROR no reader card"); Qt.quit(); return }
      // The card fills a popup placed at its anchor rectangle, in the
      // desktop window's coordinates; a popup knows no global position.
      var p = shell.popup()
      console.log("LYRICS-GEOMETRY " + JSON.stringify({
        card: { x: p.anchor.rect.x, y: p.anchor.rect.y, width: card.width, height: card.height },
        desktop: { width: desktop.width, height: desktop.height }, bar: { height: barStrip.height }
      }))
      shell.grab(desktopContent, "desktop", function () {
        shell.grab(card, "card", function () { widget.item.popupOpen = false; Qt.quit() })
      })
    }
  }

  Timer { id: wait; interval: 1200; running: true; onTriggered: shell.next() }
}
