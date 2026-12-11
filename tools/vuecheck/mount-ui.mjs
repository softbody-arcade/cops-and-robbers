import { readFileSync } from "node:fs"
import { basename } from "node:path"
import { SourceTextModule, SyntheticModule } from "node:vm"
import { compileScript, compileTemplate, parse } from "@vue/compiler-sfc"
import * as Vue from "vue"

function flattenTabs(vnodes) {
  return vnodes.flatMap(vnode => {
    if (vnode.type === Vue.Fragment) return flattenTabs(vnode.children)
    if (vnode.type === Vue.Comment || (vnode.type === Vue.Text && !vnode.children.trim())) return []
    return [vnode]
  })
}

const BngTabs = {
  props: { modelValue: { type: Number, default: 0 }, disabled: Boolean },
  emits: ["update:modelValue", "change"],
  setup(props, { slots, emit }) {
    return () => {
      const tabs = flattenTabs(slots.default?.() || [])
      const entries = tabs.map((tab, index) => ({
        index,
        heading: tab.props?.["tab-heading"] || tab.props?.tabHeading || `Tab ${index + 1}`,
        icon: tab.props?.["tab-icon"] || tab.props?.tabIcon || null,
        tooltip: tab.props?.["tab-tooltip"] || tab.props?.tabTooltip || null,
        active: index === props.modelValue,
      }))
      function select(entry) {
        if (entry.active || props.disabled) return
        const previous = entries[props.modelValue]
        if (previous) previous.active = false
        entry.active = true
        emit("update:modelValue", entry.index)
        emit("change", entry, previous)
      }
      return Vue.h("tabs", [
        ...entries.map(entry => Vue.h("button", {
          onClick: () => select(entry), disabled: props.disabled,
        }, entry.heading)),
        slots["after-tab-list"]?.(),
        tabs[props.modelValue],
      ])
    }
  },
}

const controls = {
  BngButton: "button", BngSwitch: "switch", BngColorPicker: "picker",
  BngCardHeading: "h2", BngIcon: "icon", BngTabs, icons: {}, ACCENTS: {},
}
const defaults = {
  vue: Vue,
  "@/common/components/base": controls,
  "@/common/directives": { vBngTextInput: {}, vBngTooltip: {} },
}

async function loadUi(url, mocks = {}) {
  let content = readFileSync(url, "utf8")
  if (url.pathname.endsWith(".vue")) {
    const name = basename(url.pathname)
    const { descriptor } = parse(content, { filename: name })
    if (descriptor.script || descriptor.scriptSetup) {
      content = compileScript(descriptor, { id: name, inlineTemplate: true }).content
    } else {
      const { code, errors } = compileTemplate({ source: descriptor.template.content, filename: name, id: name })
      if (errors.length) throw new Error(errors.join("\n"))
      content = code + "\nexport default { render }"
    }
  }
  const module = new SourceTextModule(content)
  await module.link(async path => {
    const bindings = mocks[path] || defaults[path]
    if (!bindings && path.startsWith(".")) {
      return loadUi(new URL(path, url), mocks)
    }
    if (!bindings) throw new Error(`Missing test binding for ${path}`)
    return new SyntheticModule(Object.keys(bindings), function () {
      for (const [key, value] of Object.entries(bindings)) this.setExport(key, value)
    })
  })
  return module
}

const node = (type, text = "") => ({ type, text, props: {}, style: {}, children: [] })
function remove(el) {
  const parent = el.parent
  if (!parent) return
  const index = parent.children.indexOf(el)
  if (index >= 0) parent.children.splice(index, 1)
  el.parent = null
}

const renderer = Vue.createRenderer({
  createElement: type => node(type), createText: text => node("text", text), createComment: () => node("comment"),
  setElementText(el, text) {
    for (const child of el.children) child.parent = null
    el.children.length = 0
    el.text = text
  },
  setText: (el, text) => { el.text = text },
  patchProp: (el, prop, prev, value) => { el.props[prop] = value },
  insert(el, parent, anchor) {
    remove(el)
    el.parent = parent
    const at = parent.children.indexOf(anchor)
    parent.children.splice(at < 0 ? parent.children.length : at, 0, el)
  },
  remove,
  parentNode: el => el.parent,
  nextSibling: el => el.parent.children[el.parent.children.indexOf(el) + 1],
})

function descendants(el) {
  if (el.style.display === "none") return []
  return [el, ...el.children.flatMap(descendants)]
}

function buttonFor(root, label) {
  return descendants(root).find(el => el.type === "button" && descendants(el).some(n => n.text === label))
}

const apps = new URL("../../client/ui/modules/apps/", import.meta.url)

export { apps, buttonFor, controls, descendants, loadUi, node, renderer }
