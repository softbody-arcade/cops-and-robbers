<template>
  <div v-if="messages?.length" :class="warnings ? 'hud-warnings' : 'hud-notices'">
    <div
      v-for="message in messages"
      :key="message.id"
      :class="[warnings ? 'warning' : 'notice', message.tone && 'arcade-tone-' + message.tone]"
    >
      <BngIcon v-if="message.icon" :type="message.icon" />
      <span><TextSpans :spans="message.spans" /></span>
    </div>
  </div>
</template>

<script setup>
import { BngIcon } from "@/common/components/base"
import TextSpans from "../TextSpans.vue"

defineProps({ messages: Array, warnings: Boolean })
</script>

<style scoped>
.hud-notices,
.hud-warnings {
  display: flex;
  flex-direction: column;
  gap: 0.25rem;
  max-width: 100%;
}
.hud-notices {
  align-items: center;
  --bng-icon-size: 1.25rem;
}
.notice {
  display: inline-flex;
  align-items: center;
  gap: 0.5rem;
  max-width: 100%;
  font-size: 1rem;
  font-weight: 700;
}
.notice span {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.notice.arcade-tone-neutral {
  color: var(--cnr-text);
}
.warning {
  display: flex;
  align-items: center;
  gap: 0.5rem;
  font-size: 0.875rem;
  font-weight: 700;
  --bng-icon-size: 1rem;
}
</style>
