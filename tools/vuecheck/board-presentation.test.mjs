import assert from "node:assert/strict"
import { EventEmitter } from "node:events"
import test from "node:test"
import * as Vue from "vue"
import { apps, buttonFor, controls, descendants, loadUi, node, renderer } from "./mount-ui.mjs"

const translate = { instant: key => key === "levels.italy.info.title" ? "Italia" : key }
const hasClass = (el, name) => el.props.class?.split(/\s+/).includes(name) === true
const withClass = (el, name) => descendants(el).filter(n => hasClass(n, name))
const textOf = el => descendants(el).map(n => n.text).join("")
const cellsOf = el => el.children.filter(n => n.type === "span")
const cellText = el => cellsOf(el).map(textOf)

async function mount(t, url, mocks, render) {
  const module = await loadUi(new URL(url, apps), mocks)
  await module.evaluate()
  const root = node("root")
  const component = module.namespace.default
  const app = renderer.createApp(render ? { render: () => render(component) } : component)
  app.mount(root)
  t.after(() => app.unmount())
  return root
}

test("leaderboard keeps ranked grids, translated map names, and the viewer's rank gap", async t => {
  const events = new EventEmitter()
  const root = await mount(t, "CopsAndRobbersLeaderboard/app.vue", {
    "@/bridge": { useBridge: () => ({ api: { serializeToLua: JSON.stringify, engineLua() {} } }) },
    "@/services": { $translate: translate },
    "@/services/events": { useEvents: () => events },
    "@/common/components/base": { ...controls, BngDropdown: "dropdown" },
  })

  events.emit("CnRBoard", {
    filter: "all",
    mapNames: { italy: { title: "levels.italy.info.title", pretty: "Italy" } },
    runners: [{ player: "Alex", survivedSeconds: 133.9, car: "Covet", map: "italy" }],
    mine: { player: "My Run", rank: "11", survivedSeconds: 61, model: "Pigeon", map: "italy" },
    cops: [
      { name: "Zed", catches: 3, assists: 0, fastest: 63.5 },
      { name: "Bea", catches: 0, assists: 2, fastest: null, me: true },
      { name: "Ada" },
    ],
  })
  await Vue.nextTick()

  assert.deepEqual(descendants(root).find(n => n.type === "tabs").children.filter(n => n.type === "button").map(textOf),
    ["Runners", "Cops", "Players", "Rounds"])
  const [runnerHead] = withClass(root, "b-head")
  const runnerRows = withClass(root, "b-row")
  assert.deepEqual(cellText(runnerHead), ["#", "Runner", "Best"])
  assert.deepEqual(runnerRows.map(cellText), [["1", "AlexCovet · Italia", "2:13"], ["11", "My RunPigeon · Italia", "1:01"]])
  assert.equal(hasClass(runnerRows[0], "me"), false)
  assert.equal(hasClass(runnerRows[1], "me"), true)
  assert.equal(textOf(withClass(runnerRows[0], "gold")[0]), "1")
  const [gap] = withClass(root, "b-gap")
  assert.equal(textOf(gap), "· · ·")
  assert.deepEqual(gap.parent.children.filter(n => hasClass(n, "b-gap") || hasClass(n, "b-row")),
    [runnerRows[0], gap, runnerRows[1]])
  for (const entry of [runnerHead, ...runnerRows]) {
    assert.equal(entry.props.style?.gridTemplateColumns, "1.5rem minmax(0, 1fr) auto")
  }

  buttonFor(root, "Cops").props.onClick()
  await Vue.nextTick()
  const [copHead] = withClass(root, "b-head")
  const copRows = withClass(root, "b-row")
  assert.deepEqual(cellText(copHead), ["#", "Cop", "Catches", "Assists", "Fastest"])
  assert.deepEqual(copRows.map(cellText), [["1", "Zed", "3", "0", "1:03"], ["2", "Bea", "0", "2", "–"], ["3", "Ada", "–", "–", "–"]])
  assert.equal(hasClass(copRows[1], "me"), true)
  assert.equal(textOf(withClass(copRows[1], "silver")[0]), "2")
  assert.equal(textOf(withClass(copRows[2], "bronze")[0]), "3")
  for (const entry of [copHead, ...copRows]) {
    assert.equal(entry.props.style?.gridTemplateColumns, "1.5rem minmax(0, 1fr) 3.75rem 3.25rem 3.75rem")
  }
})

test("shared table renders literal race entries and aligns each declared column", async t => {
  const view = {
    id: "laps", label: "Fast laps", empty: "Waiting for a lap",
    columns: [
      { id: "driver", label: "Driver", width: "flex", align: "left" },
      { id: "time", label: "Lap time", width: "3.75rem", align: "right" },
    ],
    rows: [
      { id: "first", selectable: true, cells: [
        { spans: [{ text: "<img src=x> & Ava" }], secondary: "Practice", icon: "flag", tone: "success",
          caution: "Missed checkpoint (+1 more)" },
        { spans: [{ text: "0:57", style: "mono" }] },
      ] },
      { id: "second", cells: [{ spans: [{ text: "Kai" }] }, { spans: [{ text: "1:02", style: "mono" }] }] },
    ],
  }
  const selections = []
  const root = await mount(t, "../arcade/presentation/board/BoardTable.vue", {
    "@/common/components/base": { ...controls, icons: { caution: "caution" } },
  }, BoardTable => Vue.h(BoardTable, { view, onSelect: id => selections.push(id) }))
  const [header] = withClass(root, "b-head")
  const [first, second] = withClass(root, "b-row")
  assert.deepEqual(cellText(header), ["Driver", "Lap time"])
  assert.deepEqual(withClass(first, "b-name").map(textOf), ["<img src=x> & Ava"])
  assert.equal(withClass(first, "b-sub").map(textOf).join(""), "Practice")
  assert.equal(withClass(first, "b-flag").map(textOf).join(""), "Missed checkpoint (+1 more)")
  assert.equal(descendants(first).some(n => n.type === "img" || "innerHTML" in n.props), false)
  assert.equal(withClass(first, "arcade-tone-success").some(n => n.type === "icon" && n.props.type === "flag"), true)
  assert.equal(textOf(withClass(first, "cnr-mono")[0]), "0:57")
  for (const row of [header, first, second]) {
    assert.equal(row.props.style.gridTemplateColumns, "minmax(0, 1fr) 3.75rem")
    assert.deepEqual(cellsOf(row).map(cell => hasClass(cell, "b-right")), [false, true])
  }
  first.props.onClick()
  second.props.onClick?.()
  assert.deepEqual(selections, ["first"])
})
