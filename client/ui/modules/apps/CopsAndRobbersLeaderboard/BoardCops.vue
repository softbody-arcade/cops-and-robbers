<template>
  <BoardTable :view="view" />
</template>

<script setup>
import BoardTable from "../../arcade/presentation/board/BoardTable.vue"

defineProps({ view: { type: Object, required: true } })
</script>
