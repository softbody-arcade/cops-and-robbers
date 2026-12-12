import assert from "node:assert/strict"
import { EventEmitter } from "node:events"
import test from "node:test"
import * as Vue from "vue"
import { apps, buttonFor, controls, descendants, loadUi, node, renderer } from "./mount-ui.mjs"

const textOf = el => descendants(el).map(n => n.text).join("")
const withClass = (el, name) => descendants(el).filter(n => n.props.class?.split(/\s+/).includes(name))
const lobby = { visible: true, mode: "lobby", lobby: { online: 3, status: "Waiting for players" } }

function serializeToLua(value) {
  if (typeof value !== "object") return JSON.stringify(value)
  return "{" + Object.entries(value).map(([key, field]) => key + "=" + serializeToLua(field)).join(",") + "}"
}

async function mount(t) {
  const events = new EventEmitter()
  const messages = []
  const module = await loadUi(new URL("CopsAndRobbersHud/app.vue", apps), {
    "@/bridge": { useBridge: () => ({ api: { serializeToLua, engineLua: msg => messages.push(msg) } }) },
    "@/services/events": { useEvents: () => events },
    "@/common/components/base": { ...controls, ACCENTS: { main: "main", secondary: "secondary" } },
  })
  await module.evaluate()
  const root = node("root")
  const app = renderer.createApp(module.namespace.default)
  app.mount(root)
  t.after(() => app.unmount())
  return {
    root, messages,
    async send(hud) {
      events.emit("CnRHud", hud)
      await Vue.nextTick()
    },
    click(label) {
      const button = buttonFor(root, label)
      assert.ok(button, label)
      button.props.onClick()
    },
  }
}

test("lobby actions keep their order and send the existing Lua messages", async t => {
  const { root, messages, send, click } = await mount(t)
  assert.deepEqual(messages.splice(0), ['if arcade then arcade.ui({action="hello"}) end'])
  await send({ ...lobby, lobby: { ...lobby.lobby, color: "#2fb36b", apps: { board: true } } })
  assert.deepEqual(descendants(root).filter(el => el.type === "button").map(textOf), [
    "Settings", "How to play", "Leaderboard", "Host panel", "Sit out", "Hide",
  ])
  assert.equal(withClass(root, "cnr-swatch")[0].props.style.background, "#2fb36b")
  assert.equal(withClass(buttonFor(root, "Leaderboard"), "open-mark").length, 1)
  assert.equal(withClass(buttonFor(root, "Host panel"), "open-mark").length, 0)
  for (const label of ["How to play", "Leaderboard", "Host panel", "Sit out", "Hide"]) click(label)

  await send({ ...lobby, lobby: { ...lobby.lobby, hudHidden: true, warnings: ["No spawn points"] } })
  assert.equal(buttonFor(root, "Settings"), undefined)
  assert.equal(textOf(withClass(root, "warning")[0]), "No spawn points")
  click("Cops and Robbers")
  await send({ ...lobby, lobby: { ...lobby.lobby, sitOut: true } })
  click("Play")
  assert.deepEqual(messages, [
    'if arcade then arcade.ui({action="help",open=true}) end',
    'if arcade then arcade.ui({action="toggleApp",name="board"}) end',
    'if arcade then arcade.ui({action="toggleApp",name="panel"}) end',
    'if arcade then arcade.ui({action="sitOut",on=true}) end',
    'if arcade then arcade.ui({action="setting",key="hudHidden",value=true}) end',
    'if arcade then arcade.ui({action="setting",key="hudHidden",value=false}) end',
    'if arcade then arcade.ui({action="sitOut",on=false}) end',
  ])
})

