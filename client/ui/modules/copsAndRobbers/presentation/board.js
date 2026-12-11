import { icons } from "@/common/components/base"
import { buildStep, clock, dayLabel, endLine, events, headline, list, medal, orDash, resultLead, warnings } from "./boardText.js"
import { formatTime } from "../format.js"

const runnerColumns = [
  { id: "rank", label: "#", width: "1.5rem", align: "left" },
  { id: "runner", label: "Runner", width: "flex", align: "left" },
  { id: "best", label: "Best", width: "auto", align: "right" },
]
const copColumns = [
  { id: "rank", label: "#", width: "1.5rem", align: "left" },
  { id: "cop", label: "Cop", width: "flex", align: "left" },
  { id: "catches", label: "Catches", width: "3.75rem", align: "right" },
  { id: "assists", label: "Assists", width: "3.25rem", align: "right" },
  { id: "fastest", label: "Fastest", width: "3.75rem", align: "right" },
]

const rankCell = rank => ({ spans: [{ text: String(rank) }], emphasis: medal(rank) || "rank" })
const statCell = text => ({ spans: [{ text, style: "mono" }] })

export function projectRankings(data, mapLabel) {
  function runnerRow(run, rank) {
    const map = data.filter === "all" && run.map ? mapLabel(run.map) : ""
    const secondary = [run.car || run.model, map].filter(Boolean).join(" · ")
    return {
      id: run.key ?? rank,
      highlighted: run.me === true,
      cells: [rankCell(rank), { spans: [{ text: run.player }], secondary }, statCell(formatTime(run.survivedSeconds))],
    }
  }

  const runnerRows = list(data.runners).map((run, i) => runnerRow(run, i + 1))
  const mine = data.mine
  if (runnerRows.length && mine && typeof mine === "object" && Number.isFinite(Number(mine.rank)) && mine.player) {
    runnerRows.push({
      ...runnerRow(mine, Number(mine.rank)),
      id: "mine",
      highlighted: true,
      separatorBefore: "· · ·",
    })
  }

  const copRows = list(data.cops).map((cop, i) => ({
    id: cop.key ?? i + 1,
    highlighted: cop.me === true,
    cells: [
      rankCell(i + 1),
      { spans: [{ text: cop.name }] },
      statCell(orDash(cop.catches)),
      statCell(orDash(cop.assists)),
      statCell(orDash(cop.fastest, formatTime)),
    ],
  }))

  return [
    { id: "runners", label: "Runners", empty: "No runs yet", columns: runnerColumns, rows: runnerRows },
    { id: "cops", label: "Cops", empty: "No catches or assists yet", columns: copColumns, rows: copRows },
  ]
}

const playerColumns = [
  { id: "player", label: "Player", width: "flex", align: "left" },
  { id: "runs", label: "Runs", width: "2.5rem", align: "right" },
  { id: "best", label: "Best", width: "3rem", align: "right" },
  { id: "catches", label: "Catches", width: "3.75rem", align: "right" },
  { id: "assists", label: "Assists", width: "3.75rem", align: "right" },
]
const roundColumns = [
  { id: "result", width: "1rem" },
  { id: "runner", width: "flex" },
  { id: "time", width: "auto", align: "right" },
]
const sightColumns = [
  { id: "cop", width: "flex" },
  { id: "sight", width: "auto" },
  { id: "catch", width: "3rem" },
]

const modes = [
  { value: "all", label: "All car modes" },
  { value: "random", label: "Random car" },
  { value: "evolving", label: "Evolving build" },
]
const trafficOptions = [
  { value: "all", label: "All traffic" },
  { value: "with", label: "Traffic per player" },
  { value: "runner", label: "Traffic for the runner" },
  { value: "without", label: "No traffic" },
]
const ends = new Map([
  ["caught", { icon: icons.carChase01, tone: "primary" }],
  ["escaped", { icon: icons.flag, tone: "success" }],
  ["called", { icon: icons.abandon, tone: "neutral" }],
])

function roundRow(round, { own, selectable, secondary, caution } = {}) {
  const spans = own ? [{ text: endLine(round) }] : [
    { text: round.player, style: "strong" },
    { text: ` ${headline(round)}` },
  ]
  return {
    id: round.id,
    selectable,
    cells: [
      ends.get(round.endReason) ?? ends.get("called"),
      { spans, secondary, caution },
      statCell(formatTime(round.survivedSeconds)),
    ],
  }
}

function detailedRound(round, mapLabel, allMaps) {
  const step = buildStep(round)
  const secondary = [
    clock(round),
    allMaps ? mapLabel(round.map) : "",
    round.car || round.model,
    round.skyLabel,
    Number(round.traffic) > 0 ? "Traffic" : "",
    step !== null ? `step ${step}` : "",
  ].filter(Boolean).join(" · ")
  const [first, ...others] = warnings(round)
  const caution = first && (others.length ? `${first.text} (+${others.length} more)` : first.text)
  return roundRow(round, { selectable: true, secondary, caution })
}

function roundGroups(rounds, mapLabel, allMaps, now) {
  const groups = []
  for (const round of rounds) {
    const label = dayLabel(round, now)
    const row = detailedRound(round, mapLabel, allMaps)
    const last = groups[groups.length - 1]
    if (last?.label === label) last.rows.push(row)
    else groups.push({ id: round.id, label, rows: [row] })
  }
  return groups
}

