import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { runInNewContext } from "node:vm"

const suite = readFileSync(new URL("../probes/playtest/suites/cnr_lib.lua", import.meta.url), "utf8")
const script = suite.match(/local HUD_SAMPLE_JS = \[\[([\s\S]*?)\]\]/)[1]
const run = 'probe"\\run'
const id = 23
const program = script.replace("%s", () => JSON.stringify(run)).replace("%d", String(id))

function element(textContent, parentElement) {
  return {
    textContent,
    parentElement,
    rects: [{}],
    css: { visibility: "visible", opacity: "1" },
    getClientRects() { return this.rects },
  }
}

const root = element()
const hud = element("", root)
const lobby = element("", hud)
const heading = element("", lobby)
const status = element('  Practice round: "Host"\\Name\nSecond line  ', heading)
const online = element(" 2 online ", heading)
const swatch = element("", lobby)
swatch.css.backgroundColor = "rgb(47, 179, 107)"
swatch.classList = { contains: () => false }
root.querySelectorAll = selector => selector === ".hud-lobby" ? [lobby] : [hud]
lobby.querySelector = selector => ({ ".status": status, ".cnr-card-sub": online, ".cnr-swatch": swatch })[selector]

function sample() {
  const serialized = []
  const messages = []
  runInNewContext(program, {
    document: { querySelectorAll: () => [root] },
    getComputedStyle: node => node.css,
    bngApi: { serializeToLua: value => {
      serialized.push(value)
      return JSON.stringify(value)
    } },
    window: { beamng: { sendEngineLua: message => messages.push(message) } },
  })
  assert.equal(serialized.length, 2)
  assert.equal(serialized[0], run)
  assert.deepEqual(messages, [
    `if cnrReloadHudSample then cnrReloadHudSample(${JSON.stringify(run)},${id},${JSON.stringify(serialized[1])}) end`,
  ])
  return JSON.parse(serialized[1])
}

assert.deepEqual(sample(), { visible: true, colour: "#2fb36b", status: status.textContent.trim(), online: "2 online" })
status.rects = []
assert.equal(sample().status, undefined, "a status with no layout rectangles cannot count as rendered")
status.rects = [{}]
online.rects = []
assert.equal(sample().online, undefined, "an online count with no layout rectangles cannot count as rendered")
online.rects = [{}]
heading.css.opacity = "0"
assert.equal(sample().status, undefined, "an invisible parent hides the status")
assert.equal(sample().online, undefined, "an invisible parent hides the online count")
console.log("rendered reload HUD sampler passed")
