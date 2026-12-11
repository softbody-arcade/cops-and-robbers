<template>
  <div class="b-tab">
    <div v-if="!view.rows.length" class="b-empty">{{ view.empty }}</div>
    <template v-else>
      <div class="b-head" :style="grid">
        <span v-for="column in view.columns" :key="column.id" :class="{ 'b-right': column.align === 'right' }">{{ column.label }}</span>
      </div>
      <template v-for="row in view.rows" :key="row.id">
        <div v-if="row.separatorBefore" class="b-gap">{{ row.separatorBefore }}</div>
        <div class="b-row" :class="{ me: row.highlighted, 'b-click': row.selectable }" :style="grid" @click="select(row)">
          <span
            v-for="(cell, index) in row.cells"
            :key="view.columns[index].id"
            :class="[
              rankClasses[cell.emphasis],
              { 'b-right': view.columns[index].align === 'right', 'b-who': view.columns[index].width === 'flex' },
            ]"
          >
            <BngIcon v-if="cell.icon" class="b-end" :class="toneClasses[cell.tone]" :type="cell.icon" />
            <span v-if="view.columns[index].width === 'flex' && cell.spans?.length" class="b-name"><TextSpans :spans="cell.spans" /></span>
            <TextSpans v-else :spans="cell.spans" />
            <span v-if="cell.secondary" class="b-sub">{{ cell.secondary }}</span>
            <span v-if="cell.caution" class="b-flag"><BngIcon :type="icons.caution" />{{ cell.caution }}</span>
          </span>
        </div>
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
const rankClasses = {
  rank: "b-rank",
  gold: "b-rank gold",
  silver: "b-rank silver",
  bronze: "b-rank bronze",
}
const toneClasses = {
  neutral: "arcade-tone-neutral",
  primary: "arcade-tone-primary",
  secondary: "arcade-tone-secondary",
  success: "arcade-tone-success",
  warning: "arcade-tone-warning",
}
const grid = computed(() => ({
  gridTemplateColumns: props.view.columns.map(column => columnTracks.get(column.width) ?? "auto").join(" "),
}))

function select(row) {
  if (row.selectable) emit("select", row.id)
}
</script>

<style scoped>
.b-tab {
  box-sizing: border-box;
  padding: 0.5rem 0.25rem;
}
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
.b-name {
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
.arcade-tone-neutral {
  color: var(--cnr-muted);
}
</style>
