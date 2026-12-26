// The player's choices in the Match menu: animations (on unless turned off), vibration and
// sound (off unless turned on). They live in this browser only, for accounts and guests alike.
const KEYS = {
  animations: "forka:animations",
  vibration: "forka:vibration",
  sound: "forka:sound"
}
const DEFAULTS = { animations: true, vibration: false, sound: false }
const BUZZ_MS = 50

const choices = { ...DEFAULTS }

function readChoices() {
  for (const name of Object.keys(KEYS)) {
    let value = null
    try {
      value = localStorage.getItem(KEYS[name])
    } catch (_) {}
    choices[name] = value === "on" || value === "off" ? value === "on" : DEFAULTS[name]
  }
}

// Only a choice that differs from the default is stored. Without storage it lasts for the page.
function storeChoice(name) {
  try {
    if (choices[name] === DEFAULTS[name]) {
      localStorage.removeItem(KEYS[name])
    } else {
      localStorage.setItem(KEYS[name], choices[name] ? "on" : "off")
    }
  } catch (_) {}
}

// The root layout's inline script sets the same attribute before the first paint.
function applyChoices(root = document) {
  if (choices.animations) {
    document.documentElement.removeAttribute("data-animations")
  } else {
    document.documentElement.setAttribute("data-animations", "off")
  }
  root.querySelectorAll("[data-preference]").forEach((button) => {
    button.setAttribute("aria-checked", String(choices[button.dataset.preference]))
  })
}

function toggleChoice(name) {
  choices[name] = !choices[name]
  storeChoice(name)
  applyChoices()
}

// Desktop browsers define `vibrate` without a motor, so a touch screen is required too.
function canVibrate() {
  return typeof navigator.vibrate === "function" && window.matchMedia("(pointer: coarse)").matches
}

export function prefersReducedMotion() {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches
}

export function gameMotionStopped() {
  return prefersReducedMotion() || !choices.animations
}

export function soundsOn() {
  return choices.sound
}

export function initPreferences() {
  readChoices()

  window.addEventListener("storage", (e) => {
    if (e.key === null || Object.values(KEYS).includes(e.key)) {
      readChoices()
      applyChoices()
    }
  })

  // Pushed by MatchLive for each wrong guess of this player.
  window.addEventListener("phx:rope-worn", () => {
    if (choices.vibration && canVibrate()) navigator.vibrate(BUZZ_MS)
  })
}

// The server renders the defaults, and the menu enters the page after load: show this
// browser's choices when it does.
export const MatchPreferences = {
  mounted() {
    this.el.querySelector("[data-vibration-row]").hidden = !canVibrate()
    applyChoices(this.el)
    this.el.addEventListener("click", (e) => {
      const button = e.target.closest("[data-preference]")
      if (button) toggleChoice(button.dataset.preference)
    })
  }
}

// A mounted result gets one chance to play. Leaving still mode cannot arm it again.
export const ResultsConfetti = {
  mounted() {
    if (gameMotionStopped()) return

    this.el.classList.add("is-playing")
    this.motion = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.cancelPlayback = () => {
      if (gameMotionStopped()) this.el.classList.remove("is-playing")
    }
    this.motion.addEventListener("change", this.cancelPlayback)
    this.preferenceObserver = new MutationObserver(this.cancelPlayback)
    this.preferenceObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["data-animations"]
    })
  },

  destroyed() {
    this.motion?.removeEventListener("change", this.cancelPlayback)
    this.preferenceObserver?.disconnect()
  }
}
