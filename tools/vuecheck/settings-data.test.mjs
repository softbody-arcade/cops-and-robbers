import assert from "node:assert/strict"
import { EventEmitter } from "node:events"
import { readFileSync } from "node:fs"
import { test } from "node:test"
import * as Vue from "vue"
import { apps, buttonFor, controls, descendants, loadUi, node, renderer } from "./mount-ui.mjs"

const fixture = name => JSON.parse(readFileSync(new URL("../../tests/fixtures/" + name + ".json", import.meta.url)))
const list = fixture("settings_list_4a")
const recorded = fixture("panel_settings_2_19")
const panelUrl = new URL("CopsAndRobbersPanel/", apps)
const settings = await loadUi(new URL("settings.js", panelUrl))
const panel = await loadUi(new URL("PanelSettings.vue", panelUrl))
await settings.evaluate()
await panel.evaluate()

function mountSettings(t, values, payload = list, extraState = {}) {
  const state = Vue.ref({ can: { settings: true }, settings: values, ...extraState })
  const messages = []
  const store = settings.namespace.useSettings(state, msg => messages.push(msg), () => {}, Vue.ref(payload))
  const root = node("root")
  const app = renderer.createApp(panel.namespace.default, { state: state.value, store, list: payload })
  app.mount(root)
  t.after(() => {
    store.clear()
    app.unmount()
  })
  return { root, store, messages }
}

const sectionOrLabel = el => el.props.class === "p-sec" || el.props.class === "set-name"
const renderedLabels = root => descendants(root).filter(sectionOrLabel).map(el => el.text)
function detail(root, label, cssClass) {
  const name = descendants(root).find(el => el.props.class === "set-name" && el.text === label)
  return descendants(name.parent)
    .filter(el => el.props.class?.split(" ").includes(cssClass))
    .map(el => el.text.trim())
}

async function openMore(root) {
  descendants(root).find(el => el.text.startsWith("More settings (")).parent.props.onClick()
  await Vue.nextTick()
}

function layout(groups, visible, common) {
  return groups.flatMap(({ title, items }) => {
    const rows = items.filter(item => Boolean(item.common) === common && visible(title, item))
    return rows.length ? [title, ...rows.map(item => item.label)] : []
  })
}

test("condition evaluation matches the shared fixture", () => {
  const { holds } = settings.namespace
  assert.equal(typeof holds, "function", "settings exports its data condition evaluator")
  for (const { cond, values, expect } of fixture("setting_conditions")) {
    assert.equal(holds(cond, key => values[key]), expect, JSON.stringify({ cond, values }))
  }
  assert.equal(holds(undefined, () => undefined), true)
  assert.equal(holds({ key: "disabled", is: false }, () => false), true)
  assert.equal(holds({ key: "missing", oneOf: [false, 0] }, () => undefined), false)
  assert.equal(holds({ any: {} }, () => undefined), false)
  assert.equal(holds({ key: "value", oneOf: {} }, () => 1), false)
})

for (const [index, { values, visible, varied }] of recorded.cases.entries()) {
  test("recorded Settings case " + (index + 1), async t => {
    const { root } = mountSettings(t, values)
    const shownInCase = (title, item) => visible[title].includes(item.key)
    const common = layout(recorded.groups, shownInCase, true)
    assert.deepEqual(renderedLabels(root), common)
    await openMore(root)
    assert.deepEqual(renderedLabels(root), [...common, ...layout(recorded.groups, shownInCase, false)])
    for (const { title, items } of recorded.groups) {
      for (const item of items.filter(item => shownInCase(title, item))) {
        const { unit, help } = varied[item.key] ?? item
        assert.deepEqual(detail(root, item.label, "set-help"), item.help ? [help] : [], item.key)
        if (unit && Object.hasOwn(values, item.key) && !item.duration) {
          const value = values[item.key]
          const expected = item.offAtZero && value === 0 ? "off" : `${value} ${unit}`
          assert.deepEqual(detail(root, item.label, "set-value"), [expected], item.key)
        }
      }
    }
  })
}

