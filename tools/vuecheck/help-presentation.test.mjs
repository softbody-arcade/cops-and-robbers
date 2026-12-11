import assert from "node:assert/strict"
import { EventEmitter } from "node:events"
import test from "node:test"
import * as Vue from "vue"
import { apps, buttonFor, descendants, loadUi, node, renderer } from "./mount-ui.mjs"

const hud = {
  visible: true,
  mode: "lobby",
  help: {
    open: true,
    units: "metric",
    rules: {
      catchRadiusMeters: 15, roundTimeLimitSeconds: 120, noLimit: false,
      heliOn: true, helicopterArrivalSeconds: 0,
      trafficOn: true, trafficPerPlayer: 2, trafficRunnerOnly: true,
    },
  },
}

const textOf = el => descendants(el).map(n => n.text).join("")
const withClass = (el, name) => descendants(el).find(n => n.props.class?.split(/\s+/).includes(name))
const tabText = root => textOf(withClass(root, "htp-tab"))

async function mountHelp(t) {
  const events = new EventEmitter()
  const calls = []
  const module = await loadUi(new URL("CopsAndRobbersHowToPlay/app.vue", apps), {
    "@/bridge": { useBridge: () => ({ api: { serializeToLua: JSON.stringify, engineLua: code => calls.push(code) } }) },
    "@/services/events": { useEvents: () => events },
  })
  await module.evaluate()
  const root = node("root")
  const app = renderer.createApp(module.namespace.default)
  app.mount(root)
  t.after(() => app.unmount())
  return {
    root, calls,
    async send(data) { events.emit("CnRHud", data); await Vue.nextTick() },
    async choose(label) { buttonFor(root, label).props.onClick(); await Vue.nextTick() },
  }
}

