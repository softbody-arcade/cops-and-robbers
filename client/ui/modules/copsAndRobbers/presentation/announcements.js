const AI_NAME = /^AI (runner|cop)( \d+)?$/
const CENTER_TONES = new Map([
  ["runner", "primary"],
  ["cop", "secondary"],
  ["warn", "warning"],
  ["good", "success"],
])
const TITLE_TONES = new Map([
  ["RUNNER CAUGHT", "primary"],
  ["ESCAPED", "success"],
])

function projectCenter(center) {
  switch (center?.kind) {
    case "countdown":
      return {
        kind: "center",
        variant: "countdown",
        label: [{ text: center.label }],
        value: [{ text: center.number }],
        tone: CENTER_TONES.get(center.tone) ?? "neutral",
      }
    case "role":
      return {
        kind: "center",
        variant: "accent",
        label: center.car ? [{ text: center.car }] : undefined,
        title: [{ text: center.title }],
        subtitle: center.role === "cop" && center.runner
          ? [
              { text: center.runner, style: "strong" },
              { text: AI_NAME.test(center.runner) ? " runs" : " is the runner" },
            ]
          : undefined,
        tone: CENTER_TONES.get(center.role) ?? "neutral",
      }
    case "flash":
      return { kind: "center", variant: "plain", title: [{ text: center.text }], tone: "success" }
    case "applying":
      return { kind: "center", variant: "working", title: [{ text: center.text }] }
    default:
      return null
  }
}

function resultSummary(result) {
  if (!result.runner && !result.catchers) return result.message ? [{ text: result.message }] : undefined

  const spans = []
  if (result.runner) {
    spans.push({ text: result.runner }, { text: " survived " })
    if (result.time) spans.push({ text: result.time, style: "mono" })
  }
  if (result.catchers) {
    spans.push({ text: result.runner ? " · caught by " : "Caught by " }, { text: result.catchers })
  }
  return spans
}

function projectResult(result) {
  const ranks = Array.isArray(result.rows) ? result.rows.slice(0, 3) : []
  return {
    kind: "result",
    title: result.title,
    tone: TITLE_TONES.get(result.title) ?? "neutral",
    summary: resultSummary(result),
    rows: ranks.map(row => ({
      id: row.rank,
      label: `${row.rank ?? ""} · ${row.player ?? ""}`,
      value: row.time,
      highlighted: !!row.me,
    })),
    next: result.nextIn ? { label: "NEXT ROUND IN", value: result.nextIn } : undefined,
  }
}

export function projectAnnouncements(hud) {
  if (!hud?.visible) return null
  if (hud.mode === "round") return projectCenter(hud.center)
  if (hud.mode === "result" && hud.result) return projectResult(hud.result)
  return null
}
