import { ref } from "vue"
import { formatTime } from "../../copsAndRobbers/format.js"
import { holds } from "../../copsAndRobbers/conditions.js"

export { holds }

export const MODE_ITEM = { key: "carMode", label: "Car mode", kind: "mode" }

const SAVE_DELAY_MS = 500

function norm(v) {
  return v && typeof v === "object" && !Array.isArray(v) && !Object.keys(v).length ? [] : v
}

export function same(a, b) {
  return JSON.stringify(norm(a)) === JSON.stringify(norm(b))
}

export function listText(v) {
  return Array.isArray(v) ? v.join(", ") : ""
}

export function shown(item, v) {
  if (item.kind === "mode") return v === "evolving" ? "evolving build" : "random car"
  if (item.kind === "bool") return v ? "on" : "off"
  if (item.kind === "list") return listText(v) || "none"
  if (item.kind === "choice") {
    const o = item.options.find(p => p[0] === v)
    return o ? o[1] : "–"
  }
  const n = Number(v)
  if (v === undefined || v === null || !Number.isFinite(n)) return "–"
  if (item.zeroText && n === 0) return item.zeroText
  if (item.offAtZero && n === 0) return "off"
  if (item.duration) return n % 60 === 0 ? `${n / 60} min` : formatTime(n)
  return `${n} ${item.unit || ""}`.trim()
}

export function liveItem(item, valueOf) {
  const vary = item.vary
  if (!vary || !holds(vary.when, valueOf)) return item
  return { ...item, unit: vary.unit ?? item.unit, help: vary.help ?? item.help }
}

export function settingGroups(list, settings) {
  if (!list) return []
  const groups = Array.isArray(list.groups) ? list.groups.map(group => ({
    ...group,
    items: Array.isArray(group.items) ? group.items : [],
  })) : []
  const known = new Set([...Object.keys(list.own || {}), ...groups.flatMap(g => g.items.map(i => i.key))])
  const other = Object.keys(settings || {})
    .filter(k => !known.has(k))
    .sort()
    .map(k => {
      const v = settings[k]
      const help = "A setting this panel doesn't know yet"
      if (typeof v === "boolean") return { key: k, label: k, kind: "bool", help }
      if (typeof v === "object") return { key: k, label: k, kind: "list", help }
      return { key: k, label: k, unit: "", step: 1, min: 0, help }
    })
  return other.length ? [...groups, { title: "Other", items: other }] : groups
}

function stepped(item, current, dir) {
  if (item.kind === "choice") {
    const i = item.options.findIndex(p => p[0] === current)
    return item.options[(Math.max(i, 0) + dir + item.options.length) % item.options.length][0]
  }
  const q = (Number(current) || 0) / item.step
  const onGrid = Math.abs(q - Math.round(q)) < 1e-6
  const n = onGrid ? Math.round(q) + dir : dir > 0 ? Math.ceil(q) : Math.floor(q)
  const value = Math.max(item.min, Math.round(n * item.step * 10000) / 10000)
  return item.max === undefined ? value : Math.min(item.max, value)
}

