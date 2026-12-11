<template>
  <BngButton
    v-for="button in buttons"
    :key="button.id"
    :class="[
      appearance === 'detail' ? 'apply' : 'cnr-btn',
      { 'round-settings': appearance === 'standalone', 'tab-action': appearance === 'tab' },
    ]"
    :accent="ACCENTS[button.variant || 'secondary']"
    :icon="button.icon"
    :disabled="button.disabled"
    @click="emit('action', button.id)"
  >
    <template v-if="button.swatch !== undefined || button.active !== undefined" #default>
      <span
        v-if="button.swatch !== undefined"
        class="cnr-swatch"
        :class="{ empty: !button.swatch }"
        :style="button.swatch ? { background: button.swatch } : null"
      ></span>
      <span>{{ button.label }}</span>
      <span v-if="button.active" class="open-mark"></span>
    </template>
    <template v-else #default>{{ button.label }}</template>
  </BngButton>
</template>

<script setup>
import { BngButton, ACCENTS } from "@/common/components/base"

defineProps({ buttons: Array, appearance: String })
const emit = defineEmits(["action"])
</script>

<style scoped>
.cnr-btn {
  pointer-events: auto;
  font-size: 0.875rem;
  line-height: 1.25rem;
}
.cnr-btn:not(.round-settings) {
  --bng-icon-size: 1rem;
}
.round-settings,
.tab-action {
  text-shadow: none;
}
.open-mark {
  position: absolute;
  left: 0.5rem;
  right: 0.5rem;
  bottom: 0;
  height: 0.125rem;
  background: var(--cnr-accent);
}
.apply {
  pointer-events: auto;
}
</style>
