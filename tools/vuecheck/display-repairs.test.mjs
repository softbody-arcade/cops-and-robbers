import assert from "node:assert/strict"
import { EventEmitter } from "node:events"
import test from "node:test"
import * as Vue from "vue"
import { apps, buttonFor, controls, descendants, loadUi, node, renderer } from "./mount-ui.mjs"

const maps = [
  ["garage_v2", "Garage", "Garage V2", "Garage"],
  ["showroom_v2", "Showroom - Legacy", "Showroom V2", "Showroom - Legacy"],
  ["italy", "levels.italy.info.title", "Italy", "Italia"],
  ["untranslated_map", "levels.untranslated_map.info.title", "Untranslated Map", "Untranslated Map"],
  ["no_title", undefined, "No Title", "No Title"],
]

const translate = { instant: key => key === "levels.italy.info.title" ? "Italia" : key }

async function mount(name, service = translate) {
  const events = new EventEmitter()
  const BngTabs = {
    props: ["modelValue"],
    emits: ["update:modelValue"],
    setup(props, { slots, emit }) {
      return () => {
        const tabs = slots.default()
        return Vue.h("tabs", [
          ...tabs.map((tab, i) => Vue.h("button", { onClick: () => emit("update:modelValue", i) }, tab.props["tab-heading"])),
          slots["after-tab-list"]?.(),
          tabs[props.modelValue],
        ])
      }
    },
  }
  const BngDropdown = props => Vue.h("select", props.items?.map(item => Vue.h("option", { value: item.value }, item.label)))
  const module = await loadUi(new URL(name + "/app.vue", apps), {
    "@/bridge": { useBridge: () => ({ api: { serializeToLua: JSON.stringify, engineLua() {} } }) },
    "@/services": { $translate: service },
    "@/services/events": { useEvents: () => events },
    "@/common/components/base": { ...controls, BngTabs, BngDropdown },
    "../../arcade/presentation/fit.js": { useFit: () => ({}) },
  })
  await module.evaluate()
  const root = node("root")
  const app = renderer.createApp(module.namespace.default)
  app.mount(root)
  return {
    root, app,
    async send(event, data) { events.emit(event, data); await Vue.nextTick() },
    async click(label) { buttonFor(root, label).props.onClick(); await Vue.nextTick() },
  }
}

test("Map tab renders the current level title from panel updates", async () => {
  const ui = await mount("CopsAndRobbersPanel")
  try {
    for (const [id, title, pretty, expected] of maps) {
      await ui.send("CnRPanel", { map: id, phase: "idle", can: { settings: true }, mapName: { id, title, pretty } })
      await ui.click("Map")
      assert.ok(descendants(ui.root).some(n => n.text.trim() === expected + " ·"), id)
    }
  } finally { ui.app.unmount() }
})

test("leaderboard menu gives non-current maps their level titles", async () => {
  const ui = await mount("CopsAndRobbersLeaderboard")
  try {
    for (const [id, title, pretty, expected] of maps) {
      await ui.send("CnRBoard", { map: "utah", filter: "utah", maps: [id], mapNames: { [id]: { id, title, pretty } } })
      const option = key => descendants(ui.root).find(n => n.type === "option" && n.props.value === key)
      assert.equal(option("utah").text, "This map")
      assert.equal(option(id).text, expected)
    }
  } finally { ui.app.unmount() }
})

test("literal map titles survive an unavailable translation service in both views", async () => {
  const panel = await mount("CopsAndRobbersPanel", null)
  const board = await mount("CopsAndRobbersLeaderboard", null)
  const mapName = { id: "garage_v2", pretty: "Garage V2", title: "Garage" }
  try {
    await panel.send("CnRPanel", { map: mapName.id, phase: "idle", can: { settings: true }, mapName })
    await panel.click("Map")
    assert.ok(descendants(panel.root).some(n => n.text.trim() === "Garage ·"))
    await board.send("CnRBoard", { map: "utah", filter: "utah", maps: [mapName.id], mapNames: { [mapName.id]: mapName } })
    assert.equal(descendants(board.root).find(n => n.type === "option" && n.props.value === mapName.id)?.text, "Garage")
  } finally { panel.app.unmount(); board.app.unmount() }
})

test("Runner and Cop help tabs follow unit changes while open in the lobby", async () => {
  const ui = await mount("CopsAndRobbersHowToPlay")
  try {
    for (const [units, threshold] of [["metric", "3 m"], ["imperial", "10 ft"], ["metric", "3 m"]]) {
      await ui.send("CnRHud", { visible: true, mode: "lobby", help: { open: true, rules: { catchRadiusMeters: 15 }, units } })
      for (const role of ["Runner", "Cop"]) {
        await ui.click(role)
        assert.ok(descendants(ui.root).map(n => n.text).join("").includes("rocking back and forth within " + threshold + " in 4 s"), role + " " + units)
      }
    }
  } finally { ui.app.unmount() }
})
