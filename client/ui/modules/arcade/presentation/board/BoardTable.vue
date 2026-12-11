<template>
  <div>
    <div v-if="!groups.length" class="b-empty">{{ view.empty }}</div>
    <template v-else>
      <div v-if="!view.headerless" class="b-head" :class="layoutClass" :style="grid">
        <span v-for="column in view.columns" :key="column.id" :class="{ 'b-right': column.align === 'right' }">{{ column.label }}</span>
      </div>
      <template v-for="group in groups" :key="group.id">
        <div v-if="group.label" class="b-day">{{ group.label }}</div>
        <template v-for="row in group.rows" :key="row.id">
          <div v-if="row.separatorBefore" class="b-gap">{{ row.separatorBefore }}</div>
          <div class="b-row" :class="[layoutClass, { me: row.highlighted, 'b-click': row.selectable }]" :style="grid" @click="select(row)">
            <template v-for="(cell, index) in row.cells" :key="view.columns[index].id">
              <BngIcon v-if="cell.icon && !cell.spans?.length" class="b-end" :class="toneClasses[cell.tone]" :type="cell.icon" />
              <span
                v-else
                :class="[
                  emphasisClasses[cell.emphasis],
                  { 'b-right': view.columns[index].align === 'right', 'b-who': view.columns[index].width === 'flex' },
                ]"
              >
                <BngIcon v-if="cell.icon" class="b-end" :class="toneClasses[cell.tone]" :type="cell.icon" />
                <span
                  v-if="view.columns[index].width === 'flex' && cell.spans?.length"
                  :class="['b-name', { 'b-player': view.layout === 'players', 'b-text': view.layout === 'round' }]"
                ><TextSpans :spans="cell.spans" :strong-class="view.layout === 'round' ? 'b-player' : undefined" /></span>
                <TextSpans v-else :spans="cell.spans" />
                <span v-if="cell.secondary" class="b-sub">{{ cell.secondary }}</span>
                <span v-if="cell.caution" class="b-flag"><BngIcon :type="icons.caution" />{{ cell.caution }}</span>
              </span>
            </template>
          </div>
        </template>
      </template>
    </template>
  </div>
</template>

<script setup>
import { computed } from "vue"
import { BngIcon, icons } from "@/common/components/base"
import TextSpans from "../TextSpans.vue"

const props = defineProps({ view: { type: Object, required: true } })
const emit = defineEmits(["select"])

const columnTracks = new Map([
  ["flex", "minmax(0, 1fr)"],
  ["auto", "auto"],
  ...["1rem", "1.5rem", "2.5rem", "3rem", "3.25rem", "3.75rem"].map(width => [width, width]),
])
const emphasisClasses = {
  rank: "b-rank",
  gold: "b-rank gold",
  silver: "b-rank silver",
  bronze: "b-rank bronze",
  catch: "b-catch",
}
const toneClasses = {
  neutral: "arcade-tone-neutral b-tone-muted",
  primary: "arcade-tone-primary b-tone-runner",
  secondary: "arcade-tone-secondary",
  success: "arcade-tone-success b-tone-good",
  warning: "arcade-tone-warning",
}
const layouts = { players: "b-cols-players", round: "b-cols-round", sight: "b-cols-sight" }
const groups = computed(() => props.view.groups ?? (props.view.rows.length ? [{ rows: props.view.rows }] : []))
const layoutClass = computed(() => layouts[props.view.layout])
const grid = computed(() => ({
  gridTemplateColumns: props.view.columns.map(column => columnTracks.get(column.width) ?? "auto").join(" "),
}))

function select(row) {
  if (row.selectable) emit("select", row.id)
}
</script>

<style scoped>
.b-empty {
  padding: 2rem 0;
  text-align: center;
  color: var(--cnr-muted);
}
.b-head,
.b-row {
  display: grid;
  gap: 0.5rem;
  align-items: center;
}
.b-head {
  padding: 0 0.5rem 0.25rem;
  font-family: var(--cnr-display);
  font-size: 0.75rem;
  font-weight: 700;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--cnr-muted);
}
.b-row {
  min-height: 1.5rem;
  margin-top: 0.25rem;
  padding: 0.25rem 0.5rem;
  background: var(--cnr-row);
  border-radius: var(--bng-corners-1);
  font-weight: 600;
  --bng-icon-size: 1rem;
}
.b-row.me {
  box-shadow: inset 0 0 0 0.125rem var(--cnr-me);
}
.b-click {
  cursor: pointer;
}
.b-click:hover {
  box-shadow: inset 0 0 0 0.125rem var(--cnr-accent);
}
.b-rank {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1.5rem;
  height: 1.25rem;
  border-radius: var(--bng-corners-1);
  background: rgba(var(--bng-off-white-rgb), 0.12);
  color: var(--cnr-muted);
  font-family: var(--fnt-mono);
  font-size: 0.75rem;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}
.b-rank.gold {
  background: linear-gradient(135deg, var(--bng-ter-peach-100), var(--bng-ter-peach-500));
  color: var(--bng-off-black);
}
.b-rank.silver {
  background: linear-gradient(135deg, var(--bng-cool-gray-50), var(--bng-cool-gray-400));
  color: var(--bng-off-black);
}
.b-rank.bronze {
  background: linear-gradient(135deg, var(--bng-orange-200), var(--bng-orange-600));
  color: var(--bng-off-black);
}
.b-who {
  display: flex;
  flex-direction: column;
  min-width: 0;
}
.b-name,
.b-text {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.b-sub {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: 0.75rem;
  font-weight: 400;
  color: var(--cnr-muted);
}
.b-flag {
  display: flex;
  align-items: center;
  gap: 0.25rem;
  font-size: 0.75rem;
  color: var(--cnr-warn);
  --bng-icon-size: 0.75rem;
}
.b-right {
  text-align: right;
}
:deep(.cnr-mono) {
  font-family: var(--fnt-mono);
  font-variant-numeric: tabular-nums;
}
.b-gap {
  margin-top: 0.25rem;
  text-align: center;
  letter-spacing: 0.25em;
  color: var(--cnr-muted);
}
.b-day {
  margin: 0.75rem 0 0.25rem;
  font-family: var(--cnr-display);
  font-size: 0.75rem;
  font-weight: 700;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--cnr-muted);
}
.b-day:first-child {
  margin-top: 0;
}
.b-catch {
  font-family: var(--cnr-display);
  font-weight: 700;
}
.arcade-tone-neutral {
  color: var(--cnr-muted);
}
</style>
