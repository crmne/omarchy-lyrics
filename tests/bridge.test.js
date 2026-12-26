const test = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

// How the widget finds the service on a replacement bar; test_bridge.py runs
// the real QML.
test("a retired service does not clear the one that replaced it", () => {
  const source = fs.readFileSync(path.join(__dirname, "../Bridge.js"), "utf8")
  const Bridge = vm.createContext({})
  vm.runInContext(source.replace(/^\.pragma.*$/m, ""), Bridge)
  const retired = {}, replacement = {}
  Bridge.publish(retired)
  Bridge.publish(replacement)
  Bridge.clear(retired)
  assert.equal(Bridge.current(), replacement)
  Bridge.clear(replacement)
  assert.equal(Bridge.current(), null)
})
