import { icons } from "@/common/components/base"

const TAG_TONES = new Map([
  ["SPOTTED", "warning"], ["IN SIGHT", "success"], ["LIVE", "secondary"],
])
const NO_PART = "(none)"
const span = (text, style, tone) => ({ text, style, tone })
const mono = text => span(text, "mono")
const reading = (id, icon, text) => ({ id, icon, spans: [span(text)] })

const helpButton = { id: "help", label: "How to play", icon: icons.info }
const panelButton = { id: "panel", label: "Host panel", icon: icons.cogSolid }

function settingsButton(color) {
  const swatch = typeof color === "string" && /^#[0-9a-f]{6}$/i.test(color) ? color : null
  return { id: "settings", label: "Settings", swatch }
}

function appButtons(apps) {
  return [
    { id: "board", label: "Leaderboard", icon: icons.cup, active: !!apps?.board },
    { ...panelButton, active: !!apps?.panel },
  ]
}

function sitOutButton(sitOut) {
  return sitOut
    ? { id: "play", label: "Play", icon: icons.play }
    : { id: "sitOut", label: "Sit out", icon: icons.pause }
}

function warningsFor(warnings) {
  return Array.isArray(warnings)
    ? warnings.map((text, id) => ({ id, icon: icons.caution, spans: [span(text)], tone: "warning" }))
    : []
}

function lobbyCard(lobby) {
  const warnings = warningsFor(lobby.warnings)
  if (lobby.hudHidden) {
    return {
      id: "lobby-tab", layout: "collapsed", warnings,
      buttons: [{ id: "show", label: "Cops and Robbers", icon: icons.arrowSmallUp }],
    }
  }
  return {
    id: "lobby", layout: "status", title: "Cops and Robbers", subtitle: `${lobby.online} online`,
    lines: [{ id: "status", spans: [span(lobby.status)] }],
    warnings,
    buttons: [
      settingsButton(lobby.color), helpButton, ...appButtons(lobby.apps), sitOutButton(lobby.sitOut),
      { id: "hide", label: "Hide", icon: icons.arrowSmallDown },
    ],
  }
}

function prepCard(prep) {
  return {
    id: "preparation", layout: "status",
    readings: prep.waiting ? [reading("waiting", icons.lockClosed, prep.waiting)] : [],
    buttons: [settingsButton(prep.color), helpButton, panelButton],
  }
}

function timeReading(time, limit) {
  return {
    id: "time", variant: "timer", icon: icons.stopwatchArrows02, spans: [mono(time)],
    trailing: limit ? [mono("/ " + limit)] : undefined,
  }
}

function heliReading(heli) {
  return {
    ...reading("heli", icons.radar, heli.text),
    trailing: heli.time ? [mono(heli.time)] : undefined,
  }
}

function forecastReading(forecast) {
  if (!forecast) return undefined
  return {
    ...reading("forecast", icons.weather, forecast.text),
    trailing: forecast.heli ? [span(forecast.heli)] : undefined,
  }
}

function sightingReading(info, cop) {
  const { before, place, dist, after, age } = info
  const spans = []
  if (before) spans.push(span(before))
  if (place) spans.push(span((before ? " " : "") + "near " + place))
  if (dist) spans.push(mono((before ? " " : "") + dist))
  if (after) spans.push(span((before || dist ? " " : "") + after))
  return {
    id: "sighting", variant: "ellipsis", icon: cop ? icons.mapPoint : icons.carChase01,
    spans, trailing: age ? [span("· " + age)] : undefined,
  }
}

function chaseReadings(status) {
  const cop = status.role === "cop"
  const readings = [{
    id: "role", variant: "chip", spans: [span(cop ? "Cop" : "Runner")], tone: cop ? "secondary" : "primary",
  }]
  if (status.releaseIn) {
    readings.push({
      id: "release", icon: icons.strobeLights, spans: [span("Cops released in "), mono(status.releaseIn)],
    })
  } else {
    readings.push(timeReading(status.time, status.limit))
  }
  if (status.runner) readings.push(reading("runner", icons.person, "Runner: " + status.runner.name))
  if (status.tag) {
    readings.push({
      ...reading("tag", status.tag === "HIDDEN" ? icons.eyeSolidClosed : icons.eyeSolidOpened, status.tag),
      tone: TAG_TONES.get(status.tag),
    })
  }
  if (status.heli) readings.push(heliReading(status.heli))
  if (status.info) readings.push(sightingReading(status.info, cop))
  return readings
}