test("traffic wording reacts to pending changes and reads its note from state", async t => {
  const values = { trafficPerPlayer: 3, trafficRunnerOnly: false }
  const trafficNote = "Traffic was limited for this round"
  const { root, store, messages } = mountSettings(t, values, list, { trafficNote })
  const traffic = list.groups.find(group => group.title === "Traffic").items[0]
  assert.deepEqual(detail(root, "Traffic", "set-value"), ["3 per player"])
  assert.deepEqual(detail(root, "Traffic", "set-help"), [traffic.help, trafficNote])
  store.change("trafficRunnerOnly", true)
  await Vue.nextTick()
  assert.deepEqual(detail(root, "Traffic", "set-value"), ["3 for the runner"])
  assert.deepEqual(detail(root, "Traffic", "set-help"), [traffic.vary.help, trafficNote])
  store.change("trafficRunnerOnly", false)
  await Vue.nextTick()
  assert.deepEqual(detail(root, "Traffic", "set-value"), ["3 per player"])
  assert.deepEqual(detail(root, "Traffic", "set-help"), [traffic.help, trafficNote])
  assert.deepEqual(messages, [])
})

test("Other and reset respect declared own controls and empty Lua tables", async t => {
  const values = { fooBar: 2, customControl: true, autoNextRound: true, carMode: "random" }
  const own = { ...list.own, customControl: true }
  assert.deepEqual(settings.namespace.settingGroups({ groups: {}, own }, {}), [])
  assert.deepEqual(settings.namespace.settingGroups(null, values), [])
  const payload = {
    groups: [{ title: "Empty", items: {} }, {
      title: "Custom",
      items: [{ key: "newSetting", label: "A declared setting", common: true, help: "Help", note: "customNote" }],
    }],
    own,
  }
  const customNote = "A declared note"
  const defaults = { ...values, fooBar: 0 }
  const { root, store, messages } = mountSettings(t, values, payload, { defaults, customNote })
  assert.deepEqual(renderedLabels(root), ["Custom", "A declared setting"])
  assert.deepEqual(detail(root, "A declared setting", "set-help"), ["Help", customNote])
  await openMore(root)
  assert.deepEqual(renderedLabels(root), ["Custom", "A declared setting", "Other", "fooBar"])
  store.resetAll()
  assert.equal(messages.length, 1)
  assert.equal(messages[0].action, "settings")
  assert.deepEqual(messages[0].values, { fooBar: 0 })
  store.change("newSetting", 5)
  store.dispose()
  assert.deepEqual(store.onReply({ id: messages[1].id, ok: true }), { text: "Saved: a declared setting 5", tone: "good" })
})

async function mountApp(t, initialState) {
  const events = new EventEmitter()
  const calls = []
  const BngTabs = (_, { slots }) => slots.default().find(tab => tab.props["tab-heading"] === "Settings")
  const module = await loadUi(new URL("app.vue", panelUrl), {
    "@/bridge": { useBridge: () => ({ api: {
      serializeToLua: JSON.stringify,
      engineLua(code) {
        calls.push(code)
        if (initialState && code.includes('"action":"open"')) events.emit("CnRPanel", initialState)
      },
    } }) },
    "@/services": { $translate: { instant: key => key } },
    "@/services/events": { useEvents: () => ({
      on(name, listener) {
        events.on(name, listener)
        Vue.onBeforeUnmount(() => events.off(name, listener))
      },
    }) },
    "@/common/components/base": { ...controls, BngTabs, BngDropdown: "dropdown" },
  })
  await module.evaluate()
  const root = node("root")
  const app = renderer.createApp(module.namespace.default)
  app.mount(root)
  t.after(() => app.unmount())
  const requests = () => calls.filter(code => code === 'if arcade then arcade.ui({"action":"settingsList"}) end')
  const emit = async (name, data) => {
    events.emit(name, data)
    await Vue.nextTick()
  }
  return { root, requests, emit, calls }
}

const connected = {
  phase: "idle",
  can: { settings: true },
  settings: { ...recorded.cases[0].values, fooBar: 2 },
}

