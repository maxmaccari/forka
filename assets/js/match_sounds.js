// Plays the sounds MatchLive pushes, for a player who turned Sons on in the Match menu.
// Sound is an extra: whatever the browser refuses, the Match goes on and no error shows.
import { soundsOn } from "./preferences"

let context = null
const buffers = new Map()

// Browsers keep sound locked until a tap or a key press, so the context is made in one.
// `click`, not `pointerdown`: on a touch screen only the end of the tap unlocks sound. The
// switch's own listener runs first, so the tap that turns Sons on unlocks it too.
function unlock() {
  if (!soundsOn()) return release()
  try {
    setAudioSession("playback")
    context ??= new window.AudioContext()
    if (context.state !== "running") context.resume().catch(() => {})
  } catch (_) {}
}

// iOS mutes Web Audio in Silent Mode unless the page says it is playback. Safari only.
function setAudioSession(type) {
  if (navigator.audioSession) navigator.audioSession.type = type
}

// Gives the phone's audio back, so the player's own music can go on.
function release() {
  try {
    if (!context) return
    context.suspend().catch(() => {})
    setAudioSession("auto")
  } catch (_) {}
}

// Back from another app or tab, iOS can leave the context "running" but silent, and `resume`
// alone does nothing then (WebKit bug 276687). Not awaited: `suspend` may never settle.
function restart() {
  if (document.hidden || !soundsOn() || !context) return
  try {
    context.suspend().catch(() => {})
    context.resume().catch(() => {})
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

export const MatchSounds = {
  mounted() {
    this._onUnlock = () => unlock()
    this._onSound = (e) => play(e.detail.url)
    window.addEventListener("click", this._onUnlock)
    window.addEventListener("keydown", this._onUnlock)
    document.addEventListener("visibilitychange", restart)
    // Pushed by MatchLive for each new move, and for the win.
    window.addEventListener("phx:match-sound", this._onSound)
  },

  destroyed() {
    window.removeEventListener("click", this._onUnlock)
    window.removeEventListener("keydown", this._onUnlock)
    window.removeEventListener("phx:match-sound", this._onSound)
    document.removeEventListener("visibilitychange", restart)
    release()
  }
}
