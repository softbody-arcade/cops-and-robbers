import { computed, h, watchPostEffect, withCtx } from "vue"
import { BngTabs } from "@/common/components/base"

export default {
  props: {
    tabs: { type: Array, required: true },
    modelValue: [String, Number],
    paneClass: String,
  },
  emits: ["update:modelValue"],
  setup(props, { slots, emit }) {
    const ids = computed(() => props.tabs.map(tab => tab.id))
    const tabsKey = computed(() => JSON.stringify(ids.value))
    const index = computed(() => Math.max(0, ids.value.indexOf(props.modelValue)))

    function select(next) {
      const id = ids.value[next]
      if (id !== props.modelValue) emit("update:modelValue", id)
    }

    watchPostEffect(() => select(index.value))

    return () => h(BngTabs, {
      key: tabsKey.value,
      modelValue: index.value,
      "onUpdate:modelValue": select,
    }, {
      default: withCtx(() => props.tabs.map(tab => h("div", {
        key: tab.id,
        "tab-heading": tab.label,
        class: props.paneClass,
      }, slots.default?.({ tab })))),
      "after-tab-list": slots["after-tab-list"],
    })
  },
}
