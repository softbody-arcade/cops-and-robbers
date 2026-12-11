import assert from "node:assert/strict"
import { EventEmitter } from "node:events"
import test from "node:test"
import * as Vue from "vue"
import { apps, descendants, loadUi, node, renderer } from "./mount-ui.mjs"

const textOf = el => descendants(el).map(n => n.text).join("")
const withClass = (el, name) => descendants(el).filter(n => n.props.class?.split(/\s+/).includes(name))

test("Announcements renders CnRHud center and result updates", async () => {
  const events = new EventEmitter()
  const module = await loadUi(new URL("CopsAndRobbersAnnouncements/app.vue", apps), {
    "@/bridge": { useBridge: () => ({ api: { serializeToLua: JSON.stringify, engineLua() {} } }) },
    "@/services/events": { useEvents: () => events },
  })
  await module.evaluate()
  const root = node("root")
  const app = renderer.createApp(module.namespace.default)
  app.mount(root)
  async function send(hud) {
    events.emit("CnRHud", hud)
    await Vue.nextTick()
  }
  async function showCenter(center) {
    await send({ visible: true, mode: "round", center })
  }

  try {
    assert.equal(textOf(root), "")

    const role = { kind: "role", role: "cop", title: "COP", runner: "AI runner 2" }
    await showCenter(role)
    assert.equal(textOf(withClass(root, "runner-line")[0]), "AI runner 2 runs")
    assert.equal(textOf(withClass(root, "runner-name")[0]), "AI runner 2")
    assert.equal(textOf(withClass(root, "arcade-tone-secondary")[0]), "COP")

    await showCenter({ ...role, runner: "<img src=x>" })
    assert.equal(textOf(withClass(root, "runner-line")[0]), "<img src=x> is the runner")
    assert.equal(descendants(root).some(n => n.type === "img" || "innerHTML" in n.props), false)

    await showCenter({ kind: "countdown", label: "GO IN", number: 3, tone: "warn" })
    assert.equal(textOf(withClass(root, "kick")[0]), "GO IN")
    assert.equal(textOf(withClass(root, "number")[0]), "3")
    assert.equal(withClass(root, "runner-line").length, 0)
    assert.equal(withClass(root, "cnr-hud-title").length, 0)

    await showCenter({ kind: "flash", text: "GO" })
    assert.equal(textOf(withClass(root, "cnr-hud-title")[0]), "GO")
    assert.equal(withClass(root, "kick").length, 0)

    await showCenter({ kind: "applying", text: "APPLYING CHANGES" })
    assert.equal(textOf(withClass(root, "applying")[0]), "APPLYING CHANGES")

    const result = {
      title: "RUNNER CAUGHT", runner: "Taylor", time: "1:23", catchers: "Kai",
      rows: [
        { rank: 1, player: "Morgan", time: "1:47" },
        { rank: 2, player: "Taylor", time: "1:23", me: true },
        { rank: 3, player: "Riley", time: "1:04" },
        { rank: 4, player: "Kai", time: "0:58" },
      ],
    }
    await send({ visible: true, mode: "result", result: { ...result, nextIn: "0:05" } })
    assert.equal(withClass(root, "hud-center-block").length, 0)
    assert.equal(textOf(withClass(root, "cnr-hud-title")[0]), "RUNNER CAUGHT")
    assert.equal(textOf(withClass(root, "arcade-tone-primary")[0]), "RUNNER CAUGHT")
    assert.equal(textOf(withClass(root, "summary")[0]), "Taylor survived 1:23 · caught by Kai")
    assert.deepEqual(withClass(root, "row").map(row => [
      textOf(withClass(row, "player")[0]), textOf(withClass(row, "cnr-mono")[0]),
    ]), [["1 · Morgan", "1:47"], ["2 · Taylor", "1:23"], ["3 · Riley", "1:04"]])
    assert.equal(textOf(withClass(root, "me")[0]), "2 · Taylor1:23")
    assert.equal(textOf(withClass(root, "next")[0]), "NEXT ROUND IN 0:05")

    await send({ visible: true, mode: "result", result })
    assert.equal(withClass(root, "next").length, 0)
    assert.equal(withClass(root, "hud-result").length, 1)

    await send({ visible: true, mode: "result", result: { title: "ESCAPED", message: "Time limit reached" } })
    assert.equal(textOf(withClass(root, "arcade-tone-success")[0]), "ESCAPED")
    assert.equal(textOf(withClass(root, "summary")[0]), "Time limit reached")
    assert.equal(withClass(root, "rows").length, 0)
    await send({ visible: false })
    assert.equal(withClass(root, "hud-result").length, 0)
    assert.equal(textOf(root), "")

    await send({ visible: true, mode: "result", center: role })
    assert.equal(textOf(root), "")
    await send({ visible: true, mode: "lobby", center: role, result })
    assert.equal(textOf(root), "")
  } finally { app.unmount() }
})

