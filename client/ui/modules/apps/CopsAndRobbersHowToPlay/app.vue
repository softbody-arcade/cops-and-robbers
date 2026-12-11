<template>
  <AppRoot ref="box" class="cnr-fit-box">
    <div v-if="view" ref="card" class="cnr-fit-content howto-card" :style="fit">
      <Help :view="view" @close="ui({ action: 'help', open: false })" />
    </div>
  </AppRoot>
</template>

<script setup>
import { ref, computed } from "vue"
import AppRoot from "../../arcade/presentation/AppRoot.vue"
import { useCnrHud } from "../../copsAndRobbers/hud.js"
import { useFit } from "../../arcade/presentation/fit.js"
import Help from "../../arcade/presentation/help/Help.vue"
import { projectHelp } from "../../copsAndRobbers/presentation/help.js"

const { hud, ui } = useCnrHud("howtoplay")
const box = ref(null)
const card = ref(null)
const fit = useFit(box, card)

const view = computed(() => projectHelp(hud.value))
</script>

<style scoped>
.howto-card {
  display: flex;
  flex-direction: column;
  width: 100%;
  min-height: calc(100% / var(--cnr-fit-growth, 1));
}
</style>
