<template>
  <AppCard v-if="view" class="how-to-play" :title="view.title" closable @close="emit('close')">
    <BngTabs v-model="tab" :show-arrows="false">
      <div v-for="page in view.tabs" :key="page.id" :tab-heading="page.label" class="htp-tab">
        <template v-for="(block, index) in page.blocks" :key="index">
          <p v-if="block.kind === 'paragraph'" :class="{ muted: block.style === 'muted' }">
            <TextSpans :spans="formatSpans(block.spans)" />
          </p>
          <div v-else-if="block.kind === 'flow'" class="flow">
            <div v-for="(step, stepIndex) in block.steps" :key="stepIndex" class="step">
              <div class="step-name"><BngIcon :type="icons[step.icon]" />{{ step.label }}</div>
              <div class="step-text"><TextSpans :spans="formatSpans(step.spans)" /></div>
            </div>
          </div>
          <div v-else-if="block.kind === 'columns'" class="two">
            <div v-for="(column, columnIndex) in block.columns" :key="columnIndex" class="box">
              <HelpCallout :block="column.heading" :spans="formatSpans(column.heading.spans)" />
              <HelpCallout
                v-for="(item, itemIndex) in column.items" :key="itemIndex"
                :block="item" :spans="formatSpans(item.spans)"
              />
            </div>
          </div>
          <template v-else-if="block.kind === 'list'">
            <HelpCallout
              v-for="(item, itemIndex) in block.items" :key="itemIndex"
              :block="item" :spans="formatSpans(item.spans)"
            />
          </template>
          <HelpCallout
            v-else-if="block.kind === 'callout' || block.kind === 'heading'"
            :block="block" :spans="formatSpans(block.spans)"
          />
        </template>
      </div>
    </BngTabs>
    <template #actions>
      <BngButton class="got-it" :accent="ACCENTS.main" @click="emit('close')">{{ view.closeLabel }}</BngButton>
    </template>
  </AppCard>
</template>

<script setup>
import { computed, ref } from "vue"
import { BngButton, BngIcon, BngTabs, ACCENTS, icons } from "@/common/components/base"
import AppCard from "../AppCard.vue"
import TextSpans from "../TextSpans.vue"
import { formatValue } from "../format.js"
import HelpCallout from "./HelpCallout.vue"

const props = defineProps({ view: Object })
const emit = defineEmits(["close"])

const selected = ref()
const tab = computed({
  get: () => Math.max(0, props.view?.tabs.findIndex(page => page.id === selected.value) ?? 0),
  set: index => { selected.value = props.view.tabs[index]?.id },
})

function formatSpans(spans) {
  return spans.map(span => span.format
    ? { ...span, text: formatValue(props.view.values?.[span.key], span.format, props.view.units) }
    : span)
}
</script>

<style scoped>
.how-to-play {
  flex: 1 1 auto;
  width: 100%;
  text-shadow: none;
  pointer-events: auto;
  font-size: 1rem;
  line-height: 1.5;
}
.how-to-play :deep(.cnr-card-actions) {
  justify-content: flex-end;
}
.htp-tab {
  box-sizing: border-box;
  padding: 0.75rem 0.25rem 0;
}
p {
  margin: 0 0 0.75rem;
}
.htp-tab :deep(b) {
  font-weight: 700;
}
.htp-tab :deep(.cnr-mono) {
  font-weight: 700;
  color: var(--cnr-me);
  white-space: nowrap;
}
.muted {
  color: var(--cnr-muted);
}
.flow {
  display: grid;
  grid-template-columns: repeat(5, 1fr);
  gap: 0.25rem;
  margin: 0 0 0.75rem;
}
.step {
  padding: 0.5rem;
  background: var(--cnr-row);
  border-radius: var(--bng-corners-1);
}
.step-name {
  display: flex;
  align-items: center;
  gap: 0.25rem;
  font-family: var(--cnr-display);
  font-weight: 800;
  --bng-icon-size: 1rem;
}
.step-text {
  margin-top: 0.25rem;
  font-size: 0.875rem;
  line-height: 1.4;
  color: var(--cnr-muted);
}
.two {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 0.75rem;
  margin-bottom: 0.75rem;
}
.box {
  padding: 0.5rem 0.75rem;
  background: var(--cnr-row);
  border-radius: var(--bng-corners-1);
}
.box :deep(.li) {
  margin-bottom: 0.25rem;
  font-size: 0.875rem;
}
.how-to-play .got-it {
  font-family: var(--cnr-display);
  font-weight: 700;
  --bng-button-margin: 0;
}
</style>
