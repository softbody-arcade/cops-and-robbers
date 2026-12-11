<template>
  <div :class="centered ? 'hud-spectate' : 'hud-chase'">
    <div v-if="card.readings?.length" :class="centered ? 'spectate-top' : 'chase-top'">
      <template v-for="reading in card.readings" :key="reading.id">
        <span v-if="reading.variant === 'chip'" class="cnr-chip chase-chip" :class="toneClass(reading.tone)">
          <TextSpans :spans="reading.spans" />
        </span>
        <span v-else class="item" :class="[toneClass(reading.tone), { info: reading.variant === 'ellipsis' }]">
          <BngIcon v-if="reading.icon" :type="reading.icon" />
          <span :class="{ 'info-text': reading.variant === 'ellipsis' }">
            <TextSpans
              :spans="reading.spans"
              :wrap-plain="reading.variant === 'ellipsis'"
              strong-class="watched"
            />
          </span>
          <span v-if="reading.trailing?.length" :class="{ limit: reading.variant === 'timer', 'info-age': reading.variant === 'ellipsis' }">
            <TextSpans :spans="reading.trailing" />
          </span>
        </span>
      </template>
    </div>
    <div v-if="card.forecast" :class="centered ? 'spectate-forecast' : 'chase-forecast'">
      <span class="item" :class="toneClass(card.forecast.tone)">
        <BngIcon v-if="card.forecast.icon" :type="card.forecast.icon" />
        <span><TextSpans :spans="card.forecast.spans" /></span>
      </span>
      <span v-if="card.forecast.trailing?.length" class="forecast-heli"><TextSpans :spans="card.forecast.trailing" /></span>
    </div>
    <div v-if="card.bar" class="chase-catch" :class="toneClass(card.bar.tone)">
      <div class="catch-label">
        <span>{{ card.bar.label }}</span>
        <span class="cnr-mono">{{ card.bar.percent }}%</span>
      </div>
      <div class="catch-track"><div class="catch-fill" :style="{ width: card.bar.percent + '%' }"></div></div>
    </div>
    <div
      v-if="card.reset"
      class="chase-reset"
      :class="[toneClass(card.reset.tone), { ready: card.reset.emphasized, flash: card.reset.tone === 'warning' }]"
    >
      <BngIcon v-if="card.reset.icon" :type="card.reset.icon" />
      <span><TextSpans :spans="card.reset.spans" /></span>
    </div>
    <span v-if="card.buttons?.length" class="buttons">
      <HudActions :buttons="card.buttons" @action="emit('action', $event)" />
    </span>
  </div>
</template>

<script setup>
import { computed } from "vue"
import { BngIcon } from "@/common/components/base"
import TextSpans from "../TextSpans.vue"
import HudActions from "./HudActions.vue"

const props = defineProps({ card: { type: Object, required: true } })
const emit = defineEmits(["action"])
const centered = computed(() => props.card.alignment === "center")
const toneClass = tone => tone && "arcade-tone-" + tone
</script>

<style scoped>
.hud-chase,
.hud-spectate {
  display: flex;
  flex-direction: column;
}
.hud-chase {
  align-items: stretch;
  width: 100%;
}
.hud-spectate {
  align-items: center;
  gap: 0.5rem;
  max-width: 100%;
}
.chase-top,
.spectate-top {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: center;
  gap: 0.25rem 1.25rem;
  max-width: 100%;
  font-size: 1.25rem;
  font-weight: 700;
  white-space: nowrap;
  --bng-icon-size: 1.5rem;
}
.cnr-root .cnr-chip {
  display: inline-block;
  padding: 0 0.5rem;
  border-radius: var(--bng-corners-1);
  font-size: 0.875rem;
  font-weight: 800;
  line-height: 1.5rem;
  letter-spacing: 0.08em;
  text-shadow: none;
  text-transform: uppercase;
  color: var(--bng-off-white);
}
.cnr-chip.arcade-tone-primary {
  background: var(--cnr-runner, var(--bng-add-red-500));
}
.cnr-chip.arcade-tone-secondary {
  background: var(--cnr-cop, var(--bng-add-blue-500));
}
.chase-forecast,
.spectate-forecast {
  display: flex;
  flex-direction: column;
  align-items: center;
  font-size: 1.25rem;
  font-weight: 700;
  white-space: nowrap;
  --bng-icon-size: 1.5rem;
}
.chase-forecast {
  margin-top: 0.25rem;
}
.forecast-heli {
  font-size: 1rem;
  font-weight: 600;
}
.item {
  display: inline-flex;
  flex: 0 0 auto;
  align-items: center;
  gap: 0.25rem;
}
.info {
  flex: 0 1 auto;
  min-width: 0;
}
.info-text {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.info-age {
  flex: 0 0 auto;
  white-space: nowrap;
}
.limit {
  font-weight: 600;
}
:deep(.watched) {
  font-weight: 900;
}
.chase-catch {
  margin-top: 0.5rem;
}
.catch-label {
  display: flex;
  justify-content: space-between;
  font-size: 0.875rem;
  font-weight: 800;
  letter-spacing: 0.06em;
}
.catch-track {
  height: 0.5rem;
  margin-top: 0.25rem;
  background: var(--bng-black-o2);
}
.catch-fill {
  height: 100%;
  background: currentColor;
  transition: width 0.1s linear;
}
.chase-catch.arcade-tone-primary .catch-fill {
  background: var(--cnr-runner);
}
.chase-catch.arcade-tone-secondary .catch-fill {
  background: var(--cnr-cop);
}
.chase-reset {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 0.25rem;
  margin-top: 0.5rem;
  font-size: 0.875rem;
  font-weight: 600;
  --bng-icon-size: 1rem;
}
.chase-reset.ready {
  font-weight: 800;
}
.chase-reset.flash {
  font-weight: 700;
}
.buttons {
  display: inline-flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: 0.5rem;
  text-shadow: none;
}
</style>
