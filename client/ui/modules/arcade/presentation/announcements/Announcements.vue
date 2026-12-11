<template>
  <div v-if="view?.kind === 'center'" class="hud-center-block">
    <template v-if="view.variant === 'countdown'">
      <div v-if="view.label?.length" class="kick"><TextSpans :spans="view.label" /></div>
      <div v-if="view.value?.length" class="number cnr-mono" :class="toneClass"><TextSpans :spans="view.value" /></div>
    </template>
    <template v-else>
      <div v-if="view.label?.length" class="kick"><TextSpans :spans="view.label" /></div>
      <div v-if="view.title?.length" class="cnr-hud-title" :class="[toneClass, { applying: view.variant === 'working' }]">
        <TextSpans :spans="view.title" />
      </div>
      <div v-if="view.subtitle?.length" class="runner-line"><TextSpans :spans="view.subtitle" strong-class="runner-name" /></div>
    </template>
  </div>
  <div v-else-if="view?.kind === 'result'" class="hud-result">
    <div class="cnr-hud-title" :class="toneClass">{{ view.title }}</div>
    <div v-if="view.summary?.length" class="summary"><TextSpans :spans="view.summary" /></div>
    <div v-if="view.rows?.length" class="rows">
      <div v-for="row in view.rows" :key="row.id" class="row" :class="{ me: row.highlighted }">
        <span class="player">{{ row.label }}</span>
        <span class="cnr-mono">{{ row.value }}</span>
      </div>
    </div>
    <div v-if="view.next" class="next">{{ view.next.label }} <span class="cnr-mono">{{ view.next.value }}</span></div>
  </div>
</template>

<script setup>
import { computed } from "vue"
import TextSpans from "../TextSpans.vue"

const props = defineProps({
  view: Object,
})

const toneClass = computed(() => props.view?.tone && "arcade-tone-" + props.view.tone)
</script>

<style scoped>
.hud-center-block {
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
}
.kick {
  font-size: 1rem;
  font-weight: 800;
  letter-spacing: 0.1em;
  text-transform: uppercase;
}
.number {
  font-size: 5rem;
  font-weight: 700;
  line-height: 1;
}
.runner-line {
  max-width: 36rem;
  margin-top: 0.5rem;
  font-size: 1.125rem;
  font-weight: 600;
  line-height: 1.4;
}
.runner-line :deep(.runner-name) {
  font-weight: 900;
}
.applying {
  animation: cnr-pulse 1.2s ease-in-out infinite alternate;
}
@keyframes cnr-pulse {
  from {
    opacity: 1;
  }
  to {
    opacity: 0.85;
  }
}
.hud-result {
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
}
.summary {
  margin-top: 0.25rem;
  font-size: 1.25rem;
  font-weight: 700;
}
.rows {
  display: flex;
  flex-direction: column;
  gap: 0.25rem;
  width: 20rem;
  max-width: 100%;
  margin-top: 0.75rem;
  font-size: 1rem;
  font-weight: 600;
  text-shadow: none;
}
.row {
  display: flex;
  justify-content: space-between;
  gap: 0.5rem;
  padding: 0.25rem 0.5rem;
  background: var(--cnr-row);
  border-radius: var(--bng-corners-1);
}
.row.me {
  box-shadow: inset 0 0 0 0.125rem var(--cnr-me);
}
.player {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.next {
  margin-top: 0.75rem;
  font-size: 1rem;
  font-weight: 800;
  letter-spacing: 0.1em;
}
</style>
