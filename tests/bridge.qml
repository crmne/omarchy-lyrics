// Loaded by test_bridge.py as a Quickshell config: the real widget and service,
// once on Omarchy's own bar and once on a replacement bar.
import QtQuick
import Quickshell
import qs.Ui as UI
import qs.services as Host

ShellRoot {
  id: root

  readonly property string pluginId: "crmne.lyrics"
  // Outside this config, as an installed plugin is outside Omarchy's shell.
  readonly property string plugin: "file://" + Quickshell.env("BAR_TEST_PLUGIN")
  property var results: ({})
  property int step: 0

  // The shell object Omarchy's own bar hands a widget finds the widget's service.
  Host.PluginShellApi {
    id: stockShell
    pluginId: root.pluginId
    _serviceLookup: function (id) { return id === root.pluginId ? service.item : null }
  }
  // The one a replacement or cloned bar gets has no lookup, so serviceFor()
  // answers null (pluginShellForBarEntry in Omarchy's shell.qml).
  Host.PluginShellApi { id: replacementShell; pluginId: root.pluginId }

  UI.PluginBarApi { id: stockBar; pluginId: root.pluginId; moduleName: root.pluginId; shell: stockShell; barSize: 26 }
  UI.PluginBarApi { id: replacementBar; pluginId: root.pluginId; moduleName: root.pluginId; shell: replacementShell; barSize: 26 }

  Loader { id: service; active: false; source: root.plugin + "/Service.qml" }
  FloatingWindow {
    implicitWidth: 200; implicitHeight: 60
    Loader { id: stock; active: false; source: root.plugin + "/BarWidget.qml"; onLoaded: item.bar = stockBar }
    Loader { id: replacement; x: 100; source: root.plugin + "/BarWidget.qml"; onLoaded: item.bar = replacementBar }
  }

  function found(widget) { return !!service.item && widget.item.service === service.item }

  Timer {
    interval: 1500; running: true; repeat: true
    onTriggered: {
      root.step++
      if (root.step === 1) {
        // The replacement bar is up before the service, as can happen at startup.
        root.results.early = !replacement.item.service
        service.active = true
      } else {
        stock.active = true
        // Found by the shell's own lookup, as before.
        root.results.stock = root.found(stock)
        root.results.replacement = root.found(replacement)
        replacement.item.toggle()
        root.results.opened = replacement.item.popupOpen && service.item.panelOpen
        service.item.hidePanel()
        root.results.closed = !replacement.item.popupOpen && !service.item.panelOpen
        console.log("BRIDGE " + JSON.stringify(root.results))
        Qt.quit()
      }
    }
  }
}
