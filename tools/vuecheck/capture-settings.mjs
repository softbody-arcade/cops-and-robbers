import { apps, loadUi } from "./mount-ui.mjs"

const module = await loadUi(new URL("CopsAndRobbersPanel/settings.js", apps))
await module.evaluate()
const { GROUPS, MODE_ITEM } = module.namespace

const defaults = {
  timeOfDay: "random",
  weather: "random",
  weatherChanges: true,
  helicopter: true,
  trafficPerPlayer: 0,
  trafficRunnerOnly: false,
}

const patches = [
  {},
  ...["thunderstorm", "random", "clear"].flatMap(weather =>
    [false, true].map(weatherChanges => ({ weather, weatherChanges }))),
  ...["random", "noon"].map(timeOfDay => ({ timeOfDay })),
  ...[false, true].map(helicopter => ({ helicopter })),
  ...[0, 3].flatMap(trafficPerPlayer =>
    [false, true].map(trafficRunnerOnly => ({ trafficPerPlayer, trafficRunnerOnly }))),
]

const groups = GROUPS.map(({ title, items }) => ({
  title,
  items: items.map(({ when, vary, ...item }) => item),
}))

const cases = patches.map(patch => {
  const values = { ...defaults, ...patch }
  const valueOf = key => values[key]
  const visible = {}
  const varied = {}
  for (const { title, items } of GROUPS) {
    visible[title] = []
    for (const item of items) {
      if (!item.when || item.when(valueOf)) visible[title].push(item.key)
      const overrides = item.vary?.(valueOf)
      if (overrides) varied[item.key] = { unit: overrides.unit, help: overrides.help }
    }
  }
  return { values, visible, varied }
})

console.log(JSON.stringify({ groups, cases, modeItem: MODE_ITEM }, null, 2))