export function projectBoard(data, mapLabel, now = new Date()) {
  const connected = typeof data?.filter === "string"
  const title = "Leaderboard"
  const disconnectedText = "Not on a Cops and Robbers server"
  if (!connected) return { connected, title, disconnectedText, views: [], filters: [] }

  const players = list(data.players).map(player => ({
    id: player.key,
    highlighted: player.me === true,
    selectable: true,
    cells: [
      { spans: [{ text: player.name }] },
      statCell(orDash(player.runs)),
      statCell(orDash(player.best, formatTime)),
      statCell(orDash(player.catches)),
      statCell(orDash(player.assists)),
    ],
  }))
  const allMaps = data.filter === "all"
  const rounds = list(data.rounds)
  const groups = roundGroups(rounds, mapLabel, allMaps, now)
  const views = [
    ...projectRankings(data, mapLabel),
    { id: "players", label: "Players", layout: "players", empty: "No players yet", columns: playerColumns, rows: players },
    {
      id: "rounds", label: "Rounds", layout: "round", headerless: true, empty: "No rounds yet", columns: roundColumns,
      rows: groups.flatMap(group => group.rows), groups,
      moreLabel: rounds.length && data.moreRounds === true ? "Show more" : "",
    },
  ]

  const here = data.map
  const maps = (Array.isArray(data.maps) ? data.maps : []).filter(map => typeof map === "string" && map && map !== here)
  const mapOptions = [
    ...(typeof here === "string" && here ? [{ value: here, label: "This map" }] : []),
    { value: "all", label: "All maps" },
    ...maps.map(map => ({ value: map, label: mapLabel(map) })),
  ]
  const filters = [
    { id: "map", value: data.filter, display: allMaps ? "All maps" : mapLabel(data.filter), options: mapOptions },
    { id: "mode", value: data.mode || "all", options: modes },
    { id: "traffic", value: data.traffic || "all", options: trafficOptions },
  ]

  return { connected, title, disconnectedText, views, filters }
}

function playerDetail(player, rounds) {
  const tiles = [
    { label: "Runs", value: orDash(player.runs) },
    { label: "Best", value: orDash(player.best, formatTime) },
    { label: "Average", value: orDash(player.average, formatTime) },
    { label: "Escapes", value: orDash(player.escapes) },
    { label: "Catches", value: orDash(player.catches) },
    { label: "Assists", value: orDash(player.assists) },
    { label: "Hidden", value: orDash(player.hiddenPct, value => `${Math.round(value)}%`) },
    { label: "Lost cops", value: orDash(player.lostThem, value => `${value}×`) },
  ]
  const recent = rounds.filter(round => round.playerKey === player.key || list(round.cops).some(cop => cop.key === player.key)).slice(0, 5)
  const sections = [{ type: "tiles", tiles }]
  if (recent.length) {
    sections.push({
      type: "table",
      label: "Last rounds",
      view: {
        layout: "round", headerless: true, columns: roundColumns,
        rows: recent.map(round => roundRow(round, { own: round.playerKey === player.key })),
      },
    })
  }
  return { back: "All players", heading: [{ text: player.name }], sections }
}

function sight(cop) {
  const value = Number(cop.sightPct)
  return cop.sightPct !== undefined && cop.sightPct !== null && Number.isFinite(value) ? `in sight ${Math.round(value)}%` : ""
}

function roundDetail(round, mapLabel, now) {
  const when = [dayLabel(round, now), clock(round)].filter(Boolean).join(" ")
  const step = buildStep(round)
  const car = (round.car || round.model || "") + (step !== null ? `, build step ${step}` : "")
  const subtitle = [when, round.map ? mapLabel(round.map) : "", car, round.skyLabel, round.trafficLabel].filter(Boolean).join(" · ")
  const sections = []
  const timeline = events(round)
  if (timeline.length || round.tracked === true) {
    const entries = [
      { t: 0, text: "Cops released", tone: "" },
      ...timeline,
      { t: Math.max(0, Number(round.survivedSeconds) || 0), text: endLine(round), tone: "end" },
    ]
    sections.push({ type: "timeline", entries: entries.map(({ t, text, tone }) => ({ text, tone, time: formatTime(t) })) })
  } else if (round.endReason === "caught" || round.endReason === "called") {
    sections.push({ type: "text", text: endLine(round) })
  }

  const cops = list(round.cops).filter(cop => typeof cop.name === "string" && cop.name)
  if (cops.length) {
    sections.push({
      type: "table",
      label: "Cops",
      view: {
        layout: "sight", headerless: true, columns: sightColumns,
        rows: cops.map((cop, index) => ({
          id: index,
          cells: [
            { spans: [{ text: cop.name }] },
            { spans: [{ text: sight(cop), style: "muted" }] },
            cop.catcher === true ? { spans: [{ text: "Catch" }], emphasis: "catch" } : { spans: [{ text: "–", style: "muted" }] },
          ],
        })),
      },
    })
  }
  return {
    back: "All rounds",
    heading: [{ text: `${resultLead(round)} ` }, { text: formatTime(round.survivedSeconds), style: "mono" }],
    subtitle,
    sections,
  }
}

export function projectBoardDetail(data, selection, mapLabel, now = new Date()) {
  if (typeof data?.filter !== "string" || selection?.rowId == null) return null
  const { tabId, rowId } = selection
  if (tabId === "players") {
    const player = list(data.players).find(entry => entry.key === rowId)
    if (player) return playerDetail(player, list(data.rounds))
  } else if (tabId === "rounds") {
    const round = list(data.rounds).find(entry => entry.id === rowId)
    if (round) return roundDetail(round, mapLabel, now)
  }
  return null
}