test("the panel requests the list once per connection and clears it on disconnect", async t => {
  const { root, requests, emit } = await mountApp(t)
  assert.equal(requests().length, 0)
  await emit("CnRPanel", connected)
  await emit("CnRPanel", connected)
  assert.equal(requests().length, 1)
  assert.deepEqual(renderedLabels(root), [])
  assert.equal(buttonFor(root, "Reset to default"), undefined)
  await emit("ArcadeSettingsList", list)
  const firstCase = recorded.cases[0]
  const shownInCase = (title, item) => firstCase.visible[title].includes(item.key)
  const common = layout(list.groups, shownInCase, true)
  assert.deepEqual(renderedLabels(root), common)
  assert.ok(buttonFor(root, "Reset to default"))
  await openMore(root)
  assert.deepEqual(renderedLabels(root), [...common, ...layout(list.groups, shownInCase, false), "Other", "fooBar"])

  await emit("CnRPanel", {})
  await emit("ArcadeSettingsList", list)
  await emit("CnRPanel", connected)
  assert.equal(requests().length, 2)
  assert.deepEqual(renderedLabels(root), [])
  assert.equal(buttonFor(root, "Reset to default"), undefined)
  await emit("ArcadeSettingsList", list)
  assert.deepEqual(renderedLabels(root), common)
})

for (const [name, payload] of [
  ["empty", {}],
  ["missing own", { groups: [] }],
  ["array own", { groups: [], own: [] }],
]) {
  test("the panel ignores a settings list with " + name, async t => {
    const { root, requests, emit } = await mountApp(t)
    await emit("CnRPanel", connected)
    await emit("ArcadeSettingsList", payload)
    assert.equal(Boolean(buttonFor(root, "Reset to default")), false)
    await emit("CnRPanel", connected)
    assert.equal(requests().length, 1)
    await emit("ArcadeSettingsList", { groups: {}, own: {} })
    assert.ok(buttonFor(root, "Reset to default"))
    await emit("ArcadeSettingsList", payload)
    assert.ok(buttonFor(root, "Reset to default"))
  })
}

test("an initial snapshot received while mounting requests the list", async t => {
  const { requests, emit } = await mountApp(t, connected)
  assert.equal(requests().length, 1)
  await emit("CnRPanel", connected)
  assert.equal(requests().length, 1)
})

async function mountHud(t) {
  const events = new EventEmitter()
  const calls = []
  const module = await loadUi(new URL("CopsAndRobbersHud/app.vue", apps), {
    "@/bridge": { useBridge: () => ({ api: { serializeToLua: JSON.stringify, engineLua: code => calls.push(code) } }) },
    "@/services/events": { useEvents: () => ({
      on(name, listener) {
        events.on(name, listener)
        Vue.onBeforeUnmount(() => events.off(name, listener))
      },
    }) },
  })
  await module.evaluate()
  const root = node("root")
  const app = renderer.createApp(module.namespace.default)
  app.mount(root)
  t.after(() => app.unmount())
  const requests = () => calls.filter(code => code === 'if arcade then arcade.ui({"action":"prefsList"}) end')
  const state = { visible: true, mode: "round", settings: { sirensAllowed: true, route: "sight" } }
  events.emit("CnRHud", state)
  await Vue.nextTick()
  assert.equal(requests().length, 0)
  buttonFor(root, "Settings").props.onClick()
  await Vue.nextTick()
  const names = () => descendants(root).filter(el => el.props.class === "name").map(el => el.text)
  return { root, events, requests, state, names }
}

test("the HUD requests preference rows on open and clears them across reconnects", async t => {
  const { root, events, requests, state, names } = await mountHud(t)
  const payload = fixture("prefs_rows_4a")
  assert.equal(requests().length, 1)
  assert.deepEqual(names(), [])
  events.emit("ArcadePrefsList", payload)
  await Vue.nextTick()
  assert.deepEqual(names(), payload.rows.map(row => row.label))

  events.emit("CnRHud", { visible: false })
  await Vue.nextTick()
  assert.equal(buttonFor(root, "Done"), undefined)
  events.emit("ArcadePrefsList", payload)
  events.emit("CnRHud", state)
  await Vue.nextTick()
  assert.ok(buttonFor(root, "Done"))
  assert.equal(requests().length, 2)
  assert.deepEqual(names(), [])
  events.emit("ArcadePrefsList", payload)
  await Vue.nextTick()
  assert.deepEqual(names(), payload.rows.map(row => row.label))

  events.emit("CnRHud", { visible: false })
  events.emit("CnRHud", state)
  await Vue.nextTick()
  assert.equal(requests().length, 3)
  assert.deepEqual(names(), [])
})

