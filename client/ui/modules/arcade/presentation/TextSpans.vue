<template>
  <template v-for="(span, index) in spans" :key="index">
    <component
      v-if="wrapPlain || span.tone || (span.style && span.style !== 'plain')"
      :is="span.style === 'strong' ? 'b' : 'span'"
      :class="[
        span.tone && 'arcade-tone-' + span.tone,
        { 'cnr-mono': span.style === 'mono', 'arcade-text-muted': span.style === 'muted' },
        span.style === 'strong' && strongClass,
      ]"
    >{{ span.text }}</component>
    <template v-else>{{ span.text }}</template>
  </template>
</template>

<script setup>
defineProps({
  spans: Array,
  strongClass: String,
  wrapPlain: Boolean,
})
</script>
