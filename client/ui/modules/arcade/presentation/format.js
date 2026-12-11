export function formatTime(seconds) {
  const total = Math.max(0, Math.floor(Number(seconds) || 0))
  const s = total % 60
  return `${Math.floor(total / 60)}:${s < 10 ? "0" : ""}${s}`
}

function round1(n) {
  return String(Math.round(n * 10) / 10)
}

function distance(meters, imperial) {
  if (imperial) {
    const ft = Math.round(meters * 3.28084)
    if (ft < 1000) return `${ft} ft`
    const mi = meters / 1609.344
    return mi < 1 ? `${Math.round(mi * 100) / 100} mi` : `${round1(mi)} mi`
  }
  return meters >= 1000 ? `${round1(meters / 1000)} km` : `${round1(meters)} m`
}

export function formatValue(value, kind, units) {
  const n = Number(value)
  if (value == null || !Number.isFinite(n)) return "–"
  switch (kind) {
    case "number": return String(n)
    case "seconds": return `${round1(n)} s`
    case "speed": return units === "imperial" ? `${round1(n * 0.621371)} mph` : `${round1(n)} km/h`
    case "distance": return distance(n, units === "imperial")
    case "duration": return n % 60 === 0 ? `${n / 60} min` : formatTime(n)
    default: return "–"
  }
}
