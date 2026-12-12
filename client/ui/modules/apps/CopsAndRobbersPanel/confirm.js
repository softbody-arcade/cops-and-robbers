import { ref, onUnmounted } from "vue"

const CONFIRM_MS = 3000

export function useConfirm() {
  const armed = ref(null)
  let timer = null
  let capturedScope

  function disarm() {
    clearTimeout(timer)
    timer = null
    armed.value = null
    capturedScope = undefined
  }

  function confirm(kind, needed, scope, run) {
    if (needed && armed.value !== kind) {
      clearTimeout(timer)
      armed.value = kind
      capturedScope = scope
      timer = setTimeout(disarm, CONFIRM_MS)
      return
    }
    const origin = needed ? capturedScope : scope
    disarm()
    run(origin)
  }

  onUnmounted(disarm)
  return { armed, confirm }
}
