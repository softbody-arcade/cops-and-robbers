import assert from "node:assert/strict"
import { readdirSync, readFileSync, realpathSync, statSync } from "node:fs"
import { extname, isAbsolute, join, relative, resolve, sep } from "node:path"
import { test } from "node:test"
import { fileURLToPath } from "node:url"
import { babelParse, parse } from "@vue/compiler-sfc"
import * as Vue from "vue"
import { apps, buttonFor, controls, descendants, loadUi, node, renderer } from "./mount-ui.mjs"

const ui = realpathSync(fileURLToPath(new URL("../../client/ui/", import.meta.url)))
const presentation = join(ui, "modules/arcade/presentation")
const moduleExtensions = [".js", ".mjs", ".ts", ".vue"]

function sourceFiles(directory) {
  return readdirSync(directory, { withFileTypes: true }).flatMap(entry => {
    const path = join(directory, entry.name)
    if (entry.isDirectory()) return sourceFiles(path)
    return moduleExtensions.includes(extname(path)) ? [path] : []
  })
}

function imports(path) {
  const src = readFileSync(path, "utf8")
  let scripts = [{ content: src, lang: extname(path).slice(1) }]
  if (path.endsWith(".vue")) {
    const { descriptor, errors } = parse(src, { filename: path })
    assert.deepEqual(errors, [], path)
    scripts = [descriptor.script, descriptor.scriptSetup].filter(Boolean)
  }
  const dependencies = []
  function read(node) {
    if (!node || typeof node !== "object") return
    if (Array.isArray(node)) {
      for (const child of node) read(child)
      return
    }
    const source = node.source ?? (node.type === "CallExpression" && node.callee.type === "Import" ? node.arguments[0] : null)
    if (source?.type === "StringLiteral") dependencies.push(source.value)
    for (const child of Object.values(node)) read(child)
  }
  for (const { content, lang } of scripts) {
    read(babelParse(content, { sourceType: "module", plugins: lang === "ts" ? ["typescript"] : [] }))
  }
  return dependencies
}

function clientModule(path, specifier) {
  const base = specifier.startsWith(".") ? resolve(path, "..", specifier)
    : specifier.startsWith("@/") ? resolve(ui, specifier.slice(2)) : null
  if (!base) return
  const files = [base, ...moduleExtensions.map(ext => base + ext), ...moduleExtensions.map(ext => join(base, "index" + ext))]
  const found = files.find(file => statSync(file, { throwIfNoEntry: false })?.isFile())
  if (found) return realpathSync(found)
  assert.ok(specifier.startsWith("@/"), `unresolved import ${specifier} in ${relative(ui, path)}`)
}

test("all shared presentation dependencies stay outside Cops and Robbers", () => {
  const visited = new Set()
  function visit(path, chain = []) {
    const name = relative(ui, path)
    const trail = [...chain, name]
    assert.ok(!isAbsolute(name) && !name.startsWith(".." + sep), trail.join(" → "))
    const segments = name.split(sep)
    assert.ok(!segments.includes("copsAndRobbers") &&
      !segments.some((segment, i) => segment === "apps" && segments[i + 1]?.startsWith("CopsAndRobbers")),
    `game dependency in shared presentation: ${trail.join(" → ")}`)
    if (visited.has(path)) return
    visited.add(path)
    for (const specifier of imports(path)) {
      const dependency = clientModule(path, specifier)
      if (dependency) visit(dependency, trail)
    }
  }
  const sources = sourceFiles(presentation)
  assert.ok(sources.length)
  for (const source of sources) visit(source)
})

test("shared Leaderboard renders supplied race views and detail", async t => {
  const module = await loadUi(new URL("../arcade/presentation/board/Leaderboard.vue", apps), {
    "@/common/components/base": { ...controls, BngDropdown: "select" },
  })
  await module.evaluate()
  const view = {
    title: "Time trials", connected: true, filters: [],
    views: [{
      id: "laps", label: "Fast laps", empty: "Waiting for a lap",
      columns: [{ id: "driver", label: "Driver", width: "flex" }, { id: "time", label: "Lap", width: "auto" }],
      rows: [{ id: "lap1", selectable: true, cells: [{ spans: [{ text: "Ava" }] }, { spans: [{ text: "0:57" }] }] }],
      moreLabel: "More laps",
    }],
  }
  const detail = Vue.ref()
  const selections = []
  let pages = 0
  const root = node("root")
  const app = renderer.createApp({
    render: () => Vue.h(module.namespace.default, {
      view, detail: detail.value, onSelect: choice => selections.push(choice), onMore: () => pages++,
    }),
  })
  app.mount(root)
  t.after(() => app.unmount())
  await Vue.nextTick()
  const shows = value => descendants(root).some(el => el.text === value)
  for (const label of ["Time trials", "Fast laps", "Driver", "Ava", "0:57"]) assert.ok(shows(label), label)
  buttonFor(root, "More laps").props.onClick()
  assert.equal(pages, 1)
  descendants(root).find(el => el.props.class?.includes("b-click")).props.onClick()
  assert.deepEqual(selections, [{ tabId: "laps", rowId: "lap1" }])

  detail.value = {
    back: "All laps", heading: [{ text: "Ava’s fastest lap" }],
    sections: [{ type: "tiles", tiles: [{ label: "Top speed", value: "152 km/h" }] }],
  }
  await Vue.nextTick()
  assert.ok(shows("Ava’s fastest lap") && shows("152 km/h"))
  assert.ok(!shows("More laps"))
  buttonFor(root, "All laps").props.onClick()
  assert.equal(selections.at(-1), null)
})
