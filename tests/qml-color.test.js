const test = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")

const root = path.join(__dirname, "..")

function qmlFiles(dir) {
  const found = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.name.startsWith(".") || entry.name === "node_modules" || entry.name === "brag-output") continue
    const file = path.join(dir, entry.name)
    if (entry.isDirectory()) found.push(...qmlFiles(file))
    else if (entry.name.endsWith(".qml")) found.push(file)
  }
  return found
}

// Blank out comments and string contents, keeping line breaks so line numbers hold.
function codeOnly(text) {
  let out = ""
  for (let i = 0; i < text.length;) {
    const two = text.slice(i, i + 2)
    if (two === "//") {
      while (i < text.length && text[i] !== "\n") { out += " "; i++ }
    } else if (two === "/*") {
      const end = text.indexOf("*/", i + 2)
      const stop = end < 0 ? text.length : end + 2
      out += text.slice(i, stop).replace(/[^\n]/g, " ")
      i = stop
    } else if (text[i] === "\"" || text[i] === "'" || text[i] === "`") {
      const quote = text[i]
      out += quote
      i++
      while (i < text.length && text[i] !== quote) {
        if (text[i] === "\\") { out += " "; i++ }
        out += text[i] === "\n" ? "\n" : " "
        i++
      }
      if (i < text.length) { out += quote; i++ }
    } else {
      out += text[i++]
    }
  }
  return out
}

// Qt 6.12 adds a QtQuick Color type that shadows Omarchy's palette when it is
// named bare, so every palette read goes through `import qs.Commons as Commons`.
test("QML reads Omarchy's palette only as Commons.Color", () => {
  const bare = []
  for (const file of qmlFiles(root)) {
    const lines = codeOnly(fs.readFileSync(file, "utf8")).split("\n")
    lines.forEach((line, index) => {
      if (/(?<![.\w$])Color\s*\./.test(line) || /\btarget\s*:\s*Color\b/.test(line)) {
        bare.push(path.relative(root, file) + ":" + (index + 1))
      }
    })
  }
  assert.deepEqual(bare, [], "use Commons.Color with import qs.Commons as Commons")
})

// On a transparent bar, barForeground is picked to contrast with the wallpaper,
// which can leave it unreadable on the popup's own background.
test("the reader takes its text colour from the popup, not the bar", () => {
  const code = codeOnly(fs.readFileSync(path.join(root, "LyricsView.qml"), "utf8"))
  assert.doesNotMatch(code, /\bbarForeground\b/)
  assert.match(code, /property color foreground: Commons\.Color\.popups\.text\b/)
})
