const value = (key, format, style = "mono") => ({ key, format, style })
const strong = (text, tone) => ({ text, style: "strong", tone })

function spans(parts) {
  return parts.filter(Boolean).map(part => typeof part === "string" ? { text: part } : part)
}

const paragraph = (...parts) => ({ kind: "paragraph", spans: spans(parts) })
const muted = (...parts) => ({ ...paragraph(...parts), style: "muted" })
const step = (icon, label, ...parts) => ({ icon, label, spans: spans(parts) })
const heading = (icon, tone, text) => ({ kind: "heading", icon, tone, spans: [{ text }] })
const callout = (icon, parts, tone) => ({ kind: "callout", icon, tone, spans: spans(parts) })
const list = (...items) => ({ kind: "list", items: items.filter(Boolean) })
const tab = (id, label, ...blocks) => ({ id, label, blocks: blocks.filter(Boolean) })

const stuckDistance = value("stuckDistanceMeters", "distance", "plain")
const helicopterRange = value("helicopterRangeMeters", "distance")
const limit = value("roundTimeLimitSeconds", "duration")
const catchRadius = value("catchRadiusMeters", "distance")
const catchSpeed = value("catchMaxSpeedKmh", "speed")
const catchHold = value("catchHoldSeconds", "seconds")
const sightRange = value("sightMaxMeters", "distance")
const resetDistance = value("copResetMinDistanceMeters", "distance")

function basics(rules, noLimit, trafficOn) {
  return tab("basics", "Basics",
    paragraph(" One player is the ", strong("runner", "primary"), ", everyone else is a ", strong("cop", "secondary"),
      ". Everyone drives the same car. The runner's score is how long they survive. "),
    trafficOn && paragraph("There's traffic: ", value("trafficPerPlayer", "number"), " cars around ",
      rules.trafficRunnerOnly === true ? "the runner" : "each player", "."),
    {
      kind: "flow",
      steps: [
        step("cogSolid", "Prep", "The host starts a round. You're frozen; open Settings for your colour."),
        step("play", "GO", "The host presses GO and the runner goes ", value("runnerCountdownSeconds", "seconds"), " later."),
        step("timer", "Head start", "Cops wait ", value("headStartSeconds", "seconds"), " more."),
        step("carChase01", "Chase", " The clock runs until the runner is caught",
          ...(!noLimit ? [" or ", limit, " is up"] : []), ". "),
        step("flag", "Result", "The time goes on the leaderboard."),
      ],
    },
    muted("Next round you might be the runner: whoever has run least goes next."),
    muted(" Need a break? ", strong("Sit out"), " on the lobby card keeps you out of rounds until you press ",
      strong("Play"), "; your car leaves the map for the round and comes back where it stood. " +
      "Sitting out, or joining while a round runs, you spectate: the game's switch-car keys (Tab and Ctrl+Tab by default) go through the players' cars, and free camera (Shift+C) works. " +
      "With Sit out on, practice in the Host panel lets you watch the AI: an AI runner against two AI cops, spectated the same way. "),
  )
}

function helicopterTiming(arrivalNow, refuelNever, release) {
  return [
    strong("Police helicopter:"),
    ...(arrivalNow ? [`it arrives as ${release}`] : ["it arrives ", value("helicopterArrivalSeconds", "duration"), ` after ${release}`]),
    " and flies for ", value("helicopterUpSeconds", "duration"), ". ",
    ...(refuelNever ? ["Then it stays up."] : ["Then it refuels for ", value("helicopterRefuelSeconds", "duration"), "."]),
  ]
}