test("shared Announcements renders supplied countdown and result views", async () => {
  const module = await loadUi(new URL("../arcade/presentation/announcements/Announcements.vue", apps))
  await module.evaluate()
  const view = Vue.ref({
    kind: "center", variant: "countdown", label: [{ text: "Race starts" }], value: [{ text: 8 }], tone: "warning",
  })
  const root = node("root")
  const app = renderer.createApp({ render: () => Vue.h(module.namespace.default, { view: view.value }) })
  app.mount(root)
  try {
    assert.equal(textOf(withClass(root, "kick")[0]), "Race starts")
    assert.equal(textOf(withClass(root, "number")[0]), "8")
    assert.equal(withClass(root, "arcade-tone-warning").length, 1)

    view.value = { kind: "center", variant: "countdown" }
    await Vue.nextTick()
    assert.equal(withClass(root, "kick").length, 0)
    assert.equal(withClass(root, "number").length, 0)

    view.value = { kind: "center", variant: "working", title: [{ text: "Working" }] }
    await Vue.nextTick()
    assert.equal(textOf(withClass(root, "applying")[0]), "Working")
    view.value = { kind: "center", variant: "working" }
    await Vue.nextTick()
    assert.equal(withClass(root, "applying").length, 0)

    view.value = {
      kind: "result", title: "New record", tone: "success",
      summary: [{ text: "Race", style: "strong", tone: "primary" }, { text: " complete", style: "muted" }],
      rows: [
        { id: "a", label: "Fern", value: "0:42" },
        { id: "b", label: "Cedar", value: "0:43" },
        { id: "c", label: "Willow", value: "0:44" },
        { id: "d", label: "Ash", value: "0:45", highlighted: true },
      ],
      next: { label: "RACE RESTART", value: "0:10" },
    }
    await Vue.nextTick()
    assert.equal(withClass(root, "hud-center-block").length, 0)
    assert.equal(textOf(withClass(root, "cnr-hud-title")[0]), "New record")
    assert.equal(withClass(root, "arcade-tone-success").length, 1)
    assert.equal(textOf(withClass(root, "summary")[0]), "Race complete")
    assert.equal(withClass(root, "arcade-tone-primary")[0].type, "b")
    assert.equal(textOf(withClass(root, "arcade-text-muted")[0]), " complete")
    assert.deepEqual(withClass(root, "player").map(textOf), ["Fern", "Cedar", "Willow", "Ash"])
    assert.equal(textOf(withClass(root, "me")[0]), "Ash0:45")
    assert.equal(textOf(withClass(root, "next")[0]), "RACE RESTART 0:10")

    view.value = { kind: "result", title: "Complete" }
    await Vue.nextTick()
    assert.equal(textOf(root), "Complete")
    assert.equal(withClass(root, "rows").length, 0)
    assert.equal(withClass(root, "next").length, 0)

    view.value = null
    await Vue.nextTick()
    assert.equal(textOf(root), "")
  } finally { app.unmount() }
})