function chaseCard(status, bar) {
  const card = { id: "chase", layout: "readouts" }
  if (status) {
    card.readings = chaseReadings(status)
    card.forecast = forecastReading(status.forecast)
    if (status.reset) {
      card.reset = {
        ...reading("reset", icons.restart, status.reset),
        emphasized: status.reset === "Reset ready",
        tone: status.resetFlash ? "warning" : undefined,
      }
    }
  }
  if (bar?.visible) {
    card.bar = {
      label: bar.label, percent: Math.max(0, Math.min(100, Number(bar.percent) || 0)),
      tone: bar.tone === "cop" ? "secondary" : "primary",
    }
  }
  return card
}

function spectatorCard(spectate) {
  const readings = [{
    id: "watched", icon: icons.movieCamera, spans: [span("SPECTATING · "), span(spectate.name, "strong")],
  }]
  if (spectate.runner) readings.push(reading("runner", icons.person, "Runner: " + spectate.runner.name))
  if (spectate.time) readings.push(timeReading(spectate.time, spectate.limit))
  if (spectate.heli) readings.push(heliReading(spectate.heli))
  return {
    id: "spectate", layout: "readouts", alignment: "center",
    readings, forecast: forecastReading(spectate.forecast),
    buttons: [sitOutButton(spectate.sitOut), helpButton, ...appButtons(spectate.apps)],
  }
}

function changeLine(line, id) {
  let spans
  if (line.from === NO_PART) {
    spans = [span("+ " + (line.to === line.label ? "added" : line.to), undefined, "success")]
  } else if (line.to === NO_PART) {
    spans = [span("− " + (line.from === line.label ? "removed" : line.from), "muted")]
  } else {
    spans = [span(line.from, "muted"), span(" → "), span(line.to, undefined, "success")]
  }
  return {
    id, label: line.label, spans,
    warning: line.missing ? reading("missing", icons.caution, "missing") : undefined,
    secondary: line.extra ? `+ ${line.extra} ${line.extra === 1 ? "part comes" : "parts come"} with it` : undefined,
  }
}

function changeSubtitle(count) {
  const n = Number(count)
  if (!Number.isFinite(n)) return undefined
  if (n === 0) return "none yet"
  return n === 1 ? "1 change" : `${n} changes`
}

function changeCard(change) {
  const card = {
    id: "change", layout: "detail", title: change.title, subtitle: changeSubtitle(change.count),
    lines: Array.isArray(change.lines) ? change.lines.map(changeLine) : [],
    more: change.more ? `+${change.more} more` : undefined,
  }
  if (change.canApply) {
    card.buttons = [{ id: "apply", label: "Apply change", icon: icons.checkmarkBold, variant: "main" }]
    card.hint = "then the host presses GO"
  }
  return card
}

export function projectHud(hud) {
  if (!hud?.visible) return null
  const notices = Array.isArray(hud.notices)
    ? hud.notices.slice(0, 2).map((notice, id) => ({
      ...reading(id, notice.tone === "warn" ? icons.caution : icons.info, notice.text),
      tone: notice.tone === "warn" ? "warning" : "neutral",
    }))
    : []
  const cards = []
  let settingsAllowed = false
  if (hud.mode === "lobby" && hud.lobby) {
    cards.push(lobbyCard(hud.lobby))
    settingsAllowed = !hud.lobby.hudHidden
  } else if (hud.mode === "round") {
    if (hud.change) cards.push(changeCard(hud.change))
    if (hud.prep) cards.push(prepCard(hud.prep))
    if (hud.status || hud.catch?.visible) cards.push(chaseCard(hud.status, hud.catch))
    if (hud.spectate) cards.push(spectatorCard(hud.spectate))
    if (!hud.prep) cards.push({ id: "settings", layout: "status", buttons: [settingsButton(hud.settings?.color)] })
    settingsAllowed = true
  }
  return { notices, cards, settingsAllowed }
}
