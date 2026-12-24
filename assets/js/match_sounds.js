// Plays the sounds MatchLive pushes, for a player who turned Sons on in the Match menu.
// Sound is an extra: whatever the browser refuses, the Match goes on and no error shows.
import { soundsOn } from "./preferences"

let context = null
const buffers = new Map()

// Browsers keep sound locked until a tap or a key press, so the context is made in one.
// `click`, not `pointerdown`: on a touch screen only the end of the tap unlocks sound. The
// switch's own listener runs first, so the tap that turns Sons on unlocks it too.
function unlock() {
  if (!soundsOn()) return
  try {
    context ??= new window.AudioContext()
    if (context.state !== "running") context.resume().catch(() => {})
  } catch (_) {}
}

// Each file is fetched once. One that fails is forgotten, so the next move tries again.
function load(url) {
  if (!buffers.has(url)) {
    const buffer = fetch(url)
      .then((response) => {
        if (!response.ok) throw new Error(`Sound file: ${response.status}`)
        return response.arrayBuffer()
      })
      .then((bytes) => context.decodeAudioData(bytes))
    buffer.catch(() => buffers.delete(url))
    buffers.set(url, buffer)
  }
  return buffers.get(url)
}

// A sound that cannot play now is dropped, never kept for later.
async function play(url) {
  if (!soundsOn() || !context) return
  try {
    const buffer = await load(url)
    if (!soundsOn() || context.state !== "running") return
    const source = context.createBufferSource()
    source.buffer = buffer
    source.connect(context.destination)
    source.start()
  } catch (_) {}
}

export function initMatchSounds() {
  window.addEventListener("click", unlock)
  window.addEventListener("keydown", unlock)
  // Pushed by MatchLive for each new move, and for the win.
  window.addEventListener("phx:match-sound", (e) => play(e.detail.url))
}
