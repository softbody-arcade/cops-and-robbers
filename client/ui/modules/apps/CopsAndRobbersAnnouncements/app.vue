<template>
  <AppRoot ref="box" class="cnr-fit-box cnr-hud-text">
    <div ref="content" class="cnr-fit-content announce" :style="fit">
      <Announcements v-if="view" :view="view" />
    </div>
  </AppRoot>
</template>

<script setup>
import { ref, computed } from "vue"
import AppRoot from "../../arcade/presentation/AppRoot.vue"
import { useCnrHud } from "../../copsAndRobbers/hud.js"
import { useFit } from "../../arcade/presentation/fit.js"
import Announcements from "../../arcade/presentation/announcements/Announcements.vue"
import { projectAnnouncements } from "../../copsAndRobbers/presentation/announcements.js"

const { hud } = useCnrHud("announcements")
const box = ref(null)
const content = ref(null)
const fit = useFit(box, content)

const view = computed(() => projectAnnouncements(hud.value))
</script>

<style scoped>
.announce {
  padding: 0 0.5rem;
  overflow-wrap: anywhere;
}
</style>
