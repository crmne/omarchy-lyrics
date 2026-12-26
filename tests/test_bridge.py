"""The bar widget finds its service on Omarchy's own bar and on a replacement one.

Runs the real widget and service in an offscreen Quickshell with Omarchy's own
kit. Nothing reaches the media players, Hyprland or the desktop of this session.
"""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SHELL = Path(os.environ.get("OMARCHY_PATH", "/usr/share/omarchy")) / "shell"
# Offscreen Qt has no popup surfaces, so the reader's card is a plain item.
POPUP = """import QtQuick
Item {
  property var anchorItem; property var owner; property var bar; property bool open
  property real contentWidth; property real contentHeight
  property real screenW: 1920; property real availableCardHeight: 1000; property real verticalContentInset: 20
  property real padding: 10; property var borderSpec: ({}); property string triggerMode: "click"
  visible: false
  function fittedContentWidth(width) { return width }
  function fittedContentHeight(height) { return height }
}
"""


@unittest.skipUnless(shutil.which("quickshell") and (SHELL / "services/PluginShellApi.qml").exists(),
                     "needs quickshell and an Omarchy shell")
class BridgeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with tempfile.TemporaryDirectory() as folder:
            work = Path(folder)
            for name in ("home", "run", "config/Ui", "config/services"):
                (work / name).mkdir(parents=True, mode=0o700)
            config = work / "config"
            for part in (SHELL / "Ui").iterdir():
                (config / "Ui" / part.name).symlink_to(part)
            (config / "Ui/PopupCard.qml").unlink()
            (config / "Ui/PopupCard.qml").write_text(POPUP)
            (config / "Commons").symlink_to(SHELL / "Commons")
            (config / "services/PluginShellApi.qml").symlink_to(SHELL / "services/PluginShellApi.qml")
            shutil.copy(ROOT / "tests/bridge.qml", config / "shell.qml")
            env = {key: value for key, value in os.environ.items()
                   if key not in ("WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE")
                   and not key.startswith("XDG_")}
            env.update(HOME=str(work / "home"), XDG_RUNTIME_DIR=str(work / "run"), QT_QPA_PLATFORM="offscreen",
                       BAR_TEST_PLUGIN=str(ROOT), DBUS_SESSION_BUS_ADDRESS="unix:path=" + str(work / "no-bus"))
            # timeout, so a stuck shell still hands over its log.
            cls.log = subprocess.run(["timeout", "30s", "quickshell", "-p", str(config), "--no-color"], env=env,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout
        match = re.search(r"BRIDGE (\{.*\})", cls.log)
        cls.results = json.loads(match.group(1)) if match else {}

    def check(self, *names):
        for name in names:
            self.assertIs(self.results.get(name), True, name + "\n" + self.log)

    def test_starts_before_the_service(self):
        self.check("early")

    def test_stock_bar_finds_the_service(self):
        self.check("stock")

    def test_replacement_bar_finds_the_service(self):
        self.check("replacement")

    def test_panel_opens_and_closes_on_a_replacement_bar(self):
        self.check("opened", "closed")

    def test_no_script_errors(self):
        self.assertNotRegex(self.log, r"TypeError|ReferenceError|SyntaxError|is not a function|is not defined|Unable to assign")


if __name__ == "__main__":
    unittest.main()
