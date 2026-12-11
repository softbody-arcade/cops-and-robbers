import { list, medal, orDash } from "../../apps/CopsAndRobbersLeaderboard/board.js"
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
