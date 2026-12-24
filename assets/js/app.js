// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"
import { Hooks as BackpexHooks, backpexParams } from 'backpex';
import { initThemeToggle } from "./theme"
import { initFlashFocusReveal } from "./flash_focus"
import {
  initPreferences,
  MatchPreferences,
  ResultsConfetti,
  prefersReducedMotion
} from "./preferences"
import { initMatchSounds } from "./match_sounds"
import EmptyCsvUpload from "./hooks/empty_csv_upload"
import GameKeyboard from "./hooks/game_keyboard"
import RopeFeedback from "./hooks/rope_feedback"
import SegmentedControl from "./hooks/segmented_control"
import ShareInvite from "./hooks/share_invite"

initThemeToggle()
initFlashFocusReveal()
initPreferences()
initMatchSounds()

const Hooks = {
  EmptyCsvUpload,
  GameKeyboard,
  MatchPreferences,
  ResultsConfetti,
  RopeFeedback,
  SegmentedControl,
  ShareInvite
}

let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
let liveSocket = new LiveSocket("/live", Socket, {
  // Join timeout in ms (default 10_000). The match, directory and invite pages load their slow
  // reads after mount; the lobby and the room form still wait up to 15 s for a cold room's
  // process in their mount, so the join must outlast that for the timeout flash to arrive.
  timeout: 20_000,
  longPollFallbackMs: 2500,
  params: backpexParams({_csrf_token: csrfToken}),
  hooks: {...Hooks, ...BackpexHooks}
})

// Show progress bar on live navigation and form submits, unless the device asks for no motion
topbar.config({barColors: {0: "hsl(16 94% 61%)"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => {
  if (!prefersReducedMotion()) topbar.show(300)
})
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket
