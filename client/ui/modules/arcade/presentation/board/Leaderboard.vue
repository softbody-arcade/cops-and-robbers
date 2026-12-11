<template>
  <AppRoot class="cnr-board">
    <AppCard v-if="!hidden" class="board-card" :title="view.title" closable @close="emit('close')">
      <div v-if="!view.connected" class="b-empty">{{ view.disconnectedText }}</div>
      <PresentationTabs v-else :model-value="tabId" class="board-tabs" pane-class="b-tab" :show-arrows="false" :tabs="view.views" @update:model-value="changeTab">
        <template #after-tab-list>
          <div v-if="!detail" class="b-filters">
            <BngDropdown
              v-for="filter in view.filters"
              :key="filter.id"
              class="b-filter"
              :model-value="filter.value"
              :items="filter.options"
              @update:model-value="value => emit('filter', { id: filter.id, value })"
            >
              <template v-if="filter.display !== undefined" #display>
                <span class="b-filter-text">{{ filter.display }}</span>
              </template>
            </BngDropdown>
          </div>
        </template>
        <template #default="{ tab }">
          <BoardDetail v-if="detail && tab.id === tabId" :detail="detail" @back="emit('select', null)" />
          <template v-else>
            <BoardTable :view="tab" @select="rowId => emit('select', { tabId: tab.id, rowId })" />
            <BngButton v-if="tab.moreLabel" class="b-more" :accent="ACCENTS.secondary" @click="emit('more')">{{ tab.moreLabel }}</BngButton>
          </template>
        </template>
      </PresentationTabs>
    </AppCard>
  </AppRoot>
</template>

<script setup>
import { ref } from "vue"
import { BngButton, BngDropdown, ACCENTS } from "@/common/components/base"
import AppRoot from "../AppRoot.vue"
import AppCard from "../AppCard.vue"
import PresentationTabs from "../PresentationTabs.js"
import BoardDetail from "./BoardDetail.vue"
import BoardTable from "./BoardTable.vue"

defineProps({
  view: { type: Object, required: true },
  hidden: Boolean,
  detail: Object,
})
const emit = defineEmits(["select", "filter", "more", "close"])
const tabId = ref()

function changeTab(id) {
  if (tabId.value !== undefined) emit("select", null)
  tabId.value = id
}
</script>

<style>
.cnr-board {
  display: flex;
  flex-direction: column;
  width: 100%;
  height: 100%;
  box-sizing: border-box;
  font-size: 0.875rem;
  --bng-icon-color: currentColor;
}
.cnr-board .board-card {
  flex: 1 1 auto;
  min-height: 0;
}
.cnr-board .board-card > .cnr-card-body {
  display: flex;
  flex-direction: column;
}
.cnr-board .board-tabs {
  flex: 1 1 auto;
  min-height: 0;
  --bng-tabs-content-overflow: auto;
}
.cnr-board .b-filters {
  display: flex;
  gap: 0.5rem;
  padding: 0.5rem 0.25rem 0;
}
.cnr-board .b-filter {
  flex: 1 1 0;
  min-width: 0;
}
.cnr-board .b-filter-text {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.cnr-board .b-tab {
  box-sizing: border-box;
  padding: 0.5rem 0.25rem;
}
.cnr-board .b-empty {
  padding: 2rem 0;
  text-align: center;
  color: var(--cnr-muted);
}
.cnr-board .bng-button.b-more {
  width: 100%;
  margin-top: 0.75rem;
  font-family: var(--cnr-display);
  font-weight: 700;
  --bng-button-margin: 0;
  --bng-button-min-width: 0;
  --bng-button-max-width: none;
}
</style>
