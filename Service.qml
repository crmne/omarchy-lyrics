import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import "Model.js" as Model
import "Bridge.js" as Bridge

// Watches MPRIS and keeps the lyrics for the current track loaded, along with
// which line the song is on. Lives in the service plugin so the lookup happens
// once per song no matter how many monitors show the bar widget.
Item {
  id: root

  Component.onCompleted: Bridge.publish(root)
  Component.onDestruction: Bridge.clear(root)

  // One bar widget per monitor, and each owns its own panel. Whether the reader
  // is up is worked out from all of them: one widget closing because another
  // took over says nothing about the panel that is still on screen.
  property var widgets: []
  property bool panelOpen: false

  function registerWidget(widget) {
    if (widgets.indexOf(widget) === -1) widgets = widgets.concat([widget])
    syncPanel()
  }

  function unregisterWidget(widget) {
    widgets = widgets.filter(function (other) { return other !== widget })
    syncPanel()
  }

  function syncPanel() {
    panelOpen = widgets.some(function (widget) { return widget.popupOpen })
  }

  // A keybind means the screen in use, as long as that screen has the widget.
  function showPanel() {
    if (panelOpen) return
    var monitor = Hyprland.focusedMonitor
    var name = monitor ? monitor.name : ""
    var widget = widgets.filter(function (other) { return other.showsOn(name) })[0] || widgets[0]
    if (widget) widget.popupOpen = true
  }

  function hidePanel() {
    widgets.forEach(function (widget) { widget.close() })
  }

  // Seconds to shift the timing by, for uploads that run early or late.
  property real offset: 0

  readonly property string helperPath: {
    var url = String(Qt.resolvedUrl("bin/lrclib"))
    return url.indexOf("file://") === 0 ? url.substring(7) : url
  }
  // Called explicitly rather than through the shebang: the shell inherits a
  // PATH where `python3` may be a version manager's shim.
  readonly property string python: "/usr/bin/python3"
  // The helper prints at most this much; bin/lrclib holds the same figure.
  // Whatever it prints passes through `head` first, so the shell never
  // collects more than this even if the helper misbehaves.
  readonly property int maxOutputBytes: 2 * 1024 * 1024

  // --- what is playing -----------------------------------------------------

  readonly property var players: Mpris.players ? Mpris.players.values : []
  readonly property var activePlayer: chooseActivePlayer()
  readonly property bool hasMedia: activePlayer !== null && title !== ""
  readonly property string title: activePlayer ? String(activePlayer.trackTitle || "") : ""
  readonly property string artist: activePlayer ? String(activePlayer.trackArtist || "") : ""
  readonly property string album: activePlayer ? String(activePlayer.trackAlbum || "") : ""
  readonly property string artUrl: activePlayer ? String(activePlayer.trackArtUrl || "") : ""
  // What the panel's cover loads: never the player's URL itself, which Qt
  // would download without a size limit. See Artwork.qml.
  readonly property string artSource: artwork.source
  readonly property bool playing: !!(activePlayer && activePlayer.isPlaying)
  readonly property string trackKey: hasMedia ? artist + " " + title : ""
  readonly property string nowPlaying: {
    if (!hasMedia) return ""
    return artist ? artist + " — " + title : title
  }

  function isProxy(player) {
    if (!player) return false
    var dbus = String(player.dbusName || "").toLowerCase()
    return dbus.indexOf("playerctld") !== -1
      || String(player.desktopEntry || "").toLowerCase() === "playerctld"
  }

  function isCandidate(player) {
    return !!(player && player.playbackState !== MprisPlaybackState.Stopped && player.trackTitle)
  }

  function chooseActivePlayer() {
    var fallback = null
    for (var i = 0; i < players.length; i++) {
      var player = players[i]
      if (!isCandidate(player)) continue
      if (player.isPlaying && !isProxy(player)) return player
      if (!fallback) fallback = player
    }
    return fallback
  }

  // --- where the song is ---------------------------------------------------

  readonly property bool positionAvailable: !!(activePlayer && activePlayer.positionSupported)
  readonly property real trackLength: {
    if (!activePlayer || !activePlayer.lengthSupported) return 0
    return Number(activePlayer.length || 0)
  }
  readonly property real position: activePlayer ? Number(activePlayer.position || 0) : 0

  // Quickshell computes `position` on read but does not push updates, so the
  // change signal has to be raised for bindings to re-read it. Half a second is
  // enough for a lyric line and costs a property read.
  Timer {
    running: root.playing && root.positionAvailable
    interval: 500
    repeat: true
    onTriggered: root.activePlayer.positionChanged()
  }

  // --- lyrics --------------------------------------------------------------

  // idle | searching | ready | empty | error
  property string lookupState: "idle"
  property var record: null
  property string errorText: ""

  readonly property var syncedLines: record && record.synced ? Model.parseSynced(record.synced) : []
  readonly property var plainLines: record && record.plain ? Model.plainLines(record.plain) : []
  readonly property bool hasSynced: syncedLines.length > 0
  readonly property bool hasLyrics: hasSynced || plainLines.length > 0
  readonly property bool instrumental: !!(record && record.instrumental)
  readonly property int activeIndex: hasSynced ? Model.activeLine(syncedLines, position + offset) : -1
  readonly property string currentLine: {
    if (activeIndex < 0 || activeIndex >= syncedLines.length) return ""
    return String(syncedLines[activeIndex].text || "")
  }

  // A track change bumps the serial so results for the previous song are
  // dropped rather than flashing up against the wrong track.
  property int serial: 0
  property int getSerial: -1
  property int searchSerial: -1
  property bool bypassCache: false

  onTrackKeyChanged: {
    serial++
    record = null
    errorText = ""
    debounce.stop()
    // With the panel closed nothing is sent: see Model.wantsLookup.
    lookupState = Model.stateAfterTrackChange(hasMedia, panelOpen)
    if (lookupState === "searching") debounce.restart()
  }

  // Opening the panel is what looks the track up. A result cached by the
  // helper comes back without asking LRCLIB.
  onPanelOpenChanged: if (Model.wantsLookup(hasMedia, panelOpen, lookupState)) startLookup()

  // Skipping through a playlist should cost one lookup, not one per track.
  Timer {
    id: debounce
    interval: 700
    onTriggered: root.startLookup()
  }

  function startLookup() {
    // A debounce that ends after the panel closed waits for it to open again.
    if (!hasMedia || !panelOpen) {
      lookupState = "idle"
      return
    }
    serial++
    errorText = ""
    lookupState = "searching"
    getSerial = serial
    getProc.running = false
    var request = helperRequest("get")
    getProc.command = request.command
    getProc.environment = request.environment
    Qt.callLater(function () { getProc.running = true })
  }

  function refresh() {
    if (!hasMedia) return
    bypassCache = true
    if (panelOpen) {
      startLookup()
      return
    }
    // Closed: drop what is shown, and look again, past the cache, on open.
    serial++
    record = null
    errorText = ""
    lookupState = "idle"
  }

  // The track goes in the environment, never the arguments: see
  // Model.helperRequest.
  function helperRequest(kind) {
    return Model.helperRequest(kind, {
      artist: artist, title: title, album: album, duration: trackLength
    }, {
      python: python, helperPath: helperPath,
      maxOutputBytes: maxOutputBytes, bypassCache: bypassCache
    })
  }

  function runSearch() {
    searchSerial = serial
    searchProc.running = false
    var request = helperRequest("search")
    searchProc.command = request.command
    searchProc.environment = request.environment
    Qt.callLater(function () { searchProc.running = true })
  }

  function parsePayload(raw) {
    return Model.parseHelperOutput(raw, maxOutputBytes)
  }

  function fail(message) {
    errorText = String(message || "Something went wrong")
    lookupState = "error"
  }

  function adopt(candidate) {
    bypassCache = false
    record = candidate
    // "Ready" has to mean there are words to show. LRCLIB also files tracks it
    // knows are instrumental, with no lines at all; treating those as ready
    // rendered an empty panel instead of saying so.
    lookupState = candidate && (candidate.synced || candidate.plain) ? "ready" : "empty"
  }

  function handleGet(raw) {
    if (getSerial !== serial) return
    var payload = parsePayload(raw)
    if (!payload) {
      fail("Could not run the lyrics fetcher. Is " + python + " present?")
      return
    }
    if (!payload.ok) {
      fail(payload.error)
      return
    }
    // An exact match is the best answer there is; otherwise widen to a search.
    if (payload.result) adopt(payload.result)
    else runSearch()
  }

  function handleSearch(raw) {
    if (searchSerial !== serial) return
    var payload = parsePayload(raw)
    if (!payload) {
      fail("Could not run the lyrics fetcher. Is " + python + " present?")
      return
    }
    if (!payload.ok) {
      fail(payload.error)
      return
    }
    var best = Model.pickCandidate(payload.results, artist, title, trackLength)
    if (best) adopt(best)
    else {
      bypassCache = false
      record = null
      lookupState = "empty"
    }
  }

  // Fetched only while the panel is up, the only place the cover shows.
  Artwork {
    id: artwork
    url: root.artUrl
    active: root.panelOpen
  }

  Process {
    id: getProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.handleGet(text)
    }
  }

  Process {
    id: searchProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.handleSearch(text)
    }
  }

  // --- seeking -------------------------------------------------------------

  // Clicking a line jumps the player to it, which is the whole point of having
  // timestamps in the first place.
  function seekTo(seconds) {
    if (!activePlayer || !activePlayer.canSeek) return false
    activePlayer.position = Math.max(0, Number(seconds) - offset)
    return true
  }

  function statusObject() {
    return {
      playing: hasMedia,
      artist: artist,
      title: title,
      state: lookupState,
      panelOpen: panelOpen,
      synced: hasSynced,
      lines: hasSynced ? syncedLines.length : plainLines.length,
      position: Math.round(position * 10) / 10,
      length: Math.round(trackLength),
      activeIndex: activeIndex,
      instrumental: instrumental,
      error: errorText
    }
  }

  IpcHandler {
    target: "crmne.lyrics"

    function status(): string {
      return JSON.stringify(root.statusObject())
    }

    function refresh(): string {
      root.refresh()
      return "ok"
    }

    function toggle(): string {
      if (root.panelOpen) root.hidePanel()
      else root.showPanel()
      return "ok"
    }

    function show(): string {
      root.showPanel()
      return "ok"
    }

    function hide(): string {
      root.hidePanel()
      return "ok"
    }
  }
}
