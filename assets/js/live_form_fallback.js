let initialized = false

export function initLiveFormFallback() {
  if (initialized) return
  initialized = true

  document.addEventListener(
    "submit",
    (event) => {
      const form = event.target
      if (!(form instanceof HTMLFormElement)) return
      if (!form.hasAttribute("data-live-fallback")) return

      const viewEl = form.closest("[data-phx-session]")
      if (viewEl && viewEl.classList.contains("phx-connected")) return

      event.preventDefault()
      event.stopPropagation()

      const alert = document.getElementById("live-not-ready")
      if (alert) {
        alert.removeAttribute("hidden")
      }
    },
    { capture: true }
  )
}