test("round snapshots add and remove notices, a catch bar and Apply change", async t => {
  const { root, messages, send, click } = await mount(t)
  await send(lobby)
  const round = { visible: true, mode: "round" }
  const change = {
    title: "New change", count: 3, canApply: true, more: 2,
    lines: [
      { label: "Brakes", from: "(none)", to: "Brakes", missing: true, extra: 1 },
      { label: "Wing", from: "Wing", to: "(none)" },
      { label: "Engine", from: "1.5 L", to: "2.0 L" },
    ],
  }
  await send({
    ...round, change,
    notices: [{ text: "First" }, { text: "Second", tone: "warn" }, { text: "Third" }],
    catch: { visible: true, percent: 42, label: "BEING CAUGHT" },
  })
  assert.deepEqual(withClass(root, "notice").map(textOf), ["First", "Second"])
  assert.equal(withClass(root, "catch-fill")[0].props.style.width, "42%")
  assert.equal(textOf(withClass(root, "catch-label")[0]), "BEING CAUGHT42%")
  assert.deepEqual(withClass(root, "value").map(textOf), ["+ added", "− removed", "1.5 L → 2.0 L"])
  assert.deepEqual(withClass(root, "sub").map(textOf), ["+ 1 part comes with it", "+2 more"])
  assert.equal(textOf(withClass(root, "missing")[0]).trim(), "missing")
  assert.ok(buttonFor(root, "Apply change"))
  await send({ ...round, change: { ...change, canApply: false } })
  assert.equal(buttonFor(root, "Apply change"), undefined)

  await send({ ...round, change: { title: "New change", canApply: true }, catch: { visible: true, percent: 120 } })
  assert.equal(withClass(root, "catch-fill")[0].props.style.width, "100%")
  assert.equal(withClass(root, "lines").length, 0)
  const apply = buttonFor(root, "Apply change").props.onClick
  messages.length = 0
  click("Apply change")
  const cleared = send(round)
  apply()
  await cleared
  assert.equal(buttonFor(root, "Apply change"), undefined)
  assert.equal(withClass(root, "catch-track").length, 0)
  assert.doesNotMatch(textOf(root), /New change|BEING CAUGHT|then the host/)
  assert.deepEqual(messages, ['if arcade then arcade.ui({action="apply"}) end'])
})

test("preparation, chase roles, spectator and hidden snapshots replace their readouts", async t => {
  const { root, send } = await mount(t)
  const round = { visible: true, mode: "round" }
  await send({ ...round, prep: { waiting: "Waiting for host" } })
  assert.equal(textOf(withClass(root, "waiting")[0]), "Waiting for host")
  assert.deepEqual(descendants(root).filter(el => el.type === "button").map(textOf), [
    "Settings", "How to play", "Host panel",
  ])

  await send({
    ...round,
    status: {
      role: "runner", releaseIn: "0:12", tag: "SPOTTED", reset: "Reset ready", resetFlash: true,
      info: { before: "Police", place: "bridge", after: "last seen", age: "2 s" },
      forecast: { text: "Storm ahead", heli: "Helicopter landing" },
    },
  })
  assert.equal(textOf(withClass(root, "chase-chip")[0]), "Runner")
  assert.match(textOf(root), /Cops released in 0:12.*SPOTTED.*Police near bridge last seen· 2 s/)
  const place = withClass(root, "info-text")[0].children.find(el => el.type === "span" && textOf(el).trim().startsWith("near "))
  assert.ok(place, "the native chase-name probe measures the place span")
  assert.equal(textOf(place).trim(), "near bridge")
  assert.equal(textOf(withClass(root, "chase-forecast")[0]), "Storm aheadHelicopter landing")
  assert.equal(textOf(withClass(root, "chase-reset")[0]), "Reset ready")
  assert.equal(withClass(root, "flash").length, 1)

  await send({ ...round, status: { role: "cop", time: "2:03", limit: "5:00", tag: "IN SIGHT" } })
  assert.equal(textOf(withClass(root, "chase-chip")[0]), "Cop")
  assert.match(textOf(root), /2:03\/ 5:00IN SIGHT/)
  assert.equal(withClass(root, "chase-reset").length, 0)
  assert.equal(withClass(root, "chase-forecast").length, 0)

  await send({
    ...round, spectate: {
      name: "Free camera", runner: { name: "Nova" }, time: "2:05", heli: { text: "landed", time: "5 s" },
      forecast: { text: "Clearing" },
    },
  })
  assert.equal(withClass(root, "hud-chase").length, 0)
  assert.match(textOf(root), /SPECTATING · Free cameraRunner: Nova2:05landed5 sClearing/)
  assert.deepEqual(descendants(root).filter(el => el.type === "button").map(textOf), [
    "Sit out", "How to play", "Leaderboard", "Host panel", "Settings",
  ])

  await send({ ...round, visible: false })
  assert.equal(textOf(root), "")
})

