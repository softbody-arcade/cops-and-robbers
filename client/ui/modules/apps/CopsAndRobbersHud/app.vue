<template>
  <Hud :view="view" @action="dispatchHudAction">
    <template v-if="settingsShown" #default>
      <HudSettings
        v-model:draft="colorDraft"
        :settings="settings"
        :rows="prefsRows"
        @pick="hex => ui({ action: 'color', hex })"
        @clear="clearColor"
        @setting="(key, value) => ui({ action: 'setting', key, value })"
        @close="closeSettings"
      />
    </template>
  </Hud>
</template>

<script setup>
import { ref, computed, watch, onBeforeUnmount } from "vue"
import Hud from "../../arcade/presentation/hud/Hud.vue"
import { useCnrHud } from "../../copsAndRobbers/hud.js"
import { projectHud } from "../../copsAndRobbers/presentation/hud.js"
import HudSettings from "./HudSettings.vue"

const { hud, ui, prefsRows, requestPrefs } = useCnrHud("hud")
const view = computed(() => projectHud(hud.value))

const GAP_MS = 1500

const settingsOpen = ref(false)
const colorDraft = ref("")
const settingsAllowed = computed(() => view.value?.settingsAllowed === true)
const settingsShown = computed(() => settingsOpen.value && settingsAllowed.value)

const settings = computed(() => hud.value.settings || { headlights: false, siren: false, sirensAllowed: false })

let gapTimer = null

function stopGapTimer() {
  if (gapTimer !== null) clearTimeout(gapTimer)
  gapTimer = null
}

watch(settingsAllowed, allowed => {
  stopGapTimer()
  if (!allowed && settingsOpen.value) gapTimer = setTimeout(closeSettings, GAP_MS)
})

watch(settingsShown, shown => {
  if (shown) requestPrefs()
}, { flush: "sync" })

onBeforeUnmount(stopGapTimer)

function dispatchHudAction(id) {
  if (settingsShown.value || !view.value?.cards.some(card => card.buttons?.some(button => button.id === id && !button.disabled))) return

  switch (id) {
    case "settings":
      openSettings()
      break
    case "help":
      ui({ action: "help", open: true })
      break
    case "board":
    case "panel":
      ui({ action: "toggleApp", name: id })
      break
    case "hide":
    case "show":
      ui({ action: "setting", key: "hudHidden", value: id === "hide" })
      break
    case "sitOut":
    case "play":
      ui({ action: "sitOut", on: id === "sitOut" })
      break
    case "apply":
      ui({ action: "apply" })
      break
  }
}

function openSettings() {
  const color = settings.value.color
  colorDraft.value = color ? color.toUpperCase() : ""
  settingsOpen.value = true
}

function closeSettings() {
  stopGapTimer()
  settingsOpen.value = false
  colorDraft.value = ""
}

function clearColor() {
  colorDraft.value = ""
  ui({ action: "color" })
}
</script>