test("the HUD treats non-array preference rows and choices as empty", async t => {
  const { root, events, names } = await mountHud(t)
  const { rows } = fixture("prefs_rows_4a")
  const route = rows.find(row => row.key === "route")
  events.emit("ArcadePrefsList", { rows: { route } })
  await Vue.nextTick()
  assert.deepEqual(names(), [])
  events.emit("ArcadePrefsList", { rows: [{ ...route, options: { sight: route.options[1] } }] })
  await Vue.nextTick()
  assert.deepEqual(names(), [route.label])
  assert.equal(buttonFor(root, "Out of sight"), undefined)
})

test("a deferred settings save and an armed reset retain their original panel scope", async t => {
  t.mock.timers.enable({ apis: ["setTimeout"] })
  const { root, emit, calls } = await mountApp(t)
  const lobby = { protocol: 1, authority: "host", session: 8, attachment: "attached", phaseRev: 1 }
  const results = { ...lobby, session: 10 }
  await emit("CnRPanel", { ...connected, defaults: connected.settings, _cnr: lobby })
  await emit("ArcadeSettingsList", list)
  const step = descendants(root).find(node => node.type === "button" && node.props.class?.includes("p-icon-btn"))
  assert.ok(step)
  step.props.onClick()
  buttonFor(root, "Reset to default").props.onClick()
  await emit("CnRPanel", { ...connected, defaults: connected.settings, _cnr: results })
  t.mock.timers.tick(500)
  const settingsCall = () => JSON.parse(calls.findLast(call => call.includes('"action":"settings"')).match(/\.panel\((.*)\) end$/)[1])
  assert.deepEqual(settingsCall()._cnr, lobby)
  buttonFor(root, "Click again to reset").props.onClick()
  assert.deepEqual(settingsCall()._cnr, lobby)
})

test("an unanswered old save does not follow a new edit into the current view", t => {
  t.mock.timers.enable({ apis: ["setTimeout"] })
  const lobby = { protocol: 1, authority: "host", session: 8, attachment: "attached", phaseRev: 1 }
  const results = { ...lobby, session: 10 }
  const state = Vue.ref({ settings: { trafficPerPlayer: 0, catchHoldSeconds: 30 } })
  const scope = Vue.ref(lobby)
  const sent = []
  const store = settings.namespace.useSettings(state, (msg, origin) => sent.push({ msg, origin }),
    () => {}, Vue.ref(list), () => scope.value)
  t.after(() => store.clear())

  store.change("trafficPerPlayer", 2)
  t.mock.timers.tick(500)
  assert.deepEqual(sent[0].msg.values, { trafficPerPlayer: 2 })
  assert.deepEqual(sent[0].origin, lobby)

  scope.value = results
  assert.equal(store.valueOf("trafficPerPlayer"), 0)
  store.change("catchHoldSeconds", 60)
  t.mock.timers.tick(500)
  assert.deepEqual(sent[1].msg.values, { catchHoldSeconds: 60 })
  assert.deepEqual(sent[1].origin, results)
})

test("typing into an existing list draft keeps its first scope", t => {
  t.mock.timers.enable({ apis: ["setTimeout"] })
  const lobby = { protocol: 1, authority: "host", session: 8, attachment: "attached", phaseRev: 1 }
  const state = Vue.ref({ settings: { excludedModels: [] } })
  const scope = Vue.ref(lobby)
  const sent = []
  const store = settings.namespace.useSettings(state, (msg, origin) => sent.push({ msg, origin }),
    () => {}, Vue.ref(list), () => scope.value)
  t.after(() => store.clear())

  store.setDraft("excludedModels", "pickup")
  scope.value = { ...lobby, session: 10 }
  store.setDraft("excludedModels", "pickup, pessima")
  store.commitList("excludedModels")
  assert.deepEqual(sent[0].msg.values, { excludedModels: ["pickup", "pessima"] })
  assert.deepEqual(sent[0].origin, lobby)
  const text = "The round changed before the settings could be saved"
  assert.deepEqual(store.onReply({ id: sent[0].msg.id, ok: false, text }), { text, tone: "warn" })
})