test("shared HUD renders another game's readout and emits its action ID", async t => {
  const module = await loadUi(new URL("../arcade/presentation/hud/Hud.vue", apps))
  await module.evaluate()
  const actions = []
  const root = node("root")
  const app = renderer.createApp(module.namespace.default, {
    view: {
      notices: [], settingsAllowed: false,
      cards: [{
        id: "race", layout: "readouts", readings: [{ id: "lap", spans: [{ text: "Lap 2" }] }],
        bar: { label: "Fuel", percent: 25, tone: "secondary" },
        buttons: [{ id: "pit", label: "Pit now" }],
      }],
    },
    onAction: id => actions.push(id),
  })
  app.mount(root)
  t.after(() => app.unmount())
  assert.match(textOf(root), /Lap 2Fuel25%/)
  assert.equal(withClass(root, "catch-fill")[0].props.style.width, "25%")
  buttonFor(root, "Pit now").props.onClick()
  assert.deepEqual(actions, ["pit"])
})

for (const [milliseconds, restoresDraft] of [[1499, true], [1501, false]]) {
  test(`settings draft restoration after ${milliseconds} ms hidden`, async t => {
    t.mock.timers.enable({ apis: ["setTimeout"] })
    const { root, messages, send, click } = await mount(t)
    const round = { visible: true, mode: "round", settings: { color: "#123456" } }
    const input = () => descendants(root).find(el => el.type === "input")
    await send(round)
    messages.length = 0
    click("Settings")
    await Vue.nextTick()
    assert.equal(input().props.value, "#123456")
    input().props.onInput({ target: { value: "#ABCDEF" } })
    await Vue.nextTick()
    assert.deepEqual(messages, ['if arcade then arcade.ui({action="prefsList"}) end'])
    await send({ visible: false })
    assert.equal(input(), undefined)

    t.mock.timers.tick(milliseconds)
    await send({ ...round, settings: { color: "#2fb36b" } })
    if (!restoresDraft) {
      assert.equal(input(), undefined)
      assert.deepEqual(messages, ['if arcade then arcade.ui({action="prefsList"}) end'])
      click("Settings")
      await Vue.nextTick()
    }
    assert.equal(input().props.value, restoresDraft ? "#ABCDEF" : "#2FB36B")
    assert.deepEqual(messages, [
      'if arcade then arcade.ui({action="prefsList"}) end',
      'if arcade then arcade.ui({action="prefsList"}) end',
    ])
  })
}

test("HUD sends the scope rendered with the control and leaves local settings local", async t => {
  const { messages, send, click } = await mount(t)
  const scope = { protocol: 1, authority: "host", session: 8, phaseRev: 4, attachment: "attached" }
  await send({ ...lobby, _cnr: scope })
  scope.phaseRev = 5
  click("Sit out")
  click("Hide")
  assert.equal(messages.at(-2), 'if arcade then arcade.ui({action="sitOut",on=true,_cnr={protocol=1,authority="host",session=8,phaseRev=4,attachment="attached"}}) end')
  assert.equal(messages.at(-1), 'if arcade then arcade.ui({action="setting",key="hudHidden",value=true}) end')
})
