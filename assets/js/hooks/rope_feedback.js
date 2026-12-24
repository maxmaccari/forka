import { gameMotionStopped } from "../preferences"

const RopeFeedback = {
  mounted() {
    this.tries = Number(this.el.dataset.tries)
  },

  updated() {
    const nextTries = Number(this.el.dataset.tries)
    const still = gameMotionStopped()
    const svg = this.el.querySelector("svg")

    if (Number.isFinite(this.tries) && Number.isFinite(nextTries) && svg) {
      if (nextTries < this.tries && !still) {
        svg.classList.remove("forka-rope-hit")
        void svg.offsetWidth
        svg.classList.add("forka-rope-hit")
        clearTimeout(this._hitTimer)
        this._hitTimer = setTimeout(() => {
          svg.classList.remove("forka-rope-hit")
        }, 400)
      } else if (still || nextTries > this.tries) {
        clearTimeout(this._hitTimer)
        svg.classList.remove("forka-rope-hit")
      }
    }

    this.tries = nextTries
  },

  destroyed() {
    clearTimeout(this._hitTimer)
  }
}

export default RopeFeedback