function runner({ noLimit, sightOff, heliOn, refuelNever, arrivalNow }) {
  return tab("runner", "Runner",
    list(
      callout("carChase01", [
        strong("Being caught:"), " a cop within ", catchRadius, " while you're under ", catchSpeed,
        ", or stuck (rocking back and forth within ", stuckDistance, " in 4 s counts), fills the BEING CAUGHT bar, and after ",
        catchHold, " you're caught. Drive away and it empties twice as fast as it filled. ",
      ], "primary"),
      sightOff
        ? callout("eyeSolidClosed", [strong("Sight is off:"), " cops can't see you from their cars. They see you on the minimap and by name tag all round. "])
        : callout("eyeSolidOpened", [
          strong("SPOTTED / HIDDEN"), " shows whether any cop on the ground can see you. Cops can spot you up to ", sightRange,
          " away in clear daylight when looking straight at you. " +
          "Darkness and bad weather shorten that range. At night your headlights and streetlights shining on your car make you easier to spot. " +
          "While you're spotted, every cop sees where you are. ",
          heliOn && "While the helicopter tracks you, cops get your live position, minimap marker and name tag even if the HUD says HIDDEN.",
        ]),
      heliOn && callout("radar", [
        ...helicopterTiming(arrivalNow, refuelNever, "the cops are released"),
        " It starts by searching from where you are as it arrives or, after a refuel, from where it last knew you were, and it searches the same way when it loses you. " +
        "If you were moving, it searches along the road ahead, then the best other branch, then back; if not, it circles that spot. " +
        "In a tunnel it watches each way out in turn, then searches the road beyond. When a cop sees you in a tunnel, it waits at the exit ahead.",
        " When a cop sees you, it flies to you. AI cops in Practice can guide it too. It finds you only by seeing you itself, within ", helicopterRange,
        ". Then it tracks you, and the cops know where you are. Buildings, hills, tunnels and garages hide you: it loses you after 2 s out of its sight. ",
        refuelNever ? "Before it arrives, it can't see you." : "Before it arrives and while it refuels, it can't see you.",
        " It is grounded in storms, thunderstorms, fog and snow, and returns when the weather clears. " +
        "You can spot it from the ground: a flying white van in the Bird Response livery, with red, green and white lights and a flashing red beacon. " +
        "At night its searchlight shines on you while it tracks you and keeps sweeping while it searches; you can turn its beam in the air off in your settings. ",
        sightOff && "While it tracks you, cops see you live.",
      ]),
      !sightOff && callout("eyeSolidClosed", [
        strong("Hiding:"), " cops only see you on the minimap and by name tag while you're spotted",
        heliOn && " or the helicopter tracks you", ".",
      ]),
      callout("eyeSolidClosed", [strong("No cop radar:"), " you never see the cops on the minimap or by name tag. The Nearest cop distance is all you get."]),
      callout("mapPoint", [strong("Nearest cop:"), " the HUD shows how far away the closest cop is."]),
      callout("stopwatchArrows02", noLimit
        ? ["There's ", strong("no time limit"), ": the chase runs until you're caught."]
        : [strong("Time limit:"), " survive ", limit, " and you escape."]),
    ),
  )
}

function cop({ sightOff, heliOn, refuelNever, arrivalNow, trafficOn }) {
  return tab("cop", "Cop",
    list(
      callout("carChase01", [
        strong("Catch:"), " keep the runner under ", catchSpeed, ", or stuck (rocking back and forth within ", stuckDistance,
        " in 4 s), with a cop within ", catchRadius, " for ", catchHold, ". Every cop that close shares the catch. ",
      ], "secondary"),
      sightOff
        ? callout("eyeSolidClosed", [strong("Sight is off:"), " you see the runner on the minimap all round. "])
        : callout("eyeSolidOpened", [
          " Your ", strong("sight range"), " in clear daylight is ", sightRange,
          " in the direction you look. The mirrors give half range directly behind the car. Look straight back with the driving camera for full range.",
          " Darkness and bad weather shorten that range. At night the runner's headlights and streetlights shining on their car make them easier to spot. " +
          "While any ground cop has the runner in sight, every cop sees their position, minimap marker and name tag. ",
        ]),
      callout("eyeSolidClosed", [strong("Cops stay hidden:"), " the runner never sees you on the minimap or by name tag."]),
      heliOn && callout("radar", [
        ...helicopterTiming(arrivalNow, refuelNever, "you're released"),
        " It starts by searching from where the runner is as it arrives or, after a refuel, from where it last knew they were, and it searches the same way when it loses them. " +
        "If they were moving, it searches along the road ahead, then the best other branch, then back; if not, it circles that spot. " +
        "In a tunnel it watches each way out in turn, then searches the road beyond.",
        " While any cop sees the runner, it flies to them; seen in a tunnel, it waits at the exit ahead. It finds them only by seeing them itself, within ",
        helicopterRange, ". While it tracks the runner, every cop sees where they are. Buildings, hills, tunnels and garages hide them: it loses them after 2 s out of its sight. ",
        refuelNever ? "Before it arrives, it can't see the runner." : "Before it arrives and while it refuels, it can't see the runner.",
        " It is grounded in storms, thunderstorms, fog and snow, and returns when the weather clears. " +
        "It flies as a white van in the Bird Response livery, with red, green and white lights and a flashing red beacon. " +
        "At night its searchlight shines on the runner while it tracks them and keeps sweeping while it searches; you can turn its beam in the air off in your settings. ",
      ]),
      callout("caution", [
        strong("Crash penalty:"), " crash into someone hard (losing ", value("crashSpeedLossKmh", "speed"), " in half a second) within ",
        resetDistance, " of the runner and you're frozen for ", value("crashPenaltySeconds", "seconds"), ". Getting hit doesn't count.",
        trafficOn && " Driving into traffic counts too; being hit by it doesn't.",
      ], "warning"),
      callout("strobeLights", ["Cops drive with emergency lights on."]),
    ),
  )
}

