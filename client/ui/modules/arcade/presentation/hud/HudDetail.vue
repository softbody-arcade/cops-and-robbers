<template>
  <AppCard class="hud-change" :title="card.title" :sub="card.subtitle">
    <div v-if="card.lines?.length || card.more" class="lines">
      <div v-for="line in card.lines" :key="line.id" class="line">
        <div class="line-main">
          <span class="label">{{ line.label }}</span>
          <span class="value"><TextSpans :spans="line.spans" /></span>
          <span v-if="line.warning" class="missing">
            <BngIcon v-if="line.warning.icon" :type="line.warning.icon" />
            <TextSpans :spans="line.warning.spans" />
          </span>
        </div>
        <div v-if="line.secondary" class="sub">{{ line.secondary }}</div>
      </div>
      <div v-if="card.more" class="sub">{{ card.more }}</div>
    </div>
    <template v-if="card.buttons?.length || card.hint" #actions>
      <HudActions :buttons="card.buttons" appearance="detail" @action="emit('action', $event)" />
      <span v-if="card.hint" class="hint">{{ card.hint }}</span>
    </template>
  </AppCard>
</template>

<script setup>
import { BngIcon } from "@/common/components/base"
import AppCard from "../AppCard.vue"
import TextSpans from "../TextSpans.vue"
import HudActions from "./HudActions.vue"

defineProps({ card: { type: Object, required: true } })
const emit = defineEmits(["action"])
</script>

<style scoped>
.hud-change {
  width: 100%;
  text-shadow: none;
  pointer-events: auto;
}
.hud-change :deep(.cnr-card-title) {
  font-size: 1.125rem;
}
.hud-change :deep(.cnr-card-actions) {
  align-items: center;
}
.lines {
  display: flex;
  flex-direction: column;
  gap: 0.25rem;
  font-size: 0.875rem;
}
.line-main {
  display: flex;
  align-items: center;
  gap: 0.75rem;
  white-space: nowrap;
  --bng-icon-size: 1rem;
}
.label {
  flex: 0 1 auto;
  max-width: 45%;
  overflow: hidden;
  text-overflow: ellipsis;
  font-weight: 700;
}
.value {
  flex: 1 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
}
.missing {
  display: inline-flex;
  align-items: center;
  gap: 0.25rem;
  flex: 0 0 auto;
  font-weight: 700;
  color: var(--cnr-warn);
}
.sub {
  padding-left: 1rem;
  font-size: 0.75rem;
  color: var(--cnr-muted);
}
.hint {
  font-size: 0.875rem;
  color: var(--cnr-muted);
}
</style>
