<template>
  <div>
    <BngButton class="b-back" :accent="ACCENTS.ghost" :icon="icons.arrowSmallLeft" @click="emit('back')">{{ detail.back }}</BngButton>
    <div class="b-title"><TextSpans :spans="detail.heading" /></div>
    <div v-if="detail.subtitle" class="b-sub">{{ detail.subtitle }}</div>
    <template v-for="(section, index) in detail.sections" :key="index">
      <div v-if="section.label" class="b-sec">{{ section.label }}</div>
      <div v-if="section.type === 'tiles'" class="b-tiles">
        <div v-for="tile in section.tiles" :key="tile.label" class="b-tile">
          <div class="b-tile-key">{{ tile.label }}</div>
          <div class="b-tile-value b-mono">{{ tile.value }}</div>
        </div>
      </div>
      <BoardTable v-else-if="section.type === 'table'" :view="section.view" />
      <div v-else-if="section.type === 'timeline'" class="b-timeline">
        <div v-for="(entry, entryIndex) in section.entries" :key="entryIndex" class="b-event" :class="entry.tone">
          <span class="b-mono b-muted">{{ entry.time }}</span>
          <span>{{ entry.text }}</span>
        </div>
      </div>
      <div v-else-if="section.type === 'text'" class="b-result">{{ section.text }}</div>
    </template>
  </div>
</template>

<script setup>
import { BngButton, ACCENTS, icons } from "@/common/components/base"
import TextSpans from "../TextSpans.vue"
import BoardTable from "./BoardTable.vue"

defineProps({ detail: { type: Object, required: true } })
const emit = defineEmits(["back"])
</script>

<style scoped>
.b-sub {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: 0.75rem;
  font-weight: 400;
  color: var(--cnr-muted);
}
.b-mono {
  font-family: var(--fnt-mono);
  font-variant-numeric: tabular-nums;
}
.b-muted {
  color: var(--cnr-muted);
}
.b-sec {
  margin: 0.75rem 0 0.25rem;
  font-family: var(--cnr-display);
  font-size: 0.75rem;
  font-weight: 700;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--cnr-muted);
}
.bng-button.b-back {
  font-family: var(--cnr-display);
  font-weight: 700;
  --bng-button-margin: 0;
  --bng-button-min-width: 0;
  --bng-button-padding: 0.25rem;
  --bng-button-text-enabled-color: var(--cnr-accent);
  --bng-icon-size: 1rem;
}
.b-title {
  margin-top: 0.25rem;
  font-family: var(--cnr-display);
  font-size: 1rem;
  font-weight: 800;
}
.b-tiles {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 0.25rem;
  margin-top: 0.5rem;
}
.b-tile {
  min-width: 0;
  padding: 0.25rem 0.5rem;
  background: var(--cnr-row);
  border-radius: var(--bng-corners-1);
}
.b-tile-key {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-family: var(--cnr-display);
  font-size: 0.75rem;
  font-weight: 700;
  letter-spacing: 0.06em;
  text-transform: uppercase;
  color: var(--cnr-muted);
}
.b-tile-value {
  font-size: 1rem;
  font-weight: 800;
}
.b-result {
  margin-top: 0.5rem;
}
.b-timeline {
  position: relative;
  margin-top: 0.5rem;
  padding-left: 1rem;
}
.b-timeline::before {
  content: "";
  position: absolute;
  left: 0.25rem;
  top: 0.75rem;
  bottom: 0.75rem;
  width: 0.125rem;
  transform: translateX(-50%);
  background: rgba(var(--bng-off-white-rgb), 0.14);
}
.b-event {
  position: relative;
  display: grid;
  grid-template-columns: 3rem minmax(0, 1fr);
  gap: 0.5rem;
  padding: 0.25rem 0;
}
.b-event::before {
  content: "";
  position: absolute;
  left: -0.75rem;
  top: 50%;
  width: 0.5rem;
  height: 0.5rem;
  border-radius: 50%;
  transform: translate(-50%, -50%);
  background: var(--cnr-muted);
}
.b-event.warn::before {
  background: var(--cnr-warn);
}
.b-event.good::before {
  background: var(--cnr-good);
}
.b-event.end::before {
  background: var(--cnr-runner);
}
</style>