test("How to play renders the current rules and units in the open tab", async t => {
  const { root, send, choose } = await mountHelp(t)
  await send(hud)
  assert.deepEqual(descendants(root).find(n => n.type === "tabs").children.filter(n => n.type === "button").map(textOf),
    ["Basics", "Runner", "Cop", "Resets", "Rules"])
  assert.equal(descendants(root).filter(n => n.props.class === "htp-tab").length, 1)
  assert.match(tabText(root), /There's traffic: 2 cars around the runner\./)
  assert.match(tabText(root), /The clock runs until the runner is caught or 2 min is up\./)

  await choose("Runner")
  assert.match(tabText(root), /Being caught: a cop within 15 m/)
  assert.match(tabText(root), /Police helicopter:it arrives as the cops are released/)
  await choose("Cop")
  assert.match(tabText(root), /with a cop within 15 m/)
  assert.match(tabText(root), /Police helicopter:it arrives as you're released/)

  await send({ ...hud, help: { ...hud.help, units: "imperial" } })
  assert.match(tabText(root), /with a cop within 49 ft/)
  await choose("Runner")
  assert.match(tabText(root), /Being caught: a cop within 49 ft/)
})

test("How to play clears rules omitted by the next snapshot", async t => {
  const { root, send, choose } = await mountHelp(t)
  await send(hud)
  await choose("Runner")
  await send({
    ...hud,
    help: { ...hud.help, rules: { noLimit: true, sightOff: true, heliOn: false, trafficOn: false } },
  })
  assert.match(tabText(root), /There's no time limit: the chase runs until you're caught\./)
  assert.match(tabText(root), /Sight is off: cops can't see you from their cars\./)
  assert.doesNotMatch(tabText(root), /SPOTTED \/ HIDDEN|Hiding:|Police helicopter:|2 min/)
  await choose("Cop")
  assert.match(tabText(root), /Sight is off: you see the runner on the minimap all round\./)
  assert.doesNotMatch(tabText(root), /sight range|Police helicopter:|Driving into traffic/)
  await choose("Basics")
  assert.match(tabText(root), /The clock runs until the runner is caught\./)
  assert.doesNotMatch(tabText(root), /There's traffic:|2 min/)
})

test("How to play routes both close controls and resets the tab after hiding", async t => {
  const { root, calls, send, choose } = await mountHelp(t)
  await send(hud)
  await choose("Cop")
  withClass(root, "cnr-card-close").props.onClick()
  await choose("Got it")
  assert.deepEqual(calls, [
    'if arcade then arcade.ui({"action":"hello"}) end',
    'if arcade then arcade.ui({"action":"help","open":false}) end',
    'if arcade then arcade.ui({"action":"help","open":false}) end',
  ])

  for (const patch of [{ driving: true }, { mode: "result" }, { visible: false }, { help: { open: false } }]) {
    await send({ ...hud, ...patch })
    assert.equal(textOf(root), "")
    await send(hud)
    assert.match(tabText(root), /The clock runs until the runner is caught/)
    await choose("Cop")
  }
})

test("rule formats preserve zero and follow the current unit choice", async () => {
  const module = await loadUi(new URL("../arcade/presentation/format.js", apps))
  await module.evaluate()
  const { formatValue } = module.namespace
  assert.equal(formatValue(null, "number", "metric"), "–")
  assert.equal(formatValue("unknown", "seconds", "metric"), "–")
  assert.equal(formatValue(0, "seconds", "metric"), "0 s")
  assert.equal(formatValue(1000, "distance", "metric"), "1 km")
  assert.equal(formatValue(3, "distance", "imperial"), "10 ft")
})

test("shared Help renders supplied race rules", async t => {
  const module = await loadUi(new URL("../arcade/presentation/help/Help.vue", apps))
  await module.evaluate()
  const rules = {
    id: "race", label: "Race rules", blocks: [
      { kind: "paragraph", spans: [{ text: "Finish within " }, { key: "limit", format: "duration", style: "mono" }, { text: "." }] },
    ],
  }
  const checkpoints = {
    id: "checkpoints", label: "Checkpoints",
    blocks: [{ kind: "paragraph", spans: [{ text: "Pass each checkpoint in order." }] }],
  }
  const practice = {
    id: "practice", label: "Practice",
    blocks: [{ kind: "paragraph", spans: [{ text: "Drive a practice lap." }] }],
  }
  const view = Vue.ref({
    title: "Race briefing", closeLabel: "Ready", units: "metric",
    tabs: [rules, practice, checkpoints],
    values: { limit: 90 },
  })
  const root = node("root")
  const app = renderer.createApp({ render: () => Vue.h(module.namespace.default, { view: view.value }) })
  app.mount(root)
  t.after(() => app.unmount())
  assert.equal(textOf(buttonFor(root, "Race rules")), "Race rules")
  assert.equal(textOf(withClass(root, "cnr-card-title")), "Race briefing")
  assert.equal(tabText(root), "Finish within 1:30.")
  assert.equal(textOf(withClass(root, "cnr-mono")), "1:30")
  assert.equal(textOf(buttonFor(root, "Ready")), "Ready")

  buttonFor(root, "Checkpoints").props.onClick()
  await Vue.nextTick()
  assert.equal(tabText(root), "Pass each checkpoint in order.")
  view.value = { ...view.value, tabs: [rules, checkpoints] }
  await Vue.nextTick()
  assert.equal(tabText(root), "Pass each checkpoint in order.")
  view.value = { ...view.value, tabs: [rules] }
  await Vue.nextTick()
  assert.equal(tabText(root), "Finish within 1:30.")
  view.value = { ...view.value, tabs: [rules, checkpoints] }
  await Vue.nextTick()
  assert.equal(tabText(root), "Finish within 1:30.")
})

test("PresentationTabs renders controls between the headers and selected pane", async t => {
  const module = await loadUi(new URL("../arcade/presentation/PresentationTabs.js", apps))
  await module.evaluate()
  const tabs = [{ id: "racers", label: "Racers" }, { id: "teams", label: "Teams" }]
  const tabId = Vue.ref("racers")
  const root = node("root")
  const app = renderer.createApp({
    render: () => Vue.h(module.namespace.default, {
      tabs,
      modelValue: tabId.value,
      "onUpdate:modelValue": value => { tabId.value = value },
    }, {
      default: ({ tab }) => Vue.h("p", tab.label + " today"),
      "after-tab-list": () => Vue.h("p", "Race filter"),
    }),
  })
  app.mount(root)
  t.after(() => app.unmount())
  assert.equal(textOf(root), "RacersTeamsRace filterRacers today")
  buttonFor(root, "Teams").props.onClick()
  await Vue.nextTick()
  assert.equal(tabId.value, "teams")
  assert.equal(textOf(root), "RacersTeamsRace filterTeams today")
})
