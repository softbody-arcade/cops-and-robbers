<template>
  <div v-if="block.kind === 'heading'" class="box-title" :class="tone">
    <BngIcon v-if="block.icon" :type="icons[block.icon]" /><TextSpans :spans="spans" />
  </div>
  <div v-else class="li">
    <span v-if="block.swatch" class="swatch"></span>
    <BngIcon v-else :type="icons[block.icon]" :class="tone" />
    <span><TextSpans :spans="spans" /></span>
  </div>
</template>

<script setup>
import { computed } from "vue"
import { BngIcon, icons } from "@/common/components/base"
import TextSpans from "../TextSpans.vue"

const props = defineProps({ block: Object, spans: Array })
const tone = computed(() => props.block.tone && "arcade-tone-" + props.block.tone)
</script>

<style scoped>
.li {
  display: grid;
  grid-template-columns: 1.5rem 1fr;
  gap: 0.5rem;
  align-items: start;
  margin: 0 0 0.5rem;
  --bng-icon-size: 1.25rem;
}
.box-title {
  display: flex;
  align-items: center;
  gap: 0.5rem;
  margin-bottom: 0.25rem;
  font-family: var(--cnr-display);
  font-weight: 800;
  --bng-icon-size: 1rem;
}
.swatch {
  width: 1rem;
  height: 1rem;
  margin: 0.25rem 0 0 0.25rem;
  border-radius: var(--bng-corners-1);
  box-shadow: 0 0 0 0.125rem var(--cnr-muted);
}
</style>
