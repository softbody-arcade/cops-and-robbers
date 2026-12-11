<template>
  <AppRoot ref="box" class="cnr-fit-box cnr-hud-text cnr-hud">
    <slot>
      <div v-if="view" ref="stack" class="cnr-fit-content hud-stack" :style="fit">
        <HudMessages :messages="view.notices" />
        <template v-for="card in view.cards" :key="card.id">
          <div v-if="card.layout === 'collapsed'" class="hud-tab">
            <HudMessages :messages="card.warnings" warnings />
            <HudActions :buttons="card.buttons" appearance="tab" @action="emit('action', $event)" />
          </div>
          <AppCard v-else-if="card.layout === 'status' && card.title" class="hud-lobby" :title="card.title" :sub="card.subtitle">
            <div v-for="line in card.lines" :key="line.id" class="status">
              <TextSpans :spans="line.spans" />
            </div>
            <HudMessages class="warnings" :messages="card.warnings" warnings />
            <template v-if="card.buttons?.length" #actions>
              <HudActions :buttons="card.buttons" @action="emit('action', $event)" />
            </template>
          </AppCard>
          <div v-else-if="card.layout === 'status' && card.readings" class="hud-prep">
            <span v-for="reading in card.readings" :key="reading.id" class="waiting" :class="reading.tone && 'arcade-tone-' + reading.tone">
              <BngIcon v-if="reading.icon" :type="reading.icon" />
              <span><TextSpans :spans="reading.spans" /></span>
              <span v-if="reading.trailing?.length"><TextSpans :spans="reading.trailing" /></span>
            </span>
            <span v-if="card.buttons?.length" class="buttons">
              <HudActions :buttons="card.buttons" @action="emit('action', $event)" />
            </span>
          </div>
          <HudActions
            v-else-if="card.layout === 'status'"
            :buttons="card.buttons"
            appearance="standalone"
            @action="emit('action', $event)"
          />
          <HudReadouts v-else-if="card.layout === 'readouts'" :card="card" @action="emit('action', $event)" />
          <HudDetail v-else-if="card.layout === 'detail'" :card="card" @action="emit('action', $event)" />
        </template>
      </div>
    </slot>
  </AppRoot>
</template>

<script setup>
import { ref } from "vue"
import { BngIcon } from "@/common/components/base"
import AppCard from "../AppCard.vue"
import AppRoot from "../AppRoot.vue"
import TextSpans from "../TextSpans.vue"
import { useFit } from "../fit.js"
import HudActions from "./HudActions.vue"
import HudDetail from "./HudDetail.vue"
import HudMessages from "./HudMessages.vue"
import HudReadouts from "./HudReadouts.vue"

defineProps({ view: Object })
const emit = defineEmits(["action"])
const box = ref(null)
const stack = ref(null)
const fit = useFit(box, stack)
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
.hud-tab {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 0.5rem;
  max-width: 100%;
}
.hud-lobby {
  width: 100%;
  text-shadow: none;
  pointer-events: auto;
}
.hud-lobby :deep(.cnr-card-title) {
  font-size: 1.125rem;
}
.hud-lobby :deep(.cnr-card-actions) {
  flex-wrap: wrap;
}
.status {
  font-size: 1rem;
}
.warnings {
  margin-top: 0.25rem;
}
.hud-prep {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: center;
  gap: 0.5rem 1rem;
  max-width: 100%;
}
.waiting {
  display: inline-flex;
  align-items: center;
  gap: 0.5rem;
  min-width: 0;
  font-size: 1rem;
  font-weight: 700;
  --bng-icon-size: 1.25rem;
}
.buttons {
  display: inline-flex;
  gap: 0.5rem;
  text-shadow: none;
}
</style>
