<template>
  <Leaderboard
    :view="view"
    :hidden="hidden"
    :detail="detail"
    @select="selection = $event"
    @filter="filter"
    @more="more"
    @close="close"
  />
</template>

<script setup>
import { ref, computed, onMounted, onUnmounted } from "vue"
import { useBridge } from "@/bridge"
import { useEvents } from "@/services/events"
import { $translate } from "@/services"
import Leaderboard from "../../arcade/presentation/board/Leaderboard.vue"
import { useCnrHud, viewScope } from "../../copsAndRobbers/hud.js"
import { mapName } from "../../copsAndRobbers/format.js"
import { projectBoard, projectBoardDetail } from "../../copsAndRobbers/presentation/board.js"

const OPEN_RETRY_MS = 2000

const { api } = useBridge()
const events = useEvents()
const { hud, ui } = useCnrHud("board")

const state = ref({})
const selection = ref(null)
let scope
let openTimer = null

const hidden = computed(() => hud.value.driving === true)
const view = computed(() => projectBoard(state.value, mapLabel))
const detail = computed(() => projectBoardDetail(state.value, selection.value, mapLabel))

function mapLabel(id) {
  const names = state.value.mapNames
  const info = names && typeof names === "object" && !Array.isArray(names) ? names[id] : null
  return mapName(info && typeof info === "object" ? { id, ...info } : { id, pretty: id }, t => $translate?.instant?.(t)) || String(id || "")
}

function send(msg) {
  if (scope && (msg.action === "filter" || msg.action === "more")) msg = { ...msg, _cnr: scope }
  api.engineLua(`if copsAndRobbers then copsAndRobbers.board(${api.serializeToLua(msg)}) end`)
}

function filter({ id, value }) {
  send({ action: "filter", map: state.value.filter, mode: state.value.mode, traffic: state.value.traffic, [id]: value })
}

function more() {
  send({ action: "more" })
}

function close() {
  ui({ action: "toggleApp", name: "board" })
}

events.on("CnRBoard", data => {
  if (data && typeof data === "object" && typeof data.filter === "string") {
    scope = viewScope(data)
    const { _cnr, ...view } = data
    state.value = view
  } else {
    scope = undefined
    state.value = {}
  }
  if (selection.value && !detail.value) selection.value = null
})

onMounted(() => {
  send({ action: "open" })
  openTimer = setInterval(() => {
    if (typeof state.value.filter !== "string") send({ action: "open" })
  }, OPEN_RETRY_MS)
})

onUnmounted(() => {
  send({ action: "close" })
  clearInterval(openTimer)
})
</script>
