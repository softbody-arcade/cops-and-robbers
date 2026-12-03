import { ref, onMounted, onErrorCaptured } from "vue"
import { useEvents } from "@/services/events"
import { useBridge } from "@/bridge"

export function useCnrHud(app) {
  const { api } = useBridge()
  const events = useEvents()
  const hud = ref({ visible: false })
  const prefsRows = ref([])
  let lastReport = ""
  let lastReportAt = 0

  function ui(msg) {
    api.engineLua(`if arcade then arcade.ui(${api.serializeToLua(msg)}) end`)
  }

  function requestPrefs() {
    ui({ action: "prefsList" })
  }

  function report(where, err) {
    try {
      const message = err && err.message ? err.message : String(err)
      const lines = err && typeof err.stack === "string" ? err.stack.split("\n").map(l => l.trim()) : []
      const at = lines.find(l => l.startsWith("at ")) || lines[0] || ""
      const text = `[cnr_ui] ${app} ${where}: ${message} | ${at}`
      if (text === lastReport && Date.now() - lastReportAt < 10000) return
      lastReport = text
      lastReportAt = Date.now()
      api.engineLua(`log("E","cnr_ui",${api.serializeToLua(text)})`)
    } catch (e) {}
  }

  onErrorCaptured((err, instance, info) => {
    const options = (instance && instance.$options) || {}
    report(`${options.name || options.__name || "?"} ${info}`, err)
    return false
  })

  events.on("CnRHud", data => {
    const state = data && typeof data === "object" ? data : { visible: false }
    if (!state.visible) prefsRows.value = []
    hud.value = state
  })

  events.on("ArcadePrefsList", data => {
    if (hud.value.visible) prefsRows.value = Array.isArray(data?.rows) ? data.rows : []
  })

  onMounted(() => ui({ action: "hello" }))

  return { hud, ui, prefsRows, requestPrefs }
}
