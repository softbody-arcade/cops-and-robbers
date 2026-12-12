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
  let mounted = true
  function unmount() {
    if (!mounted) return
    mounted = false
    app.unmount()
  }
  t.after(unmount)
  return { root, unmount }
}

test("leaderboard keeps ranked grids, translated map names, and the viewer's rank gap", async t => {
  const events = new EventEmitter()
  const { root } = await mount(t, "CopsAndRobbersLeaderboard/app.vue", {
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
  const { root } = await mount(t, "../arcade/presentation/board/BoardTable.vue", {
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

const BngDropdown = {
  props: { modelValue: String, items: Array },
  emits: ["update:modelValue"],
  setup(props, { slots, emit }) {
    return () => Vue.h("dropdown", {
      value: props.modelValue,
      items: props.items,
      onChange: value => emit("update:modelValue", value),
    }, slots.display?.() ?? props.items.find(item => item.value === props.modelValue)?.label)
  },
}

const boardIcons = { carChase01: "carChase01", flag: "flag", abandon: "abandon", caution: "caution" }

async function mountBoard(t) {
  const events = new EventEmitter()
  const commands = []
  const mounted = await mount(t, "CopsAndRobbersLeaderboard/app.vue", {
    "@/bridge": { useBridge: () => ({ api: { serializeToLua: JSON.stringify, engineLua: call => commands.push(call) } }) },
    "@/services": { $translate: translate },
    "@/services/events": { useEvents: () => events },
    "@/common/components/base": { ...controls, BngDropdown, icons: boardIcons },
  })
  return { ...mounted, events, commands }
}

function boardCommand(msg) {
  return `if copsAndRobbers then copsAndRobbers.board(${JSON.stringify(msg)}) end`
}

const dayAt = (offset, hour, minute) => {
  const d = new Date()
  d.setDate(d.getDate() + offset)
  d.setHours(hour, minute, 0, 0)
  return d.getTime() / 1000
}

const todayRound = {
  id: 7, playerKey: "runner", player: "<Alex> & Jo", survivedSeconds: 133.9, endedAt: dayAt(0, 16, 5),
  map: "italy", endReason: "caught", car: "Covet", skyLabel: "Night · Rain", traffic: 1,
  trafficLabel: "Traffic per player", buildStep: 0, tracked: true, catchers: ["<Bea>"],
  cops: [{ key: "cop", name: "<Bea>", sightPct: 0, catcher: true }, { name: "Zed" }, { key: "missing" }],
  timeline: [
    { kind: "lost", name: "<Alex> & Jo", t: 12 },
    { kind: "penalty", name: "<Alex> & Jo", t: 20, seconds: 5, cause: "traffic" },
    { kind: "teleport", name: "<Alex> & Jo", t: 30 },
  ],
}
const legacyRound = {
  id: 8, playerKey: "other", player: "Jo", survivedSeconds: 62, endedAt: dayAt(-1, 15, 2),
  map: "grid", model: "Pigeon", endReason: "called", cops: [{ key: "runner", name: "<Alex> & Jo" }],
}
const boardSnapshot = {
  filter: "all", mode: "random", traffic: "with", map: "grid", maps: ["grid", "italy", "other_map", ""],
  mapNames: { italy: { title: "levels.italy.info.title", pretty: "Italy" } },
  players: [{ key: "runner", name: "<Alex> & Jo", runs: 1, best: 133.9, average: 75, escapes: 0, assists: 2,
    hiddenPct: 0, lostThem: 1, me: true }],
  rounds: [todayRound, legacyRound],
  moreRounds: true,
}

test("leaderboard renders player history and selectable dated rounds with their details", async t => {
  const { root, events } = await mountBoard(t)
  events.emit("CnRBoard", boardSnapshot)
  await Vue.nextTick()
  buttonFor(root, "Players").props.onClick()
  await Vue.nextTick()
  const [player] = withClass(root, "b-row")
  assert.deepEqual(withClass(player, "b-player").map(textOf), ["<Alex> & Jo"])
  assert.equal(hasClass(player, "me"), true)
  assert.deepEqual(cellText(player), ["<Alex> & Jo", "1", "2:13", "–", "2"])
  player.props.onClick()
  await Vue.nextTick()
  assert.equal(withClass(root, "b-filters").length, 0)
  assert.equal(textOf(withClass(root, "b-title")[0]), "<Alex> & Jo")
  assert.deepEqual(withClass(root, "b-tile").map(textOf),
    ["Runs1", "Best2:13", "Average1:15", "Escapes0", "Catches–", "Assists2", "Hidden0%", "Lost cops1×"])
  const compact = withClass(root, "b-cols-round")
  assert.deepEqual(compact.map(row => textOf(withClass(row, "b-right")[0])), ["2:13", "1:02"])
  assert.deepEqual(compact.map(row => textOf(withClass(row, "b-text")[0])), ["Caught by <Bea>", "Jo ended by the host"])
  assert.equal(withClass(root, "b-flag").length, 0)
  assert.equal(withClass(root, "b-sub").length, 0)
  assert.equal(compact.some(row => hasClass(row, "b-click")), false)

  buttonFor(root, "Rounds").props.onClick()
  await Vue.nextTick()
  assert.deepEqual(withClass(root, "b-day").map(textOf), ["Today", "Yesterday"])
  const [detailed] = withClass(root, "b-cols-round")
  assert.equal(withClass(root, "b-head").length, 0)
  assert.equal(textOf(withClass(detailed, "b-sub")[0]), "16:05 · Italia · Covet · Night · Rain · Traffic · step 0")
  assert.equal(textOf(withClass(detailed, "b-flag")[0]), "<Alex> & Jo: crash penalty 5 s (traffic) (+1 more)")
  assert.equal(withClass(detailed, "b-end").some(n => n.props.type === "carChase01" && hasClass(n, "b-tone-runner")), true)
  assert.equal(textOf(withClass(detailed, "b-right")[0]), "2:13")
  detailed.props.onClick()
  await Vue.nextTick()
  assert.equal(withClass(root, "b-filters").length, 0)
  assert.equal(textOf(withClass(root, "b-title")[0]), "<Alex> & Jo caught after 2:13")
  assert.equal(textOf(withClass(root, "b-sub")[0]), "Today 16:05 · Italia · Covet, build step 0 · Night · Rain · Traffic per player")
  assert.deepEqual(withClass(root, "b-event").map(textOf), [
    "0:00Cops released", "0:12<Alex> & Jo lost the cops", "0:20<Alex> & Jo: crash penalty 5 s (traffic)",
    "0:30<Alex> & Jo teleported", "2:13Caught by <Bea>",
  ])
  assert.deepEqual(withClass(root, "b-event").map(n => ["good", "warn", "end"].find(className => hasClass(n, className))),
    [undefined, "good", "warn", "warn", "end"])
  assert.deepEqual(withClass(root, "b-cols-sight").map(cellText), [["<Bea>", "in sight 0%", "Catch"], ["Zed", "", "–"]])
  assert.equal(descendants(root).some(n => "innerHTML" in n.props), false)

  events.emit("CnRBoard", { ...boardSnapshot, rounds: [legacyRound] })
  await Vue.nextTick()
  assert.equal(withClass(root, "b-filters").length, 1)
  assert.deepEqual(withClass(root, "b-day").map(textOf), ["Yesterday"])
  withClass(root, "b-cols-round")[0].props.onClick()
  await Vue.nextTick()
  assert.equal(withClass(root, "b-timeline").length, 0)
  assert.equal(textOf(withClass(root, "b-result")[0]), "Ended by the host")
  buttonFor(root, "All rounds").props.onClick()
  await Vue.nextTick()
  assert.equal(withClass(root, "b-filters").length, 1)
  buttonFor(root, "Players").props.onClick()
  await Vue.nextTick()
  assert.equal(withClass(root, "b-title").length, 0)
  assert.equal(withClass(root, "b-cols-round").length, 0)
  withClass(root, "b-row")[0].props.onClick()
  await Vue.nextTick()
  events.emit("CnRBoard", { ...boardSnapshot, players: [] })
  await Vue.nextTick()
  assert.equal(textOf(withClass(root, "b-empty")[0]), "No players yet")
  assert.equal(withClass(root, "b-filters").length, 1)
  events.emit("CnRBoard", boardSnapshot)
  await Vue.nextTick()
  assert.equal(withClass(root, "b-title").length, 0)
})

test("leaderboard keeps filter order, server-selected values, paging and connection lifecycle", async t => {
  t.mock.timers.enable({ apis: ["setInterval"] })
  const { root, events, commands, unmount } = await mountBoard(t)
  assert.equal(textOf(withClass(root, "b-empty")[0]), "Not on a Cops and Robbers server")
  assert.deepEqual(commands.splice(0), [
    'if arcade then arcade.ui({"action":"hello"}) end', boardCommand({ action: "open" }),
  ])
  t.mock.timers.tick(1999)
  assert.deepEqual(commands, [])
  t.mock.timers.tick(1)
  assert.deepEqual(commands.splice(0), [boardCommand({ action: "open" })])

  events.emit("CnRBoard", boardSnapshot)
  await Vue.nextTick()
  const [map, mode, traffic] = descendants(root).filter(n => n.type === "dropdown")
  assert.deepEqual([textOf(map), textOf(mode), textOf(traffic)], ["All maps", "Random car", "Traffic per player"])
  assert.deepEqual(Array.from(map.props.items, item => item.label), ["This map", "All maps", "Italia", "other_map"])
  assert.deepEqual(Array.from(mode.props.items, item => item.label), ["All car modes", "Random car", "Evolving build"])
  assert.deepEqual(Array.from(traffic.props.items, item => item.label),
    ["All traffic", "Traffic per player", "Traffic for the runner", "No traffic"])
  map.props.onChange("grid")
  mode.props.onChange("evolving")
  traffic.props.onChange("without")
  t.mock.timers.tick(2000)
  assert.deepEqual(commands.splice(0), [
    boardCommand({ action: "filter", map: "grid", mode: "random", traffic: "with" }),
    boardCommand({ action: "filter", map: "all", mode: "evolving", traffic: "with" }),
    boardCommand({ action: "filter", map: "all", mode: "random", traffic: "without" }),
  ])

  buttonFor(root, "Rounds").props.onClick()
  await Vue.nextTick()
  buttonFor(root, "Show more").props.onClick()
  events.emit("CnRBoard", { ...boardSnapshot, filter: "grid", moreRounds: false })
  await Vue.nextTick()
  assert.equal(buttonFor(root, "Show more"), undefined)
  assert.equal(textOf(descendants(root).find(n => n.type === "dropdown")), "grid")
  assert.deepEqual(commands.splice(0), [boardCommand({ action: "more" })])

  events.emit("CnRHud", { driving: true })
  await Vue.nextTick()
  assert.equal(withClass(root, "board-card").length, 0)
  t.mock.timers.tick(2000)
  events.emit("CnRHud", { driving: false })
  await Vue.nextTick()
  assert.equal(withClass(root, "b-day").length, 2)
  assert.deepEqual(commands, [])
  withClass(root, "cnr-card-close")[0].props.onClick()
  assert.deepEqual(commands.splice(0), ['if arcade then arcade.ui({"action":"toggleApp","name":"board"}) end'])

  events.emit("CnRBoard", { ...boardSnapshot, runners: {}, cops: {}, players: {}, rounds: {}, maps: {} })
  await Vue.nextTick()
  for (const [tab, message] of [
    ["Rounds", "No rounds yet"], ["Players", "No players yet"], ["Cops", "No catches or assists yet"], ["Runners", "No runs yet"],
  ]) {
    buttonFor(root, tab).props.onClick()
    await Vue.nextTick()
    assert.equal(textOf(withClass(root, "b-empty")[0]), message)
    assert.equal(buttonFor(root, "Show more"), undefined)
  }
  events.emit("CnRBoard", {})
  await Vue.nextTick()
  assert.equal(textOf(withClass(root, "b-empty")[0]), "Not on a Cops and Robbers server")
  assert.equal(withClass(root, "b-filters").length, 0)
  t.mock.timers.tick(2000)
  assert.deepEqual(commands.splice(0), [boardCommand({ action: "open" })])
  unmount()
  t.mock.timers.tick(4000)
  assert.deepEqual(commands, [boardCommand({ action: "close" })])
})

test("a board filter carries the scope of its own snapshot", async t => {
  const { root, events, commands } = await mountBoard(t)
  const scope = { protocol: 1, authority: "host", session: 8, phaseRev: 4, attachment: "attached" }
  events.emit("CnRBoard", { ...boardSnapshot, _cnr: scope })
  events.emit("CnRHud", { _cnr: { ...scope, phaseRev: 5 } })
  await Vue.nextTick()
  descendants(root).find(n => n.type === "dropdown").props.onChange("grid")
  assert.equal(commands.at(-1), boardCommand({ action: "filter", map: "grid", mode: "random", traffic: "with", _cnr: scope }))
})