export function useSettings(state, send, beforeSend, list, captureScope = () => undefined) {
  const pending = ref({})
  const drafts = ref({})
  let inFlight = []
  let nextRequestId = Date.now() % 1000000000
  let saveTimer = null
  let saveScope
  let draftScopes = {}

  const settings = () => state.value.settings || {}
  const defaults = () => state.value.defaults || {}

  function isPending(key) {
    return key in pending.value && same(saveScope, captureScope())
  }

  function valueOf(key) {
    return isPending(key) ? pending.value[key] : settings()[key]
  }

  function hasDefault(key) {
    return key in defaults()
  }

  function defaultOf(key) {
    return defaults()[key]
  }

  function changed(key) {
    return hasDefault(key) && valueOf(key) !== undefined && !same(valueOf(key), defaultOf(key))
  }

  function itemFor(key) {
    if (key === MODE_ITEM.key) return MODE_ITEM
    for (const g of settingGroups(list.value, settings())) {
      const item = g.items.find(i => i.key === key)
      if (item) return item
    }
    return { key, label: key, unit: "" }
  }

  function save(values, reset, scope = captureScope()) {
    const id = nextRequestId++
    inFlight = inFlight.filter(req => same(req.scope, captureScope()))
    inFlight.push({ id, keys: Object.keys(values), values, reset, scope })
    beforeSend()
    send({ action: "settings", id, values }, scope)
  }

  function flush() {
    clearTimeout(saveTimer)
    saveTimer = null
    const values = { ...pending.value }
    if (!Object.keys(values).length) return
    save(values, false, saveScope)
  }

  function change(key, value, scope = captureScope()) {
    if (!same(scope, saveScope)) {
      if (saveTimer !== null) flush()
      pending.value = {}
    }
    saveScope = scope
    pending.value = { ...pending.value, [key]: value }
    clearTimeout(saveTimer)
    saveTimer = setTimeout(flush, SAVE_DELAY_MS)
  }

  function step(item, dir) {
    change(item.key, stepped(item, valueOf(item.key), dir))
  }

  function draftOf(key) {
    return key in drafts.value ? drafts.value[key] : listText(norm(valueOf(key)))
  }

  function setDraft(key, text) {
    if (!(key in drafts.value)) draftScopes[key] = captureScope()
    drafts.value = { ...drafts.value, [key]: text }
  }

  function dropDraft(key) {
    if (!(key in drafts.value)) return
    const d = { ...drafts.value }
    delete d[key]
    drafts.value = d
    delete draftScopes[key]
  }

  function commitList(key) {
    const draft = drafts.value[key]
    if (draft === undefined) return
    const origin = draftScopes[key]
    dropDraft(key)
    const list = draft.split(/[\s,]+/).filter(Boolean)
    if (same(list, valueOf(key))) return
    change(key, list, origin)
    flush()
  }

  function resetOne(key) {
    dropDraft(key)
    change(key, defaultOf(key))
  }

  function resetAll(scope = captureScope()) {
    if (!list.value) return
    if (same(scope, captureScope())) {
      clearTimeout(saveTimer)
      saveTimer = null
      pending.value = {}
      drafts.value = {}
      draftScopes = {}
    }
    const own = new Set(Object.keys(list.value.own || {}))
    const values = {}
    for (const [k, v] of Object.entries(defaults())) {
      if (!own.has(k)) values[k] = v
    }
    if (!Object.keys(values).length) return
    save(values, true, scope)
  }

  function onReply(data) {
    const idx = data.id === undefined ? 0 : inFlight.findIndex(r => r.id === data.id)
    if (idx < 0) return null
    const req = inFlight.splice(idx, 1)[0]
    if (data.ok && req && !same(req.scope, captureScope())) return null
    if (req && same(req.scope, saveScope)) {
      const p = { ...pending.value }
      for (const k of req.keys) {
        if (k in p && same(p[k], req.values[k])) delete p[k]
      }
      pending.value = p
    }
    if (!data.ok) return { text: data.text || "Not saved", tone: "warn" }
    if (req && req.reset) return { text: "Reset to defaults", tone: "good" }
    if (req && req.keys.length === 1) {
      const item = liveItem(itemFor(req.keys[0]), valueOf)
      return { text: `Saved: ${item.label.toLowerCase()} ${shown(item, req.values[item.key])}`, tone: "good" }
    }
    return { text: `Saved ${req ? req.keys.length + " " : ""}settings`, tone: "good" }
  }

  function clear() {
    clearTimeout(saveTimer)
    saveTimer = null
    pending.value = {}
    drafts.value = {}
    draftScopes = {}
    inFlight = []
  }

  function commitDrafts() {
    for (const key of Object.keys(drafts.value)) commitList(key)
  }

  function dispose() {
    commitDrafts()
    if (saveTimer) flush()
    clearTimeout(saveTimer)
  }

  return {
    drafts, isPending, valueOf, defaultOf, changed, save, change, step,
    draftOf, setDraft, commitList, commitDrafts, resetOne, resetAll, onReply, clear, dispose,
  }
}
