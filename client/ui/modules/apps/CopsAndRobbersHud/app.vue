<template>
  <AppRoot ref="box" class="cnr-fit-box cnr-hud-text cnr-hud">
    <HudSettings
      v-if="settingsShown"
      v-model:draft="colorDraft"
      :settings="settings"
      :rows="prefsRows"
      @pick="hex => ui({ action: 'color', hex })"
      @clear="clearColor"
      @setting="(key, value) => ui({ action: 'setting', key, value })"
      @close="closeSettings"
    />
    <div v-else-if="hud.visible" ref="stack" class="cnr-fit-content hud-stack" :style="fit">
      <HudNotices :notices="hud.notices" />
      <template v-if="mode === 'lobby' && hud.lobby">
        <HudTab v-if="hud.lobby.hudHidden" :warnings="hud.lobby.warnings" @show="setHidden(false)" />
        <HudLobby v-else :lobby="hud.lobby" @settings="openSettings" @help="openHelp" @toggle="toggleApp" @hide="setHidden(true)" @sit-out="setSitOut" />
      </template>
      <template v-if="mode === 'round'">
        <HudChange v-if="hud.change" :change="hud.change" @apply="ui({ action: 'apply' })" />
        <HudPrep v-if="hud.prep" :prep="hud.prep" @settings="openSettings" @help="openHelp" @toggle="toggleApp" />
        <HudChase v-if="chaseShown" :status="hud.status" :bar="hud.catch" />
        <HudSpectate v-if="hud.spectate" :spectate="hud.spectate" @help="openHelp" @toggle="toggleApp" @sit-out="setSitOut" />
        <BngButton v-if="!hud.prep" class="cnr-btn round-settings" :accent="ACCENTS.secondary" @click="openSettings">
          <span class="cnr-swatch" :class="{ empty: !settings.color }" :style="settings.color ? { background: settings.color } : null"></span>
          <span>Settings</span>
        </BngButton>
      </template>
    </div>
  </AppRoot>
</template>

<script setup>
import { ref, computed, watch, onBeforeUnmount } from "vue"
import { BngButton, ACCENTS } from "@/common/components/base"
import AppRoot from "../../arcade/presentation/AppRoot.vue"
import { useCnrHud } from "../../copsAndRobbers/hud.js"
import { useFit } from "../../arcade/presentation/fit.js"
import HudChase from "./HudChase.vue"
import HudNotices from "./HudNotices.vue"
import HudChange from "./HudChange.vue"
import HudLobby from "./HudLobby.vue"
import HudPrep from "./HudPrep.vue"
import HudSettings from "./HudSettings.vue"
import HudSpectate from "./HudSpectate.vue"
import HudTab from "./HudTab.vue"

const { hud, ui, prefsRows, requestPrefs } = useCnrHud("hud")
const box = ref(null)
const stack = ref(null)
const fit = useFit(box, stack)

const GAP_MS = 1500

const settingsOpen = ref(false)
const colorDraft = ref("")
const mode = computed(() => hud.value.mode)
const chaseShown = computed(() => !!(hud.value.status || (hud.value.catch && hud.value.catch.visible)))
const settingsAllowed = computed(() => !!(hud.value.visible && (mode.value === "round" || (mode.value === "lobby" && hud.value.lobby && !hud.value.lobby.hudHidden))))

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

function openHelp() {
  ui({ action: "help", open: true })
}

function toggleApp(name) {
  ui({ action: "toggleApp", name })
}

function setHidden(value) {
  ui({ action: "setting", key: "hudHidden", value })
}

function setSitOut(on) {
  ui({ action: "sitOut", on })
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

<style scoped>
.cnr-hud {
  flex-direction: column;
  justify-content: flex-end;
}
.hud-stack {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 0.5rem;
  width: 40rem;
  transform-origin: bottom center;
}
.round-settings {
  pointer-events: auto;
  font-size: 0.875rem;
  line-height: 1.25rem;
  text-shadow: none;
}
</style>
