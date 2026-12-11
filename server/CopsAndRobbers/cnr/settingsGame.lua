return {
  DEFAULTS = {
    headStartSeconds = 7,
    runnerCountdownSeconds = 3,
    resetWaitSeconds = 7,
    catchHoldSeconds = 7,
    catchRadiusMeters = 10,
    catchMaxSpeedKmh = 3,
    stillMaxSpeedKmh = 1,
    copResetMinDistanceMeters = 1000,
    gasStationRadiusMeters = 25,
    copSpawnMinMeters = 50,
    copSpawnMaxMeters = 150,
    explodeOnCatch = false,
    crashSpeedLossKmh = 50,
    crashPenaltySeconds = 10,
    roundTimeLimitSeconds = 1800,
    helicopter = true,
    helicopterArrivalSeconds = 60,
    helicopterUpSeconds = 120,
    helicopterRefuelSeconds = 90,
    sightMaxMeters = 400,
    sightGraceSeconds = 1.5,
    sightLiveIntervalSeconds = 1,
    sightNoRouteSeconds = 5,
    sightNoRouteMinMeters = 50,
    assistMinSightPercent = 20,
    sirensAllowed = true,
    carMode = "random",
    trafficRunnerOnly = false,
  },
  CHOICES = {
    carMode = { random = true, evolving = true },
  },
  RANGES = { copSpawnMinMeters = "copSpawnMaxMeters" },
  POSITIVE = {
    catchHoldSeconds = true, catchRadiusMeters = true, crashSpeedLossKmh = true,
    catchMaxSpeedKmh = true, stillMaxSpeedKmh = true, sightLiveIntervalSeconds = true, helicopterUpSeconds = true,
  },
  MAXIMA = { assistMinSightPercent = 100 },
  RETIRED_KEYS = { lastSeenIntervalSeconds = true },
  OVERRIDES = {},
  SHOW = {
    headStartSeconds = {
      label = "Head start", unit = "s", step = 1, min = 0, common = true,
      help = "Cops stay frozen this long after the runner goes",
    },
    roundTimeLimitSeconds = {
      label = "Time limit", unit = "s", step = 300, min = 0, common = true, offAtZero = true,
      duration = true,
      help = "The runner escapes after this long in the chase; off means no limit",
    },
    runnerCountdownSeconds = {
      label = "Runner countdown", unit = "s", step = 1, min = 0,
      help = "Countdown after GO before the runner may drive",
    },
    trafficRunnerOnly = {
      label = "Traffic for the runner only", kind = "bool", common = true,
      when = { key = "trafficPerPlayer", above = 0 },
      help = "Only the runner's game spawns traffic; cops see it as the chase gets close. Fewer AI cars, better performance",
    },
    catchHoldSeconds = {
      label = "Hold time", unit = "s", step = 1, min = 1, common = true,
      help = "How long cops must hold the runner to catch them",
    },
    catchRadiusMeters = {
      label = "Catch distance", unit = "m", step = 1, min = 1, common = true,
      help = "A cop this close to the runner counts as holding",
    },
    catchMaxSpeedKmh = {
      label = "Catch speed", unit = "km/h", step = 1, min = 1,
      help = "The runner counts as held below this speed, or when they rock back and forth within 3 m in 4 s",
    },
    explodeOnCatch = {
      label = "Explode on catch", kind = "bool",
      help = "The runner's car blows up when they are caught",
    },
    resetWaitSeconds = {
      label = "Reset wait", unit = "s", step = 1, min = 0, common = true,
      help = "Stand still this long and a reset is allowed anywhere",
    },
    stillMaxSpeedKmh = {
      label = "Still speed", unit = "km/h", step = 0.5, min = 0.5,
      help = "Slower than this counts as standing still",
    },
    copResetMinDistanceMeters = {
      label = "Cop reset distance", unit = "m", step = 100, min = 0,
      help = "Cops this far from the runner may always reset and get no crash penalty",
    },
    gasStationRadiusMeters = {
      label = "Gas station size", unit = "m", step = 5, min = 0,
      help = "How close to a gas station counts as being at it",
    },
    crashPenaltySeconds = {
      label = "Crash penalty", unit = "s", step = 1, min = 0, common = true,
      help = "A cop who crashes into someone closer to the runner than the cop reset distance is frozen this long",
    },
    crashSpeedLossKmh = {
      label = "Crash speed loss", unit = "km/h", step = 5, min = 5,
      help = "Losing this much speed in half a second counts as a crash",
    },
    copSpawnMinMeters = {
      label = "Start distance min", unit = "m", step = 10, min = 0,
      help = "Cops start at least this far from the runner, by road",
    },
    copSpawnMaxMeters = {
      label = "Start distance max", unit = "m", step = 10, min = 0,
      help = "Cops start at most this far from the runner, by road",
    },
    sightMaxMeters = {
      label = "Sight range", unit = "m", step = 50, min = 0, offAtZero = true,
      help = "Clear-day distance in the direction a cop looks. Off disables ground sight.",
    },
    sightLiveIntervalSeconds = {
      label = "Live position every", unit = "s", step = 1, min = 1,
      help = "How often cops get the runner's position while one sees them",
    },
    sightGraceSeconds = {
      label = "Sight grace", unit = "s", step = 0.5, min = 0,
      help = "Sight still counts this long after a cop loses it",
    },
    sightNoRouteSeconds = {
      label = "No route within", unit = "s", step = 1, min = 0,
      help = "No route for a cop who sees the runner within this many seconds of driving",
    },
    sightNoRouteMinMeters = {
      label = "No route minimum", unit = "m", step = 10, min = 0,
      help = "No route for a cop who sees the runner this close",
    },
    assistMinSightPercent = {
      label = "Assist needs sight", unit = "%", step = 5, min = 0, max = 100,
      help = "Share of the chase a cop needs the runner in sight for an assist",
    },
    sirensAllowed = {
      label = "Cop sirens", kind = "bool",
      help = "Cops may turn a siren on in their settings; off keeps every cop silent",
    },
    helicopter = {
      label = "Police helicopter", kind = "bool",
      help = "Searches for the runner and tracks them while it sees them. Grounded in storms, thunderstorms, fog and snow",
    },
    helicopterArrivalSeconds = {
      label = "Arrives after", unit = "s", step = 15, min = 0, duration = true, zeroText = "at release",
      when = { key = "helicopter", is = true },
      help = "How long after the cops are released the helicopter arrives",
    },
    helicopterUpSeconds = {
      label = "Time up", unit = "s", step = 15, min = 15, duration = true,
      when = { key = "helicopter", is = true },
      help = "How long the helicopter flies before it must refuel",
    },
    helicopterRefuelSeconds = {
      label = "Refuel", unit = "s", step = 15, min = 0, duration = true, zeroText = "stays up",
      when = { key = "helicopter", is = true },
      help = "How long it is away refuelling; 0 means it stays up once it has arrived",
    },
  },
  SHOW_EXTRA = {
    trafficPerPlayer = {
      vary = {
        when = { key = "trafficRunnerOnly", is = true },
        unit = "for the runner",
        help = "AI traffic cars around the runner during a round",
      },
      note = "trafficNote",
    },
    timeOfDay = { help = "The time the chase is played at (with a moving clock it starts just before); random follows the night chance" },
    dayLength = { help = "How long a full day lasts once the chase starts" },
    weatherChanges = { help = "The weather can change during the chase. A planned roll can keep the current weather" },
    weatherChangeMinMinutes = { help = "Minimum wait for the next weather roll after cop release, the previous roll or a forced change" },
  },
  OWN_CONTROLS = { carMode = "car" },
  LAYOUT = {
    { title = "Round", keys = {
      "headStartSeconds", "roundTimeLimitSeconds", "runnerCountdownSeconds", "autoNextDelaySeconds",
    } },
    { title = "Sky", keys = {
      "timeOfDay", "nightChancePercent", "dayLength", "weather", "badWeatherChancePercent", "weatherDriving",
      "weatherChanges", "lightningMinSeconds", "lightningMaxSeconds", "weatherChangeMinMinutes",
      "weatherChangeMaxMinutes",
    } },
    { title = "Traffic", keys = { "trafficPerPlayer", "trafficRunnerOnly" } },
    { title = "Catching", keys = { "catchHoldSeconds", "catchRadiusMeters", "catchMaxSpeedKmh", "explodeOnCatch" } },
    { title = "Resets", keys = {
      "resetWaitSeconds", "stillMaxSpeedKmh", "copResetMinDistanceMeters", "gasStationRadiusMeters",
    } },
    { title = "Crashes", keys = { "crashPenaltySeconds", "crashSpeedLossKmh" } },
    { title = "Cops", keys = {
      "copSpawnMinMeters", "copSpawnMaxMeters", "sightMaxMeters", "sightLiveIntervalSeconds",
      "sightGraceSeconds", "sightNoRouteSeconds", "sightNoRouteMinMeters", "assistMinSightPercent",
      "sirensAllowed",
    } },
    { title = "Helicopter", keys = {
      "helicopter", "helicopterArrivalSeconds", "helicopterUpSeconds", "helicopterRefuelSeconds",
    } },
    { title = "Cars", keys = { "includeModVehicles", "excludedModels" } },
  },
}