function resets() {
  return tab("resets", "Resets", {
    kind: "columns",
    columns: [
      {
        heading: heading("checkmarkBold", "success", "You may reset"),
        items: [
          callout("mapPoint", ["standing still at a gas station"]),
          callout("timer", ["after standing still for ", value("resetWaitSeconds", "seconds"), ", rocking in place still counts"]),
          callout("carChase01", ["as a cop, any time you're ", resetDistance, " or more from the runner"]),
          callout("restart", ["as the runner, once right away when a cop crashes into you, while that cop serves the penalty (not while being caught)"]),
        ],
      },
      {
        heading: heading("abandon", "warning", "You may not"),
        items: [
          callout("danger", ["as the runner, while you're being caught"]),
          callout("caution", ["during a crash penalty"]),
          callout("lockClosed", ["while you're frozen (prep, countdown, head start)"]),
        ],
      },
    ],
  }, paragraph(" Any reset button works, and the HUD says when you may. A reset repairs your car where it stands; " +
    "as a cop, a home or last-road reset moves you to the nearest road. A reset at the wrong moment is shown to everyone. "))
}

function rulesTab(rules) {
  return tab("rules", "Rules",
    rules.weatherChanges !== false && callout("caution", [
      strong("Changing weather:"), " the weather can change during the chase, and the grip changes with it. A forecast line under the round clock shows the next change. ",
    ]),
    callout("lockClosed", [
      strong("Locked during a round:"), " teleporting and recovery, the parts, tuning and paint menus, " +
        "switching cars and free camera (open while spectating; free camera in practice too), photo mode, walking, slow motion, the node grabber, the editor and AI traffic. ",
    ]),
    callout("caution", [
      strong("Shown to everyone:"), " a reset at the wrong moment, a teleport, and parts changed during a round. ",
    ], "warning"),
    {
      ...callout(null, [
        strong("Your settings:"), " use the Settings button for your car colour, auto headlights at night and in bad weather, " +
          "the helicopter's searchlight beam in the air, the helicopter's rotor sound and its model, and as a cop, ",
        rules.sirensAllowed !== false && "a siren and ",
        "how the route to the runner is shown (always, only out of sight, or never). Use ", strong("Lightning flashes"),
        " (on by default) to hide flashes and bolts while still hearing thunder. A colour set in prep repaints your car straight away; otherwise it applies from the next round. ",
      ]),
      swatch: true,
    },
    rules.carMode === "evolving" && callout("cogSolid", [
      strong("Evolving car:"), " the same car carries over from round to round. " +
        "In prep the runner makes one change that works on its own (an engine swap, one performance stage, or wheels one axle at a time), then presses Apply change. Everyone sees the change on their HUD. ",
    ]),
  )
}

export function projectHelp(hud) {
  const help = hud?.help
  if (!hud?.visible || !help?.open || hud.driving || hud.mode === "result") return null

  const rules = help.rules || {}
  const flags = {
    noLimit: rules.noLimit !== false,
    sightOff: rules.sightOff === true,
    heliOn: rules.heliOn === true,
    refuelNever: rules.refuelNever === true,
    arrivalNow: rules.helicopterArrivalSeconds != null && Number(rules.helicopterArrivalSeconds) === 0,
    trafficOn: rules.trafficOn === true,
  }
  return {
    title: "How to play",
    closeLabel: "Got it",
    tabs: [basics(rules, flags.noLimit, flags.trafficOn), runner(flags), cop(flags), resets(), rulesTab(rules)],
    values: { ...rules, stuckDistanceMeters: 3, helicopterRangeMeters: 400 },
    units: help.units,
  }
}
